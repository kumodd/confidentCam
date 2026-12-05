import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/utils/logger.dart';

/// Snapshot returned by Google Play's `AppUpdateManager.appUpdateInfo`.
class PlayUpdateAvailability {
  final bool supported;
  final bool updateAvailable;
  final bool flexibleAllowed;
  final bool immediateAllowed;
  final String installStatus;
  final int? availableVersionCode;
  final int? errorCode;
  final String? errorMessage;

  const PlayUpdateAvailability({
    required this.supported,
    required this.updateAvailable,
    required this.flexibleAllowed,
    this.immediateAllowed = false,
    this.installStatus = 'unknown',
    this.availableVersionCode,
    this.errorCode,
    this.errorMessage,
  });

  factory PlayUpdateAvailability.unsupported([String? reason]) =>
      PlayUpdateAvailability(
        supported: false,
        updateAvailable: false,
        flexibleAllowed: false,
        errorMessage: reason,
      );

  factory PlayUpdateAvailability.fromMap(Map<Object?, Object?> map) {
    return PlayUpdateAvailability(
      supported: map['supported'] == true,
      updateAvailable: map['updateAvailable'] == true,
      flexibleAllowed: map['flexibleAllowed'] == true,
      immediateAllowed: map['immediateAllowed'] == true,
      installStatus: map['installStatus']?.toString() ?? 'unknown',
      availableVersionCode: (map['availableVersionCode'] as num?)?.toInt(),
      errorCode: (map['errorCode'] as num?)?.toInt(),
      errorMessage: map['errorMessage']?.toString(),
    );
  }
}

/// Real-time background install state emitted by Google Play Core.
class PlayInstallStateEvent {
  final String status;
  final int bytesDownloaded;
  final int totalBytesToDownload;
  final int errorCode;

  const PlayInstallStateEvent({
    required this.status,
    this.bytesDownloaded = 0,
    this.totalBytesToDownload = 0,
    this.errorCode = 0,
  });

  double? get progress {
    if (totalBytesToDownload <= 0) return null;
    return (bytesDownloaded / totalBytesToDownload).clamp(0.0, 1.0);
  }

