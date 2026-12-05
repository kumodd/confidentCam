import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/constants/app_constants.dart';
import '../core/utils/logger.dart';
import '../domain/repositories/video_repository.dart';

/// Service for video storage operations.
/// Videos are stored PRIVATELY in app's documents directory.
/// Only accessible through this app unless explicitly exported.
abstract class VideoStorageService {
  /// Increments whenever a video is saved, deleted, cleared, or active scope
  /// switches so UI tabs (e.g. `MyVideosScreen`) refresh automatically.
  ValueListenable<int> get videosVersion;

  /// Active storage scope (`'guest'` or authenticated `userId`).
  String get activeScopeId;

  /// Switch active storage scope so each account and guest sees only its own
  /// private recordings on disk.
  void setActiveScope(String scopeId);

  /// Count recorded videos currently stored under [scopeId].
  Future<int> countVideosInScope(String scopeId);

  /// Move all videos from [fromScopeId] into [toScopeId] (used during explicit
  /// post-login Guest Data Import). Returns number of moved video files.
  Future<int> migrateScopeVideos({
    required String fromScopeId,
    required String toScopeId,
  });

  /// Delete all videos stored under a specific [scopeId].
  Future<void> clearScopeVideos(String scopeId);

  /// Return paths to all `.mp4` content videos in [scopeId] (defaults to active).
  Future<List<String>> getContentVideoPaths({String? scopeId});

  /// Initialize storage directories.
  Future<void> initialize();

  /// Save video to permanent private storage.
  Future<String> saveVideo({
    required String tempPath,
    required String type,
    required int dayOrWarmupIndex,
    int? segmentIndex,
    required int takeNumber,
    String? title,
  });

  /// Get all takes for a day.
  Future<List<VideoTake>> getTakesForDay(int dayNumber);

  /// Get final video for a day.
  Future<File?> getFinalVideo(int dayNumber);

  /// Get warmup video.
  Future<File?> getWarmupVideo(int warmupIndex);

  /// Delete a video.
  Future<void> deleteVideo(String path);

  /// Cleanup takes for a day, keeping only specified path.
  Future<void> cleanupDayTakes(int dayNumber, {String? keepPath});

  /// Get total storage used by videos.
  Future<int> getStorageUsedBytes();

  /// Clear all videos.
  Future<void> clearAllVideos();

  /// Export video to camera roll/gallery (saves directly to external media gallery).
  Future<bool> exportToGallery(String videoPath, {String? exportBaseName});

  /// Export video to a shareable location (allows user to save to Files/Downloads).
  Future<void> exportToFolder(String videoPath, {String? exportBaseName});

  /// Share video via apps (WhatsApp, social media, messaging, etc.).
  Future<void> shareVideo(String videoPath, {String? exportBaseName});

  /// Get all videos for display in library (warmups, daily, and content).
  Future<List<VideoInfo>> getAllVideos();

  /// Get all takes for a warmup.
  Future<List<VideoTake>> getTakesForWarmup(int warmupIndex);
}

