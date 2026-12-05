import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';

import '../../../core/config/app_config.dart';
import '../../../core/config/remote_config_service.dart';
import '../../../core/di/injection_container.dart';
import '../../../core/utils/script_sentence_matcher.dart';
import '../../../domain/entities/warmup.dart';
import '../../../domain/repositories/auth_repository.dart';
import '../../../domain/repositories/progress_repository.dart';
import '../../../services/video_storage_service.dart';
import '../../bloc/progress/progress_bloc.dart';
import '../../bloc/warmup/warmup_bloc.dart';
import '../../bloc/warmup/warmup_event.dart';
import '../../bloc/warmup/warmup_state.dart';
import '../../widgets/camera/unified_recording_view.dart';
import '../../widgets/camera/video_preview_review_screen.dart';

/// Recording mode to distinguish between warmup and daily challenge.
enum RecordingMode { warmup, dailyChallenge }

/// Full-screen recording route for both Warmup sessions and the 30-Day
/// Challenge, powered by the shared [UnifiedRecordingView].
class WarmupRecordingScreen extends StatefulWidget {
  final RecordingMode mode;
  final int warmupIndex;
  final int? dayNumber;
  final String? userId;
  final String? script;
  final String? userName;
  final String? userGoal;
  final String? userLocation;

  const WarmupRecordingScreen({
    super.key,
    this.mode = RecordingMode.warmup,
    this.warmupIndex = 0,
    this.dayNumber,
    this.userId,
    this.script,
    this.userName,
    this.userGoal,
    this.userLocation,
  });

  factory WarmupRecordingScreen.warmup({
    Key? key,
    required int warmupIndex,
    String? userName,
    String? userGoal,
    String? userLocation,
  }) => WarmupRecordingScreen(
    key: key,
    mode: RecordingMode.warmup,
    warmupIndex: warmupIndex,
    userName: userName,
    userGoal: userGoal,
    userLocation: userLocation,
  );

  factory WarmupRecordingScreen.dailyChallenge({
    Key? key,
    required String userId,
    required int dayNumber,
    required String script,
  }) => WarmupRecordingScreen(
    key: key,
    mode: RecordingMode.dailyChallenge,
    userId: userId,
    dayNumber: dayNumber,
    script: script,
  );

  @override
  State<WarmupRecordingScreen> createState() => _WarmupRecordingScreenState();
}

class _WarmupRecordingScreenState extends State<WarmupRecordingScreen> {
  Warmup? _warmup;
  String? _cachedCustomScript;

  @override
  void initState() {
    super.initState();
    if (widget.mode == RecordingMode.warmup) {
      _warmup = Warmups.getByIndex(widget.warmupIndex);
    }
  }

  String _getFallbackWarmupScript() {
    final hasName =
        widget.userName != null && widget.userName!.trim().isNotEmpty;
    final name = hasName ? widget.userName!.trim() : '';
    final goal = widget.userGoal ?? 'become more confident on camera';
    final location = widget.userLocation ?? '';
    final locationText = location.isNotEmpty ? ' from $location' : '';

    switch (widget.warmupIndex) {
      case 0:
        final greeting =
            hasName ? "Hi, I'm $name$locationText! 👋" : 'Hi everyone! 👋';
        return '$greeting\n\n'
            'This is my very first step toward my goal to $goal.\n\n'
            "I know this won't be perfect, and that's completely okay.\n\n"
            "What matters is that I'm showing up and taking action.\n\n"
            "Let's begin this journey together!\n\n"
            'Remember to breathe, smile, and speak from the heart.\n\n'
            "You've got this!";
      case 1:
        final greeting =
            hasName
                ? "Hey, it's $name again! 😊"
                : "Hey everyone, I'm back! 😊";
        return '$greeting\n\n'
            "I completed my first warmup and I'm back for more.\n\n"
            "Today I'm focusing on bringing positive energy to the camera.\n\n"
            'My goal to $goal is getting closer with every practice.\n\n'
            "I'm learning to relax and be myself.\n\n"
            'Each day gets easier and more natural.\n\n'
            "Let's bring the energy!";
      case 2:
        final greeting =
            hasName ? "What's up! $name here 🔥" : "What's up everyone! 🔥";
        return '$greeting\n\n'
            'This is my final warmup before the 30-day challenge begins!\n\n'
            "I've already grown so much just by showing up these past few days.\n\n"
            "I'm ready to achieve my goal to $goal.\n\n"
            "I've learned that consistency beats perfection.\n\n"
            'Every recording makes me more confident.\n\n'
            "Let's finish strong and crush this challenge!";
      default:
        final greeting =
            hasName ? "Hi, I'm $name$locationText!" : 'Hi everyone!';
        return '$greeting\n\n'
            "I'm working toward my goal to $goal.\n\n"
            'Every time I practice, I get a little better.\n\n'
            "Let's do this!";
    }
  }

