import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../network/supabase_request_guard.dart';
import '../utils/logger.dart';
import 'app_config.dart';

/// Runtime remote configuration backed by Supabase `public.app_config`
/// and `public.feature_flags`, with Hive offline caching and safe
/// compile-time [AppConfig] fallbacks.
class RemoteConfigService extends ChangeNotifier {
  static const String _configCacheKey = 'app_config_map';
  static const String _inactiveCacheKey = 'app_config_inactive_keys';
  static const String _flagsCacheKey = 'feature_flags_map';
  static const String _lastFetchedAtKey = 'last_fetched_at';
  static const Duration _fetchTimeout = Duration(seconds: 4);
  static const Duration _minRefreshInterval = Duration(seconds: 15);

  final SupabaseClient? _client;
  final SupabaseRequestGuard? _guard;
  final Box? _cacheBox;

  Map<String, String> _config = {};
  Set<String> _inactiveKeys = {};
  Map<String, bool> _flags = {};
  DateTime? _lastFetchedAt;
  bool _isRefreshing = false;

  RemoteConfigService({
    SupabaseClient? client,
    SupabaseRequestGuard? guard,
    Box? cacheBox,
  })  : _client = client,
        _guard = guard,
        _cacheBox = cacheBox {
    _loadFromCache();
  }

  /// Test/preview constructor allowing direct in-memory injection.
  @visibleForTesting
  RemoteConfigService.fromValues({
    Map<String, String> config = const {},
    Set<String> inactiveKeys = const {},
    Map<String, bool> flags = const {},
  })  : _client = null,
        _guard = null,
        _cacheBox = null,
        _config = Map<String, String>.from(config),
        _inactiveKeys = Set<String>.from(inactiveKeys),
        _flags = Map<String, bool>.from(flags);

  bool get hasLoadedRemote => _lastFetchedAt != null;
  DateTime? get lastFetchedAt => _lastFetchedAt;

  void _loadFromCache() {
    final box = _cacheBox;
    if (box == null) return;
    try {
      final rawConfig = box.get(_configCacheKey);
      if (rawConfig is Map) {
        _config = rawConfig.map(
          (k, v) => MapEntry(k.toString(), v.toString()),
        );
      }
      final rawInactive = box.get(_inactiveCacheKey);
      if (rawInactive is List) {
        _inactiveKeys = rawInactive.map((e) => e.toString()).toSet();
      }
      final rawFlags = box.get(_flagsCacheKey);
      if (rawFlags is Map) {
        _flags = rawFlags.map(
          (k, v) => MapEntry(k.toString(), v == true || v.toString() == 'true'),
        );
      }
      final rawTime = box.get(_lastFetchedAtKey);
      if (rawTime is String) {
        _lastFetchedAt = DateTime.tryParse(rawTime);
      }
    } catch (e) {
      logger.w('RemoteConfigService cache read notice: $e');
    }
  }

  Future<void> _saveToCache() async {
    final box = _cacheBox;
    if (box == null) return;
    try {
      await box.put(_configCacheKey, _config);
      await box.put(_inactiveCacheKey, _inactiveKeys.toList());
      await box.put(_flagsCacheKey, _flags);
      if (_lastFetchedAt != null) {
        await box.put(_lastFetchedAtKey, _lastFetchedAt!.toIso8601String());
      }
    } catch (e) {
      logger.w('RemoteConfigService cache write notice: $e');
    }
  }

