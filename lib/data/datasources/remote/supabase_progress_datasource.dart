import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/error/exceptions.dart';
import '../../../core/utils/logger.dart';

/// Remote data source for progress tracking operations.
abstract class SupabaseProgressDataSource {
  /// Get user progress.
  Future<Map<String, dynamic>?> getProgress(String userId);

  /// Update user progress.
  Future<Map<String, dynamic>> updateProgress(
    String userId,
    Map<String, dynamic> data,
  );

  /// Create daily completion.
  Future<Map<String, dynamic>> createCompletion(Map<String, dynamic> data);

  /// Get all completions for a user.
  Future<List<Map<String, dynamic>>> getCompletions(String userId);

  /// Get completion for a specific day.
  Future<Map<String, dynamic>?> getCompletionForDay(
    String userId,
    int dayNumber,
  );
}

class SupabaseProgressDataSourceImpl implements SupabaseProgressDataSource {
  final SupabaseClient client;
  final Uuid _uuid = const Uuid();

  SupabaseProgressDataSourceImpl({required this.client});

  @override
  Future<Map<String, dynamic>?> getProgress(String userId) async {
    try {
      logger.d('Fetching progress for user $userId');
      final response = await client
          .from(AppConstants.userProgressTable)
          .select()
          .eq('user_id', userId)
          .maybeSingle();

      return response;
    } catch (e) {
      logger.e('Error fetching progress', e);
      throw ServerException(
        message: 'Failed to fetch progress',
        originalError: e,
      );
    }
  }

  @override
  Future<Map<String, dynamic>> updateProgress(
    String userId,
    Map<String, dynamic> data,
  ) async {
    try {
      logger.i('Updating progress for user $userId');
      final response = await client
          .from(AppConstants.userProgressTable)
          .upsert({'user_id': userId, ...data}, onConflict: 'user_id')
          .select()
          .single();

      logger.i('Progress updated successfully');
      return response;
    } catch (e) {
      logger.e('Error updating progress', e);
      throw ServerException(
        message: 'Failed to update progress',
        originalError: e,
      );
    }
  }

  @override
  Future<Map<String, dynamic>> createCompletion(
    Map<String, dynamic> data,
  ) async {
    try {
      if (!data.containsKey('id')) {
        data['id'] = _uuid.v4();
      }

      logger.i('Saving completion for day ${data['day_number']}');
      try {
        final response = await client
            .from(AppConstants.dailyCompletionsTable)
            .upsert(data, onConflict: 'user_id,day_number')
            .select()
            .single();
        logger.i('Completion upserted successfully');
        return response;
      } catch (_) {
        // Fallback if table does not have a composite unique constraint
        final existing = await getCompletionForDay(
          data['user_id'] as String,
          data['day_number'] as int,
        );
        if (existing != null && existing['id'] != null) {
          final updated = await client
              .from(AppConstants.dailyCompletionsTable)
              .update({
                'video_filename': data['video_filename'],
                'duration_seconds': data['duration_seconds'],
                'checklist_responses': data['checklist_responses'],
                'completed_at': data['completed_at'],
              })
              .eq('id', existing['id'])
              .select()
              .single();
          return updated;
        }
        final inserted = await client
            .from(AppConstants.dailyCompletionsTable)
            .insert(data)
            .select()
            .single();
        return inserted;
      }
    } catch (e) {
      logger.e('Error creating completion', e);
      throw ServerException(
        message: 'Failed to save completion',
        originalError: e,
      );
    }
  }

  @override
  Future<List<Map<String, dynamic>>> getCompletions(String userId) async {
    try {
      logger.d('Fetching completions for user $userId');
      final response = await client
          .from(AppConstants.dailyCompletionsTable)
          .select()
          .eq('user_id', userId)
          .order('day_number');

      return List<Map<String, dynamic>>.from(response);
    } catch (e) {
      logger.e('Error fetching completions', e);
      throw ServerException(
        message: 'Failed to fetch completions',
        originalError: e,
      );
    }
  }

  @override
  Future<Map<String, dynamic>?> getCompletionForDay(
    String userId,
    int dayNumber,
  ) async {
    try {
      logger.d('Fetching completion for day $dayNumber');
      final response = await client
          .from(AppConstants.dailyCompletionsTable)
          .select()
          .eq('user_id', userId)
          .eq('day_number', dayNumber)
          .maybeSingle();

      return response;
    } catch (e) {
      logger.e('Error fetching completion for day', e);
      throw ServerException(
        message: 'Failed to fetch completion',
        originalError: e,
      );
    }
  }
}
