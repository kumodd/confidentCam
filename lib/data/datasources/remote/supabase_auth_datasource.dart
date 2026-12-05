import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';
import '../../../core/config/remote_config_service.dart';
import '../../../core/error/exceptions.dart' as app;
import '../../../core/utils/logger.dart';

/// Remote data source for authentication using Supabase.
abstract class SupabaseAuthDataSource {
  /// Send OTP to phone number.
  Future<void> sendOtp(String phone);

  /// Verify OTP code.
  /// Returns (user data, isNewUser).
  Future<(Map<String, dynamic>, bool)> verifyOtp(String phone, String otp);

  /// Send OTP to email address.
  Future<void> sendEmailOtp(String email);

  /// Verify email OTP code.
  /// Returns (user data, isNewUser).
  Future<(Map<String, dynamic>, bool)> verifyEmailOtp(String email, String otp);

  /// Sign up with email and password.
  Future<(Map<String, dynamic>, bool)> signUpWithEmail(
    String email,
    String password, {
    String? phone,
  });

  /// Sign in with email and password.
  Future<(Map<String, dynamic>, bool)> signInWithEmail(
    String email,
    String password,
  );

  /// Sign in with Google OAuth via Supabase.
  Future<void> signInWithGoogle();

  /// Get current session user.
  Future<Map<String, dynamic>?> getCurrentUser();

  /// Logout.
  Future<void> logout();

  /// Delete account.
  Future<void> deleteAccount();

  /// Get current user ID.
  String? get currentUserId;
}

class SupabaseAuthDataSourceImpl implements SupabaseAuthDataSource {
  final SupabaseClient client;
  final RemoteConfigService? remoteConfig;

  SupabaseAuthDataSourceImpl({
    required this.client,
    this.remoteConfig,
  });

  Duration get _apiTimeout => remoteConfig?.apiTimeout ?? AppConfig.apiTimeout;

  /// Determines whether a verified auth user should be treated as a new user.
  ///
  /// Because `on_auth_user_created` (`handle_new_user()`) already creates the
  /// `public.users` row during `signInWithOtp`, checking only
  /// `existingUser == null` or `user.createdAt == user.updatedAt` misses new
  /// users once OTP confirmation updates `auth.users.updated_at`.
  static bool detectIsNewUser({
    required String? authCreatedAt,
    required Map<String, dynamic>? existingUser,
    DateTime? now,
  }) {
    if (existingUser == null) return true;
    final displayName = existingUser['display_name']?.toString().trim() ?? '';
    if (displayName.isNotEmpty) return false;
    final created = authCreatedAt != null ? DateTime.tryParse(authCreatedAt) : null;
    if (created == null) return false;
    final reference = (now ?? DateTime.now()).toUtc();
    return reference.difference(created.toUtc()).abs() <=
        const Duration(minutes: 10);
  }

  @override
  Future<void> sendOtp(String phone) async {
    try {
      logger.i('Sending OTP to $phone');
      await client.auth.signInWithOtp(phone: phone).timeout(_apiTimeout);
      logger.i('OTP sent successfully');
    } on AuthException catch (e) {
      logger.e('Auth error sending OTP', e);
      throw app.AuthException(
        message: e.message,
        code: e.statusCode,
        originalError: e,
      );
    } catch (e) {
      logger.e('Error sending OTP', e);
      throw app.ServerException(
        message: 'Failed to send verification code',
        originalError: e,
      );
    }
  }