/// Formats a [DateTime] as `YYYY-MM-DD`.
String formatVideoDateStamp(DateTime dt) {
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Sanitizes a video title into a clean lowercase underscore slug.
String sanitizeVideoTitleSlug(String? title, {String fallback = 'video'}) {
  final raw = (title ?? '').trim();
  if (raw.isEmpty) return fallback;
  final cleaned = raw
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9\s_-]'), '')
      .replaceAll(RegExp(r'[\s-]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  if (cleaned.isEmpty) return fallback;
  return cleaned.length > 32 ? cleaned.substring(0, 32) : cleaned;
}

/// Video info for library display.
class VideoInfo {
  final String path;
  final String type; // 'warmup', 'daily', or 'content'
  final int dayOrWarmupIndex;
  final int takeNumber;
  final DateTime createdAt;
  final int sizeBytes;
  final String? title; // Optional title for content/warmup videos

  const VideoInfo({
    required this.path,
    required this.type,
    required this.dayOrWarmupIndex,
    this.takeNumber = 1,
    required this.createdAt,
    required this.sizeBytes,
    this.title,
  });

  /// Standardized name following `take<N>_day<D>_<YYYY-MM-DD>` or
  /// `take<N>_<title>_<YYYY-MM-DD>`.
  String get formattedBaseName {
    final date = formatVideoDateStamp(createdAt);
    if (type == 'daily') {
      return 'take${takeNumber}_day${dayOrWarmupIndex}_$date';
    }
    if (type == 'warmup') {
      final warmupNum = dayOrWarmupIndex + 1;
      return 'take${takeNumber}_warmup${warmupNum}_$date';
    }
    final slug = sanitizeVideoTitleSlug(title, fallback: 'content');
    return 'take${takeNumber}_${slug}_$date';
  }

  /// Display title shown in the Videos tab and player AppBar.
  String get displayName => formattedBaseName;

  /// Human-friendly badge label.
  String get categoryLabel {
    switch (type) {
      case 'warmup':
        return 'Warmup ${dayOrWarmupIndex + 1}';
      case 'content':
        return 'Content';
      default:
        return 'Day $dayOrWarmupIndex';
    }
  }
}

class VideoStorageServiceImpl implements VideoStorageService {
  Directory? _appDirectory;
  String _activeScopeId = AppConstants.guestScopeId;
  final ValueNotifier<int> _videosVersion = ValueNotifier<int>(0);

  @override
  ValueListenable<int> get videosVersion => _videosVersion;

  @override
  String get activeScopeId => _activeScopeId;

  String _sanitizeScopeId(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return cleaned.isEmpty ? AppConstants.guestScopeId : cleaned;
  }

  @override
  void setActiveScope(String scopeId) {
    final normalized = _sanitizeScopeId(scopeId);
    if (_activeScopeId == normalized) return;
    _activeScopeId = normalized;
    logger.i('VideoStorageService active scope switched to $_activeScopeId');
    _notifyChanged();
  }

  void _notifyChanged() {
    _videosVersion.value++;
  }

  Future<Directory> _getScopeDir([String? scopeId]) async {
    final appDir = await _getAppDir();
    final scope = _sanitizeScopeId(scopeId ?? _activeScopeId);
    final dir = Directory('${appDir.path}/scopes/$scope');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  @override
  Future<void> initialize() async {
    _appDirectory = await getApplicationDocumentsDirectory();

    await Directory(
      '${_appDirectory!.path}/${AppConstants.exportsFolderName}',
    ).create(recursive: true);

    final scopeDir = await _getScopeDir(_activeScopeId);
    for (final folder in [
      AppConstants.warmupsFolderName,
      AppConstants.dailyFolderName,
      AppConstants.contentFolderName,
    ]) {
      await Directory('${scopeDir.path}/$folder').create(recursive: true);
    }

    // Clean up temporary export copies older than 24 hours so storage never bloats.
    await _cleanupStaleExports();

    logger.d('Video storage initialized at ${scopeDir.path}');
  }

  Future<void> _cleanupStaleExports() async {
    try {
      final appDir = _appDirectory;
      if (appDir == null) return;
      final exportsDir = Directory(
        '${appDir.path}/${AppConstants.exportsFolderName}',
      );
      if (!await exportsDir.exists()) return;
      final cutoff = DateTime.now().subtract(const Duration(hours: 24));
      await for (final entity in exportsDir.list()) {
        if (entity is File) {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoff)) {
            await entity.delete();
          }
        }
      }
    } catch (e) {
      logger.w('Exports cleanup notice: $e');
    }
  }

  Future<Directory> _getAppDir() async {
    if (_appDirectory == null) {
      await initialize();
    }
    return _appDirectory!;
  }

  @override
  Future<int> countVideosInScope(String scopeId) async {
    final appDir = await _getAppDir();
    final scope = _sanitizeScopeId(scopeId);
    final scopeDir = Directory('${appDir.path}/scopes/$scope');
    if (!await scopeDir.exists()) return 0;
    int count = 0;
    await for (final entity in scopeDir.list(recursive: true)) {
      if (entity is File && entity.path.endsWith('.mp4')) {
        count++;
      }
    }
    return count;
  }

  @override
  Future<int> migrateScopeVideos({
    required String fromScopeId,
    required String toScopeId,
  }) async {
    final fromScope = _sanitizeScopeId(fromScopeId);
    final toScope = _sanitizeScopeId(toScopeId);
    if (fromScope == toScope) return 0;

    final appDir = await _getAppDir();
    final fromDir = Directory('${appDir.path}/scopes/$fromScope');
    if (!await fromDir.exists()) return 0;

    final toDir = Directory('${appDir.path}/scopes/$toScope');
    await toDir.create(recursive: true);

    int moved = 0;
    await for (final entity in fromDir.list(recursive: true)) {
      if (entity is File && entity.path.endsWith('.mp4')) {
        final relative = entity.path.substring(fromDir.path.length);
        final destFile = File('${toDir.path}$relative');
        await destFile.parent.create(recursive: true);
        final targetPath = destFile.existsSync()
            ? _uniquePath(
                destFile.parent.path,
                destFile.uri.pathSegments.last.replaceAll(
                  RegExp(r'\.mp4$', caseSensitive: false),
                  '',
                ),
              )
            : destFile.path;
        await entity.copy(targetPath);
        await entity.delete();
        moved++;
      }
    }

    if (moved > 0) {
      logger.i('Migrated $moved videos from scope $fromScope -> $toScope');
      _notifyChanged();
    }
    return moved;
  }

  @override
  Future<void> clearScopeVideos(String scopeId) async {
    final appDir = await _getAppDir();
    final scope = _sanitizeScopeId(scopeId);
    final scopeDir = Directory('${appDir.path}/scopes/$scope');
    if (await scopeDir.exists()) {
      await scopeDir.delete(recursive: true);
    }
    if (scope == _activeScopeId) {
      _notifyChanged();
    }
  }

  @override
  Future<List<String>> getContentVideoPaths({String? scopeId}) async {
    final scopeDir = await _getScopeDir(scopeId);
    final contentDir = Directory(
      '${scopeDir.path}/${AppConstants.contentFolderName}',
    );
    if (!await contentDir.exists()) return [];

    final files = <String>[];
    await for (final entity in contentDir.list(recursive: true)) {
      if (entity is File && entity.path.endsWith('.mp4')) {
        files.add(entity.path);
      }
    }
    return files;
  }

  @override
  Future<String> saveVideo({
    required String tempPath,
    required String type,
    required int dayOrWarmupIndex,
    int? segmentIndex,
    required int takeNumber,
    String? title,
  }) async {
    final scopeDir = await _getScopeDir();
    final now = DateTime.now();
    final dateStamp = formatVideoDateStamp(now);

    String targetPath;

    if (type == 'warmup') {
      final warmupDir = Directory(
        '${scopeDir.path}/${AppConstants.warmupsFolderName}',
      );
      await warmupDir.create(recursive: true);
      final existing = await getTakesForWarmup(dayOrWarmupIndex);
      final resolvedTake =
          takeNumber > existing.length ? takeNumber : existing.length + 1;
      final warmupNum = dayOrWarmupIndex + 1;
      targetPath = _uniquePath(
        warmupDir.path,
        'take${resolvedTake}_warmup${warmupNum}_$dateStamp',
      );
    } else if (type == 'content') {
      final contentDir = Directory(
        '${scopeDir.path}/${AppConstants.contentFolderName}',
      );
      await contentDir.create(recursive: true);
      final slug = sanitizeVideoTitleSlug(title, fallback: 'content');
      final existingCount = await _countContentTakesForSlug(contentDir, slug);
      final resolvedTake =
          takeNumber > existingCount ? takeNumber : existingCount + 1;
      targetPath = _uniquePath(
        contentDir.path,
        'take${resolvedTake}_${slug}_$dateStamp',
      );
    } else {
      final dayDir = Directory(
        '${scopeDir.path}/${AppConstants.dailyFolderName}/day_$dayOrWarmupIndex',
      );
      await dayDir.create(recursive: true);
      final existing = await getTakesForDay(dayOrWarmupIndex);
      final maxExisting =
          existing.isEmpty
              ? 0
              : existing
                  .map((t) => t.takeNumber)
                  .reduce((a, b) => a > b ? a : b);
      final resolvedTake =
          takeNumber > maxExisting ? takeNumber : maxExisting + 1;
      final base =
          segmentIndex != null
              ? 'take${resolvedTake}_day${dayOrWarmupIndex}_seg${segmentIndex}_$dateStamp'
              : 'take${resolvedTake}_day${dayOrWarmupIndex}_$dateStamp';
      targetPath = _uniquePath(dayDir.path, base);
    }

    final sourceFile = File(tempPath);
    await sourceFile.copy(targetPath);

    logger.d('Video saved privately in scope $_activeScopeId');
    _notifyChanged();
    return targetPath;
  }

  /// Avoids overwriting if the same base filename already exists on disk.
  String _uniquePath(String dirPath, String baseName) {
    var candidate = '$dirPath/$baseName.mp4';
    if (!File(candidate).existsSync()) return candidate;
    final suffix = DateTime.now().millisecondsSinceEpoch % 10000;
    return '$dirPath/${baseName}_$suffix.mp4';
  }

  Future<int> _countContentTakesForSlug(Directory dir, String slug) async {
    if (!await dir.exists()) return 0;
    int count = 0;
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.mp4')) {
        final name = entity.path.split('/').last;
        if (name.contains('_${slug}_') || name.startsWith('${slug}_')) {
          count++;
        }
      }
    }
    return count;
  }

  static int _extractTakeNumber(String filename, {int fallback = 1}) {
    final newStyle = RegExp(r'^take(\d+)_').firstMatch(filename);
    if (newStyle != null) {
      return int.tryParse(newStyle.group(1)!) ?? fallback;
    }
    final legacyStyle = RegExp(r'take_(\d+)').firstMatch(filename);
    if (legacyStyle != null) {
      return int.tryParse(legacyStyle.group(1)!) ?? fallback;
    }
    return fallback;
  }

  static int? _extractWarmupIndex(String filename) {
    // New format: take1_warmup1_2026-12-02.mp4 (1-indexed -> 0-indexed)
    final newStyle = RegExp(r'^take\d+_warmup(\d+)_').firstMatch(filename);
    if (newStyle != null) {
      final oneBased = int.tryParse(newStyle.group(1)!);
      if (oneBased != null && oneBased >= 1) return oneBased - 1;
    }
    // Legacy format: warmup_0_1710000000000.mp4 (0-indexed)
    final legacyStyle = RegExp(r'warmup_(\d+)').firstMatch(filename);
    if (legacyStyle != null) {
      return int.tryParse(legacyStyle.group(1)!);
    }
    return null;
  }

  static String? _extractContentTitle(String filename) {
    final stem = filename.replaceAll(RegExp(r'\.mp4$', caseSensitive: false), '');
    // New format: take1_my_video_title_2026-12-02 (optional _1234 suffix)
    final newStyle = RegExp(
      r'^take\d+_(.+)_\d{4}-\d{2}-\d{2}(?:_\d+)?$',
    ).firstMatch(stem);
    if (newStyle != null) {
      return newStyle.group(1);
    }
    // Legacy format: my_video_title_1710000000000
    final legacyStyle = RegExp(r'^(.+)_\d{10,}$').firstMatch(stem);
    if (legacyStyle != null) {
      return legacyStyle.group(1);
    }
    return stem.isNotEmpty ? stem : null;
  }

  @override
  Future<List<VideoTake>> getTakesForDay(int dayNumber) async {
    final scopeDir = await _getScopeDir();
    final dayDir = Directory(
      '${scopeDir.path}/${AppConstants.dailyFolderName}/day_$dayNumber',
    );

    if (!await dayDir.exists()) {
      return [];
    }

    final takes = <VideoTake>[];

    await for (final entity in dayDir.list()) {
      if (entity is File && entity.path.endsWith('.mp4')) {
        final stat = await entity.stat();
        final filename = entity.path.split('/').last;

        takes.add(
          VideoTake(
            path: entity.path,
            durationSeconds: 0,
            takeNumber: _extractTakeNumber(filename),
            createdAt: stat.modified,
          ),
        );
      }
    }

    takes.sort((a, b) => a.takeNumber.compareTo(b.takeNumber));
    return takes;
  }

  @override
  Future<File?> getFinalVideo(int dayNumber) async {
    final takes = await getTakesForDay(dayNumber);
    if (takes.isEmpty) return null;

    return File(takes.last.path);
  }

  @override
  Future<File?> getWarmupVideo(int warmupIndex) async {
    final takes = await getTakesForWarmup(warmupIndex);
    if (takes.isEmpty) return null;
    return File(takes.last.path);
  }

  @override
  Future<List<VideoTake>> getTakesForWarmup(int warmupIndex) async {
    final scopeDir = await _getScopeDir();
    final warmupDir = Directory(
      '${scopeDir.path}/${AppConstants.warmupsFolderName}',
    );

    if (!await warmupDir.exists()) {
      return [];
    }

    final takes = <VideoTake>[];

    await for (final entity in warmupDir.list()) {
      if (entity is File && entity.path.endsWith('.mp4')) {
        final filename = entity.path.split('/').last;
        final parsedIdx = _extractWarmupIndex(filename);
        if (parsedIdx == warmupIndex) {
          final stat = await entity.stat();
          takes.add(
            VideoTake(
              path: entity.path,
              durationSeconds: 0,
              takeNumber: _extractTakeNumber(filename, fallback: takes.length + 1),
              createdAt: stat.modified,
            ),
          );
        }
      }
    }

    takes.sort((a, b) => a.createdAt.compareTo(b.createdAt));

    for (var i = 0; i < takes.length; i++) {
      takes[i] = VideoTake(
        path: takes[i].path,
        durationSeconds: takes[i].durationSeconds,
        takeNumber: i + 1,
        createdAt: takes[i].createdAt,
      );
    }

    return takes;
  }

  @override
  Future<void> deleteVideo(String path) async {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
      logger.d('Deleted video at $path');
      _notifyChanged();
    }
  }

  @override
  Future<void> cleanupDayTakes(int dayNumber, {String? keepPath}) async {
    final takes = await getTakesForDay(dayNumber);

    for (final take in takes) {
      if (take.path != keepPath) {
        await deleteVideo(take.path);
      }
    }
  }

  @override
  Future<int> getStorageUsedBytes() async {
    final scopeDir = await _getScopeDir();
    int totalBytes = 0;

    Future<void> calculateDir(Directory dir) async {
      if (!await dir.exists()) return;

      await for (final entity in dir.list(recursive: true)) {
        if (entity is File) {
          final stat = await entity.stat();
          totalBytes += stat.size;
        }
      }
    }

    await calculateDir(
      Directory('${scopeDir.path}/${AppConstants.warmupsFolderName}'),
    );
    await calculateDir(
      Directory('${scopeDir.path}/${AppConstants.dailyFolderName}'),
    );
    await calculateDir(
      Directory('${scopeDir.path}/${AppConstants.contentFolderName}'),
    );

    return totalBytes;
  }

  @override
  Future<void> clearAllVideos() async {
    final scopeDir = await _getScopeDir();

    for (final folder in [
      AppConstants.warmupsFolderName,
      AppConstants.dailyFolderName,
      AppConstants.contentFolderName,
    ]) {
      final dir = Directory('${scopeDir.path}/$folder');
      if (await dir.exists()) {
        await dir.delete(recursive: true);
        await dir.create(recursive: true);
      }
    }

    logger.i('All videos cleared for scope $_activeScopeId');
    _notifyChanged();
  }

  Future<File> _prepareNamedExportCopy(
    String videoPath, {
    String? exportBaseName,
  }) async {
    final source = File(videoPath);
    if (exportBaseName == null || exportBaseName.trim().isEmpty) {
      return source;
    }
    final appDir = await _getAppDir();
    final exportsDir = Directory(
      '${appDir.path}/${AppConstants.exportsFolderName}',
    );
    await exportsDir.create(recursive: true);

    final safeBase = exportBaseName
        .replaceAll(RegExp(r'\.mp4$', caseSensitive: false), '')
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final target = File('${exportsDir.path}/$safeBase.mp4');
    return source.copy(target.path);
  }

  @override
  Future<bool> exportToGallery(
    String videoPath, {
    String? exportBaseName,
  }) async {
    File? tempCopy;
    try {
      final file = File(videoPath);
      if (!await file.exists()) {
        logger.e('Video not found for export: $videoPath');
        return false;
      }

      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) {
        final granted = await Gal.requestAccess(toAlbum: true);
        if (!granted) {
          logger.w('Gallery permission denied');
          return false;
        }
      }

      final fileToExport = await _prepareNamedExportCopy(
        videoPath,
        exportBaseName: exportBaseName,
      );
      if (fileToExport.path != videoPath) {
        tempCopy = fileToExport;
      }

      await Gal.putVideo(fileToExport.path, album: 'ConfidentCam');
      logger.i('Video saved to gallery: ${fileToExport.path}');
      return true;
    } on GalException catch (e) {
      logger.e('Gal error exporting to gallery: ${e.type.name}', e);
      return false;
    } catch (e) {
      logger.e('Error exporting to gallery', e);
      return false;
    } finally {
      if (tempCopy != null && await tempCopy.exists()) {
        try {
          await tempCopy.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Future<void> exportToFolder(
    String videoPath, {
    String? exportBaseName,
  }) async {
    try {
      final file = File(videoPath);
      if (!await file.exists()) {
        logger.e('Video not found for export: $videoPath');
        return;
      }

      final defaultName =
          exportBaseName ??
          file.path.split('/').last.replaceAll(RegExp(r'\.mp4$'), '');
      final exportFile = await _prepareNamedExportCopy(
        videoPath,
        exportBaseName: defaultName,
      );

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(exportFile.path)],
          title: defaultName,
        ),
      );
      logger.i('Video exported to folder/share: ${exportFile.path}');
    } catch (e) {
      logger.e('Error exporting to folder', e);
    }
  }

  /// Share video via apps (WhatsApp, social media, messaging, etc.)
  @override
  Future<void> shareVideo(
    String videoPath, {
    String? exportBaseName,
  }) async {
    try {
      final file = File(videoPath);
      if (!await file.exists()) {
        logger.e('Video not found for share: $videoPath');
        return;
      }

      final fileToShare = await _prepareNamedExportCopy(
        videoPath,
        exportBaseName: exportBaseName,
      );

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(fileToShare.path)],
          text:
              exportBaseName != null
                  ? 'Sharing $exportBaseName from ConfidentCam'
                  : 'Check out my ConfidentCam video!',
        ),
      );
      logger.i('Video shared: ${fileToShare.path}');
    } catch (e) {
      logger.e('Error sharing video', e);
    }
  }

  @override
  Future<List<VideoInfo>> getAllVideos() async {
    final videos = <VideoInfo>[];
    final scopeDir = await _getScopeDir();

    // 1. Warmup videos
    final warmupDir = Directory(
      '${scopeDir.path}/${AppConstants.warmupsFolderName}',
    );
    if (await warmupDir.exists()) {
      final warmupsByIndex = <int, List<Map<String, dynamic>>>{};

      await for (final entity in warmupDir.list()) {
        if (entity is File && entity.path.endsWith('.mp4')) {
          final stat = await entity.stat();
          final filename = entity.path.split('/').last;
          final warmupIndex = _extractWarmupIndex(filename) ?? 0;

          warmupsByIndex.putIfAbsent(warmupIndex, () => []);
          warmupsByIndex[warmupIndex]!.add({
            'path': entity.path,
            'stat': stat,
            'filename': filename,
          });
        }
      }

      for (final warmupIndex in warmupsByIndex.keys) {
        final warmupFiles = warmupsByIndex[warmupIndex]!;
        warmupFiles.sort(
          (a, b) => (a['stat'] as FileStat).modified.compareTo(
            (b['stat'] as FileStat).modified,
          ),
        );

        for (var i = 0; i < warmupFiles.length; i++) {
          final file = warmupFiles[i];
          final filename = file['filename'] as String;
          videos.add(
            VideoInfo(
              path: file['path'] as String,
              type: 'warmup',
              dayOrWarmupIndex: warmupIndex,
              takeNumber: _extractTakeNumber(filename, fallback: i + 1),
              createdAt: (file['stat'] as FileStat).modified,
              sizeBytes: (file['stat'] as FileStat).size,
            ),
          );
        }
      }
    }

    // 2. Daily challenge videos
    final dailyDir = Directory(
      '${scopeDir.path}/${AppConstants.dailyFolderName}',
    );
    if (await dailyDir.exists()) {
      await for (final dayFolder in dailyDir.list()) {
        if (dayFolder is Directory) {
          final dayName = dayFolder.path.split('/').last;
          final dayMatch = RegExp(r'day_(\d+)').firstMatch(dayName);
          if (dayMatch != null) {
            final dayNumber = int.parse(dayMatch.group(1)!);
            final dayFiles = <Map<String, dynamic>>[];

            await for (final entity in dayFolder.list()) {
              if (entity is File && entity.path.endsWith('.mp4')) {
                final stat = await entity.stat();
                final filename = entity.path.split('/').last;
                dayFiles.add({
                  'path': entity.path,
                  'stat': stat,
                  'takeNumber': _extractTakeNumber(
                    filename,
                    fallback: dayFiles.length + 1,
                  ),
                });
              }
            }

            dayFiles.sort(
              (a, b) =>
                  (a['takeNumber'] as int).compareTo(b['takeNumber'] as int),
            );

            for (final file in dayFiles) {
              videos.add(
                VideoInfo(
                  path: file['path'] as String,
                  type: 'daily',
                  dayOrWarmupIndex: dayNumber,
                  takeNumber: file['takeNumber'] as int,
                  createdAt: (file['stat'] as FileStat).modified,
                  sizeBytes: (file['stat'] as FileStat).size,
                ),
              );
            }
          }
        }
      }
    }

    // 3. Content Creator videos
    final contentDir = Directory(
      '${scopeDir.path}/${AppConstants.contentFolderName}',
    );
    if (await contentDir.exists()) {
      final contentFiles = <Map<String, dynamic>>[];

      await for (final entity in contentDir.list()) {
        if (entity is File && entity.path.endsWith('.mp4')) {
          final stat = await entity.stat();
          final filename = entity.path.split('/').last;
          contentFiles.add({
            'path': entity.path,
            'stat': stat,
            'filename': filename,
          });
        }
      }

      contentFiles.sort(
        (a, b) => (a['stat'] as FileStat).modified.compareTo(
          (b['stat'] as FileStat).modified,
        ),
      );

      for (var i = 0; i < contentFiles.length; i++) {
        final file = contentFiles[i];
        final filename = file['filename'] as String;
        videos.add(
          VideoInfo(
            path: file['path'] as String,
            type: 'content',
            dayOrWarmupIndex: i,
            takeNumber: _extractTakeNumber(filename, fallback: i + 1),
            createdAt: (file['stat'] as FileStat).modified,
            sizeBytes: (file['stat'] as FileStat).size,
            title: _extractContentTitle(filename),
          ),
        );
      }
    }

    videos.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return videos;
  }
}
