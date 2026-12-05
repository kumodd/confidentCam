import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'package:confident_cam/core/auth/auth_status.dart';
import 'package:confident_cam/core/constants/app_constants.dart';
import 'package:confident_cam/core/error/exceptions.dart' as app_ex;
import 'package:confident_cam/core/error/failures.dart' as failures;
import 'package:confident_cam/core/network/network_info.dart';
import 'package:confident_cam/core/network/supabase_request_guard.dart';
import 'package:confident_cam/core/utils/logger.dart';
import 'package:confident_cam/data/datasources/local/hive_content_scripts_datasource.dart';
import 'package:confident_cam/data/datasources/local/hive_progress_datasource.dart';
import 'package:confident_cam/data/datasources/remote/supabase_content_scripts_datasource.dart';
import 'package:confident_cam/data/datasources/remote/supabase_progress_datasource.dart';
import 'package:confident_cam/data/repositories/content_creator_repository_impl.dart';
import 'package:confident_cam/data/repositories/progress_repository_impl.dart';
import 'package:confident_cam/domain/entities/content_script.dart';
import 'package:confident_cam/domain/entities/user.dart';
import 'package:confident_cam/domain/repositories/auth_repository.dart';
import 'package:confident_cam/presentation/bloc/auth/auth_bloc.dart';
import 'package:confident_cam/presentation/bloc/auth/auth_event.dart';
import 'package:confident_cam/presentation/bloc/auth/auth_state.dart';
import 'package:confident_cam/services/auth_gate_service.dart';
import 'package:confident_cam/services/guest_migration_service.dart';
import 'package:confident_cam/services/video_storage_service.dart';

class _MockAuthRepo implements AuthRepository {
  Either<failures.Failure, User> sessionResult =
      Left(failures.AuthFailure.sessionExpired());
  bool offlineCached = false;
  bool logoutCalled = false;
  User? verifiedUser;

  @override
  bool get isOfflineCachedSession => offlineCached;

  @override
  String? get currentUserId =>
      sessionResult.fold((_) => null, (user) => user.id);

  @override
  Future<Either<failures.Failure, User>> checkSession() async => sessionResult;

  @override
  Future<Either<failures.Failure, void>> logout() async {
    logoutCalled = true;
    sessionResult = Left(failures.AuthFailure.sessionExpired());
    offlineCached = false;
    return const Right(null);
  }

  @override
  Future<Either<failures.Failure, void>> deleteAccount() async =>
      const Right(null);

  @override
  Future<Either<failures.Failure, void>> sendEmailOtp(String email) async =>
      const Right(null);

  @override
  Future<Either<failures.Failure, void>> sendOtp(String phone) async =>
      const Right(null);

  @override
  Future<Either<failures.Failure, void>> signInWithGoogle() async =>
      const Right(null);

  @override
  Future<Either<failures.Failure, (User, bool)>> verifyEmailOtp(
    String email,
    String otp,
  ) async {
    final user =
        verifiedUser ??
        User(
          id: 'user-verified-1',
          phone: '',
          email: email,
          displayName: 'Alex',
          createdAt: DateTime(2026, 1, 1),
        );
    sessionResult = Right(user);
    return Right((user, false));
  }

  @override
  Future<Either<failures.Failure, (User, bool)>> verifyOtp(
    String phone,
    String otp,
  ) async {
    final user =
        verifiedUser ??
        User(
          id: 'user-verified-1',
          phone: phone,
          displayName: 'Alex',
          createdAt: DateTime(2026, 1, 1),
        );
    sessionResult = Right(user);
    return Right((user, false));
  }

  @override
  Future<Either<failures.Failure, (User, bool)>> signInWithEmail(
    String email,
    String password,
  ) =>
      throw UnimplementedError();

  @override
  Future<Either<failures.Failure, (User, bool)>> signUpWithEmail(
    String email,
    String password, {
    String? phone,
  }) =>
      throw UnimplementedError();
}

class _AlwaysOnlineNetwork implements NetworkInfo {
  @override
  Future<bool> get isConnected async => true;

