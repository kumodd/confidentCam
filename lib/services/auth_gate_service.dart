import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../core/di/injection_container.dart';
import '../core/theme/app_theme.dart';
import '../domain/entities/user.dart';
import '../presentation/bloc/auth/auth_bloc.dart';
import '../presentation/bloc/auth/auth_event.dart';
import '../presentation/bloc/progress/progress_bloc.dart';
import '../presentation/bloc/warmup/warmup_bloc.dart';
import '../presentation/bloc/warmup/warmup_event.dart';
import '../presentation/widgets/auth/contextual_auth_sheet.dart';
import 'guest_migration_service.dart';
import 'video_storage_service.dart';

/// Identifiers for every user-specific action that requires contextual auth.
enum AuthActionId {
  generateAiScript,
  refineAiScript,
  voiceToScriptAi,
  unlock30DayChallenge,
  personalizeWarmup,
  editProfile,
  webPortalQrLogin,
  syncCloudProgress,
  reauthenticateSession,
}

/// Contextual copy displayed inside [ContextualAuthBottomSheet].
class AuthPromptSpec {
  final AuthActionId action;
  final String title;
  final String reason;
  final String badgeLabel;
  final IconData icon;

  const AuthPromptSpec({
    required this.action,
    required this.title,
    required this.reason,
    this.badgeLabel = 'FREE ACCOUNT',
    this.icon = Icons.lock_open_rounded,
  });

  factory AuthPromptSpec.generateAiScript() => const AuthPromptSpec(
        action: AuthActionId.generateAiScript,
        title: 'Sign in to generate AI scripts',
        reason:
            'Create a free account to generate personalized AI scripts and save them to your cloud library. Your form inputs will be kept.',
        badgeLabel: 'AI STUDIO',
        icon: Icons.auto_awesome_outlined,
      );

  factory AuthPromptSpec.refineAiScript() => const AuthPromptSpec(
        action: AuthActionId.refineAiScript,
        title: 'Sign in to refine with AI',
        reason:
            'Sign in to polish your hook, tone, and pacing with AI while keeping your current script intact.',
        badgeLabel: 'AI REFINE',
        icon: Icons.tune_rounded,
      );

  factory AuthPromptSpec.voiceToScriptAi() => const AuthPromptSpec(
        action: AuthActionId.voiceToScriptAi,
        title: 'Sign in for Voice-to-Script AI',
        reason:
            'Sign in to turn your spoken idea into a structured teleprompter script automatically. Your transcript will not be lost.',
        badgeLabel: 'VOICE AI',
        icon: Icons.mic_none_rounded,
      );

  factory AuthPromptSpec.unlock30DayChallenge() => const AuthPromptSpec(
        action: AuthActionId.unlock30DayChallenge,
        title: 'Sign in to unlock the 30-Day Challenge',
        reason:
            'Create a free account to generate your personalized 30-day script plan, track streaks, and sync your progress across devices.',
        badgeLabel: '30-DAY PLAN',
        icon: Icons.rocket_launch_outlined,
      );

  factory AuthPromptSpec.personalizeWarmup() => const AuthPromptSpec(
        action: AuthActionId.personalizeWarmup,
        title: 'Sign in for personalized warmups',
        reason:
            'Sign in to get AI-tailored warmup scripts based on your goals and preferred speaking language.',
        badgeLabel: 'PERSONALIZED',
        icon: Icons.waving_hand_outlined,
      );

  factory AuthPromptSpec.editProfile() => const AuthPromptSpec(
        action: AuthActionId.editProfile,
        title: 'Create your creator profile',
        reason:
            'Sign in to customize your display name, coaching goals, and language preferences.',
        badgeLabel: 'PROFILE',
        icon: Icons.person_outline_rounded,
      );

  factory AuthPromptSpec.webPortalQrLogin() => const AuthPromptSpec(
        action: AuthActionId.webPortalQrLogin,
        title: 'Sign in to link Web Portal',
        reason:
            'Sign in on this device first so you can securely pair with confidentcreator.app via QR code.',
        badgeLabel: 'WEB PORTAL',
        icon: Icons.qr_code_scanner_rounded,
      );

  factory AuthPromptSpec.syncCloudProgress() => const AuthPromptSpec(
        action: AuthActionId.syncCloudProgress,
        title: 'Sign in to sync your progress',
        reason:
            'Back up your warmups, custom scripts, and 30-day progress across devices with a free account.',
        badgeLabel: 'CLOUD SYNC',
        icon: Icons.cloud_done_outlined,
      );

  factory AuthPromptSpec.reauthenticateSession() => const AuthPromptSpec(
        action: AuthActionId.reauthenticateSession,
        title: 'Session expired',
        reason:
            'For your security, please sign in again to continue syncing your scripts and progress.',
        badgeLabel: 'RE-SIGN IN',
        icon: Icons.verified_user_outlined,
      );
}

