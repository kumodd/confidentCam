import 'package:dartz/dartz.dart';

import '../../core/constants/app_constants.dart';
import '../../core/error/exceptions.dart';
import '../../core/error/failures.dart';
import '../../core/network/network_info.dart';
import '../../core/utils/logger.dart';
import '../../domain/entities/daily_completion.dart';
import '../../domain/entities/user_progress.dart';
import '../../domain/repositories/progress_repository.dart';
import '../datasources/local/hive_progress_datasource.dart';
import '../datasources/remote/supabase_progress_datasource.dart';
import '../models/daily_completion_model.dart';
import '../models/user_progress_model.dart';

/// Implementation of ProgressRepository with Guest-First local mode and
/// scope-isolated offline-first support for authenticated users.
class ProgressRepositoryImpl implements ProgressRepository {
  final SupabaseProgressDataSource remoteDataSource;
  final HiveProgressDataSource localDataSource;
  final NetworkInfo networkInfo;

  ProgressRepositoryImpl({
    required this.remoteDataSource,
    required this.localDataSource,
    required this.networkInfo,
  });

  bool _isGuest(String userId) =>
      userId.isEmpty || userId == AppConstants.guestScopeId;

  Failure _mapException(Object e, String fallbackMessage) {
    if (e is UnauthenticatedException) {
      return UnauthenticatedFailure(message: e.message);
    }
    if (e is SessionExpiredException) {
      return AuthenticationExpiredFailure(message: e.message);
    }
    if (e is AuthorizationException) {
      return AuthorizationFailure(message: e.message);
    }
    if (e is ServerException) {
      return ServerFailure(message: e.message, code: e.code);
    }
    return ServerFailure(message: fallbackMessage);
  }

  @override
  Future<Either<Failure, UserProgress>> getProgress(String userId) async {
    final scopeId = _isGuest(userId) ? AppConstants.guestScopeId : userId;

    try {
      // Guest mode: strictly local Hive progress, zero network calls.
      if (_isGuest(userId)) {
        final cached = await localDataSource.getProgress(scopeId);
        if (cached != null) {
          return Right(UserProgressModel.fromHiveJson(scopeId, cached));
        }
        return Right(UserProgressModel.initial(scopeId));
      }

      // Authenticated: try remote if online
      if (await networkInfo.isConnected) {
        try {
          final data = await remoteDataSource.getProgress(userId);
          if (data != null) {
            List<DailyCompletion> completions = const [];
            try {
              final rawCompletions = await remoteDataSource.getCompletions(
                userId,
              );
              completions = rawCompletions
                  .map((json) => DailyCompletionModel.fromJson(json))
                  .toList();
            } catch (e) {
              logger.w('Completions fetch notice (non-fatal): $e');
            }
            final progress = UserProgressModel.fromJson(
              data,
              completedDays: completions,
            );
            await localDataSource.cacheProgress(data, scopeId: scopeId);
            return Right(progress);
          }
        } on SessionExpiredException {
          // Serve cached progress cleanly while AuthBloc surfaces re-auth.
          logger.w('Session expired fetching remote progress; serving cache');
        } catch (e) {
          logger.w('Failed to get remote progress, falling back to cache', e);
        }
      }

      final cached = await localDataSource.getProgress(scopeId);
      if (cached != null) {
        return Right(UserProgressModel.fromHiveJson(userId, cached));
      }

      return Right(UserProgressModel.initial(userId));
    } catch (e) {
      logger.e('Error getting progress', e);
      return Right(UserProgressModel.initial(scopeId));
    }
  }

