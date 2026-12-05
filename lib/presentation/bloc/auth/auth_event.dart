import 'package:equatable/equatable.dart';

/// Auth BLoC Events
abstract class AuthEvent extends Equatable {
  const AuthEvent();

  @override
  List<Object?> get props => [];
}

/// Submit phone number for OTP
class PhoneSubmitted extends AuthEvent {
  final String phone;

  const PhoneSubmitted(this.phone);

  @override
  List<Object?> get props => [phone];
}

/// Submit OTP code for verification
class OtpSubmitted extends AuthEvent {
  final String phone;
  final String otp;

  const OtpSubmitted({required this.phone, required this.otp});

  @override
  List<Object?> get props => [phone, otp];
}

/// Request to resend OTP
class ResendOtpRequested extends AuthEvent {
  final String phone;

  const ResendOtpRequested(this.phone);

  @override
  List<Object?> get props => [phone];
}

/// Check existing encrypted session on app start.
/// Restores [AuthSuccess] if valid, or enters [AuthGuest] if none exists.
class SessionCheckRequested extends AuthEvent {
  const SessionCheckRequested();
}

/// Quietly revalidate an offline-cached session when connectivity returns.
class AuthRevalidateSessionRequested extends AuthEvent {
  const AuthRevalidateSessionRequested();
}

/// Dispatched when a protected API receives an unrecoverable HTTP 401.
class AuthSessionExpiredDetected extends AuthEvent {
  final String? reason;

  const AuthSessionExpiredDetected({this.reason});

  @override
  List<Object?> get props => [reason];
}

/// Transition cleanly from [AuthSessionExpired] (or transient auth prompt) to [AuthGuest].
class ContinueAsGuestRequested extends AuthEvent {
  const ContinueAsGuestRequested();
}

/// Reset transient auth-form state (e.g., when contextual login sheet is dismissed).
class AuthFlowResetRequested extends AuthEvent {
  const AuthFlowResetRequested();
}

/// Dispatched internally when Supabase `onAuthStateChange` reports an external
/// sign-in (such as a Google OAuth deep-link callback).
class AuthExternalSignedInDetected extends AuthEvent {
  const AuthExternalSignedInDetected();
}

/// Request logout (returns user to Guest mode).
class LogoutRequested extends AuthEvent {
  const LogoutRequested();
}

/// Request account deletion (returns user to Guest mode on success).
class AccountDeletionRequested extends AuthEvent {
  const AccountDeletionRequested();
}

/// Sign up with email and password
class EmailSignUpRequested extends AuthEvent {
  final String email;
  final String password;
  final String? phone;

  const EmailSignUpRequested({
    required this.email,
    required this.password,
    this.phone,
  });

  @override
  List<Object?> get props => [email, password, phone];
}

/// Sign in with email and password
class EmailSignInRequested extends AuthEvent {
  final String email;
  final String password;

  const EmailSignInRequested({required this.email, required this.password});

  @override
  List<Object?> get props => [email, password];
}

/// Request OTP code sent to email
class EmailOtpRequested extends AuthEvent {
  final String email;

  const EmailOtpRequested(this.email);

  @override
  List<Object?> get props => [email];
}

/// Submit email OTP code for verification
class EmailOtpSubmitted extends AuthEvent {
  final String email;
  final String otp;

  const EmailOtpSubmitted({required this.email, required this.otp});

  @override
  List<Object?> get props => [email, otp];
}

/// Request to resend email OTP
class ResendEmailOtpRequested extends AuthEvent {
  final String email;

  const ResendEmailOtpRequested(this.email);

  @override
  List<Object?> get props => [email];
}

/// Update display name in current authenticated state without re-triggering AuthLoading
class DisplayNameLocallyUpdated extends AuthEvent {
  final String displayName;

  const DisplayNameLocallyUpdated(this.displayName);

  @override
  List<Object?> get props => [displayName];
}

/// Request Google OAuth sign-in (controlled by `enable_google_auth` in app_config)
class GoogleSignInRequested extends AuthEvent {
  const GoogleSignInRequested();
}
