import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/config/app_config.dart';
import '../../../core/config/remote_config_service.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/repositories/progress_repository.dart';
import '../../../services/video_storage_service.dart';
import '../../bloc/daily_challenge/daily_challenge_bloc.dart';
import '../../bloc/daily_challenge/daily_challenge_event.dart';
import '../../bloc/daily_challenge/daily_challenge_state.dart';
import '../../bloc/progress/progress_bloc.dart';
import '../../bloc/warmup/warmup_bloc.dart';
import '../../bloc/warmup/warmup_event.dart';
import '../../widgets/camera/video_preview_review_screen.dart';
import '../progress/dashboard_screen.dart';
import '../warmup/warmup_recording_screen.dart';

/// Day challenge overview screen - shows script and tips before recording.
class DayChallengeOverviewScreen extends StatefulWidget {
  final String userId;
  final int dayNumber;

  const DayChallengeOverviewScreen({
    super.key,
    required this.userId,
    required this.dayNumber,
  });

  @override
  State<DayChallengeOverviewScreen> createState() =>
      _DayChallengeOverviewScreenState();
}

class _DayChallengeOverviewScreenState
    extends State<DayChallengeOverviewScreen> {
  bool _isSaving = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<DailyChallengeBloc>().add(
              DayLoaded(userId: widget.userId, dayNumber: widget.dayNumber),
            );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('Day ${widget.dayNumber}'),
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: Stack(
          children: [
            BlocBuilder<DailyChallengeBloc, DailyChallengeState>(
              builder: (context, state) {
                if (state is DayChallengeLoading) {
                  return Center(
                    child: CircularProgressIndicator(
                      color: AppColors.primaryOlive,
                    ),
                  );
                }

                if (state is DayChallengeReady) {
                  return _buildContent(state);
                }

                if (state is DayChallengeError) {
                  return _buildError(state.message);
                }

                return Center(
                  child: CircularProgressIndicator(
                    color: AppColors.primaryOlive,
                  ),
                );
              },
            ),
            if (_isSaving)
              Container(
                color: Colors.black.withValues(alpha: 0.45),
                child: Center(
                  child: SageCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 26,
                      vertical: 22,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(
                          color: AppColors.primaryOlive,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Saving Day ${widget.dayNumber} video...',
                          style: AppTypography.bodyStrong(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(DayChallengeReady state) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Day ${widget.dayNumber} Challenge',
                      style: AppTypography.headingLarge(fontSize: 25),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Review your script and tips, then start recording!',
                      style: AppTypography.body(),
                    ),
                  ],
                ),
              ),
              OlivePillBadge(
                label:
                    'Day ${widget.dayNumber}/${sl.isRegistered<RemoteConfigService>() ? sl<RemoteConfigService>().totalDays : AppConfig.totalDays}',
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Primary 1-tap Start Recording CTA surfaced immediately at top
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _startRecording(state),
              icon: const Icon(Icons.videocam_rounded, size: 21),
              label: Text(
                state.takes.isNotEmpty
                    ? 'Record New Take (${state.takes.length} saved)'
                    : 'Start Recording Now',
              ),
            ),
          ),

          if (state.takes.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _openVideosTab,
                icon: Icon(
                  Icons.video_library_outlined,
                  color: AppColors.secondaryGreen,
                ),
                label: Text(
                  'View ${state.takes.length} Saved Take${state.takes.length > 1 ? 's' : ''} in Videos',
                ),
              ),
            ),
          ],

          const SizedBox(height: 18),

          // Script Card
          _buildScriptCard(state.script.fullText),

          const SizedBox(height: 20),

          // Tips Section
          _buildTipsSection(),

          const SizedBox(height: 16),

          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => _showFullScript(state.script.fullText),
              child: const Text('View Full Script'),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildScriptCard(String script) {
    final preview =
        script.length > 220 ? '${script.substring(0, 220)}...' : script;

    return SageCard(
      padding: EdgeInsets.zero,
      onTap: () => _showFullScript(script),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(
                  Icons.description_outlined,
                  color: AppColors.primaryOlive,
                  size: 20,
                ),
                Text(
                  'TELEPROMPTER SCRIPT',
                  style: AppTypography.uppercaseLabel(
                    fontSize: 11,
                    color: AppColors.secondaryText,
                  ),
                ),
              ],
            ),
          ),
          Container(height: 1.3, color: AppColors.divider),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  preview,
                  style: AppTypography.body(
                    color: AppColors.primaryText,
                    fontSize: 14.5,
                  ),
                ),
                if (script.length > 220) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Tap to view full script',
                    style: AppTypography.bodyStrong(
                      color: AppColors.secondaryGreen,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTipsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SageSectionHeader(title: 'QUICK COACHING TIPS'),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: SageMetricCard(
                icon: Icons.visibility_outlined,
                iconColor: AppColors.secondaryGreen,
                label: 'FOCUS',
                value: 'Eye Contact',
                subtitle: 'Look at the lens',
              ),
            ),
            SizedBox(width: 12),
            Expanded(
              child: SageMetricCard(
                icon: Icons.speed_outlined,
                iconColor: AppColors.primaryOlive,
                label: 'PACING',
                value: 'Natural',
                subtitle: 'Pause & breathe',
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: SageMetricCard(
                icon: Icons.sentiment_satisfied_outlined,
                iconColor: AppColors.primaryOlive,
                label: 'ENERGY',
                value: 'Expressive',
                subtitle: 'Show personality',
              ),
            ),
            SizedBox(width: 12),
            Expanded(
              child: SageMetricCard(
                icon: Icons.replay_rounded,
                iconColor: AppColors.secondaryGreen,
                label: 'PRACTICE',
                value: 'Multi-Take',
                subtitle: 'Retry anytime',
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildError(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: SageCard(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline_rounded,
                color: AppColors.error,
                size: 52,
              ),
              const SizedBox(height: 16),
              Text(
                'Failed to load challenge',
                style: AppTypography.headingMedium(),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                style: AppTypography.body(),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () {
                  context.read<DailyChallengeBloc>().add(
                        DayLoaded(
                          userId: widget.userId,
                          dayNumber: widget.dayNumber,
                        ),
                      );
                },
                child: Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _startRecording(DayChallengeReady state) {
    _navigateToRecording(state);
  }

  Future<void> _navigateToRecording(DayChallengeReady state) async {
    final videoPath = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => BlocProvider.value(
          value: context.read<DailyChallengeBloc>(),
          child: WarmupRecordingScreen.dailyChallenge(
            userId: widget.userId,
            dayNumber: widget.dayNumber,
            script: state.script.fullText,
          ),
        ),
      ),
    );

    if (videoPath == null || !mounted) return;

    // Show clean preview with Retake or Save (no forced reflection survey)
    final action = await Navigator.push<PostRecordReviewAction>(
      context,
      MaterialPageRoute(
        builder: (_) => VideoPreviewReviewScreen(
          videoPath: videoPath,
          title: 'Day ${widget.dayNumber} • Preview',
          saveLabel: 'Save Video',
        ),
      ),
    );

    if (!mounted) return;

    if (action == PostRecordReviewAction.retake) {
      await _deleteTempFile(videoPath);
      if (mounted) {
        await _navigateToRecording(state);
      }
      return;
    }

    if (action == PostRecordReviewAction.save) {
      await _saveDailyTakeAndComplete(videoPath, state);
      return;
    }

    // Cancelled / dismissed preview
    await _deleteTempFile(videoPath);
  }

  Future<void> _deleteTempFile(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  Future<void> _saveDailyTakeAndComplete(
    String tempVideoPath,
    DayChallengeReady state,
  ) async {
    setState(() => _isSaving = true);
    try {
      final storage = sl<VideoStorageService>();
      final savedPath = await storage.saveVideo(
        tempPath: tempVideoPath,
        type: 'daily',
        dayOrWarmupIndex: widget.dayNumber,
        takeNumber: state.takes.length + 1,
      );

      if (tempVideoPath != savedPath) {
        await _deleteTempFile(tempVideoPath);
      }

      final filename = savedPath.split('/').last;
      final progressRepo = sl<ProgressRepository>();
      await progressRepo.completeDay(
        userId: widget.userId,
        dayNumber: widget.dayNumber,
        videoPath: savedPath,
        durationSeconds: 0,
        checklistResponses: const [],
      );

      if (!mounted) return;
      context.read<ProgressBloc>().add(ProgressLoaded(widget.userId));
      context.read<WarmupBloc>().add(WarmupStatusLoaded(widget.userId));
      context.read<DailyChallengeBloc>().add(
        DayLoaded(userId: widget.userId, dayNumber: widget.dayNumber),
      );

      setState(() => _isSaving = false);
      await _showSavedDialog(filename);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not save video: $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _showSavedDialog(String filename) async {
    final cleanName = filename.replaceAll('.mp4', '');
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(
              Icons.check_circle_rounded,
              color: AppColors.secondaryGreen,
              size: 26,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Day ${widget.dayNumber} Saved!',
                style: AppTypography.headingMedium(fontSize: 19),
              ),
            ),
          ],
        ),
        content: Text(
          'Saved as "$cleanName".\n\nYou can watch, export, or share it anytime from the Videos tab.',
          style: AppTypography.body(),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              if (mounted) {
                Navigator.of(context).pop(true);
              }
            },
            child: const Text('Done'),
          ),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _openVideosTab();
            },
            icon: const Icon(Icons.video_library_rounded, size: 18),
            label: const Text('View in Videos'),
          ),
        ],
      ),
    );
  }

  void _openVideosTab() {
    DashboardScreen.requestTabSwitch(2);
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _showFullScript(String script) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.8,
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 12),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.divider,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Icon(
                    Icons.description_outlined,
                    color: AppColors.primaryOlive,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Day ${widget.dayNumber} Script',
                    style: AppTypography.headingMedium(fontSize: 19),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: Icon(
                      Icons.close_rounded,
                      color: AppColors.secondaryText,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: SageCard(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    script,
                    style: AppTypography.body(
                      color: AppColors.primaryText,
                      fontSize: 15.5,
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('Close'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
