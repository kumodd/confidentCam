import 'package:equatable/equatable.dart';

import '../../../core/auth/auth_status.dart';
import '../../../core/constants/app_constants.dart';
import '../../../domain/entities/user.dart';

/// Auth BLoC States — backed by the 5-state Guest-First [AuthStatus] model:
/// `initializing`, `guest`, `authenticated`, `sessionExpired`, `loggingOut`.
abstract class AuthState extends Equatable {
  const AuthState();

  /// Canonical top-level lifecycle status.
  AuthStatus get status;

  /// Active authenticated user, or `null` when in Guest / Expired / Initializing.
  User? get currentUser => null;

  /// True only when a user is actively signed in.
  bool get isAuthenticated =>
      status == AuthStatus.authenticated && currentUser != null;

  /// True when the app is running in Guest mode.
  bool get isGuest => status == AuthStatus.guest;

  /// True when a previously valid session expired and requires re-authentication.
  bool get isSessionExpired => status == AuthStatus.sessionExpired;

  /// Active local storage scope (`user.id` when signed in, `'guest'` otherwise).
  String get activeScopeId => currentUser?.id ?? AppConstants.guestScopeId;

  @override
  List<Object?> get props => [status];
}

/// Initial state while restoring any persisted encrypted session on cold start.
class AuthInitial extends AuthState {
  const AuthInitial();

  @override
  AuthStatus get status => AuthStatus.initializing;
}

/// Active Guest session — all public/local features available without login.
class AuthGuest extends AuthState {
  const AuthGuest();

  @override
  AuthStatus get status => AuthStatus.guest;
}

/// Explicit post-logout / post-deletion transition back into Guest mode.
///
/// Extends [AuthGuest] so every guest-aware screen treats it identically as
/// Guest mode while app-level listeners can distinguish an explicit logout
/// to reset user-scoped BLoCs and switch storage scope back to `guest`.
class AuthLoggedOut extends AuthGuest {
  final String? previousUserId;

  const AuthLoggedOut({this.previousUserId});

  @override
  List<Object?> get props => [status, previousUserId];
}

/// Logout is in progress (revoking session & clearing user caches).
class AuthLoggingOut extends AuthState {
  const AuthLoggingOut();

  @override
  AuthStatus get status => AuthStatus.loggingOut;
}

/// Account deletion is in progress.
class AuthDeletingAccount extends AuthState {
  const AuthDeletingAccount();

  @override
  AuthStatus get status => AuthStatus.loggingOut;
}

/// Previously authenticated session expired and token refresh failed.
/// Keeps the user on their current screen without crashing or losing drafts.
class AuthSessionExpired extends AuthState {
  final String message;
  final String? previousUserId;

  const AuthSessionExpired({
    this.message = 'Your session has expired. Sign in again to keep syncing.',
    this.previousUserId,
  });

  @override
  AuthStatus get status => AuthStatus.sessionExpired;

  @override
  List<Object?> get props => [status, message, previousUserId];
}

/// Authentication successful — user is signed in.
class AuthSuccess extends AuthState {
  final User user;
  final bool isNewUser;

  /// True when the session was restored offline from local cache and should be
  /// revalidated once connectivity returns.
  final bool isOfflineCached;

  const AuthSuccess({
    required this.user,
    required this.isNewUser,
    this.isOfflineCached = false,
  });

  @override
  AuthStatus get status => AuthStatus.authenticated;

  @override
  User get currentUser => user;

  @override
  List<Object?> get props => [status, user, isNewUser, isOfflineCached];
}

/// Transient loading state during an interactive auth action (OTP send, OAuth, etc.).
/// Preserves [previousStatus] so the underlying Guest/Dashboard UI stays mounted.
class AuthLoading extends AuthState {
  final AuthStatus previousStatus;

  const AuthLoading({this.previousStatus = AuthStatus.guest});

  @override
  AuthStatus get status => previousStatus;

  @override
  List<Object?> get props => [previousStatus];
}

/// OTP has been sent to phone or email.
class AuthCodeSent extends AuthState {
  final String phone;
  final bool isEmail;
  final AuthStatus previousStatus;

  const AuthCodeSent({
    required this.phone,
    this.isEmail = false,
    this.previousStatus = AuthStatus.guest,
  });

  @override
  AuthStatus get status => previousStatus;

  @override
  List<Object?> get props => [phone, isEmail, previousStatus];
}

/// Verifying OTP code.
class AuthVerifying extends AuthState {
  final AuthStatus previousStatus;

  const AuthVerifying({this.previousStatus = AuthStatus.guest});

  @override
  AuthStatus get status => previousStatus;

  @override
  List<Object?> get props => [previousStatus];
}

/// Interactive authentication attempt failed (wrong OTP, network error, etc.).
class AuthFailure extends AuthState {
  final String message;
  final int? attemptsRemaining;
  final String? previousPhone;
  final AuthStatus previousStatus;
  final User? preservedUser;

  const AuthFailure({
    required this.message,
    this.attemptsRemaining,
    this.previousPhone,
    this.previousStatus = AuthStatus.guest,
    this.preservedUser,
  });

  @override
  AuthStatus get status => previousStatus;

  @override
  User? get currentUser =>
      previousStatus == AuthStatus.authenticated ? preservedUser : null;

  @override
  List<Object?> get props => [
        message,
        attemptsRemaining,
        previousPhone,
        previousStatus,
        preservedUser,
      ];
}

/// User needs to confirm their email before proceeding.
class EmailConfirmationRequired extends AuthState {
  final String email;
  final AuthStatus previousStatus;

  const EmailConfirmationRequired({
    required this.email,
    this.previousStatus = AuthStatus.guest,
  });

  @override
  AuthStatus get status => previousStatus;

  @override
  List<Object?> get props => [email, previousStatus];
}