  /// Fetch active non-secret rows from `public.app_config` and all rows from
  /// `public.feature_flags`. Fails silently to cache/defaults when offline.
  Future<bool> refresh({bool force = false}) async {
    if (_client == null) return false;
    if (_isRefreshing) return false;

    if (!force &&
        _lastFetchedAt != null &&
        DateTime.now().difference(_lastFetchedAt!) < _minRefreshInterval) {
      return true;
    }

    _isRefreshing = true;
    try {
      final results = _guard != null
          ? await _guard.execute<List<dynamic>>(
              policy: ApiAuthPolicy.public,
              timeout: _fetchTimeout,
              publicOperation: (anonRest) => Future.wait<dynamic>([
                anonRest.from('app_config').select('key, value, is_active'),
                anonRest
                    .from('feature_flags')
                    .select('flag_key, is_enabled'),
              ]),
              operation: (client) => Future.wait<dynamic>([
                client.from('app_config').select('key, value, is_active'),
                client.from('feature_flags').select('flag_key, is_enabled'),
              ]),
            )
          : await Future.wait<dynamic>([
              _client
                  .from('app_config')
                  .select('key, value, is_active')
                  .timeout(_fetchTimeout),
              _client
                  .from('feature_flags')
                  .select('flag_key, is_enabled')
                  .timeout(_fetchTimeout),
            ]);

      final configRows = results[0] as List<dynamic>;
      final flagRows = results[1] as List<dynamic>;

      final nextConfig = <String, String>{};
      final nextInactive = <String>{};
      for (final row in configRows) {
        if (row is! Map) continue;
        final key = row['key']?.toString().trim();
        final value = row['value']?.toString();
        final isActive = row['is_active'];
        if (key == null || key.isEmpty || value == null) continue;
        // Belt-and-suspenders client guard: ignore any secret-like keys.
        if (_isSecretKey(key)) continue;
        if (isActive == false) {
          nextInactive.add(key);
        } else {
          nextConfig[key] = value;
        }
      }

      final nextFlags = <String, bool>{};
      for (final row in flagRows) {
        if (row is! Map) continue;
        final key = row['flag_key']?.toString().trim();
        final enabled = row['is_enabled'];
        if (key == null || key.isEmpty) continue;
        nextFlags[key] = enabled == true || enabled.toString().toLowerCase() == 'true';
      }

      final changed = !mapEquals(_config, nextConfig) ||
          !setEquals(_inactiveKeys, nextInactive) ||
          !mapEquals(_flags, nextFlags);
      _config = nextConfig;
      _inactiveKeys = nextInactive;
      _flags = nextFlags;
      _lastFetchedAt = DateTime.now();

      await _saveToCache();
      logger.i(
        'RemoteConfigService refreshed (${_config.length} active, ${_inactiveKeys.length} inactive, ${_flags.length} flags)',
      );

      if (changed) {
        notifyListeners();
      }
      return true;
    } catch (e) {
      logger.w('RemoteConfigService refresh skipped (using cache/defaults): $e');
      return false;
    } finally {
      _isRefreshing = false;
    }
  }

  static bool _isSecretKey(String key) {
    final lower = key.toLowerCase();
    return lower == 'openai_api_key' ||
        lower.contains('api_key') ||
        lower.contains('secret') ||
        lower.contains('password') ||
        lower.contains('private_key');
  }

  // ---------------------------------------------------------------------------
  // Typed Parsers
  // ---------------------------------------------------------------------------
  bool _getBool(String key, bool fallback) {
    final raw = _config[key]?.trim().toLowerCase();
    if (raw == null || raw.isEmpty) return fallback;
    if (raw == 'true' || raw == '1' || raw == 'yes') return true;
    if (raw == 'false' || raw == '0' || raw == 'no') return false;
    return fallback;
  }

  /// Evaluates a boolean activation toggle that can be turned off in the Admin
  /// Panel either by setting `value = 'false'` OR by toggling the inline
  /// `ACTIVE` switch OFF (`is_active = false`).
  bool _getActivationBool(String key, bool fallback) {
    if (_inactiveKeys.contains(key)) return false;
    return _getBool(key, fallback);
  }

  int _getInt(String key, int fallback, {int? min, int? max}) {
    final raw = _config[key]?.trim();
    if (raw == null || raw.isEmpty) return fallback;
    final parsed = int.tryParse(raw);
    if (parsed == null) return fallback;
    var clamped = parsed;
    if (min != null && clamped < min) clamped = min;
    if (max != null && clamped > max) clamped = max;
    return clamped;
  }

