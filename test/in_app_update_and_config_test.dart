import 'dart:async';

import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:confident_cam/core/config/remote_config_service.dart';
import 'package:confident_cam/core/di/injection_container.dart';
import 'package:confident_cam/core/error/failures.dart' as failures;
import 'package:confident_cam/domain/entities/user.dart';
import 'package:confident_cam/domain/repositories/auth_repository.dart';
import 'package:confident_cam/presentation/bloc/auth/auth_bloc.dart';
import 'package:confident_cam/presentation/screens/auth/login_screen.dart';
import 'package:confident_cam/services/in_app_update_service.dart';

class _FakePlayUpdateClient implements PlayUpdateClient {
  @override
  bool isSupportedPlatform = true;

  PlayUpdateAvailability nextAvailability = const PlayUpdateAvailability(
    supported: true,
    updateAvailable: false,
    flexibleAllowed: false,
  );
  FlexiblePromptOutcome nextStartOutcome = FlexiblePromptOutcome.accepted;
  bool nextCompleteResult = true;

  int checkCalls = 0;
  int startCalls = 0;
  int completeCalls = 0;

  final StreamController<PlayInstallStateEvent> controller =
      StreamController<PlayInstallStateEvent>.broadcast();

  @override
  Stream<PlayInstallStateEvent> get installStateStream => controller.stream;

  @override
  Future<PlayUpdateAvailability> checkForUpdate() async {
    checkCalls++;
    return nextAvailability;
  }

  @override
  Future<FlexiblePromptOutcome> startFlexibleUpdate() async {
    startCalls++;
    return nextStartOutcome;
  }

  @override
  Future<bool> completeFlexibleUpdate() async {
    completeCalls++;
    return nextCompleteResult;
  }

  Future<void> dispose() => controller.close();
}

class _StubAuthRepo implements AuthRepository {
  @override
  Future<Either<failures.Failure, void>> sendOtp(String phone) async =>
      const Right(null);

  @override
  Future<Either<failures.Failure, (User, bool)>> verifyOtp(
    String phone,
    String otp,
  ) async => throw UnimplementedError();

  @override
  Future<Either<failures.Failure, void>> sendEmailOtp(String email) async =>
      const Right(null);

  @override
  Future<Either<failures.Failure, (User, bool)>> verifyEmailOtp(
    String email,
    String otp,
  ) async => throw UnimplementedError();

  @override
  Future<Either<failures.Failure, User>> checkSession() async =>
      throw UnimplementedError();

  @override
  Future<Either<failures.Failure, void>> logout() async => const Right(null);

  @override
  Future<Either<failures.Failure, void>> deleteAccount() async =>
      const Right(null);

  @override
  Future<Either<failures.Failure, (User, bool)>> signUpWithEmail(
    String email,
    String password, {
    String? phone,
  }) async => throw UnimplementedError();

  @override
  Future<Either<failures.Failure, (User, bool)>> signInWithEmail(
    String email,
    String password,
  ) async => throw UnimplementedError();

  @override
  Future<Either<failures.Failure, void>> signInWithGoogle() async =>
      const Right(null);

  @override
  String? get currentUserId => null;

  @override
  bool get isOfflineCachedSession => false;
}

