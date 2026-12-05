import 'dart:convert';

import 'package:hive/hive.dart';

import '../../../domain/entities/content_script.dart';

/// Local data source for content creator scripts using Hive.
/// Strictly isolated per `scopeId` (`'guest'` or authenticated `userId`).
abstract class HiveContentScriptsDataSource {
  /// Get all content scripts for a scope/user.
  Future<List<ContentScript>> getScripts(String userId);

  /// Get a specific script by ID within [scopeId].
  /// When [scopeId] is provided, never scans other users' keys.
  Future<ContentScript?> getScriptById(String scriptId, {String? scopeId});

  /// Save a script (create or update).
  Future<void> saveScript(ContentScript script);

  /// Delete a script by ID within [scopeId].
  Future<void> deleteScript(String scriptId, {String? scopeId});

  /// Mark a script as recorded within [scopeId].
  Future<void> markAsRecorded(String scriptId, {String? scopeId});

  /// Clear all scripts for a scope/user.
  Future<void> clearUserScripts(String userId);
}

/// Implementation of HiveContentScriptsDataSource.
class HiveContentScriptsDataSourceImpl implements HiveContentScriptsDataSource {
  final Box contentScriptsBox;

  HiveContentScriptsDataSourceImpl({required this.contentScriptsBox});

  /// Key format: `${scopeId}_content_scripts` -> JSON list of scripts.
  String _userKey(String userId) => '${userId}_content_scripts';

  @override
  Future<List<ContentScript>> getScripts(String userId) async {
    final key = _userKey(userId);
    final data = contentScriptsBox.get(key);

    if (data == null) return [];

    try {
      final List<dynamic> jsonList = jsonDecode(data as String);
      return jsonList
          .map((json) => ContentScript.fromJson(json as Map<String, dynamic>))
          .toList();
    } catch (e) {
      return [];
    }
  }

  @override
  Future<ContentScript?> getScriptById(
    String scriptId, {
    String? scopeId,
  }) async {
    if (scopeId != null && scopeId.isNotEmpty) {
      final scripts = await getScripts(scopeId);
      for (final script in scripts) {
        if (script.id == scriptId) return script;
      }
      return null;
    }

    // Fallback when caller does not specify scopeId (strictly checks only
    // existing keys; prefer always passing scopeId from repositories).
    final allKeys = contentScriptsBox.keys.whereType<String>().toList();
    for (final key in allKeys) {
      if (!key.endsWith('_content_scripts')) continue;
      final data = contentScriptsBox.get(key);
      if (data == null) continue;
      try {
        final List<dynamic> jsonList = jsonDecode(data as String);
        for (final json in jsonList) {
          if (json['id'] == scriptId) {
            return ContentScript.fromJson(json as Map<String, dynamic>);
          }
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  @override
  Future<void> saveScript(ContentScript script) async {
    final key = _userKey(script.userId);
    final scripts = await getScripts(script.userId);

    final existingIndex = scripts.indexWhere((s) => s.id == script.id);
    if (existingIndex >= 0) {
      scripts[existingIndex] = script;
    } else {
      scripts.add(script);
    }

    final jsonList = scripts.map((s) => s.toJson()).toList();
    await contentScriptsBox.put(key, jsonEncode(jsonList));
  }

  @override
  Future<void> deleteScript(String scriptId, {String? scopeId}) async {
    final script = await getScriptById(scriptId, scopeId: scopeId);
    if (script == null) return;

    final key = _userKey(script.userId);
    final scripts = await getScripts(script.userId);
    scripts.removeWhere((s) => s.id == scriptId);

    final jsonList = scripts.map((s) => s.toJson()).toList();
    await contentScriptsBox.put(key, jsonEncode(jsonList));
  }

  @override
  Future<void> markAsRecorded(String scriptId, {String? scopeId}) async {
    final script = await getScriptById(scriptId, scopeId: scopeId);
    if (script == null) return;

    final updatedScript = script.copyWith(
      isRecorded: true,
      updatedAt: DateTime.now(),
    );

    await saveScript(updatedScript);
  }

  @override
  Future<void> clearUserScripts(String userId) async {
    final key = _userKey(userId);
    await contentScriptsBox.delete(key);
  }
}
