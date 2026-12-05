/// Top-level authentication lifecycle state for Guest-First architecture.
enum AuthStatus {
  /// App is starting up and checking whether an encrypted session exists.
  initializing,

  /// No active authenticated user. All public/local features are available.
  guest,

  /// A user session is active (online verified or offline cached pending check).
  authenticated,

  /// Previously authenticated session expired and refresh failed.
  /// Must NOT crash or destroy in-flight UI; user can re-auth or continue as guest.
  sessionExpired,

  /// Logout or account deletion is currently in progress.
  loggingOut,
}