void main() {
  group('Dynamic app_config utilization', () {
    test('parses auth, OTP, branding, challenge, and recording fields dynamically', () {
      final config = RemoteConfigService.fromValues(
        config: {
          'enable_email_auth': 'true',
          'enable_phone_auth': 'true',
          'enable_google_auth': 'true',
          'otp_length': '4',
          'otp_resend_delay_seconds': '45',
          'max_otp_attempts': '3',
          'otp_lockout_minutes': '10',
          'app_name': 'Confident Creator',
          'splash_title': 'Creator Studio',
          'splash_tagline': 'Speak boldly every day',
          'total_days': '21',
          'total_warmups': '2',
          'warmup_max_duration_seconds': '45',
          'max_recording_duration_seconds': '240',
          'min_recording_duration_seconds': '8',
          'openai_model': 'gpt-4.1-mini',
          'openai_temperature': '0.8',
          'content_creator_temperature': '1.1',
        },
      );

      expect(config.enableEmailAuth, isTrue);
      expect(config.enablePhoneAuth, isTrue);
      expect(config.enableGoogleAuth, isTrue);
      expect(config.otpLength, 4);
      expect(config.otpResendDelaySeconds, 45);
      expect(config.maxOtpAttempts, 3);
      expect(config.otpLockoutMinutes, 10);
      expect(config.appName, 'Confident Creator');
      expect(config.splashTitle, 'Creator Studio');
      expect(config.splashTagline, 'Speak boldly every day');
      expect(config.totalDays, 21);
      expect(config.totalWarmups, 2);
      expect(config.warmupMaxDurationSeconds, 45);
      expect(config.maxRecordingDurationSeconds, 240);
      expect(config.minRecordingDurationSeconds, 8);
      expect(config.openAiModel, 'gpt-4.1-mini');
      expect(config.openAiTemperature, 0.8);
      expect(config.contentCreatorTemperature, 1.1);
    });

    test('allows Google-only auth and guards against locking out all auth methods', () {
      final googleOnly = RemoteConfigService.fromValues(
        config: {
          'enable_email_auth': 'false',
          'enable_phone_auth': 'false',
          'enable_google_auth': 'true',
        },
      );
      expect(googleOnly.enableGoogleAuth, isTrue);
      expect(googleOnly.enableEmailAuth, isFalse);
      expect(googleOnly.enablePhoneAuth, isFalse);

      final allOff = RemoteConfigService.fromValues(
        config: {
          'enable_email_auth': 'false',
          'enable_phone_auth': 'false',
          'enable_google_auth': 'false',
        },
      );
      expect(allOff.enableEmailAuth, isTrue);
    });

    testWidgets('LoginScreen dynamically toggles Phone, Email, and Google buttons', (
      tester,
    ) async {
      if (sl.isRegistered<RemoteConfigService>()) {
        await sl.unregister<RemoteConfigService>();
      }
      sl.registerSingleton<RemoteConfigService>(
        RemoteConfigService.fromValues(
          config: {
            'enable_phone_auth': 'true',
            'enable_email_auth': 'true',
            'enable_google_auth': 'true',
            'app_name': 'Confident Creator',
            'total_days': '21',
          },
        ),
      );
      addTearDown(() async {
        if (sl.isRegistered<RemoteConfigService>()) {
          await sl.unregister<RemoteConfigService>();
        }
      });

      final bloc = AuthBloc(authRepository: _StubAuthRepo());
      addTearDown(bloc.close);

      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<AuthBloc>.value(
            value: bloc,
            child: const LoginScreen(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Phone'), findsOneWidget);
      expect(find.text('Email'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('Confident Creator'), findsOneWidget);
      expect(find.text('21-Day Program'), findsOneWidget);
    });
  });

  group('Google Play In-App Updates (Flexible mode)', () {
    late _FakePlayUpdateClient client;
    late InAppUpdateService service;

    setUp(() {
      client = _FakePlayUpdateClient();
      service = InAppUpdateService(client: client);
    });

    tearDown(() async {
      service.dispose();
      await client.dispose();
    });

    test(
      'prompts once on launch when Flexible update is available and never re-prompts after Later in same session',
      () async {
        client.nextAvailability = const PlayUpdateAvailability(
          supported: true,
          updateAvailable: true,
          flexibleAllowed: true,
          installStatus: 'unknown',
        );
        client.nextStartOutcome = FlexiblePromptOutcome.canceled;

        await service.checkForUpdateOnLaunch();

        expect(client.checkCalls, 1);
        expect(client.startCalls, 1);
        expect(service.hasPromptedThisSession, isTrue);
        expect(service.phase, InAppUpdatePhase.idle);

        // Subsequent launch or resume checks in same session must NOT re-prompt.
        await service.checkForUpdateOnLaunch();
        await service.handleAppResumed();

        expect(client.startCalls, 1);
      },
    );

    test(
      'tracks background download and shows restart prompt upon completion, then completes update on Restart',
      () async {
        client.nextAvailability = const PlayUpdateAvailability(
          supported: true,
          updateAvailable: true,
          flexibleAllowed: true,
        );
        client.nextStartOutcome = FlexiblePromptOutcome.accepted;

        await service.checkForUpdateOnLaunch();
        expect(service.phase, InAppUpdatePhase.downloading);
        expect(service.shouldShowRestartPrompt, isFalse);

        client.controller.add(
          const PlayInstallStateEvent(
            status: 'downloading',
            bytesDownloaded: 50,
            totalBytesToDownload: 100,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(service.downloadProgress, 0.5);

        client.controller.add(
          const PlayInstallStateEvent(
            status: 'downloaded',
            bytesDownloaded: 100,
            totalBytesToDownload: 100,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(service.phase, InAppUpdatePhase.downloaded);
        expect(service.shouldShowRestartPrompt, isTrue);

        final restarted = await service.completeUpdate();
        expect(restarted, isTrue);
        expect(client.completeCalls, 1);
      },
    );

    test(
      'surfaces restart prompt immediately when app resumes after background download finished',
      () async {
        client.nextAvailability = const PlayUpdateAvailability(
          supported: true,
          updateAvailable: true,
          flexibleAllowed: true,
          installStatus: 'downloaded',
        );

        await service.handleAppResumed();

        expect(client.startCalls, 0);
        expect(service.phase, InAppUpdatePhase.downloaded);
        expect(service.shouldShowRestartPrompt, isTrue);

        service.dismissRestartPrompt();
        expect(service.shouldShowRestartPrompt, isFalse);
      },
    );

    test('handles interrupted downloads and unsupported sideloaded builds gracefully', () async {
      // Unsupported / sideloaded APK
      client.nextAvailability = PlayUpdateAvailability.unsupported('ERROR_APP_NOT_OWNED');
      await service.checkForUpdateOnLaunch();
      expect(service.phase, InAppUpdatePhase.idle);
      expect(client.startCalls, 0);

      // Accepted download that fails mid-way
      client.nextAvailability = const PlayUpdateAvailability(
        supported: true,
        updateAvailable: true,
        flexibleAllowed: true,
      );
      client.nextStartOutcome = FlexiblePromptOutcome.accepted;
      await service.checkForUpdateOnLaunch();
      expect(service.phase, InAppUpdatePhase.downloading);

      client.controller.add(
        const PlayInstallStateEvent(status: 'failed', errorCode: -6),
      );
      await Future<void>.delayed(Duration.zero);

      expect(service.phase, InAppUpdatePhase.failed);
      expect(service.lastErrorMessage, isNotNull);

      service.clearError();
      expect(service.phase, InAppUpdatePhase.idle);
      expect(service.lastErrorMessage, isNull);
    });
  });
}