  @override
  Future<Either<Failure, UserProgress>> completeWarmup({
    required String userId,
    required int warmupIndex,
    required String videoPath,
  }) async {
    final scopeId = _isGuest(userId) ? AppConstants.guestScopeId : userId;

    try {
      final progressResult = await getProgress(scopeId);

      return progressResult.fold((failure) => Left(failure), (
        currentProgress,
      ) async {
        Map<String, dynamic> updateData;

        switch (warmupIndex) {
          case 0:
            updateData = {'warmup_0_done': true};
            break;
          case 1:
            updateData = {'warmup_1_done': true};
            break;
          case 2:
            updateData = {
              'warmup_2_done': true,
              'challenge_started_at': DateTime.now().toIso8601String(),
            };
            break;
          default:
            return const Left(
              ValidationFailure(message: 'Invalid warmup index'),
            );
        }

        // Guest mode: persist warmup completion strictly locally (zero remote calls).
        if (_isGuest(userId)) {
          final cached = await localDataSource.getProgress(scopeId) ?? {};
          cached.addAll(updateData);
          await localDataSource.cacheProgress(cached, scopeId: scopeId);
          return Right(UserProgressModel.fromHiveJson(scopeId, cached));
        }

        if (await networkInfo.isConnected) {
          try {
            final updated = await remoteDataSource.updateProgress(
              userId,
              updateData,
            );
            final progress = UserProgressModel.fromJson(updated);
            await localDataSource.cacheProgress(updated, scopeId: scopeId);
            return Right(progress);
          } on AppException catch (e) {
            return Left(_mapException(e, 'Failed to complete warmup'));
          }
        } else {
          await localDataSource.addToOfflineQueue({
            'action': 'complete_warmup',
            'user_id': userId,
            'warmup_index': warmupIndex,
            'video_path': videoPath,
          }, scopeId: scopeId);

          final cached = await localDataSource.getProgress(scopeId) ?? {};
          cached.addAll(updateData);
          await localDataSource.cacheProgress(cached, scopeId: scopeId);

          return Right(UserProgressModel.fromHiveJson(userId, cached));
        }
      });
    } catch (e) {
      logger.e('Error completing warmup', e);
      return const Left(ServerFailure(message: 'Failed to complete warmup'));
    }
  }

