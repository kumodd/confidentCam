import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:video_player/video_player.dart';

import '../../../core/di/injection_container.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../services/video_storage_service.dart';

/// My Videos screen showing all recorded videos in the sage & olive design system.
class MyVideosScreen extends StatefulWidget {
  const MyVideosScreen({super.key});

  @override
  State<MyVideosScreen> createState() => _MyVideosScreenState();
}

class _MyVideosScreenState extends State<MyVideosScreen> {
  List<VideoInfo> _videos = [];
  bool _isLoading = true;
  String _selectedFilter = 'all'; // 'all', 'daily', 'warmup', 'content'
  late final VideoStorageService _storageService;

  @override
  void initState() {
    super.initState();
    _storageService = sl<VideoStorageService>();
    _storageService.videosVersion.addListener(_onVideosChanged);
    _loadVideos();
  }

  @override
  void dispose() {
    _storageService.videosVersion.removeListener(_onVideosChanged);
    super.dispose();
  }

  void _onVideosChanged() {
    if (mounted) {
      _loadVideos();
    }
  }

  Future<void> _loadVideos() async {
    final videos = await _storageService.getAllVideos();
    if (mounted) {
      setState(() {
        _videos = videos;
        _isLoading = false;
      });
    }
  }

  List<VideoInfo> get _filteredVideos {
    if (_selectedFilter == 'all') return _videos;
    return _videos.where((v) => v.type == _selectedFilter).toList();
  }

