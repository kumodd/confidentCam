import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../core/auth/auth_status.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/error/failures.dart' show Failure;
import '../../../core/utils/logger.dart';
import '../../../domain/repositories/auth_repository.dart';
import 'auth_event.dart';
import 'auth_state.dart';

/// BLoC for handling Guest-First authentication lifecycle across 5 states:
/// `initializing`, `guest`, `authenticated`, `sessionExpired`, `loggingOut`.
class AuthBloc extends Bloc<AuthEvent, AuthState> {
  final AuthRepository authRepository;
  StreamSubscription<sb.AuthState>? _authChangeSub;
  bool _isRevalidating = false;

  AuthBloc({
    required this.authRepository,
    Stream<sb.AuthState>? authStateChanges,
  }) : super(const AuthInitial()) {
    on<SessionCheckRequested>(_onSessionCheck);
    on<AuthRevalidateSessionRequested>(_onRevalidateSession);
    on<AuthSessionExpiredDetected>(_onSessionExpiredDetected);
    on<ContinueAsGuestRequested>(_onContinueAsGuest);
    on<AuthFlowResetRequested>(_onFlowReset);
    on<AuthExternalSignedInDetected>(_onExternalSignedIn);
    on<PhoneSubmitted>(_onPhoneSubmitted);
    on<OtpSubmitted>(_onOtpSubmitted);
    on<ResendOtpRequested>(_onResendOtp);
    on<LogoutRequested>(_onLogout);
    on<AccountDeletionRequested>(_onDeleteAccount);
    on<EmailSignUpRequested>(_onEmailSignUp);
    on<EmailSignInRequested>(_onEmailSignIn);
    on<EmailOtpRequested>(_onEmailOtpRequested);
    on<EmailOtpSubmitted>(_onEmailOtpSubmitted);
    on<ResendEmailOtpRequested>(_onResendEmailOtp);
    on<DisplayNameLocallyUpdated>(_onDisplayNameLocallyUpdated);
    on<GoogleSignInRequested>(_onGoogleSignInRequested);

    if (authStateChanges != null) {
      _authChangeSub = authStateChanges.listen(_handleSupabaseAuthEvent);
    }
  }

  void _handleSupabaseAuthEvent(sb.AuthState data) {
    if (isClosed) return;
    if (data.event == sb.AuthChangeEvent.signedIn &&
        data.session != null &&
        !state.isAuthenticated) {
      // Handles Google OAuth deep-link return regardless of which screen is open.
      add(const AuthExternalSignedInDetected());
    } else if (data.event == sb.AuthChangeEvent.signedOut &&
        state.isAuthenticated &&
        state.status != AuthStatus.loggingOut) {
      // External revocation / sign-out without user pressing logout.
      add(const AuthSessionExpiredDetected(
        reason: 'Your session ended. Sign in again to continue syncing.',
      ));
    }
  }

  AuthStatus get _baseFlowStatus {
    final s = state.status;
    if (s == AuthStatus.sessionExpired) return AuthStatus.sessionExpired;
    return AuthStatus.guest;
  }

  Future<void> _onGoogleSignInRequested(
    GoogleSignInRequested event,
    Emitter<AuthState> emit,
  ) async {
    final prev = _baseFlowStatus;
    emit(AuthLoading(previousStatus: prev));
    final result = await authRepository.signInWithGoogle();
    result.fold(
      (failure) {
        logger.e('Google sign-in failed: ${failure.message}');
        emit(AuthFailure(message: failure.message, previousStatus: prev));
      },
      (_) {
        logger.i('Google OAuth browser flow launched');
        // Stay in guest/expired until the deep-link callback triggers signedIn.
        if (prev == AuthStatus.sessionExpired) {
          emit(const AuthSessionExpired());
        } else {
          emit(const AuthGuest());
        }
      },
    );
  }

  void _onDisplayNameLocallyUpdated(
    DisplayNameLocallyUpdated event,
    Emitter<AuthState> emit,
  ) {
    final current = state;
    if (current is AuthSuccess) {
      emit(
        AuthSuccess(
          user: current.user.copyWith(displayName: event.displayName),
          isNewUser: false,
          isOfflineCached: current.isOfflineCached,
        ),
      );
    }
  }