  @override
  Stream<bool> get onConnectivityChanged => Stream.value(true);

  @override
  void dispose() {}
}

class _SpyProgressRemote implements SupabaseProgressDataSource {
  int remoteCalls = 0;

  @override
  Future<Map<String, dynamic>> createCompletion(Map<String, dynamic> data) async {
    remoteCalls++;
    return data;
  }

  @override
  Future<Map<String, dynamic>?> getCompletionForDay(
    String userId,
    int dayNumber,
  ) async {
    remoteCalls++;
    return null;
  }

  @override
  Future<List<Map<String, dynamic>>> getCompletions(String userId) async {
    remoteCalls++;
    return [];
  }

  @override
  Future<Map<String, dynamic>?> getProgress(String userId) async {
    remoteCalls++;
    return null;
  }

  @override
  Future<Map<String, dynamic>> updateProgress(
    String userId,
    Map<String, dynamic> data,
  ) async {
    remoteCalls++;
    return {'user_id': userId, ...data};
  }
}

class _SpyContentScriptsRemote extends SupabaseContentScriptsDataSource {
  int remoteCalls = 0;
  final List<ContentScript> saved = [];

  _SpyContentScriptsRemote()
      : super(
          client: sb.SupabaseClient(
            'https://test.supabase.co',
            'test-anon',
            authOptions: const sb.AuthClientOptions(autoRefreshToken: false),
          ),
        );

  @override
  Future<List<ContentScript>> getScripts(String userId) async {
    remoteCalls++;
    return saved.where((s) => s.userId == userId).toList();
  }

  @override
  Future<ContentScript> saveScript(ContentScript script) async {
    remoteCalls++;
    saved.add(script);
    return script;
  }

  @override
  Future<void> deleteScript(String scriptId) async {
    remoteCalls++;
    saved.removeWhere((s) => s.id == scriptId);
  }
}

class _FakeVideoStorage extends VideoStorageServiceImpl {
  int guestVideoCount = 0;
  int migratedCount = 0;

  @override
  Future<int> countVideosInScope(String scopeId) async =>
      scopeId == AppConstants.guestScopeId ? guestVideoCount : 0;

  @override
  Future<int> migrateScopeVideos({
    required String fromScopeId,
    required String toScopeId,
  }) async {
    migratedCount = guestVideoCount;
    guestVideoCount = 0;
    return migratedCount;
  }

  @override
  Future<void> clearScopeVideos(String scopeId) async {
    if (scopeId == AppConstants.guestScopeId) guestVideoCount = 0;
  }
}