  @override
  Widget build(BuildContext context) {
    final visibleVideos = _filteredVideos;

    return Container(
      color: AppColors.background,
      child: SafeArea(
        child: RefreshIndicator(
          color: AppColors.primaryOlive,
          onRefresh: _loadVideos,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 16, 22, 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'My Videos',
                        style: AppTypography.headingLarge(fontSize: 25),
                      ),
                      OlivePillBadge(
                        label: '${_videos.length} Saved',
                        icon: Icons.videocam_outlined,
                      ),
                    ],
                  ),
                ),
              ),
              if (!_isLoading && _videos.isNotEmpty)
                SliverToBoxAdapter(
                  child: _buildFilterBar(),
                ),
              if (_isLoading)
                SliverFillRemaining(
                  child: Center(
                    child: CircularProgressIndicator(
                      color: AppColors.primaryOlive,
                    ),
                  ),
                )
              else if (_videos.isEmpty)
                SliverFillRemaining(child: _buildEmptyState())
              else if (visibleVideos.isEmpty)
                SliverFillRemaining(child: _buildFilteredEmptyState())
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 22),
                  sliver: SliverGrid(
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 14,
                          crossAxisSpacing: 14,
                          childAspectRatio: 0.72,
                        ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => _VideoCard(
                        video: visibleVideos[index],
                        onDelete: () => _deleteVideo(visibleVideos[index]),
                        onExport: () => _exportVideo(visibleVideos[index]),
                      ),
                      childCount: visibleVideos.length,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterBar() {
    final dayCount = _videos.where((v) => v.type == 'daily').length;
    final warmupCount = _videos.where((v) => v.type == 'warmup').length;
    final contentCount = _videos.where((v) => v.type == 'content').length;

    final filters = [
      ('all', 'All (${_videos.length})'),
      ('daily', 'Days ($dayCount)'),
      ('warmup', 'Warmups ($warmupCount)'),
      ('content', 'Content ($contentCount)'),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(18, 2, 18, 8),
      child: Row(
        children: filters.map((item) {
          final key = item.$1;
          final label = item.$2;
          final selected = _selectedFilter == key;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(label),
              selected: selected,
              onSelected: (_) => setState(() => _selectedFilter = key),
              selectedColor: AppColors.primaryOlive,
              backgroundColor: AppColors.cardSurface,
              labelStyle: AppTypography.bodyStrong(
                fontSize: 12.5,
                color: selected ? AppColors.background : AppColors.primaryText,
              ),
              side: BorderSide(
                color: selected ? AppColors.primaryOlive : AppColors.divider,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
              showCheckmark: false,
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildFilteredEmptyState() {
    final label = switch (_selectedFilter) {
      'daily' => 'Day challenge',
      'warmup' => 'Warmup',
      'content' => 'Content Creator',
      _ => '',
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: SageCard(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.filter_none_rounded,
                size: 38,
                color: AppColors.primaryOlive,
              ),
              const SizedBox(height: 12),
              Text(
                'No $label videos yet',
                style: AppTypography.headingMedium(fontSize: 18),
              ),
              const SizedBox(height: 6),
              Text(
                'Record a $label video and it will show up right here.',
                textAlign: TextAlign.center,
                style: AppTypography.body(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: SageCard(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  color: AppColors.olivePillFill,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.olivePillBorder),
                ),
                child: Icon(
                  Icons.video_library_outlined,
                  size: 38,
                  color: AppColors.primaryOlive,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'No Videos Yet',
                style: AppTypography.headingMedium(fontSize: 21),
              ),
              const SizedBox(height: 8),
              Text(
                'Complete warmups and daily challenges\nto see your recorded videos here.',
                textAlign: TextAlign.center,
                style: AppTypography.body(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _deleteVideo(VideoInfo video) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete Video'),
        content: Text(
          'Delete "${video.displayName}"? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              'Delete',
              style: TextStyle(color: AppColors.error),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final service = sl<VideoStorageService>();
      await service.deleteVideo(video.path);
      _loadVideos();
    }
  }

  Future<void> _exportVideo(VideoInfo video) async {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.ios_share_rounded,
                    color: AppColors.primaryOlive,
                    size: 24,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          video.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.headingMedium(fontSize: 17),
                        ),
                        Text(
                          '${video.categoryLabel} • ${_formatBytes(video.sizeBytes)}',
                          style: AppTypography.body(fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.navPill,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.photo_library_outlined,
                    color: AppColors.secondaryGreen,
                  ),
                ),
                title: Text('Save to Gallery', style: AppTypography.bodyStrong()),
                subtitle: Text(
                  'Export to your device Photos / Gallery app',
                  style: AppTypography.body(fontSize: 12.5),
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.secondaryText,
                ),
                onTap: () => _handleExportToGallery(ctx, video),
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.olivePillFill,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.folder_outlined,
                    color: AppColors.primaryOlive,
                  ),
                ),
                title: Text(
                  'Export to External Storage / Files',
                  style: AppTypography.bodyStrong(),
                ),
                subtitle: Text(
                  'Save "${video.formattedBaseName}.mp4" to a folder or Drive',
                  style: AppTypography.body(fontSize: 12.5),
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.secondaryText,
                ),
                onTap: () => _handleExportToFolder(ctx, video),
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.olivePillFill,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.send_rounded,
                    color: AppColors.primaryOlive,
                  ),
                ),
                title: Text(
                  'Send / Share to Anyone',
                  style: AppTypography.bodyStrong(),
                ),
                subtitle: Text(
                  'WhatsApp, Telegram, Email, AirDrop, or any app',
                  style: AppTypography.body(fontSize: 12.5),
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.secondaryText,
                ),
                onTap: () => _handleShare(ctx, video),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleExportToGallery(
    BuildContext ctx,
    VideoInfo video,
  ) async {
    Navigator.pop(ctx);
    EasyLoading.show(status: 'Saving to Gallery...');
    final success = await _storageService.exportToGallery(
      video.path,
      exportBaseName: video.formattedBaseName,
    );
    EasyLoading.dismiss();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? 'Saved "${video.formattedBaseName}.mp4" to Gallery!'
              : 'Could not save to Gallery. Check storage permission or use "Export to Files".',
        ),
        backgroundColor: success ? AppColors.secondaryGreen : AppColors.error,
      ),
    );
  }

  Future<void> _handleExportToFolder(
    BuildContext ctx,
    VideoInfo video,
  ) async {
    Navigator.pop(ctx);
    EasyLoading.show(status: 'Preparing export...');
    try {
      await _storageService.exportToFolder(
        video.path,
        exportBaseName: video.formattedBaseName,
      );
      EasyLoading.dismiss();
    } catch (_) {
      EasyLoading.dismiss();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Could not export video file.'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _handleShare(BuildContext ctx, VideoInfo video) async {
    Navigator.pop(ctx);
    EasyLoading.show(status: 'Preparing to share...');
    await _storageService.shareVideo(
      video.path,
      exportBaseName: video.formattedBaseName,
    );
    EasyLoading.dismiss();
  }

  String _formatBytes(int bytes) => formatBytes(bytes);
}

class _VideoCard extends StatelessWidget {
  final VideoInfo video;
  final VoidCallback onDelete;
  final VoidCallback onExport;

  const _VideoCard({
    required this.video,
    required this.onDelete,
    required this.onExport,
  });

  @override
  Widget build(BuildContext context) {
    final isWarmup = video.type == 'warmup';
    final isContent = video.type == 'content';
    final badgeBg =
        isWarmup
            ? AppColors.navPill
            : isContent
            ? AppColors.cardSurface
            : AppColors.olivePillFill;
    final badgeBorder =
        isWarmup
            ? AppColors.secondaryGreen
            : isContent
            ? AppColors.divider
            : AppColors.olivePillBorder;
    final badgeText =
        isWarmup
            ? AppColors.secondaryGreen
            : isContent
            ? AppColors.primaryText
            : AppColors.primaryOlive;

    return SageCard(
      padding: EdgeInsets.zero,
      onTap: () => _playVideo(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: OlivePillBadge(
                    label: video.categoryLabel,
                    backgroundColor: badgeBg,
                    borderColor: badgeBorder,
                    textColor: badgeText,
                  ),
                ),
                GestureDetector(
                  onTap: () => _showOptions(context),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.more_vert_rounded,
                      color: AppColors.secondaryText,
                      size: 18,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(height: 1.2, color: AppColors.divider),
          Expanded(
            child: Center(
              child: Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: AppColors.olivePillFill,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.olivePillBorder),
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 30,
                  color: AppColors.primaryOlive,
                ),
              ),
            ),
          ),
          Container(height: 1.2, color: AppColors.divider),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  video.displayName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyStrong(fontSize: 13),
                ),
                const SizedBox(height: 3),
                Text(
                  '${_formatDate(video.createdAt)} • ${_formatSize(video.sizeBytes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.body(
                    color: AppColors.mutedText,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _playVideo(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _VideoPlayerScreen(
          videoPath: video.path,
          title: video.displayName,
          onExport: onExport,
        ),
      ),
    );
  }

  void _showOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(
                  Icons.play_arrow_rounded,
                  color: AppColors.primaryOlive,
                ),
                title: Text('Play', style: AppTypography.bodyStrong()),
                onTap: () {
                  Navigator.pop(ctx);
                  _playVideo(context);
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.ios_share_rounded,
                  color: AppColors.secondaryGreen,
                ),
                title: Text(
                  'Export / Send',
                  style: AppTypography.bodyStrong(),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  onExport();
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: AppColors.error,
                ),
                title: Text(
                  'Delete',
                  style: AppTypography.bodyStrong(color: AppColors.error),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  onDelete();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatDate(DateTime date) => '${date.day}/${date.month}/${date.year}';
  String _formatSize(int bytes) => formatBytes(bytes);
}

class _VideoPlayerScreen extends StatefulWidget {
  final String videoPath;
  final String title;
  final VoidCallback? onExport;

  const _VideoPlayerScreen({
    required this.videoPath,
    required this.title,
    this.onExport,
  });

  @override
  State<_VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<_VideoPlayerScreen> {
  VideoPlayerController? _controller;
  bool _isInitialized = false;
  bool _showControls = true;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    try {
      final file = File(widget.videoPath);
      if (!await file.exists()) {
        throw Exception('Video file not found');
      }

      _controller = VideoPlayerController.file(file);
      await _controller!.initialize();
      if (mounted) {
        setState(() => _isInitialized = true);
      }
      _controller!.play();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to load video'),
            backgroundColor: AppColors.error,
          ),
        );
        Navigator.of(context).pop();
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (widget.onExport != null)
            IconButton(
              tooltip: 'Export / Share',
              icon: const Icon(Icons.ios_share_rounded),
              onPressed: widget.onExport,
            ),
        ],
      ),
      body: GestureDetector(
        onTap: _toggleControls,
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Container(
                  decoration: BoxDecoration(
                    color: AppColors.cardSurface,
                    borderRadius: AppRadii.cardLargeBorder,
                    border: Border.all(color: AppColors.divider, width: 1.5),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _isInitialized && _controller != null
                      ? Center(
                          child: AspectRatio(
                            aspectRatio: _controller!.value.aspectRatio,
                            child: VideoPlayer(_controller!),
                          ),
                        )
                      : Center(
                          child: CircularProgressIndicator(
                            color: AppColors.primaryOlive,
                          ),
                        ),
                ),
              ),
            ),
            if (_showControls && _isInitialized && _controller != null)
              SafeArea(
                top: false,
                maintainBottomViewPadding: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                  child: SageCard(
                  padding: const EdgeInsets.all(16),
                  child: ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: _controller!,
                    builder: (context, value, child) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          VideoProgressIndicator(
                            _controller!,
                            allowScrubbing: true,
                            colors: VideoProgressColors(
                              playedColor: AppColors.primaryOlive,
                              bufferedColor: AppColors.olivePillBorder,
                              backgroundColor: AppColors.divider,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                icon: Icon(
                                  Icons.replay_10_rounded,
                                  color: AppColors.primaryText,
                                  size: 28,
                                ),
                                onPressed: () {
                                  final pos = value.position;
                                  _controller?.seekTo(
                                    pos - const Duration(seconds: 10),
                                  );
                                },
                              ),
                              const SizedBox(width: 20),
                              IconButton(
                                icon: Icon(
                                  value.isPlaying
                                      ? Icons.pause_circle_filled_rounded
                                      : Icons.play_circle_filled_rounded,
                                  color: AppColors.primaryOlive,
                                  size: 52,
                                ),
                                onPressed: () {
                                  if (value.isPlaying) {
                                    _controller?.pause();
                                  } else {
                                    _controller?.play();
                                  }
                                },
                              ),
                              const SizedBox(width: 20),
                              IconButton(
                                icon: Icon(
                                  Icons.forward_10_rounded,
                                  color: AppColors.primaryText,
                                  size: 28,
                                ),
                                onPressed: () {
                                  final pos = value.position;
                                  _controller?.seekTo(
                                    pos + const Duration(seconds: 10),
                                  );
                                },
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              ),
          ],
        ),
      ),
    );
  }
}