  Future<void> _onSessionCheck(
    SessionCheckRequested event,
    Emitter<AuthState> emit,
  ) async {
    if (state is! AuthInitial) {
      emit(AuthLoading(previousStatus: state.status));
    }

    final result = await authRepository.checkSession();

    result.fold(
      (failure) {
        logger.i('No active session — initializing app in Guest mode');
        emit(const AuthGuest());
      },
      (user) {
        final isOffline = authRepository.isOfflineCachedSession;
        logger.i(
          'Session restored for user ${user.id} (offlineCached: $isOffline)',
        );
        emit(
          AuthSuccess(
            user: user,
            isNewUser: false,
            isOfflineCached: isOffline,
          ),
        );
      },
    );
  }

  Future<void> _onExternalSignedIn(
    AuthExternalSignedInDetected event,
    Emitter<AuthState> emit,
  ) async {
    // Avoid racing with an active OTP verification that is already completing.
    if (state is AuthVerifying || state.isAuthenticated) return;

    final result = await authRepository.checkSession();
    result.fold(
      (failure) {
        logger.w('External sign-in check failed: ${failure.message}');
      },
      (user) {
        final isNew = (user.displayName == null || user.displayName!.trim().isEmpty);
        logger.i('External sign-in completed for user ${user.id}');
        emit(AuthSuccess(user: user, isNewUser: isNew));
      },
    );
  }

  Future<void> _onRevalidateSession(
    AuthRevalidateSessionRequested event,
    Emitter<AuthState> emit,
  ) async {
    final current = state;
    if (_isRevalidating || current is! AuthSuccess || !current.isOfflineCached) {
      return;
    }
    _isRevalidating = true;
    try {
      final result = await authRepository.checkSession();
      result.fold(
        (failure) {
          logger.w('Offline-cached session failed online revalidation');
          emit(
            AuthSessionExpired(
              previousUserId: current.user.id,
              message:
                  'Your session expired while offline. Sign in again to sync your progress.',
            ),
          );
        },
        (user) {
          emit(AuthSuccess(user: user, isNewUser: false, isOfflineCached: false));
        },
      );
    } finally {
      _isRevalidating = false;
    }
  }

  void _onSessionExpiredDetected(
    AuthSessionExpiredDetected event,
    Emitter<AuthState> emit,
  ) {
    // Only transition from an authenticated state (never hijack guest mode).
    if (!state.isAuthenticated) return;
    final previousId = state.currentUser?.id;
    logger.w('Session expired detected for user $previousId');
    emit(
      AuthSessionExpired(
        previousUserId: previousId,
        message: event.reason ??
            'Your session has expired. Please sign in again to keep syncing.',
      ),
    );
  }

  Future<void> _onContinueAsGuest(
    ContinueAsGuestRequested event,
    Emitter<AuthState> emit,
  ) async {
    if (state is AuthSessionExpired) {
      final prevId = (state as AuthSessionExpired).previousUserId;
      await authRepository.logout();
      emit(AuthLoggedOut(previousUserId: prevId));
      return;
    }
    emit(const AuthGuest());
  }

  void _onFlowReset(
    AuthFlowResetRequested event,
    Emitter<AuthState> emit,
  ) {
    if (state.isAuthenticated ||
        state is AuthGuest ||
        state is AuthSessionExpired ||
        state is AuthInitial) {
      return;
    }
    if (state.status == AuthStatus.sessionExpired) {
      emit(const AuthSessionExpired());
    } else {
      emit(const AuthGuest());
    }
  }

  Future<void> _onPhoneSubmitted(
    PhoneSubmitted event,
    Emitter<AuthState> emit,
  ) async {
    final prev = _baseFlowStatus;
    emit(AuthLoading(previousStatus: prev));

    final result = await authRepository.sendOtp(event.phone);

    result.fold(
      (failure) {
        logger.e('Failed to send OTP: ${failure.message}');
        emit(AuthFailure(message: failure.message, previousStatus: prev));
      },
      (_) {
        logger.i('SMS OTP sent');
        emit(AuthCodeSent(phone: event.phone, previousStatus: prev));
      },
    );
  }