  @override
  Future<(Map<String, dynamic>, bool)> verifyOtp(
    String phone,
    String otp,
  ) async {
    try {
      logger.i('Verifying OTP for $phone');
      final response = await client.auth.verifyOTP(
        phone: phone,
        token: otp,
        type: OtpType.sms,
      ).timeout(_apiTimeout);

      if (response.user == null) {
        throw const app.AuthException(
          message: 'Verification failed',
          code: 'auth/verification-failed',
        );
      }

      final user = response.user!;

      // Check if user exists in users table (usually created by handle_new_user trigger)
      final existingUser = await client
          .from('users')
          .select()
          .eq('id', user.id)
          .maybeSingle()
          .timeout(_apiTimeout);

      final isNewUser = detectIsNewUser(
        authCreatedAt: user.createdAt,
        existingUser: existingUser,
      );
      logger.i('OTP verified. New user: $isNewUser');

      if (existingUser == null) {
        logger.i('Creating new user record');
        final userData = {
          'id': user.id,
          'phone': phone,
          'created_at': DateTime.now().toIso8601String(),
        };
        await client
            .from('users')
            .upsert(userData, onConflict: 'id')
            .timeout(_apiTimeout);

        try {
          await client
              .from('user_progress')
              .upsert({'user_id': user.id}, onConflict: 'user_id')
              .timeout(_apiTimeout);
        } catch (e) {
          logger.w('user_progress upsert notice: $e');
        }

        return (userData, true);
      }

      return (existingUser, isNewUser);
    } on AuthException catch (e) {
      logger.e('Auth error verifying OTP', e);
      if (e.message.toLowerCase().contains('expired')) {
        throw const app.AuthException(
          message: 'Code expired. Please request a new one.',
          code: 'auth/otp-expired',
        );
      }
      throw app.AuthException(
        message: e.message,
        code: e.statusCode,
        originalError: e,
      );
    } on app.AuthException {
      rethrow;
    } catch (e) {
      logger.e('Error verifying OTP', e);
      throw app.ServerException(
        message: 'Verification failed',
        originalError: e,
      );
    }
  }

  @override
  Future<void> sendEmailOtp(String email) async {
    try {
      logger.i('Sending Email OTP to $email');
      await client.auth
          .signInWithOtp(email: email, shouldCreateUser: true)
          .timeout(_apiTimeout);
      logger.i('Email OTP sent successfully to $email');
    } on AuthException catch (e) {
      logger.e('Auth error sending Email OTP', e);
      throw app.AuthException(
        message: e.message,
        code: e.statusCode,
        originalError: e,
      );
    } catch (e) {
      logger.e('Error sending Email OTP', e);
      throw app.ServerException(
        message: 'Failed to send verification code to email',
        originalError: e,
      );
    }
  }

  @override
  Future<(Map<String, dynamic>, bool)> verifyEmailOtp(
    String email,
    String otp,
  ) async {
    try {
      logger.i('Verifying Email OTP for $email');
      // Single verifyOTP call with OtpType.email (handles both new and existing
      // users created via signInWithOtp without burning 3 rate-limit attempts).
      final response = await client.auth
          .verifyOTP(email: email, token: otp, type: OtpType.email)
          .timeout(_apiTimeout);

      if (response.user == null) {
        throw const app.AuthException(
          message: 'Verification failed',
          code: 'auth/verification-failed',
        );
      }

      final user = response.user!;

      final existingUser = await client
          .from('users')
          .select()
          .eq('id', user.id)
          .maybeSingle()
          .timeout(_apiTimeout);

      final isNewUser = detectIsNewUser(
        authCreatedAt: user.createdAt,
        existingUser: existingUser,
      );
      logger.i('Email OTP verified for ${user.id}. New user: $isNewUser');

      if (existingUser != null) {
        return (existingUser, isNewUser);
      }

      logger.i('Creating user record for verified email user');
      final userData = {
        'id': user.id,
        'email': email,
        'created_at': DateTime.now().toIso8601String(),
      };
      await client
          .from('users')
          .upsert(userData, onConflict: 'id')
          .timeout(_apiTimeout);
      try {
        await client
            .from('user_progress')
            .upsert({'user_id': user.id}, onConflict: 'user_id')
            .timeout(_apiTimeout);
      } catch (e) {
        logger.w('user_progress upsert notice: $e');
      }

      return (userData, true);
    } on AuthException catch (e) {
      logger.e('Auth error verifying Email OTP', e);
      if (e.message.toLowerCase().contains('expired')) {
        throw const app.AuthException(
          message: 'Code expired. Please request a new one.',
          code: 'auth/otp-expired',
        );
      }
      throw app.AuthException(
        message: e.message,
        code: e.statusCode,
        originalError: e,
      );
    } on app.AuthException {
      rethrow;
    } catch (e) {
      logger.e('Error verifying Email OTP', e);
      throw app.ServerException(
        message: 'Verification failed',
        originalError: e,
      );
    }
  }

  @override
  Future<Map<String, dynamic>?> getCurrentUser() async {
    try {
      var session = client.auth.currentSession;
      if (session == null) return null;

      if (session.isExpired) {
        try {
          final refreshed =
              await client.auth.refreshSession().timeout(_apiTimeout);
          session = refreshed.session;
        } catch (e) {
          logger.w('Session refresh failed: $e');
          return null;
        }
        if (session == null) return null;
      }

      final userId = session.user.id;
      final user = await client
          .from('users')
          .select()
          .eq('id', userId)
          .maybeSingle()
          .timeout(_apiTimeout);

      return user;
    } catch (e) {
      logger.e('Error getting current user', e);
      return null;
    }
  }