  double _getDouble(String key, double fallback, {double? min, double? max}) {
    final raw = _config[key]?.trim();
    if (raw == null || raw.isEmpty) return fallback;
    final parsed = double.tryParse(raw);
    if (parsed == null) return fallback;
    var clamped = parsed;
    if (min != null && clamped < min) clamped = min;
    if (max != null && clamped > max) clamped = max;
    return clamped;
  }

  String _getString(String key, String fallback) {
    final raw = _config[key]?.trim();
    if (raw == null || raw.isEmpty) return fallback;
    return raw;
  }

  bool isFeatureEnabled(String flagKey, {required bool fallback}) {
    return _flags[flagKey] ?? fallback;
  }

  // ---------------------------------------------------------------------------
  // Auth Settings
  // ---------------------------------------------------------------------------
  bool get enablePhoneAuth =>
      _getActivationBool('enable_phone_auth', AppConfig.enablePhoneAuth);

  bool get enableGoogleAuth => _getActivationBool('enable_google_auth', false);

  /// Guarantees at least one auth method stays enabled so users cannot be
  /// locked out of the login screen if all remote auth flags are turned off.
  bool get enableEmailAuth {
    final emailEnabled =
        _getActivationBool('enable_email_auth', AppConfig.enableEmailAuth);
    if (!emailEnabled && !enablePhoneAuth && !enableGoogleAuth) {
      return true;
    }
    return emailEnabled;
  }

  int get otpLength => _getInt('otp_length', AppConfig.otpLength, min: 4, max: 8);

  int get otpResendDelaySeconds => _getInt(
        'otp_resend_delay_seconds',
        AppConfig.otpResendDelaySeconds,
        min: 15,
        max: 300,
      );

  int get maxOtpAttempts => _getInt(
        'max_otp_attempts',
        AppConfig.maxOtpAttempts,
        min: 3,
        max: 10,
      );

  int get otpLockoutMinutes => _getInt(
        'otp_lockout_minutes',
        AppConfig.otpLockoutMinutes,
        min: 1,
        max: 60,
      );

  // ---------------------------------------------------------------------------
  // App Info, Branding & Force Update
  // ---------------------------------------------------------------------------
  String get appName => _getString('app_name', AppConfig.appName);
  String get splashTitle => _getString('splash_title', appName);
  String get splashTagline =>
      _getString('splash_tagline', '$totalDays days to camera confidence');
  String get remoteAppVersion => _getString('app_version', AppConfig.appVersion);
  String get minSupportedVersion => _getString('min_supported_version', '1.0.0');
  bool get forceUpdateRequired =>
      _getActivationBool('force_update_required', false);
  String get forceUpdateMessage => _getString(
        'force_update_message',
        'A new version is available. Please update to continue using the app.',
      );
  String get playStoreUrl => _getString(
        'play_store_url',
        'https://play.google.com/store/apps/details?id=com.confidentcam.confident_cam',
      );
  String get appStoreUrl => _config['app_store_url']?.trim() ?? '';
  String get supportEmail => _getString(
        'support_email',
        'kumod353@gmail.com',
      );
  String get webPortalUrl => _getString(
        'web_portal_url',
        'https://confidentcreator.app',
      );

  // AI & Monetization tuning from app_config
  String get openAiModel => _getString('openai_model', AppConfig.openAiModel);
  double get openAiTemperature =>
      _getDouble('openai_temperature', 1.0, min: 0.0, max: 2.0);
  double get contentCreatorTemperature =>
      _getDouble('content_creator_temperature', 0.9, min: 0.0, max: 2.0);
  String get revenueCatEntitlement =>
      _getString('revenuecat_entitlement', 'premium');
  String get revenueCatOffering =>
      _getString('revenuecat_offering', 'default');