  Future<void> _onOtpSubmitted(
    OtpSubmitted event,
    Emitter<AuthState> emit,
  ) async {
    final prev = _baseFlowStatus;
    emit(AuthVerifying(previousStatus: prev));

    final result = await authRepository.verifyOtp(event.phone, event.otp);

    result.fold(
      (failure) {
        logger.e('OTP verification failed: ${failure.message}');
        emit(
          AuthFailure(
            message: failure.message,
            previousPhone: event.phone,
            previousStatus: prev,
          ),
        );
      },
      (data) {
        final (user, isNewUser) = data;
        logger.i('OTP verified. New user: $isNewUser');
        emit(AuthSuccess(user: user, isNewUser: isNewUser));
      },
    );
  }

  Future<void> _onResendOtp(
    ResendOtpRequested event,
    Emitter<AuthState> emit,
  ) async {
    final prev = _baseFlowStatus;
    emit(AuthLoading(previousStatus: prev));

    final result = await authRepository.sendOtp(event.phone);

    result.fold(
      (failure) {
        logger.e('Failed to resend OTP: ${failure.message}');
        emit(
          AuthFailure(
            message: failure.message,
            previousPhone: event.phone,
            previousStatus: prev,
          ),
        );
      },
      (_) {
        logger.i('SMS OTP resent');
        emit(AuthCodeSent(phone: event.phone, previousStatus: prev));
      },
    );
  }

  Future<void> _onLogout(LogoutRequested event, Emitter<AuthState> emit) async {
    final previousUserId = state.currentUser?.id;
    emit(const AuthLoggingOut());

    await authRepository.logout();

    // Clear ONLY authenticated user's cached Hive keys (preserving device
    // preferences and keeping guest scope isolated).
    await _clearAuthenticatedUserCache(previousUserId);

    logger.i('User logged out — transitioning to Guest mode');
    emit(AuthLoggedOut(previousUserId: previousUserId));
  }

  Future<void> _onDeleteAccount(
    AccountDeletionRequested event,
    Emitter<AuthState> emit,
  ) async {
    final previousUser = state.currentUser;
    emit(const AuthDeletingAccount());

    final result = await authRepository.deleteAccount();

    Failure? failure;
    result.fold(
      (f) => failure = f,
      (_) {},
    );

    if (failure != null) {
      logger.e('Account deletion failed: ${failure!.message}');
      emit(
        AuthFailure(
          message: failure!.message,
          previousStatus: previousUser != null
              ? AuthStatus.authenticated
              : AuthStatus.guest,
          preservedUser: previousUser,
        ),
      );
      return;
    }

    await _clearAuthenticatedUserCache(previousUser?.id, clearSettings: true);
    logger.i('Account deleted — transitioning to Guest mode');
    emit(AuthLoggedOut(previousUserId: previousUser?.id));
  }

  Future<void> _onEmailSignUp(
    EmailSignUpRequested event,
    Emitter<AuthState> emit,
  ) async {
    final prev = _baseFlowStatus;
    emit(AuthLoading(previousStatus: prev));

    final result = await authRepository.signUpWithEmail(
      event.email,
      event.password,
      phone: event.phone,
    );

    result.fold(
      (failure) {
        logger.e('Email sign up failed: ${failure.message}');
        emit(AuthFailure(message: failure.message, previousStatus: prev));
      },
      (data) {
        final (user, isNewUser) = data;
        logger.i('Email sign up result. New user: $isNewUser, id: ${user.id}');

        final hasLiveSession = user.id.isNotEmpty && user.email != null;

        if (hasLiveSession) {
          emit(AuthSuccess(user: user, isNewUser: isNewUser));
        } else {
          emit(
            EmailConfirmationRequired(
              email: event.email,
              previousStatus: prev,
            ),
          );
        }
      },
    );
  }

  Future<void> _onEmailSignIn(
    EmailSignInRequested event,
    Emitter<AuthState> emit,
  ) async {
    final prev = _baseFlowStatus;
    emit(AuthLoading(previousStatus: prev));

    final result = await authRepository.signInWithEmail(
      event.email,
      event.password,
    );

    result.fold(
      (failure) {
        logger.e('Email sign in failed: ${failure.message}');
        emit(AuthFailure(message: failure.message, previousStatus: prev));
      },
      (data) {
        final (user, isNewUser) = data;
        logger.i('Email sign in successful. New user: $isNewUser');
        emit(AuthSuccess(user: user, isNewUser: isNewUser));
      },
    );
  }

