import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/warmup.dart';
import '../../../domain/repositories/script_repository.dart';
import '../../../services/auth_gate_service.dart';
import '../../bloc/auth/auth_bloc.dart';
import '../../bloc/auth/auth_state.dart';
import '../../bloc/progress/progress_bloc.dart';
import '../../bloc/warmup/warmup_bloc.dart';
import '../../bloc/warmup/warmup_event.dart';
import '../../bloc/warmup/warmup_state.dart';
import '../beginner_challenge/widgets/beginner_challenge_card.dart';
import '../challenge/day_challenge_overview_screen.dart';
import 'warmup_recording_screen.dart';

/// Warmup overview screen showing all 3 warmups (supports Guest & Authenticated).
class WarmupOverviewScreen extends StatefulWidget {
  final String? userName;
  final String? userGoal;
  final String? userLocation;

  /// True when the caller already presented the guest personalization alert
  /// right before pushing this screen (avoids prompting twice in a row).
  final bool hasShownGuestPersonalizePrompt;

  const WarmupOverviewScreen({
    super.key,
    this.userName,
    this.userGoal,
    this.userLocation,
    this.hasShownGuestPersonalizePrompt = false,
  });

  @override
  State<WarmupOverviewScreen> createState() => _WarmupOverviewScreenState();
}

class _WarmupOverviewScreenState extends State<WarmupOverviewScreen> {
  late bool _shownGuestPrompt;

