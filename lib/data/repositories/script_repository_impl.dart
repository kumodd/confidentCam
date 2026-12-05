import 'package:dartz/dartz.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/app_constants.dart';
import '../../core/error/failures.dart';
import '../../core/network/network_info.dart';
import '../../core/utils/logger.dart';
import '../../domain/entities/daily_script.dart';
import '../../domain/repositories/script_repository.dart';
import '../datasources/local/hive_scripts_datasource.dart';
import '../datasources/remote/supabase_script_datasource.dart';
import '../models/daily_script_model.dart';

/// Implementation of ScriptRepository with caching and Guest-First isolation.
class ScriptRepositoryImpl implements ScriptRepository {
  final SupabaseScriptDataSource remoteDataSource;
  final HiveScriptsDataSource localDataSource;
  final NetworkInfo networkInfo;
  final Uuid _uuid = const Uuid();

  ScriptRepositoryImpl({
    required this.remoteDataSource,
    required this.localDataSource,
    required this.networkInfo,
  });

  bool _isGuest(String userId) =>
      userId.isEmpty || userId == AppConstants.guestScopeId;

  @override
  Future<Either<Failure, List<DailyScript>>> getScripts(String userId) async {
    try {
      // Try local cache first (user-scoped)
      if (await localDataSource.hasScripts(userId)) {
        final cached = await localDataSource.getScripts(userId);
        if (cached.isNotEmpty) {
          return Right(
            cached.map((json) => DailyScriptModel.fromJson(json)).toList(),
          );
        }
      }

      if (_isGuest(userId)) {
        return const Right([]);
      }

      // Fetch from remote if online
      if (await networkInfo.isConnected) {
        try {
          final data = await remoteDataSource.getScripts(userId);
          if (data.isNotEmpty) {
            await localDataSource.cacheScripts(userId, data);
            return Right(
              data.map((json) => DailyScriptModel.fromJson(json)).toList(),
            );
          }
        } catch (e) {
          logger.w('Failed to fetch remote scripts', e);
        }
      }

      // Return empty if nothing found
      return const Right([]);
    } catch (e) {
      logger.e('Error getting scripts', e);
      return const Left(ServerFailure(message: 'Failed to load scripts'));
    }
  }

  @override
  Future<Either<Failure, DailyScript?>> getScriptForDay(
    String userId,
    int dayNumber,
  ) async {
    try {
      // Try local cache first (user-scoped)
      final cached = await localDataSource.getScriptForDay(userId, dayNumber);
      if (cached != null) {
        return Right(DailyScriptModel.fromJson(cached));
      }

      if (_isGuest(userId)) {
        return const Right(null);
      }

      // Fetch from remote if online
      if (await networkInfo.isConnected) {
        final data = await remoteDataSource.getScriptForDay(userId, dayNumber);
        if (data != null) {
          await localDataSource.cacheScripts(userId, [data]);
          return Right(DailyScriptModel.fromJson(data));
        }
      }

      return const Right(null);
    } catch (e) {
      logger.e('Error getting script for day $dayNumber', e);
      return const Right(null);
    }
  }

  @override
  Future<Either<Failure, List<DailyScript>>> generateScripts({
    required String userId,
    required String goal,
    required String niche,
    required String fear,
    required String experience,
  }) async {
    // For MVP, we use fallback scripts instead of AI generation
    // In future, this would call an Edge Function for AI generation
    logger.i('Generating scripts for user $userId');

    return loadFallbackScripts(userId);
  }

  @override
  Future<Either<Failure, List<DailyScript>>> loadFallbackScripts(
    String userId,
  ) async {
    try {
      final scripts = <Map<String, dynamic>>[];
      final now = DateTime.now();

      // Generate fallback scripts for all 30 days
      for (int day = 1; day <= 30; day++) {
        final script = _generateFallbackScript(userId, day, now);
        scripts.add(script);
      }

      // Save to remote if online and authenticated
      if (!_isGuest(userId) && await networkInfo.isConnected) {
        try {
          await remoteDataSource.saveScripts(scripts);
        } catch (e) {
          logger.w('Failed to save scripts to remote', e);
        }
      }

      // Cache locally (user-scoped)
      await localDataSource.cacheScripts(userId, scripts);

      return Right(
        scripts.map((json) => DailyScriptModel.fromJson(json)).toList(),
      );
    } catch (e) {
      logger.e('Error loading fallback scripts', e);
      return const Left(ScriptFailure());
    }
  }