  Future<void> _onEmailOtpRequested(
    EmailOtpRequested event,
    Emitter<AuthState> emit,
  ) async {
    final prev = _baseFlowStatus;
    emit(AuthLoading(previousStatus: prev));

    final result = await authRepository.sendEmailOtp(event.email);

    result.fold(
      (failure) {
        logger.e('Failed to send Email OTP: ${failure.message}');
        emit(AuthFailure(message: failure.message, previousStatus: prev));
      },
      (_) {
        logger.i('Email OTP sent');
        emit(
          AuthCodeSent(
            phone: event.email,
            isEmail: true,
            previousStatus: prev,
          ),
        );
      },
    );
  }

  Future<void> _onEmailOtpSubmitted(
    EmailOtpSubmitted event,
    Emitter<AuthState> emit,
  ) async {
    final prev = _baseFlowStatus;
    emit(AuthVerifying(previousStatus: prev));

    final result = await authRepository.verifyEmailOtp(event.email, event.otp);

    result.fold(
      (failure) {
        logger.e('Email OTP verification failed: ${failure.message}');
        emit(
          AuthFailure(
            message: failure.message,
            previousPhone: event.email,
            previousStatus: prev,
          ),
        );
      },
      (data) {
        final (user, isNewUser) = data;
        logger.i('Email OTP verified. New user: $isNewUser');
        emit(AuthSuccess(user: user, isNewUser: isNewUser));
      },
    );
  }

  Future<void> _onResendEmailOtp(
    ResendEmailOtpRequested event,
    Emitter<AuthState> emit,
  ) async {
    final prev = _baseFlowStatus;
    emit(AuthLoading(previousStatus: prev));

    final result = await authRepository.sendEmailOtp(event.email);

    result.fold(
      (failure) {
        logger.e('Failed to resend Email OTP: ${failure.message}');
        emit(
          AuthFailure(
            message: failure.message,
            previousPhone: event.email,
            previousStatus: prev,
          ),
        );
      },
      (_) {
        logger.i('Email OTP resent');
        emit(
          AuthCodeSent(
            phone: event.email,
            isEmail: true,
            previousStatus: prev,
          ),
        );
      },
    );
  }

  /// Clear authenticated user's local Hive cache without destroying device
  /// preferences (teleprompter, camera, reminders, intro-tour flag) or
  /// leaking any previous user's progress/scripts to the next session.
  Future<void> _clearAuthenticatedUserCache(
    String? userId, {
    bool clearSettings = false,
  }) async {
    try {
      const guestPrefix = '${AppConstants.guestScopeId}_';
      final userBoxes = [
        AppConstants.progressBox,
        AppConstants.scriptsBox,
        AppConstants.contentScriptsBox,
        AppConstants.offlineQueueBox,
      ];

      for (final boxName in userBoxes) {
        if (!Hive.isBoxOpen(boxName)) continue;
        final box = Hive.box(boxName);
        final keysToDelete = box.keys.where((k) {
          final keyStr = k.toString();
          // Preserve guest-scoped keys if any; wipe authenticated user's keys
          // and any legacy unscoped keys so Account B never inherits Account A's data.
          if (keyStr.startsWith(guestPrefix)) return false;
          if (userId != null && keyStr.startsWith('${userId}_')) return true;
          return true;
        }).toList();
        if (keysToDelete.isNotEmpty) {
          await box.deleteAll(keysToDelete);
        }
      }

      if (clearSettings && Hive.isBoxOpen(AppConstants.settingsBox)) {
        final settingsBox = Hive.box(AppConstants.settingsBox);
        final hasSeenIntro =
            settingsBox.get(AppConstants.hasSeenIntroOnboardingKey);
        await settingsBox.clear();
        if (hasSeenIntro != null) {
          await settingsBox.put(
            AppConstants.hasSeenIntroOnboardingKey,
            hasSeenIntro,
          );
        }
      }

      logger.i('Cleared authenticated user Hive cache');
    } catch (e) {
      logger.e('Error clearing authenticated user cache: $e');
    }
  }

  @override
  Future<void> close() async {
    await _authChangeSub?.cancel();
    return super.close();
  }
}
