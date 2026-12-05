import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:confident_cam/core/error/failures.dart' as failures;
import 'package:confident_cam/domain/entities/daily_completion.dart';
import 'package:confident_cam/domain/entities/user.dart';
import 'package:confident_cam/domain/entities/user_progress.dart';
import 'package:confident_cam/domain/repositories/auth_repository.dart';
import 'package:confident_cam/presentation/bloc/auth/auth_bloc.dart';
import 'package:confident_cam/presentation/bloc/auth/auth_event.dart';
import 'package:confident_cam/presentation/bloc/auth/auth_state.dart';
import 'package:confident_cam/presentation/bloc/onboarding/onboarding_state.dart';
import 'package:confident_cam/presentation/screens/onboarding/app_intro_onboarding_screen.dart';
import 'package:confident_cam/presentation/widgets/camera/recording_controls.dart';
import 'package:confident_cam/services/video_storage_service.dart';

class _StubAuthRepository implements AuthRepository {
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
  Future<Either<failures.Failure, (User, bool)>> signInWithEmail(
    String email,
    String password,
  ) async => throw UnimplementedError();

  @override
  Future<Either<failures.Failure, (User, bool)>> signUpWithEmail(
    String email,
    String password, {
    String? phone,
  }) async => throw UnimplementedError();

  @override
  Future<Either<failures.Failure, void>> signInWithGoogle() async =>
      const Right(null);

  @override
  Future<Either<failures.Failure, void>> logout() async => const Right(null);

  @override
  Future<Either<failures.Failure, void>> deleteAccount() async =>
      const Right(null);

  @override
  String? get currentUserId => 'user-1';

  @override
  bool get isOfflineCachedSession => false;
}

void main() {
  group('Audit Issue #1 — AuthBloc DisplayNameLocallyUpdated', () {
    test('updates displayName in place without emitting AuthLoading', () async {
      final bloc = AuthBloc(authRepository: _StubAuthRepository());
      final initialUser = User(
        id: 'user-1',
        phone: '',
        email: 'new@example.com',
        createdAt: DateTime(2026, 1, 1),
      );
      bloc.emit(AuthSuccess(user: initialUser, isNewUser: true));

      final emitted = <AuthState>[];
      final sub = bloc.stream.listen(emitted.add);

      bloc.add(const DisplayNameLocallyUpdated('Aarav'));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(emitted.whereType<AuthLoading>(), isEmpty);
      expect(emitted.length, 1);
      final updated = emitted.single as AuthSuccess;
      expect(updated.user.displayName, 'Aarav');
      expect(updated.isNewUser, isFalse);

      await sub.cancel();
      await bloc.close();
    });
  });

  group('Audit Issues #2 & #4 — UserProgress warmup/day consistency', () {
    test(
      'treats warmups as complete once Day 1 is completed even if warmup flags are stale',
      () {
        final progress = UserProgress(
          userId: 'u1',
          warmup0Complete: false,
          warmup1Complete: false,
          warmup2Complete: false,
          currentDay: 1,
          streak: 1,
          longestStreak: 1,
          lastCompletedDate: DateTime(2026, 12, 2),
          completedDays: const [],
        );

        expect(progress.allWarmupsComplete, isTrue);
        expect(progress.warmupsComplete, isTrue);
        expect(progress.isDayCompleted(1), isTrue);
        expect(progress.isDayCompleted(2), isFalse);
      },
    );

    test('treats warmups as complete when completedDays is non-empty', () {
      final progress = UserProgress(
        userId: 'u1',
        currentDay: 0,
        completedDays: [
          DailyCompletion(
            id: 'c1',
            userId: 'u1',
            dayNumber: 1,
            videoFilename: 'take1_day1_2026-12-02.mp4',
            checklistResponses: const [],
            completedAt: DateTime(2026, 12, 2),
          ),
        ],
      );

      expect(progress.allWarmupsComplete, isTrue);
      expect(progress.isDayCompleted(1), isTrue);
    });
  });

  group('Audit Issues #5 & #6 — Video naming and categories', () {
    test('formats daily, warmup, and content video names cleanly', () {
      final date = DateTime(2026, 12, 2);

      final daily = VideoInfo(
        path: '/tmp/take1_day1_2026-12-02.mp4',
        type: 'daily',
        dayOrWarmupIndex: 1,
        takeNumber: 1,
        sizeBytes: 1024,
        createdAt: date,
      );
      expect(daily.formattedBaseName, 'take1_day1_2026-12-02');
      expect(daily.displayName, 'take1_day1_2026-12-02');
      expect(daily.categoryLabel, 'Day 1');

      final warmup = VideoInfo(
        path: '/tmp/take2_warmup1_2026-12-02.mp4',
        type: 'warmup',
        dayOrWarmupIndex: 0,
        takeNumber: 2,
        sizeBytes: 2048,
        createdAt: date,
      );
      expect(warmup.formattedBaseName, 'take2_warmup1_2026-12-02');
      expect(warmup.displayName, 'take2_warmup1_2026-12-02');
      expect(warmup.categoryLabel, 'Warmup 1');

      final content = VideoInfo(
        path: '/tmp/take1_morning_hook_2026-12-02.mp4',
        type: 'content',
        dayOrWarmupIndex: 0,
        takeNumber: 1,
        title: 'Morning Hook!',
        sizeBytes: 4096,
        createdAt: date,
      );
      expect(content.formattedBaseName, 'take1_morning_hook_2026-12-02');
      expect(content.displayName, 'take1_morning_hook_2026-12-02');
      expect(content.categoryLabel, 'Content');
    });

    test('sanitizes titles and formats ISO date stamps', () {
      expect(
        sanitizeVideoTitleSlug('  My 1st Reel: Tips & Tricks!  '),
        'my_1st_reel_tips_tricks',
      );
      expect(formatVideoDateStamp(DateTime(2026, 3, 5)), '2026-03-05');
    });
  });

  group('Audit Issue #7 — RecordingControls bottom visibility', () {
    testWidgets(
      'hides internal warmup progress bar when showProgressBar is false so Stop button fits cleanly',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: 82,
                child: RecordingControls(
                  isRecording: true,
                  isInitializing: false,
                  recordingSeconds: 12,
                  progressTargetSeconds: 60,
                  showProgressBar: false,
                  onStartCountdown: () {},
                  onStopRecording: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Audit Issue #9 — Simplified Onboarding', () {
    test('OnboardingInProgress Step 0 only requires firstName', () {
      const emptyState = OnboardingInProgress(
        userId: 'u1',
        currentStep: 0,
        totalSteps: 3,
        questions: [],
        goalOptions: [],
        firstName: '',
      );
      expect(emptyState.canProceed, isFalse);

      const namedOnlyState = OnboardingInProgress(
        userId: 'u1',
        currentStep: 0,
        totalSteps: 3,
        questions: [],
        goalOptions: [],
        firstName: 'Kumod',
      );
      expect(namedOnlyState.canProceed, isTrue);
    });

    testWidgets('AppIntroOnboardingScreen renders 3 minimal clear slides', (
      tester,
    ) async {
      bool finished = false;
      await tester.pumpWidget(
        MaterialApp(
          home: AppIntroOnboardingScreen(
            onFinished: () => finished = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('One short video a day'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Warm up, read, record'), findsOneWidget);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Review, save, or share'), findsOneWidget);
      expect(find.text('Get Started'), findsOneWidget);

      await tester.tap(find.text('Get Started'));
      await tester.pumpAndSettle();
      expect(finished, isTrue);
    });
  });
}