  Map<String, dynamic> _generateFallbackScript(
    String userId,
    int day,
    DateTime now,
  ) {
    final id = _uuid.v4();

    if (day <= 5) {
      // Segmented scripts for days 1-5
      return {
        'id': id,
        'user_id': userId,
        'day_number': day,
        'script_type': 'segmented',
        'script_json': _getSegmentedScript(day),
        'created_at': now.toIso8601String(),
      };
    } else {
      // Full scripts for days 6-30
      return {
        'id': id,
        'user_id': userId,
        'day_number': day,
        'script_type': 'full',
        'script_json': _getFullScript(day),
        'created_at': now.toIso8601String(),
      };
    }
  }

  Map<String, dynamic> _getSegmentedScript(int day) {
    final scripts = {
      1: {
        'title': 'Your First Step',
        'segments': [
          {
            'part': 1,
            'text':
                "Hi, I'm starting my 30-day camera confidence journey today.",
            'focus': 'Eye contact with lens',
          },
          {
            'part': 2,
            'text': "I've always wanted to be more comfortable on camera.",
            'focus': 'Natural expression',
          },
          {
            'part': 3,
            'text':
                "This is my first step, and I'm proud of myself for showing up.",
            'focus': 'Confident delivery',
          },
          {
            'part': 4,
            'text': 'See you tomorrow for Day 2!',
            'focus': 'Energetic closing',
          },
        ],
      },
      2: {
        'title': 'Building Momentum',
        'segments': [
          {
            'part': 1,
            'text': 'Day 2! I showed up again.',
            'focus': 'Enthusiasm',
          },
          {
            'part': 2,
            'text': 'Yesterday was a little awkward, but that\'s okay.',
            'focus': 'Self-compassion',
          },
          {
            'part': 3,
            'text':
                'Today I\'m focusing on looking at the lens like it\'s a friend.',
            'focus': 'Connection',
          },
          {
            'part': 4,
            'text': 'One day at a time!',
            'focus': 'Positive mindset',
          },
        ],
      },
      3: {
        'title': 'Finding Your Voice',
        'segments': [
          {
            'part': 1,
            'text': 'Welcome to Day 3 of my journey.',
            'focus': 'Clear introduction',
          },
          {
            'part': 2,
            'text': 'I\'m starting to feel a little more natural on camera.',
            'focus': 'Progress awareness',
          },
          {
            'part': 3,
            'text':
                'Today, I\'m working on projecting my voice with confidence.',
            'focus': 'Voice projection',
          },
          {
            'part': 4,
            'text': 'Every day I\'m getting stronger!',
            'focus': 'Motivation',
          },
        ],
      },
      4: {
        'title': 'Embracing Imperfection',
        'segments': [
          {
            'part': 1,
            'text': 'Day 4, and I\'m still here!',
            'focus': 'Consistency',
          },
          {
            'part': 2,
            'text':
                'I\'ve learned that perfection isn\'t the goal—progress is.',
            'focus': 'Growth mindset',
          },
          {
            'part': 3,
            'text': 'Today I\'m practicing being okay with making mistakes.',
            'focus': 'Self-acceptance',
          },
          {'part': 4, 'text': 'See you tomorrow!', 'focus': 'Friendly closing'},
        ],
      },
      5: {
        'title': 'Week One Complete',
        'segments': [
          {
            'part': 1,
            'text': 'I can\'t believe I\'ve made it to Day 5!',
            'focus': 'Celebration',
          },
          {
            'part': 2,
            'text': 'Looking back, I\'ve already improved so much.',
            'focus': 'Reflection',
          },
          {
            'part': 3,
            'text': 'I\'m committed to completing this 30-day challenge.',
            'focus': 'Commitment',
          },
          {
            'part': 4,
            'text': 'Let\'s keep this momentum going!',
            'focus': 'Energy',
          },
        ],
      },
    };

    return scripts[day] ?? scripts[1]!;
  }

