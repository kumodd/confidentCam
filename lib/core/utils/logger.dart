import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';

/// Application-wide logging service with release-mode level gating and
/// automatic secret/token/PII redaction.
class AppLogger {
  static final AppLogger _instance = AppLogger._internal();

  factory AppLogger() => _instance;

  late final Logger _logger;

  // Patterns that must never appear verbatim in logs.
  static final RegExp _bearerPattern = RegExp(
    r'Bearer\s+[A-Za-z0-9\-_\.=]+',
    caseSensitive: false,
  );
  static final RegExp _jwtPattern = RegExp(
    r'\beyJ[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+\b',
  );
  static final RegExp _emailPattern = RegExp(
    r'\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}\b',
  );
  static final RegExp _sessionTokenPattern = RegExp(
    r'("?(?:session_token|refresh_token|access_token|token)"?\s*[:=]\s*"?)([^"\s,}]+)',
    caseSensitive: false,
  );

  AppLogger._internal() {
    _logger = Logger(
      printer: PrettyPrinter(
        methodCount: kReleaseMode ? 0 : 2,
        errorMethodCount: kReleaseMode ? 3 : 8,
        lineLength: 120,
        colors: !kReleaseMode,
        printEmojis: !kReleaseMode,
        dateTimeFormat: DateTimeFormat.onlyTimeAndSinceStart,
      ),
      level: kReleaseMode ? Level.warning : Level.debug,
    );
  }

  /// Scrubs bearer tokens, raw JWTs, session tokens, and emails from log text.
  static String sanitize(dynamic input) {
    if (input == null) return '';
    var text = input.toString();
    text = text.replaceAll(_bearerPattern, 'Bearer [REDACTED]');
    text = text.replaceAll(_jwtPattern, '[JWT_REDACTED]');
    text = text.replaceAllMapped(
      _sessionTokenPattern,
      (m) => '${m.group(1)}[REDACTED]',
    );
    text = text.replaceAll(_emailPattern, '[EMAIL_REDACTED]');
    return text;
  }

  /// Log a verbose message (most detailed level)
  void v(dynamic message, [dynamic error, StackTrace? stackTrace]) {
    if (kReleaseMode) return;
    _logger.t(sanitize(message), error: error, stackTrace: stackTrace);
  }

  /// Log a debug message
  void d(dynamic message, [dynamic error, StackTrace? stackTrace]) {
    if (kReleaseMode) return;
    _logger.d(sanitize(message), error: error, stackTrace: stackTrace);
  }

  /// Log an info message
  void i(dynamic message, [dynamic error, StackTrace? stackTrace]) {
    if (kReleaseMode) return;
    _logger.i(sanitize(message), error: error, stackTrace: stackTrace);
  }

  /// Log a warning message
  void w(dynamic message, [dynamic error, StackTrace? stackTrace]) {
    _logger.w(
      sanitize(message),
      error: error != null ? sanitize(error) : null,
      stackTrace: stackTrace,
    );
  }

  /// Log an error message
  void e(dynamic message, [dynamic error, StackTrace? stackTrace]) {
    _logger.e(
      sanitize(message),
      error: error != null ? sanitize(error) : null,
      stackTrace: stackTrace,
    );
  }

  /// Log a fatal error message
  void f(dynamic message, [dynamic error, StackTrace? stackTrace]) {
    _logger.f(
      sanitize(message),
      error: error != null ? sanitize(error) : null,
      stackTrace: stackTrace,
    );
  }
}

/// Global logger instance for convenience
final logger = AppLogger();