  /// Returns true if [currentVersion] must update before continuing:
  /// - Always true when [currentVersion] < [minSupportedVersion].
  /// - Also true when [forceUpdateRequired] is enabled and [currentVersion] < [remoteAppVersion].
  bool needsForceUpdate(String currentVersion) {
    if (compareVersions(currentVersion, minSupportedVersion) < 0) {
      return true;
    }
    if (forceUpdateRequired &&
        compareVersions(currentVersion, remoteAppVersion) < 0) {
      return true;
    }
    return false;
  }

  /// Compares semantic versions (`1.2.2` vs `1.2.3`). Strips build metadata (`+41`).
  static int compareVersions(String a, String b) {
    List<int> parse(String v) {
      final clean = v.split('+').first.split('-').first.trim();
      return clean
          .split('.')
          .map((part) => int.tryParse(part.trim()) ?? 0)
          .toList();
    }

    final pa = parse(a);
    final pb = parse(b);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  // ---------------------------------------------------------------------------
  // Challenge, Developer, Video & Network Settings
  // ---------------------------------------------------------------------------
  bool get devMode => _getActivationBool('dev_mode', AppConfig.devMode);
  bool get isPremiumUser =>
      _getActivationBool('is_premium_user', AppConfig.isPremiumUser);

  int get totalDays => _getInt('total_days', AppConfig.totalDays, min: 1, max: 90);
  int get totalWarmups => _getInt('total_warmups', AppConfig.totalWarmups, min: 1, max: 5);
  int get segmentedDaysEnd =>
      _getInt('segmented_days_end', AppConfig.segmentedDaysEnd, min: 1, max: 30);
  int get extensionDaysCount =>
      _getInt('extension_days_count', AppConfig.extensionDaysCount, min: 1, max: 60);
  int get maxExtensions =>
      _getInt('max_extensions', AppConfig.maxExtensions, min: 0, max: 12);

  int get maxRecordingDurationSeconds => _getInt(
        'max_recording_duration_seconds',
        AppConfig.maxRecordingDurationSeconds,
        min: 30,
        max: 600,
      );
  int get minRecordingDurationSeconds => _getInt(
        'min_recording_duration_seconds',
        AppConfig.minRecordingDurationSeconds,
        min: 1,
        max: 30,
      );
  int get warmupMaxDurationSeconds => _getInt(
        'warmup_max_duration_seconds',
        AppConfig.warmupMaxDurationSeconds,
        min: 10,
        max: 120,
      );

  Duration get apiTimeout => Duration(
        seconds: _getInt(
          'api_timeout_seconds',
          AppConfig.apiTimeout.inSeconds,
          min: 5,
          max: 120,
        ),
      );
  Duration get uploadTimeout => Duration(
        minutes: _getInt(
          'upload_timeout_minutes',
          AppConfig.uploadTimeout.inMinutes,
          min: 1,
          max: 30,
        ),
      );
  Duration get scriptsRefreshInterval => Duration(
        hours: _getInt(
          'scripts_refresh_interval_hours',
          AppConfig.scriptsRefreshInterval.inHours,
          min: 1,
          max: 168,
        ),
      );
  Duration get progressSyncInterval => Duration(
        minutes: _getInt(
          'progress_sync_interval_minutes',
          AppConfig.progressSyncInterval.inMinutes,
          min: 1,
          max: 120,
        ),
      );

  // ---------------------------------------------------------------------------
  // Feature Flags (`public.feature_flags`)
  // ---------------------------------------------------------------------------
  bool get maintenanceMode => isFeatureEnabled('maintenance_mode', fallback: false);
  bool get qrLoginEnabled => isFeatureEnabled('qr_login_enabled', fallback: true);
  bool get contentCreatorEnabled =>
      isFeatureEnabled('content_creator_enabled', fallback: true);
  bool get extensionsEnabled =>
      isFeatureEnabled('extensions_enabled', fallback: true);
  bool get aiFeedbackEnabled =>
      isFeatureEnabled('ai_feedback_enabled', fallback: false);
}