  @override
  void initState() {
    super.initState();
    _shownGuestPrompt = widget.hasShownGuestPersonalizePrompt;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reloadStatus();
    });
  }

  String _activeScopeId() {
    final authState = context.read<AuthBloc>().state;
    return authState.activeScopeId;
  }

  void _reloadStatus() {
    if (!mounted) return;
    final scopeId = _activeScopeId();
    context.read<WarmupBloc>().add(WarmupStatusLoaded(scopeId));
    context.read<ProgressBloc>().add(ProgressLoaded(scopeId));
  }

  Future<void> _startWarmupWithGuestCheck(int index) async {
    final authState = context.read<AuthBloc>().state;
    if (!authState.isAuthenticated && !_shownGuestPrompt) {
      final choice =
          await AuthGateService.showWarmupPersonalizationAlert(context);
      if (!mounted) return;
      if (choice == WarmupGuestPromptResult.cancelled) return;
      if (choice == WarmupGuestPromptResult.signIn) {
        await _promptPersonalizedSignIn();
        return;
      }
      _shownGuestPrompt = true;
    }

    if (!mounted) return;
    final currentUser = context.read<AuthBloc>().state.currentUser;
    context.read<WarmupBloc>().add(WarmupStarted(index));
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BlocProvider.value(
          value: context.read<WarmupBloc>(),
          child: WarmupRecordingScreen(
            warmupIndex: index,
            userName: currentUser?.displayName ?? widget.userName,
            userGoal: widget.userGoal,
            userLocation: widget.userLocation,
          ),
        ),
      ),
    );
    _reloadStatus();
  }

  Future<void> _promptPersonalizedSignIn() async {
    await AuthGateService.requireAuthentication(
      context,
      spec: AuthPromptSpec.personalizeWarmup(),
      onAuthenticated: (user) async {
        if (!mounted) return;
        _reloadStatus();
        final scriptRepo = sl<ScriptRepository>();
        final hasLocal = await scriptRepo.hasLocalScripts(user.id);
        final hasRemote = await scriptRepo.hasRemoteScripts(user.id);
        if (!mounted) return;
        if (!hasLocal && !hasRemote) {
          // Guide user straight to personalization onboarding for tailored warmups!
          Navigator.of(context).pop();
          await BeginnerChallengeCard.launchFlow(
            context,
            userId: user.id,
            userName: user.displayName,
          );
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<AuthBloc, AuthState>(
      builder: (context, authState) {
        final isGuest = !authState.isAuthenticated;
        final resolvedUserName =
            authState.currentUser?.displayName ?? widget.userName;

        return Scaffold(
          backgroundColor: AppColors.background,
          appBar: AppBar(
            title: const Text('Get Ready'),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          body: SafeArea(
            child: BlocBuilder<WarmupBloc, WarmupState>(
              builder: (context, state) {
                if (state is WarmupLoading) {
                  return Center(
                    child: CircularProgressIndicator(
                      color: AppColors.primaryOlive,
                    ),
                  );
                }

                if (state is WarmupOverview) {
                  return _WarmupList(
                    state: state,
                    isGuest: isGuest,
                    userName: resolvedUserName,
                    onStartWarmup: _startWarmupWithGuestCheck,
                    onSignInPersonalize: _promptPersonalizedSignIn,
                  );
                }

                if (state is AllWarmupsComplete) {
                  return _AllComplete(isGuest: isGuest);
                }

                if (state is WarmupInProgress ||
                    state is WarmupRecording ||
                    state is WarmupPlayback ||
                    state is WarmupDayComplete) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    _reloadStatus();
                  });

                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(
                          color: AppColors.primaryOlive,
                        ),
                        const SizedBox(height: 16),
                        Text('Refreshing...', style: AppTypography.body()),
                      ],
                    ),
                  );
                }

                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.refresh_rounded,
                        color: AppColors.secondaryText,
                        size: 44,
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: _reloadStatus,
                        child: const Text('Reload'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _WarmupList extends StatelessWidget {
  final WarmupOverview state;
  final bool isGuest;
  final String? userName;
  final Future<void> Function(int index) onStartWarmup;
  final VoidCallback onSignInPersonalize;

  const _WarmupList({
    required this.state,
    required this.isGuest,
    this.userName,
    required this.onStartWarmup,
    required this.onSignInPersonalize,
  });

  int get _doneCount {
    int c = 0;
    if (state.warmup0Done) c++;
    if (state.warmup1Done) c++;
    if (state.warmup2Done) c++;
    return c;
  }

  int get _nextWarmupIndex {
    if (!state.warmup0Done) return 0;
    if (!state.warmup1Done) return 1;
    return 2;
  }

  @override
  Widget build(BuildContext context) {
    final done = _doneCount;
    final nextIdx = _nextWarmupIndex;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isGuest) ...[
            SageCard(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              borderColor: AppColors.olivePillBorder,
              child: Row(
                children: [
                  Icon(
                    Icons.auto_awesome_outlined,
                    color: AppColors.primaryOlive,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Sign in for AI-personalized warmup scripts tailored to your goals.',
                      style: AppTypography.body(fontSize: 12.5),
                    ),
                  ),
                  TextButton(
                    onPressed: onSignInPersonalize,
                    child: const Text('Sign In'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          Center(
            child: OliveArcGauge(
              progress: done == 0 ? 0.33 : done / 3.0,
              primaryValue: '$done',
              primaryUnit: '/3',
              statusLabel: 'WARMUP SESSIONS',
              pillText: '${3 - done} Remaining',
              size: 256,
            ),
          ),
          const SizedBox(height: 12),
          SageStatusCard(
            title: userName != null ? 'Hey $userName!' : 'Before You Start',
            subtitle:
                'Tap Record to jump straight into Warmup 0${nextIdx + 1} ($done/3 complete).',
            actionLabel: done < 3 ? 'Record 0${nextIdx + 1}' : '3/3 Done',
            onActionTap: done < 3 ? () => onStartWarmup(nextIdx) : null,
          ),
          const SizedBox(height: 18),
          _WarmupCard(
            warmup: Warmups.breathing,
            index: 0,
            isComplete: state.warmup0Done,
            isUnlocked: true,
            onTap: () => onStartWarmup(0),
          ),
          const SizedBox(height: 14),
          _WarmupCard(
            warmup: Warmups.smile,
            index: 1,
            isComplete: state.warmup1Done,
            isUnlocked: state.warmup0Done,
            onTap: () => onStartWarmup(1),
          ),
          const SizedBox(height: 14),
          _WarmupCard(
            warmup: Warmups.energy,
            index: 2,
            isComplete: state.warmup2Done,
            isUnlocked: state.warmup1Done,
            onTap: () => onStartWarmup(2),
          ),
        ],
      ),
    );
  }
}

class _WarmupCard extends StatelessWidget {
  final Warmup warmup;
  final int index;
  final bool isComplete;
  final bool isUnlocked;
  final VoidCallback onTap;

  const _WarmupCard({
    required this.warmup,
    required this.index,
    required this.isComplete,
    required this.isUnlocked,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final canStart = isUnlocked && !isComplete;

    return SageCard(
      padding: EdgeInsets.zero,
      borderColor: isComplete
          ? AppColors.secondaryGreen
          : canStart
              ? AppColors.olivePillBorder
              : null,
      onTap: canStart ? onTap : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      isComplete
                          ? Icons.check_circle_rounded
                          : isUnlocked
                              ? Icons.play_circle_outline_rounded
                              : Icons.lock_outline_rounded,
                      size: 19,
                      color: isComplete
                          ? AppColors.secondaryGreen
                          : isUnlocked
                              ? AppColors.primaryOlive
                              : AppColors.mutedText,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'WARMUP 0${index + 1}',
                      style: AppTypography.uppercaseLabel(
                        fontSize: 11,
                        color: isComplete
                            ? AppColors.secondaryGreen
                            : AppColors.secondaryText,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ],
                ),
                OlivePillBadge(
                  label: isComplete
                      ? 'Completed'
                      : '~${warmup.durationSeconds ~/ 60} min',
                ),
              ],
            ),
          ),
          Container(height: 1.3, color: AppColors.divider),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: isComplete
                        ? AppColors.navPill
                        : isUnlocked
                            ? AppColors.olivePillFill
                            : AppColors.background,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(
                      color: isComplete
                          ? AppColors.secondaryGreen
                          : isUnlocked
                              ? AppColors.olivePillBorder
                              : AppColors.divider,
                    ),
                  ),
                  child: Center(
                    child: isComplete
                        ? Icon(
                            Icons.check_rounded,
                            color: AppColors.secondaryGreen,
                            size: 24,
                          )
                        : isUnlocked
                            ? Text(
                                '${index + 1}',
                                style: GoogleFonts.manrope(
                                  color: AppColors.primaryOlive,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              )
                            : Icon(
                                Icons.lock_outline_rounded,
                                color: AppColors.mutedText,
                                size: 22,
                              ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        warmup.title,
                        style: AppTypography.sectionTitle(
                          fontSize: 17,
                          color: isUnlocked
                              ? AppColors.primaryText
                              : AppColors.mutedText,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        warmup.description,
                        style: AppTypography.body(
                          fontSize: 13.5,
                          color: AppColors.secondaryText,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (canStart) ...[
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.secondaryText,
                    size: 24,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AllComplete extends StatelessWidget {
  final bool isGuest;

  const _AllComplete({required this.isGuest});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: SageCard(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  color: AppColors.navPill,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.celebration_outlined,
                  color: AppColors.secondaryGreen,
                  size: 42,
                ),
              ),
              const SizedBox(height: 22),
              Text(
                'All Warmups Complete!',
                style: AppTypography.headingLarge(fontSize: 24),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                isGuest
                    ? 'Great job! Sign in now to unlock and personalize your 30-day camera confidence challenge.'
                    : "You're ready to start your 30-day journey!",
                style: AppTypography.body(),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () async {
                    if (isGuest) {
                      await AuthGateService.requireAuthentication(
                        context,
                        spec: AuthPromptSpec.unlock30DayChallenge(),
                        onAuthenticated: (user) async {
                          if (!context.mounted) return;
                          Navigator.of(context).pop();
                          await BeginnerChallengeCard.launchFlow(
                            context,
                            userId: user.id,
                            userName: user.displayName,
                          );
                        },
                      );
                      return;
                    }

                    final uid = context.read<AuthBloc>().state.currentUser?.id;
                    if (uid != null &&
                        uid.isNotEmpty &&
                        uid != AppConstants.guestScopeId) {
                      final scriptRepo = sl<ScriptRepository>();
                      final hasScripts =
                          await scriptRepo.hasLocalScripts(uid) ||
                          await scriptRepo.hasRemoteScripts(uid);
                      if (!context.mounted) return;
                      if (!hasScripts) {
                        Navigator.of(context).pop();
                        await BeginnerChallengeCard.launchFlow(
                          context,
                          userId: uid,
                          userName:
                              context.read<AuthBloc>().state.currentUser?.displayName,
                        );
                      } else {
                        Navigator.of(context).pushReplacement(
                          MaterialPageRoute(
                            builder: (_) => DayChallengeOverviewScreen(
                              userId: uid,
                              dayNumber: 1,
                            ),
                          ),
                        );
                      }
                    } else {
                      Navigator.of(context).pop();
                    }
                  },
                  icon: Icon(
                    isGuest ? Icons.login_rounded : Icons.play_arrow_rounded,
                    size: 20,
                  ),
                  label: Text(isGuest ? 'Sign In to Start Day 1' : 'Start Day 1'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