  factory PlayInstallStateEvent.fromMap(Map<Object?, Object?> map) {
    return PlayInstallStateEvent(
      status: map['status']?.toString() ?? 'unknown',
      bytesDownloaded: (map['bytesDownloaded'] as num?)?.toInt() ?? 0,
      totalBytesToDownload:
          (map['totalBytesToDownload'] as num?)?.toInt() ?? 0,
      errorCode: (map['errorCode'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Outcome of launching the native Google Play Flexible update prompt.
enum FlexiblePromptOutcome {
  accepted,
  canceled,
  notAvailable,
  inProgress,
  failed,
}

/// High-level UI phase tracked by [InAppUpdateService].
enum InAppUpdatePhase {
  idle,
  checking,
  prompting,
  downloading,
  downloaded,
  installing,
  failed,
}

/// Testable platform abstraction over the Android Google Play In-App Updates
/// `MethodChannel` / `EventChannel`.
abstract class PlayUpdateClient {
  bool get isSupportedPlatform;

  Stream<PlayInstallStateEvent> get installStateStream;

  Future<PlayUpdateAvailability> checkForUpdate();

  Future<FlexiblePromptOutcome> startFlexibleUpdate();

  Future<bool> completeFlexibleUpdate();
}

/// Default Android implementation backed by `PlayInAppUpdateManager.kt`.
class MethodChannelPlayUpdateClient implements PlayUpdateClient {
  static const MethodChannel _methodChannel = MethodChannel(
    'com.confidentcam.confident_cam/in_app_update',
  );
  static const EventChannel _eventChannel = EventChannel(
    'com.confidentcam.confident_cam/in_app_update/events',
  );

  Stream<PlayInstallStateEvent>? _cachedStream;

  @override
  bool get isSupportedPlatform => !kIsWeb && Platform.isAndroid;

  @override
  Stream<PlayInstallStateEvent> get installStateStream {
    if (!isSupportedPlatform) {
      return const Stream<PlayInstallStateEvent>.empty();
    }
    _cachedStream ??= _eventChannel
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .map(
          (event) => PlayInstallStateEvent.fromMap(
            event as Map<Object?, Object?>,
          ),
        );
    return _cachedStream!;
  }

  @override
  Future<PlayUpdateAvailability> checkForUpdate() async {
    if (!isSupportedPlatform) {
      return PlayUpdateAvailability.unsupported('Non-Android platform');
    }
    try {
      final raw = await _methodChannel.invokeMethod<Object?>('checkForUpdate');
      if (raw is Map) {
        return PlayUpdateAvailability.fromMap(raw);
      }
      return PlayUpdateAvailability.unsupported('Invalid update response');
    } on MissingPluginException {
      return PlayUpdateAvailability.unsupported('Plugin not attached');
    } on PlatformException catch (e) {
      return PlayUpdateAvailability.unsupported(e.message);
    } catch (e) {
      return PlayUpdateAvailability.unsupported(e.toString());
    }
  }

  @override
  Future<FlexiblePromptOutcome> startFlexibleUpdate() async {
    if (!isSupportedPlatform) return FlexiblePromptOutcome.notAvailable;
    try {
      final outcome = await _methodChannel.invokeMethod<String>(
        'startFlexibleUpdate',
      );
      return switch (outcome) {
        'accepted' => FlexiblePromptOutcome.accepted,
        'canceled' => FlexiblePromptOutcome.canceled,
        'in_progress' => FlexiblePromptOutcome.inProgress,
        'not_available' => FlexiblePromptOutcome.notAvailable,
        _ => FlexiblePromptOutcome.failed,
      };
    } catch (e) {
      logger.w('startFlexibleUpdate error: $e');
      return FlexiblePromptOutcome.failed;
    }
  }

  @override
  Future<bool> completeFlexibleUpdate() async {
    if (!isSupportedPlatform) return false;
    try {
      final ok = await _methodChannel.invokeMethod<bool>(
        'completeFlexibleUpdate',
      );
      return ok == true;
    } catch (e) {
      logger.w('completeFlexibleUpdate error: $e');
      return false;
    }
  }
}

/// Coordinates automatic Google Play In-App Updates (Flexible mode).
///
/// Key guarantees:
/// - Checks Google Play automatically on app launch (no hardcoded versions or
///   custom version backend).
/// - Launches the native Google Play Flexible update sheet (Update / Later).
/// - Tracks session state so the update prompt is never repeatedly shown in the
///   same app session once presented or declined.
/// - Monitors background download completion and exposes a clean restart prompt
///   state (`shouldShowRestartPrompt`) so the user can install when ready.
/// - Handles interrupted downloads, resume-after-download, and Play Store
///   failures gracefully without blocking the user.
class InAppUpdateService extends ChangeNotifier {
  final PlayUpdateClient _client;

  StreamSubscription<PlayInstallStateEvent>? _installSub;
  InAppUpdatePhase _phase = InAppUpdatePhase.idle;
  double? _downloadProgress;
  String? _lastErrorMessage;

  bool _isChecking = false;
  bool _hasPromptedThisSession = false;
  bool _restartPromptDismissed = false;

  InAppUpdateService({PlayUpdateClient? client})
      : _client = client ?? MethodChannelPlayUpdateClient();

  InAppUpdatePhase get phase => _phase;
  double? get downloadProgress => _downloadProgress;
  String? get lastErrorMessage => _lastErrorMessage;
  bool get hasPromptedThisSession => _hasPromptedThisSession;

  /// True when the background Flexible update finished downloading and we
  /// should ask the user to restart the app to install it.
  bool get shouldShowRestartPrompt =>
      _phase == InAppUpdatePhase.downloaded && !_restartPromptDismissed;

  /// Checks for a Google Play update on app launch and starts the Flexible
  /// update flow at most once per app session.
  Future<void> checkForUpdateOnLaunch() async {
    if (!_client.isSupportedPlatform || _isChecking) return;

    _ensureListening();
    _isChecking = true;
    _lastErrorMessage = null;
    if (_phase == InAppUpdatePhase.idle) {
      _phase = InAppUpdatePhase.checking;
    }

    try {
      final info = await _client.checkForUpdate();
      if (!info.supported) {
        logger.d(
          'Play in-app update not supported on this install: ${info.errorMessage}',
        );
        _setPhase(InAppUpdatePhase.idle);
        return;
      }

      // A previously accepted Flexible download already finished — prompt the
      // user to restart and install right away.
      if (info.installStatus == 'downloaded') {
        _restartPromptDismissed = false;
        _setPhase(InAppUpdatePhase.downloaded);
        return;
      }

      // Download is already running in the background.
      if (info.installStatus == 'downloading' ||
          info.installStatus == 'pending') {
        _hasPromptedThisSession = true;
        _setPhase(InAppUpdatePhase.downloading);
        return;
      }

      if (!info.updateAvailable || !info.flexibleAllowed) {
        _setPhase(InAppUpdatePhase.idle);
        return;
      }

      // Avoid repeatedly showing the same update prompt in the same session.
      if (_hasPromptedThisSession) {
        _setPhase(InAppUpdatePhase.idle);
        return;
      }

      _hasPromptedThisSession = true;
      _setPhase(InAppUpdatePhase.prompting);

      final outcome = await _client.startFlexibleUpdate();
      switch (outcome) {
        case FlexiblePromptOutcome.accepted:
          logger.i('User accepted Play Flexible update; downloading in background');
          _setPhase(InAppUpdatePhase.downloading);
          break;
        case FlexiblePromptOutcome.canceled:
          logger.i('User chose Later on Play Flexible update prompt');
          _setPhase(InAppUpdatePhase.idle);
          break;
        case FlexiblePromptOutcome.inProgress:
          _setPhase(InAppUpdatePhase.downloading);
          break;
        case FlexiblePromptOutcome.notAvailable:
          _setPhase(InAppUpdatePhase.idle);
          break;
        case FlexiblePromptOutcome.failed:
          logger.w('Play Flexible update prompt failed to launch');
          _setPhase(InAppUpdatePhase.idle);
          break;
      }
    } catch (e) {
      logger.w('InAppUpdateService launch check failed gracefully: $e');
      _setPhase(InAppUpdatePhase.idle);
    } finally {
      _isChecking = false;
    }
  }

  /// Called when the app returns to foreground (`AppLifecycleState.resumed`).
  ///
  /// Does NOT re-prompt a user who previously chose Later; only checks whether
  /// an accepted background download finished while the app was backgrounded
  /// (so the restart-to-install prompt is never missed).
  Future<void> handleAppResumed() async {
    if (!_client.isSupportedPlatform || _isChecking) return;

    _ensureListening();
    try {
      final info = await _client.checkForUpdate();
      if (!info.supported) return;

      if (info.installStatus == 'downloaded') {
        if (_phase != InAppUpdatePhase.downloaded) {
          _restartPromptDismissed = false;
          _setPhase(InAppUpdatePhase.downloaded);
        }
      } else if (info.installStatus == 'downloading' ||
          info.installStatus == 'pending') {
        if (_phase != InAppUpdatePhase.downloading) {
          _setPhase(InAppUpdatePhase.downloading);
        }
      } else if (_phase == InAppUpdatePhase.downloading &&
          (info.installStatus == 'failed' ||
              info.installStatus == 'canceled')) {
        _handleDownloadInterrupted();
      }
    } catch (e) {
      logger.w('InAppUpdateService resume check failed gracefully: $e');
    }
  }

  /// Triggers Google Play to install the downloaded Flexible update and restart
  /// the app.
  Future<bool> completeUpdate() async {
    if (!_client.isSupportedPlatform) return false;
    if (_phase != InAppUpdatePhase.downloaded) return false;

    _setPhase(InAppUpdatePhase.installing);
    final ok = await _client.completeFlexibleUpdate();
    if (!ok) {
      _lastErrorMessage =
          'Could not restart to install the update. Please try again later.';
      _setPhase(InAppUpdatePhase.failed);
      return false;
    }
    return true;
  }

  /// Dismisses the restart-to-install banner for now without losing the
  /// downloaded update (it can still complete on next app launch).
  void dismissRestartPrompt() {
    _restartPromptDismissed = true;
    notifyListeners();
  }

  /// Clears a transient failure message after the UI has surfaced it.
  void clearError() {
    if (_lastErrorMessage != null || _phase == InAppUpdatePhase.failed) {
      _lastErrorMessage = null;
      if (_phase == InAppUpdatePhase.failed) {
        _phase = InAppUpdatePhase.idle;
      }
      notifyListeners();
    }
  }

  void _ensureListening() {
    if (_installSub != null || !_client.isSupportedPlatform) return;
    _installSub = _client.installStateStream.listen(
      _onInstallStateEvent,
      onError: (Object error) {
        logger.w('Play install state stream error: $error');
        if (_phase == InAppUpdatePhase.downloading) {
          _handleDownloadInterrupted();
        }
      },
    );
  }

  void _onInstallStateEvent(PlayInstallStateEvent event) {
    switch (event.status) {
      case 'pending':
        _setPhase(InAppUpdatePhase.downloading);
        break;
      case 'downloading':
        _downloadProgress = event.progress;
        _setPhase(InAppUpdatePhase.downloading);
        break;
      case 'downloaded':
        logger.i('Play Flexible update downloaded and ready to install');
        _downloadProgress = 1.0;
        _restartPromptDismissed = false;
        _setPhase(InAppUpdatePhase.downloaded);
        break;
      case 'installing':
        _setPhase(InAppUpdatePhase.installing);
        break;
      case 'installed':
        _downloadProgress = null;
        _setPhase(InAppUpdatePhase.idle);
        break;
      case 'failed':
      case 'canceled':
        logger.w(
          'Play Flexible update ${event.status} (code=${event.errorCode})',
        );
        _handleDownloadInterrupted();
        break;
      default:
        break;
    }
  }

  void _handleDownloadInterrupted() {
    _downloadProgress = null;
    _lastErrorMessage =
        'Update download was interrupted. You can update next time you open the app.';
    _setPhase(InAppUpdatePhase.failed);
  }

  void _setPhase(InAppUpdatePhase next) {
    final changed = _phase != next || next == InAppUpdatePhase.downloading;
    _phase = next;
    if (changed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _installSub?.cancel();
    _installSub = null;
    super.dispose();
  }
}
