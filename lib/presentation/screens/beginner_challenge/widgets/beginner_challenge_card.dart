import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/config/remote_config_service.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/di/injection_container.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../domain/repositories/script_repository.dart';
import '../../../../services/auth_gate_service.dart';
import '../../../bloc/auth/auth_bloc.dart';
import '../../../bloc/onboarding/onboarding_bloc.dart';
import '../../../bloc/onboarding/onboarding_event.dart';
import '../../../bloc/progress/progress_bloc.dart';
import '../../../bloc/warmup/warmup_bloc.dart';
import '../../../bloc/warmup/warmup_event.dart';
import '../../../bloc/warmup/warmup_state.dart';
import '../../challenge/day_challenge_overview_screen.dart';
import '../../onboarding/onboarding_screen.dart';
import '../../warmup/warmup_overview_screen.dart';

/// Dashboard metric card for the Warmup & 30-Day Beginner Challenge flow.
class BeginnerChallengeCard extends StatelessWidget {
  final String userId;
  final String? userName;
  final VoidCallback? onChallengeStarted;

  const BeginnerChallengeCard({
    super.key,
    required this.userId,
    this.userName,
    this.onChallengeStarted,
  });

  @override
  Widget build(BuildContext context) {
    final totalDays =
        sl.isRegistered<RemoteConfigService>()
            ? sl<RemoteConfigService>().totalDays
            : AppConfig.totalDays;
    return SageMetricCard(
      icon: Icons.rocket_launch_outlined,
      iconColor: AppColors.primaryOlive,
      label: 'CHALLENGE',
      value: '$totalDays-Day Plan',
      subtitle: 'Beginner Challenge',
      showWaveAccent: true,
      waveColor: AppColors.primaryOlive,
      onTap: () => launchFlow(
        context,
        userId: userId,
        userName: userName,
        onChallengeStarted: onChallengeStarted,
      ),
    );
  }

  static Future<void> launchFlow(
    BuildContext context, {
    required String userId,
    String? userName,
    VoidCallback? onChallengeStarted,
  }) async {
    final authState = context.read<AuthBloc>().state;
    final isGuest =
        !authState.isAuthenticated ||
        userId.isEmpty ||
        userId == AppConstants.guestScopeId;

    if (isGuest) {
      await _launchGuestFlow(
        context,
        onChallengeStarted: onChallengeStarted,
      );
      return;
    }

    await _launchAuthenticatedFlow(
      context,
      userId: authState.currentUser!.id,
      userName: authState.currentUser!.displayName ?? userName,
      onChallengeStarted: onChallengeStarted,
    );
  }

