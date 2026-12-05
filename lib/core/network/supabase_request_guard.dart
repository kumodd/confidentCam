import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import '../error/exceptions.dart' as app;
import '../utils/logger.dart';

/// Authentication policy for every Supabase network request.
enum ApiAuthPolicy {
  /// Public catalog/config endpoints (`app_config`, `feature_flags`, `guides`,
  /// `language_options`, `goal_options`, `onboarding_questions`).
  ///
  /// Uses a dedicated anon-only PostgREST client so an expired or stale user
  /// JWT is NEVER attached and can NEVER break public reads.
  public,

  /// Works with or without a user token. Attaches a valid user JWT when a fresh
  /// session exists, or falls back cleanly to anon access when guest/expired.
  optionalAuth,

  /// Strictly requires an authenticated user session (`users`, `user_profiles`,
  /// `user_progress`, `daily_completions`, `daily_scripts`, `content_scripts`,
  /// `generate-script`, `delete_account`, `web_sessions` approval).
  ///
  /// - Short-circuits locally in Guest mode (zero wasted HTTP calls).
  /// - Pre-flight refreshes expiring tokens via a single-flight mutex.
  /// - On HTTP 401: retries AT MOST ONCE after single-flight refresh; if refresh
  ///   fails, triggers [onSessionExpired] and throws [app.SessionExpiredException].
  /// - On HTTP 403 / Postgres `42501`: throws [app.AuthorizationException] and
  ///   NEVER expires the session or logs the user out.
  userRequired,
}

/// Callback signature invoked when a `userRequired` request detects an
/// unrecoverable 401 / refresh failure.
typedef SessionExpiredCallback = void Function(String reason);

/// Centralized network guard for all Supabase PostgREST and Edge Function calls.
///
/// Enforces:
/// 1. Public calls never carry stale user tokens.
/// 2. User-specific calls never fire in Guest mode.
/// 3. Concurrent requests hitting token expiration share a single refresh call.
/// 4. Strict 401 (auth expired) vs 403 (forbidden / RLS) vs 429 (rate limit)
///    classification with zero infinite retry loops.
class SupabaseRequestGuard {
  static const Duration _refreshLeadWindow = Duration(seconds: 60);

  final SupabaseClient _authClient;
  final PostgrestClient _anonPostgrestClient;
  SessionExpiredCallback? onSessionExpired;

  /// Single-flight mutex so N concurrent expired requests trigger exactly 1
  /// `refreshSession()` network call.
  Completer<Session?>? _refreshInFlight;

  /// Optional test seam for mocking session lookups without full Supabase init.
  final Session? Function()? _sessionProvider;

  /// Optional test seam for mocking session refresh in unit/concurrency tests.
  final Future<Session?> Function()? _refreshExecutor;

  SupabaseRequestGuard({
    required SupabaseClient client,
    PostgrestClient? anonPostgrestClient,
    this.onSessionExpired,
    Session? Function()? sessionProvider,
    Future<Session?> Function()? refreshExecutor,
  })  : _authClient = client,
        _anonPostgrestClient = anonPostgrestClient ??
            PostgrestClient(
              '${AppConfig.supabaseUrl}/rest/v1',
              headers: {
                'apikey': AppConfig.supabaseAnonKey,
                'Authorization': 'Bearer ${AppConfig.supabaseAnonKey}',
              },
            ),
        _sessionProvider = sessionProvider,
        _refreshExecutor = refreshExecutor;