/// Outcome of the pre-warmup guest personalization alert.
enum WarmupGuestPromptResult {
  signIn,
  continueAsGuest,
  cancelled,
}

/// Centralized contextual authentication gate for Guest-First UX.
///
/// Guarantees:
/// - Authenticated users execute [onAuthenticated] immediately.
/// - Guests / expired sessions see a contextual modal bottom sheet ABOVE the
///   active route so zero UI state or form input is lost.
/// - On successful login: switches storage scope, prompts explicitly before
///   importing any local guest data, refreshes user BLoCs, and automatically
///   resumes [onAuthenticated].
/// - On cancel/dismiss: resets transient auth state and leaves the user on
///   their exact previous screen intact.
class AuthGateService {
  const AuthGateService._();

  static Future<bool> requireAuthentication(
    BuildContext context, {
    required AuthPromptSpec spec,
    required FutureOr<void> Function(User user) onAuthenticated,
  }) async {
    final authBloc = context.read<AuthBloc>();
    final currentState = authBloc.state;

    // Already authenticated: run requested action immediately.
    if (currentState.isAuthenticated && currentState.currentUser != null) {
      await onAuthenticated(currentState.currentUser!);
      return true;
    }

    // Show contextual login sheet without tearing down the current screen.
    final authenticatedUser = await ContextualAuthBottomSheet.show(
      context,
      spec: spec,
    );

    if (authenticatedUser == null) {
      if (!authBloc.isClosed) {
        authBloc.add(const AuthFlowResetRequested());
      }
      return false;
    }

    if (!context.mounted) return false;

    // 1. Check if guest created local work before switching scope, and ask
    //    explicitly before associating any guest data with the signed-in account.
    await _handlePostLoginMigration(context, authenticatedUser.id);

    // 2. Switch local video storage scope strictly to the signed-in user.
    if (sl.isRegistered<VideoStorageService>()) {
      sl<VideoStorageService>().setActiveScope(authenticatedUser.id);
    }

    // 3. Refresh global user-scoped BLoCs.
    if (context.mounted) {
      try {
        context.read<ProgressBloc>().add(ProgressLoaded(authenticatedUser.id));
        context.read<WarmupBloc>().add(WarmupStatusLoaded(authenticatedUser.id));
      } catch (_) {}
    }

    if (!context.mounted) return true;

    // 4. Automatically resume the original protected action!
    await onAuthenticated(authenticatedUser);
    return true;
  }

  /// Non-blocking alert shown when a Guest user starts a warmup, informing
  /// them they can sign in for AI-personalized warmups or continue as a guest.
  static Future<WarmupGuestPromptResult> showWarmupPersonalizationAlert(
    BuildContext context,
  ) async {
    final result = await showDialog<WarmupGuestPromptResult>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.olivePillFill,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.olivePillBorder),
              ),
              child: Icon(
                Icons.auto_awesome_outlined,
                color: AppColors.primaryOlive,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Personalize Your Warmup?',
                style: AppTypography.headingMedium(fontSize: 18),
              ),
            ),
          ],
        ),
        content: Text(
          'Sign in to get AI-personalized warmup scripts matched to your goals and language — or jump straight into standard warmups as a guest.',
          style: AppTypography.body(fontSize: 14),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        actions: [
          SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ElevatedButton.icon(
                  onPressed: () => Navigator.of(ctx).pop(
                    WarmupGuestPromptResult.signIn,
                  ),
                  icon: const Icon(Icons.login_rounded, size: 18),
                  label: const Text('Sign In for Personalized Warmup'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop(
                    WarmupGuestPromptResult.continueAsGuest,
                  ),
                  child: const Text('Continue as Guest'),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return result ?? WarmupGuestPromptResult.cancelled;
  }

  /// Inspects `'guest'` storage and asks the user explicitly whether to import
  /// local guest work into their signed-in account or keep it separate.
  static Future<void> _handlePostLoginMigration(
    BuildContext context,
    String userId,
  ) async {
    if (!sl.isRegistered<GuestMigrationService>()) return;
    final migrationService = sl<GuestMigrationService>();

    final summary = await migrationService.inspectGuestData();
    if (!summary.hasAnyData || !context.mounted) return;

    final shouldImport = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Row(
          children: [
            Icon(
              Icons.cloud_upload_outlined,
              color: AppColors.primaryOlive,
              size: 24,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Import Guest Work?',
                style: AppTypography.headingMedium(fontSize: 19),
              ),
            ),
          ],
        ),
        content: Text(
          'You created ${summary.describe()} while browsing as a guest. Would you like to import this work into your account?',
          style: AppTypography.body(fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Keep Separate',
              style: AppTypography.body(color: AppColors.secondaryText),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Import to Account'),
          ),
        ],
      ),
    );

    if (shouldImport == true) {
      await migrationService.importGuestDataToUser(userId);
    }
  }
}
