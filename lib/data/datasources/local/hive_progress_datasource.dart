import 'dart:convert';

import 'package:hive_flutter/hive_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/error/exceptions.dart';
import '../../../core/utils/logger.dart';

/// Local data source for progress using Hive, strictly namespaced per
/// `scopeId` (`'guest'` or authenticated `userId`) to prevent cross-account
/// progress or offline-queue leakage.
abstract class HiveProgressDataSource {
  /// Get cached progress for [scopeId].
  Future<Map<String, dynamic>?> getProgress([
    String scopeId = AppConstants.guestScopeId,
  ]);

  /// Cache progress for [scopeId].
  Future<void> cacheProgress(
    Map<String, dynamic> data, {
    String scopeId = AppConstants.guestScopeId,
  });

  /// Clear cached progress for [scopeId].
  Future<void> clearProgress([String scopeId = AppConstants.guestScopeId]);

  /// Add action to [scopeId]'s offline sync queue.
  Future<void> addToOfflineQueue(
    Map<String, dynamic> action, {
    String scopeId = AppConstants.guestScopeId,
  });

  /// Get [scopeId]'s offline sync queue.
  Future<List<Map<String, dynamic>>> getOfflineQueue([
    String scopeId = AppConstants.guestScopeId,
  ]);

  /// Clear [scopeId]'s offline sync queue.
  Future<void> clearOfflineQueue([String scopeId = AppConstants.guestScopeId]);
}

class HiveProgressDataSourceImpl implements HiveProgressDataSource {
  final Box progressBox;

  HiveProgressDataSourceImpl({required this.progressBox});

  String _progressKey(String scopeId) =>
      '${scopeId.isEmpty ? AppConstants.guestScopeId : scopeId}_progress';

  String _offlineQueueKey(String scopeId) =>
      '${scopeId.isEmpty ? AppConstants.guestScopeId : scopeId}_offline_queue';

  @override
  Future<Map<String, dynamic>?> getProgress([
    String scopeId = AppConstants.guestScopeId,
  ]) async {
    try {
      final cached = progressBox.get(_progressKey(scopeId));
      if (cached == null) return null;

      if (cached is String) {
        return jsonDecode(cached) as Map<String, dynamic>;
      } else if (cached is Map) {
        return Map<String, dynamic>.from(cached);
      }

      return null;
    } catch (e) {
      logger.e('Error getting cached progress for scope $scopeId', e);
      return null;
    }
  }

  @override
  Future<void> cacheProgress(
    Map<String, dynamic> data, {
    String scopeId = AppConstants.guestScopeId,
  }) async {
    try {
      logger.d('Caching progress for scope $scopeId');
      await progressBox.put(_progressKey(scopeId), jsonEncode(data));
    } catch (e) {
      logger.e('Error caching progress', e);
      throw CacheException(
        message: 'Failed to cache progress',
        originalError: e,
      );
    }
  }

  @override
  Future<void> clearProgress([
    String scopeId = AppConstants.guestScopeId,
  ]) async {
    try {
      await progressBox.delete(_progressKey(scopeId));
    } catch (e) {
      logger.e('Error clearing progress', e);
    }
  }

  @override
  Future<void> addToOfflineQueue(
    Map<String, dynamic> action, {
    String scopeId = AppConstants.guestScopeId,
  }) async {
    try {
      final queue = await getOfflineQueue(scopeId);
      queue.add({...action, 'timestamp': DateTime.now().toIso8601String()});
      await progressBox.put(_offlineQueueKey(scopeId), jsonEncode(queue));
      logger.d('Added action to offline queue for scope $scopeId');
    } catch (e) {
      logger.e('Error adding to offline queue', e);
    }
  }

  @override
  Future<List<Map<String, dynamic>>> getOfflineQueue([
    String scopeId = AppConstants.guestScopeId,
  ]) async {
    try {
      final cached = progressBox.get(_offlineQueueKey(scopeId));
      if (cached == null) return [];

      final decoded = jsonDecode(cached as String);
      return List<Map<String, dynamic>>.from(
        (decoded as List).map((e) => Map<String, dynamic>.from(e)),
      );
    } catch (e) {
      logger.e('Error getting offline queue for scope $scopeId', e);
      return [];
    }
  }

  @override
  Future<void> clearOfflineQueue([
    String scopeId = AppConstants.guestScopeId,
  ]) async {
    try {
      await progressBox.delete(_offlineQueueKey(scopeId));
    } catch (e) {
      logger.e('Error clearing offline queue', e);
    }
  }
}