  @override
  Future<Either<Failure, UserProgress>> completeDay({
    required String userId,
    required int dayNumber,
    required String videoPath,
    required int durationSeconds,
    required List<String> checklistResponses,
  }) async {
    // 30-Day Challenge requires authentication (per product requirement: login after warmup).
    if (_isGuest(userId)) {
      return const Left(
        UnauthenticatedFailure(
          message: 'Sign in to unlock and track your 30-day challenge.',
        ),
      );
    }

    try {
      final progressResult = await getProgress(userId);

      return progressResult.fold((failure) => Left(failure), (
        currentProgress,
      ) async {
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);

        int newStreak = 1;
        if (currentProgress.lastCompletedDate != null) {
          final lastDate = currentProgress.lastCompletedDate!;
          final yesterday = today.subtract(const Duration(days: 1));

          if (lastDate.year == yesterday.year &&
              lastDate.month == yesterday.month &&
              lastDate.day == yesterday.day) {
            newStreak = currentProgress.streak + 1;
          } else if (lastDate.year == today.year &&
              lastDate.month == today.month &&
              lastDate.day == today.day) {
            newStreak = currentProgress.streak;
          }
        }

        final longestStreak = newStreak > currentProgress.longestStreak
            ? newStreak
            : currentProgress.longestStreak;

        final nextCurrentDay = dayNumber > currentProgress.currentDay
            ? dayNumber
            : currentProgress.currentDay;

        final updateData = <String, dynamic>{
          'current_day': nextCurrentDay,
          'total_days_completed': nextCurrentDay,
          'streak_count': newStreak,
          'longest_streak': longestStreak,
          'last_completion_date': today.toIso8601String().split('T')[0],
          'warmup_0_done': true,
          'warmup_1_done': true,
          'warmup_2_done': true,
        };

        if (dayNumber == 30) {
          updateData['challenge_completed_at'] = now.toIso8601String();
        }

        final completionData = {
          'user_id': userId,
          'day_number': dayNumber,
          'video_filename': videoPath.split('/').last,
          'duration_seconds': durationSeconds,
          'checklist_responses': checklistResponses,
          'completed_at': now.toIso8601String(),
        };

        if (await networkInfo.isConnected) {
          try {
            await remoteDataSource.createCompletion(completionData);
            final updated = await remoteDataSource.updateProgress(
              userId,
              updateData,
            );
            final progress = UserProgressModel.fromJson(updated);
            await localDataSource.cacheProgress(updated, scopeId: userId);
            return Right(progress);
          } on AppException catch (e) {
            return Left(_mapException(e, 'Failed to complete day'));
          }
        } else {
          await localDataSource.addToOfflineQueue({
            'action': 'complete_day',
            'user_id': userId,
            'day_number': dayNumber,
            'completion_data': completionData,
            'progress_update': updateData,
          }, scopeId: userId);

          final cached = await localDataSource.getProgress(userId) ?? {};
          cached.addAll(updateData);
          await localDataSource.cacheProgress(cached, scopeId: userId);

          return Right(UserProgressModel.fromHiveJson(userId, cached));
        }
      });
    } catch (e) {
      logger.e('Error completing day', e);
      return const Left(ServerFailure(message: 'Failed to complete day'));
    }
  }

  @override
  Future<Either<Failure, List<DailyCompletion>>> getCompletions(
    String userId,
  ) async {
    if (_isGuest(userId)) {
      return const Right([]);
    }
    if (!await networkInfo.isConnected) {
      return const Right([]);
    }

    try {
      final data = await remoteDataSource.getCompletions(userId);
      final completions =
          data.map((json) => DailyCompletionModel.fromJson(json)).toList();
      return Right(completions);
    } on AppException catch (e) {
      logger.e('Error getting completions', e);
      return Left(_mapException(e, 'Failed to fetch completions'));
    } catch (e) {
      logger.e('Error getting completions', e);
      return const Right([]);
    }
  }

  @override
  Future<Either<Failure, DailyCompletion?>> getCompletionForDay(
    String userId,
    int dayNumber,
  ) async {
    if (_isGuest(userId)) {
      return const Right(null);
    }
    if (!await networkInfo.isConnected) {
      return const Right(null);
    }

    try {
      final data = await remoteDataSource.getCompletionForDay(
        userId,
        dayNumber,
      );
      if (data == null) return const Right(null);
      return Right(DailyCompletionModel.fromJson(data));
    } catch (e) {
      logger.e('Error getting completion for day', e);
      return const Right(null);
    }
  }

  @override
  Future<Either<Failure, UserProgress>> updateStreak(String userId) async {
    return getProgress(userId);
  }

  @override
  Future<Either<Failure, void>> syncOfflineProgress({String? userId}) async {
    // Never fire background sync calls in Guest mode.
    if (userId == null || _isGuest(userId)) {
      return const Right(null);
    }
    if (!await networkInfo.isConnected) {
      return const Left(NetworkFailure());
    }

    try {
      final queue = await localDataSource.getOfflineQueue(userId);
      if (queue.isEmpty) return const Right(null);

      final remaining = <Map<String, dynamic>>[];

      for (final action in queue) {
        final actionType = action['action'] as String?;
        final actionUserId = action['user_id'] as String?;
        // Safety guard: never replay another account's queued actions.
        if (actionUserId != userId) continue;

        try {
          switch (actionType) {
            case 'complete_warmup':
              final warmupIndex = action['warmup_index'] as int;
              final updateData = <String, dynamic>{};

              if (warmupIndex == 0) updateData['warmup_0_done'] = true;
              if (warmupIndex == 1) updateData['warmup_1_done'] = true;
              if (warmupIndex == 2) {
                updateData['warmup_2_done'] = true;
                updateData['challenge_started_at'] =
                    DateTime.now().toIso8601String();
              }

              await remoteDataSource.updateProgress(userId, updateData);
              break;

            case 'complete_day':
              final completionData =
                  Map<String, dynamic>.from(action['completion_data'] as Map);
              final progressUpdate =
                  Map<String, dynamic>.from(action['progress_update'] as Map);

              await remoteDataSource.createCompletion(completionData);
              await remoteDataSource.updateProgress(userId, progressUpdate);
              break;
          }
        } on SessionExpiredException {
          remaining.add(action);
          break; // Stop retrying until user re-authenticates.
        } catch (e) {
          logger.e('Error syncing action: $actionType', e);
          remaining.add(action);
        }
      }

      await localDataSource.clearOfflineQueue(userId);
      for (final item in remaining) {
        await localDataSource.addToOfflineQueue(item, scopeId: userId);
      }
      return const Right(null);
    } catch (e) {
      logger.e('Error syncing offline progress', e);
      return const Left(SyncFailure());
    }
  }
}