  static Future<void> _launchGuestFlow(
    BuildContext context, {
    VoidCallback? onChallengeStarted,
  }) async {
    final progressState = context.read<ProgressBloc>().state;
    final warmupState = context.read<WarmupBloc>().state;

    final bool guestWarmupsDone =
        (progressState is ProgressLoadSuccess &&
            progressState.progress.allWarmupsComplete) ||
        warmupState is AllWarmupsComplete ||
        (warmupState is WarmupOverview && warmupState.allWarmupsComplete);

    // After Warmups are completed -> require login to unlock 30-Day Challenge!
    if (guestWarmupsDone) {
      await AuthGateService.requireAuthentication(
        context,
        spec: AuthPromptSpec.unlock30DayChallenge(),
        onAuthenticated: (user) async {
          if (!context.mounted) return;
          await _launchAuthenticatedFlow(
            context,
            userId: user.id,
            userName: user.displayName,
            onChallengeStarted: onChallengeStarted,
          );
        },
      );
      return;
    }

    // While starting warmup as a guest -> alert user they can sign in for
    // personalized warmups OR continue immediately as a guest!
    final choice = await AuthGateService.showWarmupPersonalizationAlert(context);
    if (!context.mounted) return;

    if (choice == WarmupGuestPromptResult.signIn) {
      await AuthGateService.requireAuthentication(
        context,
        spec: AuthPromptSpec.personalizeWarmup(),
        onAuthenticated: (user) async {
          if (!context.mounted) return;
          await _launchAuthenticatedFlow(
            context,
            userId: user.id,
            userName: user.displayName,
            onChallengeStarted: onChallengeStarted,
          );
        },
      );
      return;
    }

    if (choice == WarmupGuestPromptResult.continueAsGuest) {
      final warmupBloc = context.read<WarmupBloc>();
      final progressBloc = context.read<ProgressBloc>();
      warmupBloc.add(const WarmupStatusLoaded(AppConstants.guestScopeId));
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => BlocProvider.value(
            value: warmupBloc,
            child: const WarmupOverviewScreen(
              hasShownGuestPersonalizePrompt: true,
            ),
          ),
        ),
      );
      progressBloc.add(const ProgressLoaded(AppConstants.guestScopeId));
      warmupBloc.add(const WarmupStatusLoaded(AppConstants.guestScopeId));
      onChallengeStarted?.call();
    }
  }

  static Future<void> _launchAuthenticatedFlow(
    BuildContext context, {
    required String userId,
    String? userName,
    VoidCallback? onChallengeStarted,
  }) async {
    final scriptRepository = sl<ScriptRepository>();

    final hasLocalScripts = await scriptRepository.hasLocalScripts(userId);
    final hasRemoteScripts = await scriptRepository.hasRemoteScripts(userId);
    final hasScripts = hasLocalScripts || hasRemoteScripts;

    if (!context.mounted) return;

    if (!hasScripts) {
      _navigateToOnboarding(
        context,
        userId: userId,
        onChallengeStarted: onChallengeStarted,
      );
    } else {
      _navigateToChallengeFlow(
        context,
        userId: userId,
        userName: userName,
        onChallengeStarted: onChallengeStarted,
      );
    }
  }

  static void _navigateToOnboarding(
    BuildContext context, {
    required String userId,
    VoidCallback? onChallengeStarted,
  }) {
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => BlocProvider(
              create: (_) =>
                  sl<OnboardingBloc>()..add(OnboardingStarted(userId)),
              child: const OnboardingScreen(),
            ),
          ),
        )
        .then((result) {
          if (result == true) {
            onChallengeStarted?.call();
          }
        });
  }

  static void _navigateToChallengeFlow(
    BuildContext context, {
    required String userId,
    String? userName,
    VoidCallback? onChallengeStarted,
  }) {
    final progressBloc = context.read<ProgressBloc>();
    final warmupBloc = context.read<WarmupBloc>();
    final progressState = progressBloc.state;
    final warmupState = warmupBloc.state;

    void refreshAfterReturn() {
      progressBloc.add(ProgressLoaded(userId));
      warmupBloc.add(WarmupStatusLoaded(userId));
      onChallengeStarted?.call();
    }

    final bool? progressWarmupsDone =
        progressState is ProgressLoadSuccess
            ? progressState.progress.allWarmupsComplete
            : null;
    final bool warmupBlocDone =
        warmupState is AllWarmupsComplete ||
        (warmupState is WarmupOverview && warmupState.allWarmupsComplete);
    final bool allWarmupsDone = progressWarmupsDone ?? warmupBlocDone;

    if (allWarmupsDone) {
      final totalDays =
          sl.isRegistered<RemoteConfigService>()
              ? sl<RemoteConfigService>().totalDays
              : AppConfig.totalDays;
      final nextDay = progressState is ProgressLoadSuccess
          ? (progressState.progress.currentDay + 1).clamp(1, totalDays)
          : 1;
      Navigator.of(context)
          .push(
            MaterialPageRoute(
              builder: (_) => DayChallengeOverviewScreen(
                userId: userId,
                dayNumber: nextDay,
              ),
            ),
          )
          .then((_) => refreshAfterReturn());
    } else {
      warmupBloc.add(WarmupStatusLoaded(userId));
      Navigator.of(context)
          .push(
            MaterialPageRoute(
              builder: (_) => BlocProvider.value(
                value: warmupBloc,
                child: WarmupOverviewScreen(userName: userName),
              ),
            ),
          )
          .then((_) => refreshAfterReturn());
    }
  }
}