  Map<String, dynamic> _getFullScript(int day) {
    final scripts = {
      6: {
        'title': 'Speaking From The Heart',
        'script':
            'Today is Day 6, and I\'m starting to find my rhythm on camera. What I\'ve realized is that being authentic matters more than being perfect. When I speak from the heart, the words flow more naturally. If you\'re watching this, I want you to know that you can do this too. This is me, showing up authentically. See you tomorrow!',
        'word_count': 65,
        'estimated_duration': '30-45 seconds',
      },
      7: {
        'title': 'One Week Strong',
        'script':
            'Day 7! I\'ve officially completed one full week of this challenge. I remember how nervous I was on Day 1, and while I\'m not completely comfortable yet, I can already see the difference. Consistency is key, and showing up every day is building my confidence. Here\'s to the next three weeks!',
        'word_count': 58,
        'estimated_duration': '25-35 seconds',
      },
    };

    // Generate generic scripts for remaining days
    if (!scripts.containsKey(day)) {
      return {
        'title': 'Day $day Journey',
        'script':
            'Welcome to Day $day of my camera confidence journey. Each day I show up, I\'m proving to myself that I can do this. Today I\'m focusing on being present and authentic. Remember, progress over perfection. Let\'s keep going!',
        'word_count': 42,
        'estimated_duration': '20-30 seconds',
      };
    }

    return scripts[day]!;
  }

  @override
  Future<bool> hasLocalScripts(String userId) async {
    return await localDataSource.hasScripts(userId);
  }

  @override
  Future<bool> hasRemoteScripts(String userId) async {
    if (_isGuest(userId)) return false;
    try {
      if (!await networkInfo.isConnected) {
        return false;
      }

      final scripts = await remoteDataSource.getScripts(userId);
      final hasScripts = scripts.isNotEmpty;
      logger.d(
        'hasRemoteScripts: found ${scripts.length} scripts for user $userId',
      );
      return hasScripts;
    } catch (e) {
      logger.w('hasRemoteScripts: Error checking remote scripts', e);
      return false;
    }
  }

  @override
  Future<Either<Failure, void>> saveGeneratedScripts({
    required String userId,
    required List<Map<String, dynamic>> scripts,
  }) async {
    try {
      logger.i(
        'SaveScripts: Saving ${scripts.length} generated scripts for user $userId',
      );

      if (scripts.isEmpty) {
        logger.w('SaveScripts: No scripts to save!');
        return const Left(ScriptFailure(message: 'No scripts generated'));
      }

      final formattedScripts = <Map<String, dynamic>>[];

      for (int i = 0; i < scripts.length; i++) {
        final script = scripts[i];

        // Robust dayNumber extraction with type handling
        int? dayNumber;
        final rawDayNumber = script['dayNumber'];
        if (rawDayNumber is int) {
          dayNumber = rawDayNumber;
        } else if (rawDayNumber is num) {
          dayNumber = rawDayNumber.toInt();
        } else if (rawDayNumber is String) {
          dayNumber = int.tryParse(rawDayNumber);
        }

        if (dayNumber == null) {
          logger.e(
            'SaveScripts: Script $i has invalid dayNumber (${rawDayNumber?.runtimeType})',
          );
          continue; // Skip invalid scripts
        }

        logger.d('SaveScripts: Processing script for day $dayNumber');

        formattedScripts.add({
          'id': _uuid.v4(),
          'user_id': userId,
          'day_number': dayNumber,
          'script_type':
              script['scriptType']?.toString() ??
              (dayNumber <= 5 ? 'segmented' : 'full'),
          'script_json': script,
          'created_at': DateTime.now().toIso8601String(),
        });
      }

      logger.i(
        'SaveScripts: Formatted ${formattedScripts.length} scripts successfully',
      );

      if (formattedScripts.isEmpty) {
        logger.e('SaveScripts: All scripts were invalid!');
        return const Left(ScriptFailure(message: 'All scripts were invalid'));
      }

      // Save to remote if online and authenticated
      if (!_isGuest(userId) && await networkInfo.isConnected) {
        try {
          logger.d('SaveScripts: Saving to remote...');
          await remoteDataSource.saveScripts(formattedScripts);
          logger.i('SaveScripts: Saved to remote successfully');
        } catch (e) {
          logger.w('SaveScripts: Failed to save scripts to remote', e);
        }
      } else {
        logger.d('SaveScripts: Offline, skipping remote save');
      }

      // Cache locally (user-scoped)
      await localDataSource.cacheScripts(userId, formattedScripts);

      return const Right(null);
    } catch (e, stackTrace) {
      logger.e('SaveScripts: Error saving generated scripts: $e');
      logger.e('SaveScripts: Stack trace: $stackTrace');
      return const Left(ScriptFailure(message: 'Failed to save scripts'));
    }
  }