sb.Session _makeSession({required int expiresAtEpochSeconds}) {
  final header = base64Url
      .encode(utf8.encode('{"alg":"HS256","typ":"JWT"}'))
      .replaceAll('=', '');
  final payload = base64Url
      .encode(utf8.encode('{"sub":"user-1","exp":$expiresAtEpochSeconds}'))
      .replaceAll('=', '');
  final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final delta = expiresAtEpochSeconds - nowSec;
  return sb.Session.fromJson({
    'access_token': '$header.$payload.sig',
    'token_type': 'bearer',
    'expires_in': delta,
    'expires_at': expiresAtEpochSeconds,
    'refresh_token': 'refresh-tok',
    'user': {
      'id': 'user-1',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'aud': 'authenticated',
      'created_at': '2026-01-01T00:00:00Z',
    },
  })!;
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('cc_guest_first_test_');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Phase 2 — 5-State Guest-First AuthBloc Lifecycle', () {
    test('Fresh launch with no session initializes into AuthStatus.guest', () async {
      final repo = _MockAuthRepo();
      final bloc = AuthBloc(authRepository: repo);

      expect(bloc.state.status, AuthStatus.initializing);
      bloc.add(const SessionCheckRequested());
      await expectLater(
        bloc.stream,
        emits(
          isA<AuthGuest>()
              .having((s) => s.status, 'status', AuthStatus.guest)
              .having((s) => s.activeScopeId, 'scope', AppConstants.guestScopeId),
        ),
      );
      await bloc.close();
    });

    test('Valid session restores authenticated state & offline revalidation detects expiry', () async {
      final repo = _MockAuthRepo();
      final user = User(
        id: 'user-42',
        phone: '',
        email: 'creator@example.com',
        displayName: 'Sam',
        createdAt: DateTime(2026, 1, 1),
      );
      repo.sessionResult = Right(user);
      repo.offlineCached = true;

      final bloc = AuthBloc(authRepository: repo);
      bloc.add(const SessionCheckRequested());
      await expectLater(
        bloc.stream,
        emits(
          isA<AuthSuccess>()
              .having((s) => s.status, 'status', AuthStatus.authenticated)
              .having((s) => s.isOfflineCached, 'isOfflineCached', true),
        ),
      );

      // Now simulate revoked session when connectivity returns
      repo.sessionResult = Left(failures.AuthFailure.sessionExpired());
      bloc.add(const AuthRevalidateSessionRequested());
      await expectLater(
        bloc.stream,
        emits(
          isA<AuthSessionExpired>()
              .having((s) => s.status, 'status', AuthStatus.sessionExpired),
        ),
      );

      // Continuing as guest transitions cleanly without crash
      bloc.add(const ContinueAsGuestRequested());
      await expectLater(
        bloc.stream,
        emits(
          isA<AuthLoggedOut>()
              .having((s) => s.status, 'status', AuthStatus.guest),
        ),
      );

      await bloc.close();
    });

    test('Logout transitions authenticated -> loggingOut -> guest and preserves device settings', () async {
      final settingsBox = await Hive.openBox(AppConstants.settingsBox);
      final progressBox = await Hive.openBox(AppConstants.progressBox);
      await settingsBox.put(AppConstants.teleprompterSpeedKey, 1.5);
      await progressBox.put('user-1_progress', '{"current_day":5}');
      await progressBox.put('guest_progress', '{"warmup_0_done":true}');

      final repo = _MockAuthRepo();
      final user = User(
        id: 'user-1',
        phone: '',
        email: 'a@example.com',
        createdAt: DateTime(2026, 1, 1),
      );
      repo.sessionResult = Right(user);

      final bloc = AuthBloc(authRepository: repo);
      bloc.add(const SessionCheckRequested());
      await bloc.stream.firstWhere((s) => s is AuthSuccess);

      final states = <AuthState>[];
      final sub = bloc.stream.listen(states.add);
      bloc.add(const LogoutRequested());
      await bloc.stream.firstWhere((s) => s is AuthLoggedOut);
      await sub.cancel();

      expect(states.map((s) => s.status).toList(), [
        AuthStatus.loggingOut,
        AuthStatus.guest,
      ]);
      // Device settings preserved across logout
      expect(settingsBox.get(AppConstants.teleprompterSpeedKey), 1.5);
      // Authenticated user cache wiped, guest cache isolated
      expect(progressBox.get('user-1_progress'), isNull);
      expect(progressBox.get('guest_progress'), '{"warmup_0_done":true}');

      await bloc.close();
      await settingsBox.clear();
      await progressBox.clear();
    });

    test('External deep-link sign-in (OAuth) transitions guest -> authenticated', () async {
      final repo = _MockAuthRepo();
      final controller = StreamController<sb.AuthState>.broadcast();
      final bloc = AuthBloc(
        authRepository: repo,
        authStateChanges: controller.stream,
      );

      bloc.add(const SessionCheckRequested());
      await bloc.stream.firstWhere((s) => s is AuthGuest);

      final oauthUser = User(
        id: 'oauth-user-9',
        phone: '',
        email: 'oauth@example.com',
        displayName: 'Maya',
        createdAt: DateTime(2026, 1, 1),
      );
      repo.sessionResult = Right(oauthUser);

      controller.add(
        sb.AuthState(
          sb.AuthChangeEvent.signedIn,
          _makeSession(
            expiresAtEpochSeconds:
                DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
                    1000,
          ),
        ),
      );

      await expectLater(
        bloc.stream,
        emits(
          isA<AuthSuccess>().having((s) => s.user.id, 'user.id', 'oauth-user-9'),
        ),
      );

      await controller.close();
      await bloc.close();
    });
  });

  group('Phase 4 — SupabaseRequestGuard Policies, 401 vs 403 & Concurrency', () {
    test('Public requests succeed without any user session', () async {
      final anonClient = sb.PostgrestClient('https://test.supabase.co/rest/v1');
      final guard = SupabaseRequestGuard.forTesting(
        anonPostgrestClient: anonClient,
        sessionProvider: () => null,
        refreshExecutor: () async => null,
      );

      bool usedAnonClient = false;
      final res = await guard.execute<String>(
        policy: ApiAuthPolicy.public,
        publicOperation: (anon) async {
          usedAnonClient = identical(anon, anonClient);
          return 'public-guides-ok';
        },
        operation: (_) async => 'should-not-use-auth',
      );

      expect(usedAnonClient, isTrue);
      expect(res, 'public-guides-ok');
    });

    test('userRequired short-circuits locally in Guest mode with zero network calls', () async {
      bool networkHit = false;
      bool expiredNotified = false;
      final guard = SupabaseRequestGuard.forTesting(
        anonPostgrestClient: sb.PostgrestClient('https://test.supabase.co/rest/v1'),
        sessionProvider: () => null,
        refreshExecutor: () async => null,
        onSessionExpired: (_) => expiredNotified = true,
      );

      await expectLater(
        () => guard.execute<void>(
          policy: ApiAuthPolicy.userRequired,
          operation: (_) async {
            networkHit = true;
          },
        ),
        throwsA(isA<app_ex.UnauthenticatedException>()),
      );

      expect(networkHit, isFalse);
      expect(expiredNotified, isFalse);
    });

    test('HTTP 403 / Postgres 42501 throws AuthorizationException and NEVER expires session', () async {
      bool expiredNotified = false;
      final freshSession = _makeSession(
        expiresAtEpochSeconds:
            DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
                1000,
      );

      final guard = SupabaseRequestGuard.forTesting(
        anonPostgrestClient: sb.PostgrestClient('https://test.supabase.co/rest/v1'),
        sessionProvider: () => freshSession,
        refreshExecutor: () async => freshSession,
        onSessionExpired: (_) => expiredNotified = true,
      );

      await expectLater(
        () => guard.execute<void>(
          policy: ApiAuthPolicy.userRequired,
          operation: (_) async {
            throw const sb.PostgrestException(
              message: 'new row violates row-level security policy',
              code: '42501',
            );
          },
        ),
        throwsA(isA<app_ex.AuthorizationException>()),
      );

      expect(expiredNotified, isFalse);
    });

    test('Scenario 19: 5 concurrent expired requests trigger EXACTLY 1 refresh call', () async {
      int refreshCalls = 0;
      sb.Session? currentSession = _makeSession(
        expiresAtEpochSeconds:
            DateTime.now().subtract(const Duration(minutes: 5)).millisecondsSinceEpoch ~/
                1000,
      );

      final guard = SupabaseRequestGuard.forTesting(
        anonPostgrestClient: sb.PostgrestClient('https://test.supabase.co/rest/v1'),
        sessionProvider: () => currentSession,
        refreshExecutor: () async {
          refreshCalls++;
          await Future.delayed(const Duration(milliseconds: 40));
          currentSession = _makeSession(
            expiresAtEpochSeconds:
                DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
                    1000,
          );
          return currentSession;
        },
      );

      final results = await Future.wait(
        List.generate(
          5,
          (i) => guard.execute<int>(
            policy: ApiAuthPolicy.userRequired,
            operation: (_) async => i,
          ),
        ),
      );

      expect(results, [0, 1, 2, 3, 4]);
      expect(refreshCalls, 1);
    });

    test('401 with failing refresh retries at most once (zero infinite loops) & emits sessionExpired', () async {
      int operationAttempts = 0;
      int refreshCalls = 0;
      int expiredNotifications = 0;
      final freshSession = _makeSession(
        expiresAtEpochSeconds:
            DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
                1000,
      );

      final guard = SupabaseRequestGuard.forTesting(
        anonPostgrestClient: sb.PostgrestClient('https://test.supabase.co/rest/v1'),
        sessionProvider: () => freshSession,
        refreshExecutor: () async {
          refreshCalls++;
          return null; // Refresh revoked server-side
        },
        onSessionExpired: (_) => expiredNotifications++,
      );

      await expectLater(
        () => guard.execute<void>(
          policy: ApiAuthPolicy.userRequired,
          operation: (_) async {
            operationAttempts++;
            throw const sb.PostgrestException(
              message: 'JWT expired',
              code: 'PGRST301',
            );
          },
        ),
        throwsA(isA<app_ex.SessionExpiredException>()),
      );

      expect(operationAttempts, 1);
      expect(refreshCalls, 1);
      expect(expiredNotifications, 1);
    });
  });

  group('Phase 5 & 6 — Guest Isolation, Migration & Log Redaction', () {
    test('ProgressRepositoryImpl works locally for guest warmups, blocks Day 1, and isolates accounts', () async {
      final box = await Hive.openBox('test_progress_isolation');
      await box.clear();
      final local = HiveProgressDataSourceImpl(progressBox: box);
      final remote = _SpyProgressRemote();
      final repo = ProgressRepositoryImpl(
        remoteDataSource: remote,
        localDataSource: local,
        networkInfo: _AlwaysOnlineNetwork(),
      );

      // Guest completes Warmup 0 -> local only, 0 remote calls
      final warmupRes = await repo.completeWarmup(
        userId: AppConstants.guestScopeId,
        warmupIndex: 0,
        videoPath: '/tmp/w0.mp4',
      );
      expect(warmupRes.isRight(), isTrue);
      expect(warmupRes.getOrElse(() => throw '').warmup0Complete, isTrue);
      expect(remote.remoteCalls, 0);

      // Guest attempting 30-day challenge Day 1 -> UnauthenticatedFailure, 0 remote calls
      final dayRes = await repo.completeDay(
        userId: AppConstants.guestScopeId,
        dayNumber: 1,
        videoPath: '/tmp/d1.mp4',
        durationSeconds: 30,
        checklistResponses: const [],
      );
      expect(dayRes.isLeft(), isTrue);
      dayRes.fold(
        (f) => expect(f, isA<failures.UnauthenticatedFailure>()),
        (_) => fail('Expected UnauthenticatedFailure'),
      );
      expect(remote.remoteCalls, 0);

      // Account A & Account B Hive progress never bleed across scopes
      await local.cacheProgress({'current_day': 10}, scopeId: 'user-A');
      await local.cacheProgress({'current_day': 2}, scopeId: 'user-B');
      expect((await local.getProgress('user-A'))?['current_day'], 10);
      expect((await local.getProgress('user-B'))?['current_day'], 2);
      expect((await local.getProgress('guest'))?['current_day'], isNull);

      await box.close();
    });

    test('ContentCreatorRepositoryImpl supports guest custom scripts locally & blocks AI calls', () async {
      final box = await Hive.openBox('test_content_scripts_isolation');
      await box.clear();
      final local = HiveContentScriptsDataSourceImpl(contentScriptsBox: box);
      final remote = _SpyContentScriptsRemote();
      final repo = ContentCreatorRepositoryImpl(
        remoteDataSource: remote,
        localDataSource: local,
      );

      final customScript = ContentScript(
        id: 'guest-script-1',
        userId: AppConstants.guestScopeId,
        title: 'My Custom Draft',
        part1: 'Hook line',
        part2: 'Body line',
        part3: 'Closing line',
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      );

      // Custom script saves & loads locally with zero remote calls
      final saveRes = await repo.saveScript(customScript);
      expect(saveRes.isRight(), isTrue);
      expect(remote.remoteCalls, 0);

      final listRes = await repo.getScripts(AppConstants.guestScopeId);
      expect(listRes.getOrElse(() => []).length, 1);
      expect(remote.remoteCalls, 0);

      // Cross-scope isolation: Account B cannot read guest's script by ID
      expect(
        await local.getScriptById('guest-script-1', scopeId: 'user-B'),
        isNull,
      );

      // AI generation short-circuits locally in Guest mode
      final aiRes = await repo.generateScript(
        userId: AppConstants.guestScopeId,
        topic: 'Test',
        audience: 'Creators',
        message: 'Show up',
        tone: 'Casual',
        language: 'English',
        template: PromptTemplate.tips,
      );
      expect(aiRes.isLeft(), isTrue);
      aiRes.fold(
        (f) => expect(f, isA<failures.UnauthenticatedFailure>()),
        (_) => fail('Expected UnauthenticatedFailure'),
      );
      expect(remote.remoteCalls, 0);

      await box.close();
    });

    test('GuestMigrationService imports guest warmups, scripts, and videos explicitly & cleans guest scope', () async {
      final pBox = await Hive.openBox('test_mig_progress');
      final cBox = await Hive.openBox('test_mig_scripts');
      await pBox.clear();
      await cBox.clear();

      final progressLocal = HiveProgressDataSourceImpl(progressBox: pBox);
      final contentLocal = HiveContentScriptsDataSourceImpl(contentScriptsBox: cBox);
      final progressRemote = _SpyProgressRemote();
      final contentRemote = _SpyContentScriptsRemote();
      final videoStorage = _FakeVideoStorage()..guestVideoCount = 2;

      final progressRepo = ProgressRepositoryImpl(
        remoteDataSource: progressRemote,
        localDataSource: progressLocal,
        networkInfo: _AlwaysOnlineNetwork(),
      );
      final contentRepo = ContentCreatorRepositoryImpl(
        remoteDataSource: contentRemote,
        localDataSource: contentLocal,
        videoStorageService: videoStorage,
      );

      await progressRepo.completeWarmup(
        userId: AppConstants.guestScopeId,
        warmupIndex: 0,
        videoPath: '/tmp/w0.mp4',
      );
      await contentRepo.saveScript(
        ContentScript(
          id: 'g-1',
          userId: AppConstants.guestScopeId,
          title: 'Guest Idea',
          part1: 'Hi',
          part2: 'Body',
          part3: 'Bye',
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
      );

      final migration = GuestMigrationService(
        progressLocalDataSource: progressLocal,
        contentScriptsLocalDataSource: contentLocal,
        progressRepository: progressRepo,
        contentCreatorRepository: contentRepo,
        videoStorageService: videoStorage,
      );

      final summary = await migration.inspectGuestData();
      expect(summary.hasAnyData, isTrue);
      expect(summary.completedWarmupsCount, 1);
      expect(summary.customScriptsCount, 1);
      expect(summary.recordedVideosCount, 2);

      await migration.importGuestDataToUser('user-A');

      expect(progressRemote.remoteCalls, greaterThan(0));
      expect(contentRemote.saved.single.userId, 'user-A');
      expect(videoStorage.migratedCount, 2);
      expect((await migration.inspectGuestData()).hasAnyData, isFalse);

      await pBox.close();
      await cBox.close();
    });

    test('AppLogger.sanitize scrubs bearer tokens, JWTs, session tokens, and emails', () {
      const sample =
          'Auth failed for user@example.com with Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc '
          'and {"session_token":"secret_qr_12345"}';
      final cleaned = AppLogger.sanitize(sample);
      expect(cleaned, isNot(contains('user@example.com')));
      expect(cleaned, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
      expect(cleaned, isNot(contains('secret_qr_12345')));
      expect(cleaned, contains('[EMAIL_REDACTED]'));
      expect(cleaned, contains('[REDACTED]'));
    });
  });

  group('Phase 3 — Contextual Auth & Pre-Warmup Guest Prompt Widgets', () {
    testWidgets('Cancelling contextual login preserves form text & does not run action', (tester) async {
      final repo = _MockAuthRepo();
      final authBloc = AuthBloc(authRepository: repo);
      addTearDown(authBloc.close);
      final guestReady = authBloc.stream.firstWhere((s) => s is AuthGuest);
      authBloc.add(const SessionCheckRequested());
      await guestReady;

      final controller = TextEditingController(text: 'My draft script topic');
      addTearDown(controller.dispose);
      bool actionExecuted = false;

      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(
            value: authBloc,
            child: Scaffold(
              body: Builder(
                builder: (ctx) => Column(
                  children: [
                    TextField(controller: controller),
                    ElevatedButton(
                      onPressed: () {
                        AuthGateService.requireAuthentication(
                          ctx,
                          spec: AuthPromptSpec.generateAiScript(),
                          onAuthenticated: (_) => actionExecuted = true,
                        );
                      },
                      child: const Text('Generate AI'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Generate AI'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Contextual copy shown
      expect(find.text('Sign in to generate AI scripts'), findsOneWidget);

      // User cancels by tapping Close
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Sign in to generate AI scripts'), findsNothing);
      expect(actionExecuted, isFalse);
      expect(controller.text, 'My draft script topic');
    });

    testWidgets('Pre-warmup guest alert offers Sign In for Personalized Warmup & Continue as Guest', (tester) async {
      WarmupGuestPromptResult? chosen;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  chosen = await AuthGateService.showWarmupPersonalizationAlert(
                    ctx,
                  );
                },
                child: const Text('Start Warmup'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Start Warmup'));
      await tester.pumpAndSettle();

      expect(find.text('Personalize Your Warmup?'), findsOneWidget);
      expect(find.text('Sign In for Personalized Warmup'), findsOneWidget);
      expect(find.text('Continue as Guest'), findsOneWidget);

      await tester.tap(find.text('Continue as Guest'));
      await tester.pumpAndSettle();

      expect(chosen, WarmupGuestPromptResult.continueAsGuest);
    });

    testWidgets('Successful contextual Email OTP sign-in auto-resumes original action with preserved input', (tester) async {
      final repo = _MockAuthRepo();
      final authBloc = AuthBloc(authRepository: repo);
      addTearDown(authBloc.close);
      final guestReady = authBloc.stream.firstWhere((s) => s is AuthGuest);
      authBloc.add(const SessionCheckRequested());
      await guestReady;

      final topicController = TextEditingController(text: 'Grow on Reels');
      addTearDown(topicController.dispose);
      String? resumedUserId;
      String? resumedTopic;

      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(
            value: authBloc,
            child: Scaffold(
              body: Builder(
                builder: (ctx) => Column(
                  children: [
                    TextField(controller: topicController),
                    ElevatedButton(
                      onPressed: () {
                        final draft = topicController.text;
                        AuthGateService.requireAuthentication(
                          ctx,
                          spec: AuthPromptSpec.generateAiScript(),
                          onAuthenticated: (user) {
                            resumedUserId = user.id;
                            resumedTopic = draft;
                          },
                        );
                      },
                      child: const Text('Generate Script'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      // Tap Generate as guest -> contextual auth bottom sheet opens
      await tester.tap(find.text('Generate Script'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Sign in to generate AI scripts'), findsOneWidget);

      // Enter email & submit
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email address'),
        'creator@example.com',
      );
      await tester.tap(find.text('Send Verification Code'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Step 2: OTP verification inline inside the same sheet
      expect(find.text('Verify & Continue'), findsOneWidget);
      authBloc.add(
        const EmailOtpSubmitted(email: 'creator@example.com', otp: '123456'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 300));

      // Sheet auto-closed & original action resumed automatically with preserved input!
      expect(resumedUserId, 'user-verified-1');
      expect(resumedTopic, 'Grow on Reels');
      expect(topicController.text, 'Grow on Reels');
    });
  });
}