  /// Lightweight test constructor that requires no live [SupabaseClient].
  SupabaseRequestGuard.forTesting({
    required PostgrestClient anonPostgrestClient,
    required Session? Function() sessionProvider,
    required Future<Session?> Function() refreshExecutor,
    this.onSessionExpired,
  })  : _authClient = SupabaseClient(
          'https://test.supabase.co',
          'test-anon-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
        _anonPostgrestClient = anonPostgrestClient,
        _sessionProvider = sessionProvider,
        _refreshExecutor = refreshExecutor;

  Session? get _currentSession =>
      _sessionProvider != null ? _sessionProvider() : _authClient.auth.currentSession;

  /// Returns whether a live user session currently exists.
  bool get hasSession => _currentSession != null;

  /// Dedicated anon-only PostgREST client for [ApiAuthPolicy.public] reads.
  PostgrestClient get publicRest => _anonPostgrestClient;

  /// Authenticated Supabase client (use via [execute] for policy enforcement).
  SupabaseClient get authClient => _authClient;

  /// Execute a PostgREST or Supabase operation under [policy].
  Future<T> execute<T>({
    required ApiAuthPolicy policy,
    required Future<T> Function(SupabaseClient client) operation,
    Future<T> Function(PostgrestClient anonRest)? publicOperation,
    Duration? timeout,
  }) async {
    switch (policy) {
      case ApiAuthPolicy.public:
        return _executePublic(
          operation: operation,
          publicOperation: publicOperation,
          timeout: timeout,
        );
      case ApiAuthPolicy.optionalAuth:
        return _executeOptionalAuth(
          operation: operation,
          publicOperation: publicOperation,
          timeout: timeout,
        );
      case ApiAuthPolicy.userRequired:
        return _executeUserRequired(
          operation: operation,
          timeout: timeout,
        );
    }
  }

  /// Invoke a protected Supabase Edge Function with guaranteed fresh JWT,
  /// single-flight refresh, and at-most-once retry on HTTP 401.
  Future<FunctionResponse> invokeProtectedFunction(
    String functionName, {
    Map<String, dynamic>? body,
    Duration? timeout,
  }) async {
    return execute<FunctionResponse>(
      policy: ApiAuthPolicy.userRequired,
      timeout: timeout,
      operation: (client) async {
        final session = _currentSession;
        final token = session?.accessToken;
        if (token == null || token.isEmpty) {
          throw const app.UnauthenticatedException();
        }
        final response = await client.functions.invoke(
          functionName,
          headers: {'Authorization': 'Bearer $token'},
          body: body,
        );
        if (response.status == 401) {
          throw FunctionException(
            status: 401,
            details: response.data,
            reasonPhrase: 'Unauthorized',
          );
        }
        if (response.status == 403) {
          throw const app.AuthorizationException(
            message: 'You do not have permission to perform this action.',
          );
        }
        if (response.status == 429) {
          final retryAfter = response.data is Map
              ? int.tryParse(response.data['retryAfterSeconds']?.toString() ?? '')
              : null;
          throw app.RateLimitException(
            message: response.data is Map && response.data['error'] != null
                ? response.data['error'].toString()
                : 'Rate limit exceeded. Please try again shortly.',
            retryAfterSeconds: retryAfter,
          );
        }
        return response;
      },
    );
  }

  Future<T> _executePublic<T>({
    required Future<T> Function(SupabaseClient client) operation,
    Future<T> Function(PostgrestClient anonRest)? publicOperation,
    Duration? timeout,
  }) async {
    final future = publicOperation != null
        ? publicOperation(_anonPostgrestClient)
        : operation(_authClient);
    return timeout != null ? future.timeout(timeout) : future;
  }

  Future<T> _executeOptionalAuth<T>({
    required Future<T> Function(SupabaseClient client) operation,
    Future<T> Function(PostgrestClient anonRest)? publicOperation,
    Duration? timeout,
  }) async {
    final session = _currentSession;
    if (session == null) {
      return _executePublic(
        operation: operation,
        publicOperation: publicOperation,
        timeout: timeout,
      );
    }

    if (_needsRefresh(session)) {
      final refreshed = await refreshSessionSingleFlight();
      if (refreshed == null) {
        // Degrade gracefully to anon for optionalAuth instead of failing.
        return _executePublic(
          operation: operation,
          publicOperation: publicOperation,
          timeout: timeout,
        );
      }
    }

    try {
      final future = operation(_authClient);
      return await (timeout != null ? future.timeout(timeout) : future);
    } catch (e) {
      if (isUnauthorizedError(e) && publicOperation != null) {
        logger.w('optionalAuth request got 401; degrading cleanly to public anon');
        final fallback = publicOperation(_anonPostgrestClient);
        return timeout != null ? fallback.timeout(timeout) : fallback;
      }
      rethrow;
    }
  }

  Future<T> _executeUserRequired<T>({
    required Future<T> Function(SupabaseClient client) operation,
    Duration? timeout,
  }) async {
    // 1. Pre-flight: short-circuit locally if no session exists (Guest mode).
    final initialSession = _currentSession;
    if (initialSession == null) {
      throw const app.UnauthenticatedException();
    }

    // 2. Pre-flight refresh if token is expired or within 60s of expiry.
    if (_needsRefresh(initialSession)) {
      final refreshed = await refreshSessionSingleFlight();
      if (refreshed == null) {
        _notifySessionExpired('Session expired. Please sign in again.');
        throw const app.SessionExpiredException();
      }
    }

    // 3. Execute with AT MOST ONE auth retry on HTTP 401 (prevents infinite loops).
    bool hasRetriedAuth = false;
    while (true) {
      try {
        final future = operation(_authClient);
        return await (timeout != null ? future.timeout(timeout) : future);
      } on app.AppException {
        rethrow;
      } catch (e) {
        // Distinguish 403 Forbidden / RLS violation from 401 Unauthorized!
        if (isForbiddenError(e)) {
          throw app.AuthorizationException(
            message: 'You do not have permission to perform this action.',
            originalError: e,
          );
        }

        if (isRateLimitError(e)) {
          throw app.RateLimitException(originalError: e);
        }

        if (isUnauthorizedError(e)) {
          if (!hasRetriedAuth) {
            hasRetriedAuth = true;
            logger.w('HTTP 401 on protected request — attempting single-flight refresh');
            final refreshed = await refreshSessionSingleFlight();
            if (refreshed != null) {
              continue; // Single retry with fresh token
            }
          }
          _notifySessionExpired('Your session has expired. Please sign in again.');
          throw app.SessionExpiredException(originalError: e);
        }

        rethrow;
      }
    }
  }

  /// Single-flight refresh mutex: if multiple protected calls hit an expired
  /// JWT simultaneously, only ONE refresh call runs and all callers await it.
  Future<Session?> refreshSessionSingleFlight() async {
    if (_refreshInFlight != null) {
      return _refreshInFlight!.future;
    }

    final completer = Completer<Session?>();
    _refreshInFlight = completer;

    try {
      Session? refreshed;
      if (_refreshExecutor != null) {
        refreshed = await _refreshExecutor();
      } else {
        final res = await _authClient.auth
            .refreshSession()
            .timeout(const Duration(seconds: 10));
        refreshed = res.session;
      }
      completer.complete(refreshed);
      return refreshed;
    } catch (e) {
      logger.w('Single-flight session refresh failed: $e');
      if (!completer.isCompleted) {
        completer.complete(null);
      }
      return null;
    } finally {
      _refreshInFlight = null;
    }
  }

  void _notifySessionExpired(String reason) {
    try {
      onSessionExpired?.call(reason);
    } catch (e) {
      logger.w('onSessionExpired callback error: $e');
    }
  }

  bool _needsRefresh(Session session) {
    if (session.isExpired) return true;
    final expiresAt = session.expiresAt;
    if (expiresAt == null) return false;
    final expiryTime = DateTime.fromMillisecondsSinceEpoch(expiresAt * 1000);
    return DateTime.now().add(_refreshLeadWindow).isAfter(expiryTime);
  }

  /// True when [error] represents HTTP 401 / invalid or expired JWT.
  static bool isUnauthorizedError(Object error) {
    if (error is app.SessionExpiredException ||
        error is app.UnauthenticatedException) {
      return true;
    }
    if (error is FunctionException && error.status == 401) return true;
    if (error is AuthException) {
      final code = int.tryParse(error.statusCode ?? '');
      if (code == 401) return true;
      final msg = error.message.toLowerCase();
      if (msg.contains('jwt expired') ||
          msg.contains('invalid jwt') ||
          msg.contains('session_not_found') ||
          msg.contains('refresh_token_not_found')) {
        return true;
      }
    }
    if (error is PostgrestException) {
      final code = (error.code ?? '').toUpperCase();
      final msg = error.message.toLowerCase();
      if (code == 'PGRST301' ||
          code == 'PGRST302' ||
          code == '401' ||
          msg.contains('jwt expired') ||
          msg.contains('invalid jwt')) {
        return true;
      }
    }
    return false;
  }

  /// True when [error] represents HTTP 403 / Postgres `42501` RLS permission denied.
  /// Must NOT be confused with 401 session expiration.
  static bool isForbiddenError(Object error) {
    if (error is app.AuthorizationException) return true;
    if (error is FunctionException && error.status == 403) return true;
    if (error is PostgrestException) {
      final code = (error.code ?? '').toUpperCase();
      final msg = error.message.toLowerCase();
      if (code == '42501' ||
          code == '403' ||
          msg.contains('row-level security') ||
          msg.contains('permission denied')) {
        return true;
      }
    }
    return false;
  }

  /// True when [error] represents HTTP 429 rate limiting.
  static bool isRateLimitError(Object error) {
    if (error is app.RateLimitException) return true;
    if (error is FunctionException && error.status == 429) return true;
    return false;
  }
}