  @override
  Future<void> clearCache({String? userId}) async {
    await localDataSource.clearScripts(userId: userId);
  }

  @override
  Future<Either<Failure, void>> saveWarmupScripts(
    String userId,
    List<Map<String, dynamic>> scripts,
  ) async {
    try {
      if (scripts.isEmpty) {
        return const Left(ScriptFailure(message: 'No warmup scripts generated'));
      }
      await localDataSource.cacheWarmupScripts(userId, scripts);

      // Sync warmups to Supabase daily_scripts using negative day_number (-1..-3)
      // so personalized warmups survive reinstalls and device switches.
      if (!_isGuest(userId) && await networkInfo.isConnected) {
        try {
          final now = DateTime.now().toIso8601String();
          final rows = <Map<String, dynamic>>[];
          for (var i = 0; i < scripts.length; i++) {
            final s = scripts[i];
            final wIdx = (s['warmupIndex'] as num?)?.toInt() ?? i;
            if (wIdx < 0 || wIdx > 2) continue;
            rows.add({
              'id': _uuid.v4(),
              'user_id': userId,
              'day_number': -(wIdx + 1),
              'script_type': 'full',
              'script_json': s,
              'created_at': now,
            });
          }
          if (rows.isNotEmpty) {
            await remoteDataSource.saveScripts(rows);
          }
        } catch (e) {
          logger.w('SaveWarmupScripts: remote sync warning: $e');
        }
      }
      return const Right(null);
    } catch (e) {
      logger.e('SaveWarmupScripts: Failed to cache local warmup scripts', e);
      return const Left(
        ScriptFailure(message: 'Failed to cache warmup scripts'),
      );
    }
  }

  @override
  Future<Either<Failure, Map<String, dynamic>?>> getWarmupScript(
    String userId,
    int index,
  ) async {
    try {
      final cached = await localDataSource.getWarmupScript(userId, index);
      if (cached != null) return Right(cached);

      // Fallback to remote Supabase warmup row (day_number = -(index + 1))
      if (!_isGuest(userId) && await networkInfo.isConnected) {
        try {
          final row = await remoteDataSource.getScriptForDay(
            userId,
            -(index + 1),
          );
          final scriptJson = row?['script_json'];
          if (scriptJson is Map<String, dynamic>) {
            final map = Map<String, dynamic>.from(scriptJson);
            map['warmupIndex'] ??= index;
            await localDataSource.cacheWarmupScripts(userId, [map]);
            return Right(map);
          }
        } catch (e) {
          logger.w('getWarmupScript remote fallback warning: $e');
        }
      }

      return const Right(null);
    } catch (e) {
      logger.e('Error getting warmup script for index $index', e);
      return const Right(null);
    }
  }
}