  @override
  Future<void> logout() async {
    try {
      logger.i('Logging out');
      await client.auth.signOut();
      logger.i('Logged out successfully');
    } catch (e) {
      logger.e('Error logging out', e);
      throw app.ServerException(message: 'Failed to logout', originalError: e);
    }
  }

  @override
  Future<void> deleteAccount() async {
    try {
      final session = client.auth.currentSession;
      if (session == null) {
        throw const app.AuthException(
          message: 'No user logged in',
          code: 'auth/no-user',
        );
      }

      logger.i('Deleting account for user ${session.user.id}');

      // Call the Edge Function to delete account (requires admin privileges)
      final response = await client.functions.invoke(
        'delete_account',
        headers: {'Authorization': 'Bearer ${session.accessToken}'},
      );

      if (response.status != 200) {
        final error = response.data?['error'] ?? 'Unknown error';
        logger.e('Edge function error: $error');
        throw app.ServerException(
          message: error.toString(),
          code: response.status.toString(),
        );
      }

      // Sign out locally after successful deletion
      await client.auth.signOut();

      logger.i('Account deleted successfully');
    } on app.AuthException {
      rethrow;
    } on app.ServerException {
      rethrow;
    } catch (e) {
      logger.e('Error deleting account', e);
      throw app.ServerException(
        message: 'Failed to delete account',
        originalError: e,
      );
    }
  }

  @override
  Future<(Map<String, dynamic>, bool)> signUpWithEmail(
    String email,
    String password, {
    String? phone,
  }) async {
    try {
      logger.i('📧 Starting email signup for: $email');
      if (phone != null) {
        logger.d('Phone provided: $phone');
      }
      logger.d('Calling Supabase auth.signUp...');

      final response = await client.auth.signUp(
        email: email,
        password: password,
      );

      logger.d('Supabase auth.signUp response received');

      if (response.user == null) {
        logger.e('❌ Email signup failed - no user in response');
        throw const app.AuthException(
          message: 'Sign up failed',
          code: 'auth/signup-failed',
        );
      }

      final user = response.user!;
      logger.i('✅ Auth user created successfully: ${user.id}');
      logger.d(
        'User email: ${user.email}, Confirmed: ${user.emailConfirmedAt != null}',
      );

      // Check if session exists (for immediate login without email confirmation)
      final session = response.session;

      if (session != null) {
        // User is logged in, create user record via edge function
        logger.d('Session exists, creating user record via edge function...');

        try {
          final edgeResponse = await client.functions.invoke(
            'create_user_record',
            headers: {'Authorization': 'Bearer ${session.accessToken}'},
            body: {'email': email, 'phone': phone},
          );

          if (edgeResponse.status == 200) {
            final data = edgeResponse.data as Map<String, dynamic>;
            logger.i('✅ User record created via edge function');
            return (
              data['user'] as Map<String, dynamic>,
              data['isNew'] as bool,
            );
          } else {
            logger.w('⚠️ Edge function returned ${edgeResponse.status}');
            // Fall through to try polling
          }
        } catch (e) {
          logger.w('⚠️ Edge function failed: $e, trying polling...');
        }
      }

      // Fallback: Wait for database trigger or try polling (reduced to 3 attempts)
      logger.d('Checking for user record...');
      Map<String, dynamic>? userData;

      for (int i = 0; i < 3; i++) {
        await Future.delayed(const Duration(milliseconds: 300));
        logger.d('Checking for user record (attempt ${i + 1}/3)...');

        try {
          userData =
              await client
                  .from('users')
                  .select()
                  .eq('id', user.id)
                  .maybeSingle();

          if (userData != null) {
            logger.i('✅ User record found in database');
            break;
          }
        } catch (e) {
          logger.d('Check error (will retry): $e');
        }
      }

      // If no user record, return minimal data for email confirmation flow
      // The user record will be created when they verify email and sign in
      if (userData == null) {
        logger.i('📧 No user record yet - will be created on first sign in');
        userData = {
          'id': user.id,
          'email': email,
          'phone': phone,
          'created_at': DateTime.now().toIso8601String(),
        };
      }

      logger.i('📧 Email signup completed successfully');
      return (userData, true);
    } on AuthException catch (e) {
      logger.e('❌ Supabase Auth error during email signup', e);
      logger.e('Error code: ${e.statusCode}, Message: ${e.message}');
      throw app.AuthException(
        message: e.message,
        code: e.statusCode,
        originalError: e,
      );
    } catch (e) {
      logger.e('❌ Unexpected error during email signup', e);
      throw app.ServerException(
        message: 'Failed to create account',
        originalError: e,
      );
    }
  }

