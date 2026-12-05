import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../../core/theme/app_theme.dart';

/// User choice from [VideoPreviewReviewScreen].
enum PostRecordReviewAction { retake, save, cancel }

/// Full-screen post-record preview matching the uncropped `#000000` framing of
/// [UnifiedRecordingView]. Gives a clean Retake / Save decision before
/// persisting the take to the Videos library.
class VideoPreviewReviewScreen extends StatefulWidget {
  final String videoPath;
  final String title;
  final String saveLabel;

  const VideoPreviewReviewScreen({
    super.key,
    required this.videoPath,
    required this.title,
    this.saveLabel = 'Save Video',
  });

  @override
  State<VideoPreviewReviewScreen> createState() =>
      _VideoPreviewReviewScreenState();
}

class _VideoPreviewReviewScreenState extends State<VideoPreviewReviewScreen> {
  VideoPlayerController? _controller;
  bool _initialized = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    try {
      final file = File(widget.videoPath);
      if (!await file.exists()) {
        if (mounted) {
          setState(() => _loadFailed = true);
        }
        return;
      }
      final ctrl = VideoPlayerController.file(file);
      _controller = ctrl;
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.play();
      if (mounted) {
        setState(() => _initialized = true);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadFailed = true);
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _finish(PostRecordReviewAction action) {
    _controller?.pause();
    Navigator.of(context).pop(action);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final viewPad = MediaQuery.viewPaddingOf(context);
    final topInset = math.max(pad.top, viewPad.top);
    final bottomInset = math.max(pad.bottom, viewPad.bottom);
    final safeBottomOffset = bottomInset > 0 ? bottomInset + 16.0 : 52.0;
    final ctrl = _controller;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _finish(PostRecordReviewAction.cancel);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (_initialized && ctrl != null)
              GestureDetector(
                onTap: () {
                  if (ctrl.value.isPlaying) {
                    ctrl.pause();
                  } else {
                    ctrl.play();
                  }
                  setState(() {});
                },
                child: Container(
                  color: Colors.black,
                  alignment: Alignment.center,
                  child: AspectRatio(
                    aspectRatio: ctrl.value.aspectRatio,
                    child: VideoPlayer(ctrl),
                  ),
                ),
              )
            else if (_loadFailed)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Could not load video preview. You can still retake or save.',
                    style: AppTypography.body(color: const Color(0xFFF7F8F0)),
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else
              const Center(
                child: CircularProgressIndicator(color: Color(0xFFF7F8F0)),
              ),

            if (_initialized && ctrl != null && !ctrl.value.isPlaying)
              IgnorePointer(
                child: Center(
                  child: Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.65),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.3),
                      ),
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Color(0xFFF7F8F0),
                      size: 40,
                    ),
                  ),
                ),
              ),

            // Top bar
            Positioned(
              top: topInset + 10,
              left: 16,
              right: 16,
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => _finish(PostRecordReviewAction.cancel),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.2),
                        ),
                      ),
                      child: const Icon(
                        Icons.close_rounded,
                        color: Color(0xFFF7F8F0),
                        size: 20,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodyStrong(
                          color: const Color(0xFFF7F8F0),
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Bottom Retake / Save actions (always clears Android system nav bar)
            Positioned(
              left: 18,
              right: 18,
              bottom: safeBottomOffset,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF121512).withValues(alpha: 0.90),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.16),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _finish(PostRecordReviewAction.retake),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: const Color(0xFF232923),
                          foregroundColor: const Color(0xFFF7F8F0),
                          side: const BorderSide(
                            color: Color(0xFF6E776E),
                            width: 1.4,
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 15),
                        ),
                        icon: const Icon(
                          Icons.replay_rounded,
                          size: 19,
                          color: Color(0xFFF7F8F0),
                        ),
                        label: const Text('Retake'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => _finish(PostRecordReviewAction.save),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFC6CC66),
                          foregroundColor: const Color(0xFF141914),
                          padding: const EdgeInsets.symmetric(vertical: 15),
                        ),
                        icon: const Icon(
                          Icons.check_rounded,
                          size: 19,
                          color: Color(0xFF141914),
                        ),
                        label: Text(widget.saveLabel),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