  Future<void> _handleRecordingCompleted(String videoPath) async {
    if (!mounted) return;
    if (widget.mode == RecordingMode.warmup) {
      final action = await Navigator.of(context).push<PostRecordReviewAction>(
        MaterialPageRoute(
          builder:
              (_) => VideoPreviewReviewScreen(
                videoPath: videoPath,
                title:
                    'Warmup ${widget.warmupIndex + 1} • ${_warmup?.title ?? 'Preview'}',
                saveLabel: 'Save & Continue',
              ),
        ),
      );

      if (!mounted) return;

      if (action != PostRecordReviewAction.save) {
        try {
          final tempFile = File(videoPath);
          if (await tempFile.exists()) {
            await tempFile.delete();
          }
        } catch (_) {}
        // On Retake: stay right on WarmupRecordingScreen ready for next take.
        if (action == PostRecordReviewAction.cancel && mounted) {
          Navigator.of(context).pop(false);
        }
        return;
      }

      EasyLoading.show(status: 'Saving warmup...');
      try {
        final storageService = sl<VideoStorageService>();
        final savedPath = await storageService.saveVideo(
          tempPath: videoPath,
          type: 'warmup',
          dayOrWarmupIndex: widget.warmupIndex,
          takeNumber: 1,
        );

        try {
          if (videoPath != savedPath) {
            final tempFile = File(videoPath);
            if (await tempFile.exists()) await tempFile.delete();
          }
        } catch (_) {}

        final userId =
            widget.userId ??
            (mounted ? context.read<WarmupBloc>().userId : null) ??
            sl<AuthRepository>().currentUserId;

        if (userId != null && userId.isNotEmpty) {
          await sl<ProgressRepository>().completeWarmup(
            userId: userId,
            warmupIndex: widget.warmupIndex,
            videoPath: savedPath,
          );
          if (mounted) {
            context.read<ProgressBloc>().add(ProgressLoaded(userId));
            context.read<WarmupBloc>().add(WarmupStatusLoaded(userId));
          }
        }
        EasyLoading.dismiss();
        if (mounted) {
          Navigator.of(context).pop(true);
        }
      } catch (e) {
        EasyLoading.dismiss();
        EasyLoading.showError('Failed to save warmup video');
      }
    } else {
      Navigator.of(context).pop(videoPath);
    }
  }

  Widget _buildRecordingView(String scriptText) {
    final isWarmup = widget.mode == RecordingMode.warmup;
    final remoteConfig =
        sl.isRegistered<RemoteConfigService>()
            ? sl<RemoteConfigService>()
            : null;
    final warmupMax =
        remoteConfig?.warmupMaxDurationSeconds ??
        AppConfig.warmupMaxDurationSeconds;
    final dailyMax =
        remoteConfig?.maxRecordingDurationSeconds ??
        AppConfig.maxRecordingDurationSeconds;
    final minDuration =
        remoteConfig?.minRecordingDurationSeconds ??
        AppConfig.minRecordingDurationSeconds;
    final maxDuration = isWarmup ? warmupMax : dailyMax;
    final title =
        isWarmup
            ? (_warmup?.title ?? 'Warmup ${widget.warmupIndex + 1}')
            : 'Day ${widget.dayNumber}';

    return UnifiedRecordingView(
      scriptTitle: title,
      sections: [TeleprompterSection(body: scriptText)],
      embedded: false,
      showCloseButton: true,
      showCoachTips: true,
      showQualitySelector: true,
      maxDurationSeconds: maxDuration,
      minDurationSeconds: minDuration,
      progressTargetSeconds: isWarmup ? warmupMax : null,
      onRecordingStarted: () {
        if (isWarmup) {
          context.read<WarmupBloc>().add(WarmupRecordingStarted());
        }
      },
      onRecordingCompleted: _handleRecordingCompleted,
      onPermissionDenied: () {
        EasyLoading.dismiss();
        if (mounted) Navigator.of(context).pop();
      },
      onClose: () {
        if (mounted) Navigator.of(context).pop();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.mode == RecordingMode.warmup) {
      return BlocBuilder<WarmupBloc, WarmupState>(
        builder: (context, state) {
          if (state is WarmupInProgress && state.customScriptText != null) {
            _cachedCustomScript = state.customScriptText;
          } else if (state is WarmupRecording &&
              state.customScriptText != null) {
            _cachedCustomScript = state.customScriptText;
          }
          final scriptText = _cachedCustomScript ?? _getFallbackWarmupScript();
          return _buildRecordingView(scriptText);
        },
      );
    }

    return _buildRecordingView(widget.script ?? 'No script found');
  }
}