  @override
  Future<(Map<String, dynamic>, bool)> signInWithEmail(
    String email,
    String password,
  ) async {
    try {
      logger.i('🔐 Starting email signin for: $email');
      logger.d('Calling Supabase auth.signInWithPassword...');

      final response = await client.auth.signInWithPassword(
        email: email,
        password: password,
      ).timeout(_apiTimeout);

      logger.d('Supabase auth.signInWithPassword response received');

      if (response.user == null) {
        logger.e('❌ Email signin failed - no user in response');
        throw const app.AuthException(
          message: 'Sign in failed',
          code: 'auth/signin-failed',
        );
      }

      final user = response.user!;
      logger.i('✅ Auth signin successful: ${user.id}');
      logger.d(
        'Session created, access token present: ${response.session?.accessToken != null}',
      );

      // Get user from database
      logger.d('Fetching user record from database...');
      final existingUser = await client
          .from('users')
          .select()
          .eq('id', user.id)
          .maybeSingle()
          .timeout(_apiTimeout);

      if (existingUser != null) {
        logger.i('✅ User record found in database');
        logger.d('User data: $existingUser');
        return (existingUser, false);
      }

      // User exists in auth but not in database - upsert record safely
      logger.w('⚠️ User exists in auth but not in database - creating record');
      final userData = {
        'id': user.id,
        'email': email,
        'created_at': DateTime.now().toIso8601String(),
      };

      logger.d('Upserting user record...');
      await client
          .from('users')
          .upsert(userData, onConflict: 'id')
          .timeout(_apiTimeout);

      try {
        logger.d('Upserting user_progress record...');
        await client
            .from('user_progress')
            .upsert({'user_id': user.id}, onConflict: 'user_id')
            .timeout(_apiTimeout);
      } catch (e) {
        logger.w('user_progress upsert notice: $e');
      }

      logger.i('✅ User and progress records created');
      logger.i('🔐 Email signin completed successfully');
      return (userData, true);
    } on AuthException catch (e) {
      logger.e('❌ Supabase Auth error during email signin', e);
      logger.e('Error code: ${e.statusCode}, Message: ${e.message}');

      String message = e.message;
      if (message.contains('Invalid login credentials')) {
        logger.d('Translating error message to user-friendly version');
        message = 'Invalid email or password';
      } else if (message.contains('Email not confirmed')) {
        logger.d('User email not confirmed yet');
        message = 'Please verify your email before signing in';
      }

      throw app.AuthException(
        message: message,
        code: e.statusCode,
        originalError: e,
      );
    } catch (e) {
      logger.e('❌ Unexpected error during email signin', e);
      throw app.ServerException(message: 'Failed to sign in', originalError: e);
    }
  }

  @override
  Future<void> signInWithGoogle() async {
    try {
      logger.i('Starting Google OAuth sign-in');
      final launched = await client.auth
          .signInWithOAuth(
            OAuthProvider.google,
            redirectTo: 'io.confidentcam.app://login-callback',
            authScreenLaunchMode: LaunchMode.externalApplication,
          )
          .timeout(_apiTimeout);
      if (!launched) {
        throw const app.AuthException(
          message: 'Could not launch Google Sign-In',
          code: 'auth/google-launch-failed',
        );
      }
    } on AuthException catch (e) {
      logger.e('Supabase Auth error during Google sign-in', e);
      throw app.AuthException(
        message: e.message,
        code: e.statusCode,
        originalError: e,
      );
    } on app.AuthException {
      rethrow;
    } catch (e) {
      logger.e('Unexpected error during Google sign-in', e);
      throw app.ServerException(
        message: 'Failed to start Google Sign-In',
        originalError: e,
      );
    }
  }

  @override
  String? get currentUserId => client.auth.currentSession?.user.id;
}
