import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/config/app_config.dart';
import '../../../core/config/remote_config_service.dart';
import '../../../core/error/exceptions.dart';
import '../../../core/network/supabase_request_guard.dart';
import '../../../core/utils/logger.dart';

/// Remote data source for script operations (USER_SPECIFIC).
abstract class SupabaseScriptDataSource {
  /// Get all scripts for a user (days 1..30).
  Future<List<Map<String, dynamic>>> getScripts(String userId);

  /// Get script for a specific day (positive = challenge day, negative = warmup).
  Future<Map<String, dynamic>?> getScriptForDay(String userId, int dayNumber);

  /// Save scripts (batch).
  Future<void> saveScripts(List<Map<String, dynamic>> scripts);

  /// Delete all scripts for a user.
  Future<void> deleteScripts(String userId);
}

class SupabaseScriptDataSourceImpl implements SupabaseScriptDataSource {
  final SupabaseClient client;
  final RemoteConfigService? remoteConfig;
  final SupabaseRequestGuard? guard;

  SupabaseScriptDataSourceImpl({
    required this.client,
    this.remoteConfig,
    this.guard,
  });

  Duration get _apiTimeout => remoteConfig?.apiTimeout ?? AppConfig.apiTimeout;

  Future<T> _runProtected<T>(Future<T> Function(SupabaseClient c) op) {
    if (guard != null) {
      return guard!.execute<T>(
        policy: ApiAuthPolicy.userRequired,
        timeout: _apiTimeout,
        operation: op,
      );
    }
    return op(client).timeout(_apiTimeout);
  }

  @override
  Future<List<Map<String, dynamic>>> getScripts(String userId) async {
    try {
      logger.d('Fetching scripts for user $userId');
      final response = await _runProtected(
        (c) => c
            .from(AppConstants.dailyScriptsTable)
            .select()
            .eq('user_id', userId)
            .gt('day_number', 0)
            .order('day_number'),
      );
      return List<Map<String, dynamic>>.from(response);
    } on AppException {
      rethrow;
    } catch (e) {
      logger.e('Error fetching scripts', e);
      throw ServerException(
        message: 'Failed to fetch scripts',
        originalError: e,
      );
    }
  }

  @override
  Future<Map<String, dynamic>?> getScriptForDay(
    String userId,
    int dayNumber,
  ) async {
    try {
      logger.d('Fetching script for day $dayNumber');
      return await _runProtected(
        (c) => c
            .from(AppConstants.dailyScriptsTable)
            .select()
            .eq('user_id', userId)
            .eq('day_number', dayNumber)
            .maybeSingle(),
      );
    } on AppException {
      rethrow;
    } catch (e) {
      logger.e('Error fetching script for day', e);
      throw ServerException(
        message: 'Failed to fetch script',
        originalError: e,
      );
    }
  }

  @override
  Future<void> saveScripts(List<Map<String, dynamic>> scripts) async {
    try {
      logger.i('Saving ${scripts.length} scripts to Supabase');
      await _runProtected(
        (c) => c
            .from(AppConstants.dailyScriptsTable)
            .upsert(scripts, onConflict: 'user_id,day_number'),
      );
      logger.i('Scripts saved to Supabase successfully');
    } on AppException {
      rethrow;
    } catch (e) {
      logger.e('Failed to save scripts to Supabase', e);
      throw ServerException(
        message: 'Failed to save scripts',
        originalError: e,
      );
    }
  }

  @override
  Future<void> deleteScripts(String userId) async {
    try {
      logger.i('Deleting scripts for user $userId');
      await _runProtected(
        (c) => c
            .from(AppConstants.dailyScriptsTable)
            .delete()
            .eq('user_id', userId),
      );
      logger.i('Scripts deleted successfully');
    } on AppException {
      rethrow;
    } catch (e) {
      logger.e('Error deleting scripts', e);
      throw ServerException(
        message: 'Failed to delete scripts',
        originalError: e,
      );
    }
  }
}
