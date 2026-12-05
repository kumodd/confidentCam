import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/logger.dart';

/// Encrypted [LocalStorage] implementation for Supabase Auth sessions backed
/// by Android Keystore / iOS Keychain via [FlutterSecureStorage].
///
/// Replaces `supabase_flutter`'s default unencrypted `SharedPreferences`
/// session store so access and refresh JWTs are never stored in plaintext.
class SecureSupabaseLocalStorage extends LocalStorage {
  static const String _defaultSessionKey = 'confident_cam_supabase_session_v1';

  final FlutterSecureStorage _storage;
  final String _sessionKey;

  SecureSupabaseLocalStorage({
    FlutterSecureStorage? storage,
    String sessionKey = _defaultSessionKey,
  })  : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(resetOnError: true),
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.first_unlock_this_device,
              ),
            ),
        _sessionKey = sessionKey;

  @override
  Future<void> initialize() async {
    // Nothing to initialize eagerly; FlutterSecureStorage is ready on demand.
  }

  @override
  Future<bool> hasAccessToken() async {
    final token = await accessToken();
    return token != null && token.isNotEmpty;
  }

  @override
  Future<String?> accessToken() async {
    try {
      return await _storage.read(key: _sessionKey);
    } on PlatformException catch (e) {
      // Handle corrupted Keystore entry (e.g., after OS backup restore) cleanly
      // without crashing app launch.
      logger.w('Secure storage read error (${e.code}); resetting stored session.');
      await _safeDelete();
      return null;
    } catch (e) {
      logger.w('Unexpected secure storage read error: $e');
      return null;
    }
  }

  @override
  Future<void> persistSession(String persistSessionString) async {
    try {
      await _storage.write(key: _sessionKey, value: persistSessionString);
    } catch (e) {
      logger.e('Failed to persist encrypted session', e);
    }
  }

  @override
  Future<void> removePersistedSession() async {
    await _safeDelete();
  }

  Future<void> _safeDelete() async {
    try {
      await _storage.delete(key: _sessionKey);
    } catch (e) {
      logger.w('Secure storage delete notice: $e');
    }
  }
}
