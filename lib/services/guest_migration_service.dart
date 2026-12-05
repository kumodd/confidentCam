import '../core/constants/app_constants.dart';
import '../core/utils/logger.dart';
import '../data/datasources/local/hive_content_scripts_datasource.dart';
import '../data/datasources/local/hive_progress_datasource.dart';
import '../domain/repositories/content_creator_repository.dart';
import '../domain/repositories/progress_repository.dart';
import 'video_storage_service.dart';

/// Summary of local work created while browsing in Guest mode.
class GuestDataSummary {
  final int completedWarmupsCount;
  final int customScriptsCount;
  final int recordedVideosCount;

  const GuestDataSummary({
    required this.completedWarmupsCount,
    required this.customScriptsCount,
    required this.recordedVideosCount,
  });

  bool get hasAnyData =>
      completedWarmupsCount > 0 ||
      customScriptsCount > 0 ||
      recordedVideosCount > 0;

  String describe() {
    final parts = <String>[];
    if (completedWarmupsCount > 0) {
      parts.add(
        '$completedWarmupsCount warmup${completedWarmupsCount == 1 ? '' : 's'}',
      );
    }
    if (customScriptsCount > 0) {
      parts.add(
        '$customScriptsCount custom script${customScriptsCount == 1 ? '' : 's'}',
      );
    }
    if (recordedVideosCount > 0) {
      parts.add(
        '$recordedVideosCount video${recordedVideosCount == 1 ? '' : 's'}',
      );
    }
    return parts.join(', ');
  }
}

/// Handles explicit, user-consented migration of local Guest data when a user
/// signs in. Never silently associates guest work with an account.
class GuestMigrationService {
  final HiveProgressDataSource progressLocalDataSource;
  final HiveContentScriptsDataSource contentScriptsLocalDataSource;
  final ProgressRepository progressRepository;
  final ContentCreatorRepository contentCreatorRepository;
  final VideoStorageService videoStorageService;

  GuestMigrationService({
    required this.progressLocalDataSource,
    required this.contentScriptsLocalDataSource,
    required this.progressRepository,
    required this.contentCreatorRepository,
    required this.videoStorageService,
  });

  /// Inspect the `'guest'` scope for any saved warmups, custom scripts, or videos.
  Future<GuestDataSummary> inspectGuestData() async {
    int warmups = 0;
    try {
      final guestProgress = await progressLocalDataSource.getProgress(
        AppConstants.guestScopeId,
      );
      if (guestProgress != null) {
        if (guestProgress['warmup_0_done'] == true) warmups++;
        if (guestProgress['warmup_1_done'] == true) warmups++;
        if (guestProgress['warmup_2_done'] == true) warmups++;
      }
    } catch (e) {
      logger.w('inspectGuestData progress notice: $e');
    }

    int scripts = 0;
    try {
      final guestScripts = await contentScriptsLocalDataSource.getScripts(
        AppConstants.guestScopeId,
      );
      scripts = guestScripts.length;
    } catch (e) {
      logger.w('inspectGuestData scripts notice: $e');
    }

    int videos = 0;
    try {
      videos = await videoStorageService.countVideosInScope(
        AppConstants.guestScopeId,
      );
    } catch (e) {
      logger.w('inspectGuestData videos notice: $e');
    }

    return GuestDataSummary(
      completedWarmupsCount: warmups,
      customScriptsCount: scripts,
      recordedVideosCount: videos,
    );
  }

  /// Explicitly merge guest warmups, custom scripts, and videos into [userId],
  /// then clear the guest scope so work is never duplicated.
  Future<void> importGuestDataToUser(String userId) async {
    if (userId.isEmpty || userId == AppConstants.guestScopeId) return;

    logger.i('Importing guest work into authenticated account $userId');

    // 1. Merge guest warmup completions conservatively (never downgrading cloud progress)
    try {
      final guestProgress = await progressLocalDataSource.getProgress(
        AppConstants.guestScopeId,
      );
      if (guestProgress != null) {
        for (int i = 0; i < 3; i++) {
          if (guestProgress['warmup_${i}_done'] == true) {
            await progressRepository.completeWarmup(
              userId: userId,
              warmupIndex: i,
              videoPath: '',
            );
          }
        }
      }
    } catch (e) {
      logger.w('Guest warmup import notice: $e');
    }

    // 2. Copy guest custom scripts to authenticated user's cloud + local library
    try {
      final guestScripts = await contentScriptsLocalDataSource.getScripts(
        AppConstants.guestScopeId,
      );
      for (final script in guestScripts) {
        await contentCreatorRepository.saveScript(
          script.copyWith(userId: userId, updatedAt: DateTime.now()),
        );
      }
    } catch (e) {
      logger.w('Guest script import notice: $e');
    }

    // 3. Move guest recorded videos from scopes/guest -> scopes/<userId>
    try {
      await videoStorageService.migrateScopeVideos(
        fromScopeId: AppConstants.guestScopeId,
        toScopeId: userId,
      );
    } catch (e) {
      logger.w('Guest video import notice: $e');
    }

    // 4. Clean up guest Hive keys now that data lives in userId scope
    await _clearGuestMetadata();
  }

  /// Discard guest local data (or keep account clean without importing).
  Future<void> discardGuestData() async {
    await _clearGuestMetadata();
    try {
      await videoStorageService.clearScopeVideos(AppConstants.guestScopeId);
    } catch (e) {
      logger.w('Guest video discard notice: $e');
    }
  }

  Future<void> _clearGuestMetadata() async {
    try {
      await progressLocalDataSource.clearProgress(AppConstants.guestScopeId);
      await progressLocalDataSource.clearOfflineQueue(
        AppConstants.guestScopeId,
      );
      await contentScriptsLocalDataSource.clearUserScripts(
        AppConstants.guestScopeId,
      );
    } catch (e) {
      logger.w('Guest metadata cleanup notice: $e');
    }
  }
}
