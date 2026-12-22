import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:storage_keeper/app/app.dart';
import 'package:storage_keeper/app/database_migration_error_screen.dart';
import 'package:storage_keeper/app/shell/app_shell.dart';
import 'package:storage_keeper/app/shell/method_channel_system_tray_service.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/feature_flag_service.dart';
import 'package:storage_keeper/core/services/file_manager_integration_service.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_service.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/services/operation_journal_service.dart';
import 'package:storage_keeper/core/services/resumable_batch_move_runner.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/activity/data/local_activity_service.dart';
import 'package:storage_keeper/features/activity/ui/activity_controller.dart';
import 'package:storage_keeper/features/auto_care/data/local_auto_care_service.dart';
import 'package:storage_keeper/features/auto_care/ui/auto_care_controller.dart';
import 'package:storage_keeper/features/automation/data/headless_cli_parser.dart';
import 'package:storage_keeper/features/automation/data/headless_task_runner.dart';
import 'package:storage_keeper/features/automation/data/local_automation_service.dart';
import 'package:storage_keeper/features/automation/data/local_sorting_rule_service.dart';
import 'package:storage_keeper/features/automation/data/systemd_scheduler_service.dart';
import 'package:storage_keeper/features/automation/ui/automation_controller.dart';
import 'package:storage_keeper/features/cleanup/data/local_cleanup_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_duplicate_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_file_finder_service.dart';
import 'package:storage_keeper/features/cleanup/ui/cleanup_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/duplicate_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/file_finder_controller.dart';
import 'package:storage_keeper/features/dashboard/data/default_attention_feed_engine.dart';
import 'package:storage_keeper/features/dashboard/data/isolate_storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/data/providers/downloads_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/data/providers/smart_cleanup_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/data/providers/updates_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/ui/dashboard_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/home_controller.dart';
import 'package:storage_keeper/features/developer/data/local_dependency_manager_service.dart';
import 'package:storage_keeper/features/developer/data/local_developer_cache_service.dart';
import 'package:storage_keeper/features/developer/data/local_developer_repo_service.dart';
import 'package:storage_keeper/features/developer/data/local_git_maintenance_service.dart';
import 'package:storage_keeper/features/developer/ui/dependency_manager_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/external_drives/data/linux_external_drive_service.dart';
import 'package:storage_keeper/features/external_drives/ui/external_drives_controller.dart';
import 'package:storage_keeper/features/fast_navigation/data/local_fast_navigation_service.dart';
import 'package:storage_keeper/features/file_inbox/data/local_file_inbox_service.dart';
import 'package:storage_keeper/features/file_inbox/data/local_inbox_swipe_review_service.dart';
import 'package:storage_keeper/features/file_inbox/ui/file_inbox_controller.dart';
import 'package:storage_keeper/features/media_review/data/local_audio_organizer_service.dart';
import 'package:storage_keeper/features/media_review/data/local_document_organizer_service.dart';
import 'package:storage_keeper/features/media_review/data/local_downloads_inbox_service.dart';
import 'package:storage_keeper/features/media_review/data/local_folder_target_service.dart';
import 'package:storage_keeper/features/media_review/data/local_media_index_service.dart';
import 'package:storage_keeper/features/media_review/data/local_smart_session_service.dart';
import 'package:storage_keeper/features/media_review/data/local_swipe_review_service.dart';
import 'package:storage_keeper/features/media_review/ui/audio_organizer_controller.dart';
import 'package:storage_keeper/features/media_review/ui/documents_organizer_controller.dart';
import 'package:storage_keeper/features/media_review/ui/downloads_inbox_controller.dart';
import 'package:storage_keeper/features/media_review/ui/folder_targets_controller.dart';
import 'package:storage_keeper/features/media_review/ui/media_library_controller.dart';
import 'package:storage_keeper/features/media_review/ui/smart_sessions_controller.dart';
import 'package:storage_keeper/features/places/data/local_places_service.dart';
import 'package:storage_keeper/features/places/ui/places_controller.dart';
import 'package:storage_keeper/features/settings/data/local_settings_bundle_service.dart';
import 'package:storage_keeper/features/settings/ui/settings_controller.dart';
import 'package:storage_keeper/features/storage/data/local_smart_cleanup_service.dart';
import 'package:storage_keeper/features/storage/data/local_storage_explorer_service.dart';
import 'package:storage_keeper/features/storage/data/local_storage_timeline_service.dart';
import 'package:storage_keeper/features/storage/ui/recovery_controller.dart';
import 'package:storage_keeper/features/storage/ui/smart_cleanup_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_timeline_controller.dart';
import 'package:storage_keeper/features/updates/data/local_update_service.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';

Future<void> main(List<String> args) async {
  final cliOptions = HeadlessCliParser.parse(args);
  if (cliOptions.isHeadless) {
    final exitCode = await const HeadlessTaskRunner().run(cliOptions);
    exit(exitCode);
  }

  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  final initialOpenFolder = HeadlessCliParser.parseOpenFolder(args);
  await _bootApp(initialOpenFolder: initialOpenFolder);
}

Future<void> _bootApp({String? initialOpenFolder}) async {
  const pathResolver = AppDataPathResolver();
  const backupManager = DatabaseBackupManager();

  late final AppDatabase database;
  try {
    database = AppDatabase.open(
      pathResolver: pathResolver,
    );
  } on DatabaseMigrationException catch (error) {
    final dbPath = error.databasePath ?? pathResolver.resolveDatabasePath();
    final backupPath =
        error.backupPath ?? backupManager.findLatestBackup(dbPath);
    final backupLabel = backupPath?.split(Platform.pathSeparator).last;

    runApp(
      DatabaseMigrationErrorApp(
        errorMessage: error.message,
        technicalDetails: error.toString(),
        backupLabel: backupLabel,
        onRestoreBackup: backupPath == null
            ? null
            : () async {
                backupManager.restoreFromBackup(
                  dbPath: dbPath,
                  backupPath: backupPath,
                );
                return true;
              },
        onRetry: () => unawaited(_bootApp()),
      ),
    );
    return;
  } catch (error) {
    final dbPath = pathResolver.resolveDatabasePath(
      ensureDirectoryExists: false,
    );
    final backupPath = backupManager.findLatestBackup(dbPath);
    final backupLabel = backupPath?.split(Platform.pathSeparator).last;

    runApp(
      DatabaseMigrationErrorApp(
        errorMessage:
            'Storium could not open its local database at startup.',
        technicalDetails: error.toString(),
        backupLabel: backupLabel,
        onRestoreBackup: backupPath == null
            ? null
            : () async {
                backupManager.restoreFromBackup(
                  dbPath: dbPath,
                  backupPath: backupPath,
                );
                return true;
              },
        onRetry: () => unawaited(_bootApp()),
      ),
    );
    return;
  }
  final scanCacheRepository = SqliteScanCacheRepository(database);
  final mediaIndexRepository = SqliteMediaIndexRepository(database);
  final settingsRepository = SqliteSettingsRepository(database);
  final trashIndexRepository = SqliteTrashIndexRepository(database);
  final actionLogRepository = SqliteActionLogRepository(database);
  final settingsService = DefaultSettingsService(settingsRepository);
  final notificationService = LocalDesktopNotificationService(
    settingsService: settingsService,
  );
  final trayService = MethodChannelSystemTrayService(
    settingsService: settingsService,
  );
  final safeTrashService = DefaultSafeTrashService(
    trashIndexRepository: trashIndexRepository,
    actionLogRepository: actionLogRepository,
    settingsService: settingsService,
  );

  final scanSnapshotsRepository = SqliteScanSnapshotsRepository(database);
  final protectedLocationsRepository =
      SqliteProtectedLocationsRepository(database);
  final inboxItemsRepository = SqliteInboxItemsRepository(database);
  final reviewedMarkersRepository = SqliteReviewedMarkersRepository(database);
  final storageScanner = IsolateStorageScanner(
    scanCacheRepository: scanCacheRepository,
    settingsService: settingsService,
    scanSnapshotsRepository: scanSnapshotsRepository,
    protectedLocationsRepository: protectedLocationsRepository,
  );

  final cleanupService = LocalCleanupService(
    safeTrashService: safeTrashService,
    protectedLocationsRepository: protectedLocationsRepository,
    settingsService: settingsService,
  );
  final cleanupController = CleanupController(cleanupService: cleanupService);

  final updateService = LocalUpdateService(
    settingsService: settingsService,
    actionLogRepository: actionLogRepository,
    cleanupService: cleanupService,
  );
  final updatesController = UpdatesController(
    service: updateService,
    notificationService: notificationService,
  );

  final developerService = LocalDeveloperRepoService(
    settingsService: settingsService,
  );
  final gitMaintenanceService = LocalGitMaintenanceService(
    actionLogRepository: actionLogRepository,
  );
  final developerCacheService = LocalDeveloperCacheService(
    safeTrashService: safeTrashService,
    actionLogRepository: actionLogRepository,
    settingsService: settingsService,
  );
  final dependencyManagerService = LocalDependencyManagerService(
    actionLogRepository: actionLogRepository,
  );

  final schedulerService = SystemdSchedulerService();
  final automationService = LocalAutomationService(
    settingsService: settingsService,
    cleanupService: cleanupService,
    safeTrashService: safeTrashService,
    updateService: updateService,
    schedulerService: schedulerService,
    actionLogRepository: actionLogRepository,
    notificationService: notificationService,
    developerRepoService: developerService,
    gitMaintenanceService: gitMaintenanceService,
    dependencyManagerService: dependencyManagerService,
    developerCacheService: developerCacheService,
  );

  final dashboardController = DashboardController(
    scanner: storageScanner,
    automationService: automationService,
    notificationService: notificationService,
  );

  final fileFinderService = LocalFileFinderService(
    safeTrashService: safeTrashService,
    settingsService: settingsService,
    protectedLocationsRepository: protectedLocationsRepository,
  );
  final fileFinderController = FileFinderController(
    service: fileFinderService,
  );

  final duplicateService = LocalDuplicateService(
    safeTrashService: safeTrashService,
    settingsService: settingsService,
    protectedLocationsRepository: protectedLocationsRepository,
  );
  final duplicateController = DuplicateController(
    service: duplicateService,
  );

  final mediaIndexService = LocalMediaIndexService(
    repository: mediaIndexRepository,
    settingsService: settingsService,
  );
  final mediaLibraryController = MediaLibraryController(
    service: mediaIndexService,
  );
  final swipeReviewService = LocalSwipeReviewService(
    mediaIndexService: mediaIndexService,
    mediaIndexRepository: mediaIndexRepository,
    safeTrashService: safeTrashService,
  );
  final folderTargetService = LocalFolderTargetService(
    settingsService: settingsService,
    actionLogRepository: actionLogRepository,
    mediaIndexRepository: mediaIndexRepository,
    protectedLocationsRepository: protectedLocationsRepository,
    mediaIndexService: mediaIndexService,
  );
  final folderTargetsController = FolderTargetsController(
    service: folderTargetService,
  );
  final smartSessionService = LocalSmartSessionService();
  final smartSessionsController = SmartSessionsController(
    service: smartSessionService,
  );

  final rulesRepository = SqliteRulesRepository(database);
  final fileMover = SafeFileMover(actionLogRepository: actionLogRepository);

  final sortingRuleService = LocalSortingRuleService(
    rulesRepository: rulesRepository,
    actionLogRepository: actionLogRepository,
    safeTrashService: safeTrashService,
    protectedLocationsRepository: protectedLocationsRepository,
    settingsService: settingsService,
    fileMover: fileMover,
  );
  final automationController = AutomationController(
    service: sortingRuleService,
    automationService: automationService,
  );

  final audioOrganizerService = LocalAudioOrganizerService(
    safeTrashService: safeTrashService,
    actionLogRepository: actionLogRepository,
    mediaIndexService: mediaIndexService,
    mediaIndexRepository: mediaIndexRepository,
    fileMover: fileMover,
  );
  final audioOrganizerController = AudioOrganizerController(
    service: audioOrganizerService,
  );

  final documentOrganizerService = LocalDocumentOrganizerService(
    safeTrashService: safeTrashService,
    actionLogRepository: actionLogRepository,
    mediaIndexService: mediaIndexService,
    fileMover: fileMover,
  );
  final documentsOrganizerController = DocumentsOrganizerController(
    service: documentOrganizerService,
  );

  final downloadsInboxService = LocalDownloadsInboxService(
    safeTrashService: safeTrashService,
    settingsService: settingsService,
    actionLogRepository: actionLogRepository,
    sortingRuleService: sortingRuleService,
    fileMover: fileMover,
  );
  final downloadsInboxController = DownloadsInboxController(
    service: downloadsInboxService,
  );

  final activityService = LocalActivityService(
    actionLogRepository: actionLogRepository,
    trashIndexRepository: trashIndexRepository,
    safeTrashService: safeTrashService,
    fileMover: fileMover,
    mediaIndexRepository: mediaIndexRepository,
    settingsService: settingsService,
    developerRepoService: developerService,
    updateService: updateService,
  );
  final activityController = ActivityController(service: activityService);
  final developerController = DeveloperController(
    service: developerService,
    maintenanceService: gitMaintenanceService,
  );
  final developerCacheController = DeveloperCacheController(
    service: developerCacheService,
  );
  final dependencyManagerController = DependencyManagerController(
    service: dependencyManagerService,
  );
  unawaited(
    _checkWeeklyReviewNotification(
      mediaIndexRepository: mediaIndexRepository,
      notificationService: notificationService,
    ),
  );

  final smartCleanupService = LocalSmartCleanupService(
    safeTrashService: safeTrashService,
    cleanupService: cleanupService,
    duplicateService: duplicateService,
    scanCacheRepository: scanCacheRepository,
    protectedLocationsRepository: protectedLocationsRepository,
    settingsService: settingsService,
  );
  final smartCleanupController = SmartCleanupController(
    service: smartCleanupService,
    thumbnailLoader: duplicateService.loadThumbnail,
  );

  final recommendationsRepository = SqliteRecommendationsRepository(database);
  final ignoredItemsRepository = SqliteIgnoredItemsRepository(database);
  final autoCareSettingsRepository = SqliteAutoCareSettingsRepository(database);
  final attentionFeedEngine = DefaultAttentionFeedEngine(
    providers: <RecommendationProvider>[
      SmartCleanupRecommendationProvider(
        smartCleanupService,
        cachedResultLoader: () async => smartCleanupController.scanResult,
      ),
      DownloadsRecommendationProvider(downloadsInboxService),
      UpdatesRecommendationProvider(updateService),
    ],
    recommendationsRepository: recommendationsRepository,
    ignoredItemsRepository: ignoredItemsRepository,
  );
  final homeController = HomeController(
    attentionFeedEngine: attentionFeedEngine,
    storageScanner: storageScanner,
    updateService: updateService,
    automationService: automationService,
    autoCareSettingsRepository: autoCareSettingsRepository,
    safeTrashService: safeTrashService,
  );

  final storageExplorerService = LocalStorageExplorerService(
    scanCacheRepository: scanCacheRepository,
    protectedLocationsRepository: protectedLocationsRepository,
    safeTrashService: safeTrashService,
    settingsService: settingsService,
  );
  final externalDriveService = LinuxExternalDriveService();
  final externalDrivesController = ExternalDrivesController(
    service: externalDriveService,
  );
  final storageExplorerController = StorageExplorerController(
    service: storageExplorerService,
    externalDrivesController: externalDrivesController,
  );
  final storageTimelineService = LocalStorageTimelineService(
    snapshotsRepository: scanSnapshotsRepository,
  );
  final storageTimelineController = StorageTimelineController(
    service: storageTimelineService,
    onStartRecording: dashboardController.startScan,
  );
  final recoveryController = RecoveryController(
    safeTrashService: safeTrashService,
    potentialSavingsProvider: () async {
      final scan = smartCleanupController.scanResult ??
          await smartCleanupService.scan();
      return scan.items
          .where((item) => item.group.name != 'protected')
          .fold<int>(0, (sum, item) => sum + item.sizeBytes);
    },
  );
  final fileInboxService = LocalFileInboxService(
    inboxItemsRepository: inboxItemsRepository,
    reviewedMarkersRepository: reviewedMarkersRepository,
    settingsService: settingsService,
    safeTrashService: safeTrashService,
    protectedLocationsRepository: protectedLocationsRepository,
  );
  final filingPreferencesRepository = SqliteFilingPreferencesRepository(
    database,
  );
  final learnedFilingPreferencesService = LocalLearnedFilingPreferencesService(
    preferencesRepository: filingPreferencesRepository,
    settingsService: settingsService,
    folderPicker: fileInboxService.pickFolder,
  );
  final favouriteFoldersRepository = SqliteFavouriteFoldersRepository(database);
  final fileManagerIntegrationService = LocalFileManagerIntegrationService();
  final settingsBundleService = LocalSettingsBundleService(
    protectedLocationsRepository: protectedLocationsRepository,
    favouriteFoldersRepository: favouriteFoldersRepository,
    filingPreferencesRepository: filingPreferencesRepository,
    autoCareSettingsRepository: autoCareSettingsRepository,
  );
  final settingsController = SettingsController(
    notificationService: notificationService,
    trayService: trayService,
    safeTrashService: safeTrashService,
    learnedPreferencesService: learnedFilingPreferencesService,
    fileManagerIntegrationService: fileManagerIntegrationService,
    settingsBundleService: settingsBundleService,
  );
  final fileInboxController = FileInboxController(
    service: fileInboxService,
    externalDrivesController: externalDrivesController,
  );
  final autoCareService = LocalAutoCareService(
    autoCareSettingsRepository: autoCareSettingsRepository,
    settingsService: settingsService,
    actionLogRepository: actionLogRepository,
    notificationService: notificationService,
    schedulerService: SystemdSchedulerService(),
    smartCleanupService: smartCleanupService,
    cleanupService: cleanupService,
    safeTrashService: safeTrashService,
    protectedLocationsRepository: protectedLocationsRepository,
    updateService: updateService,
    fileInboxService: fileInboxService,
    onSyncSystemdAutoCare: (enabled) =>
        syncSystemdAutoCareUnit(enabled: enabled),
  );
  final autoCareController = AutoCareController(service: autoCareService);
  final placesService = LocalPlacesService(
    favouriteFoldersRepository: favouriteFoldersRepository,
    protectedLocationsRepository: protectedLocationsRepository,
  );
  final placesController = PlacesController(placesService);
  final inboxSwipeReviewService = LocalInboxSwipeReviewService(
    fileInboxService: fileInboxService,
    favouriteFoldersRepository: favouriteFoldersRepository,
    inboxItemsRepository: inboxItemsRepository,
    reviewedMarkersRepository: reviewedMarkersRepository,
    safeFileMover: fileMover,
    settingsService: settingsService,
    protectedLocationsRepository: protectedLocationsRepository,
    learnedFilingPreferencesService: learnedFilingPreferencesService,
  );

  final featureFlagService = DefaultFeatureFlagService(settingsService);
  final initialV2NavigationEnabled = await featureFlagService.isEnabled(
    V2FeatureFlag.newNavigation,
  );
  final initialV2HomeEnabled = await featureFlagService.isEnabled(
    V2FeatureFlag.newHome,
  );
  final initialV2StorageEnabled = await featureFlagService.isEnabled(
    V2FeatureFlag.newStorage,
  );
  final initialV2FileInboxEnabled = await featureFlagService.isEnabled(
    V2FeatureFlag.fileInbox,
  );
  final initialV2RecoveryEnabled = await featureFlagService.isEnabled(
    V2FeatureFlag.recovery,
  );
  final initialLabsEnabled = await featureFlagService.isEnabled(
    V2FeatureFlag.labs,
  );
  final savedV2DestinationName = await settingsService.getString(
    AppShell.lastVisitedV2DestinationKey,
  );
  var initialV2Destination = V2Destination.fromName(savedV2DestinationName);
  if (initialV2Destination == V2Destination.labs && !initialLabsEnabled) {
    initialV2Destination = V2Destination.home;
  }

  final fastNavigationService = LocalFastNavigationService(
    scanCacheRepository: scanCacheRepository,
    favouriteFoldersRepository: favouriteFoldersRepository,
    attentionFeedEngine: attentionFeedEngine,
    recommendationsLoader: () async => homeController.feedItems.isNotEmpty
        ? homeController.feedItems
        : await attentionFeedEngine.getActiveFeed(),
  );

  final operationJournalService = SettingsOperationJournalService(
    settingsService: settingsService,
    actionLogRepository: actionLogRepository,
    safeFileMover: fileMover,
    safeTrashService: safeTrashService,
  );
  final batchMoveRunner = ResumableBatchMoveRunner(
    journalService: operationJournalService,
    safeFileMover: fileMover,
  );

  runApp(
    StorageKeeperApp(
      featureFlagService: featureFlagService,
      settingsService: settingsService,
      initialV2NavigationEnabled: initialV2NavigationEnabled,
      initialV2HomeEnabled: initialV2HomeEnabled,
      initialV2StorageEnabled: initialV2StorageEnabled,
      initialV2FileInboxEnabled: initialV2FileInboxEnabled,
      initialV2RecoveryEnabled: initialV2RecoveryEnabled,
      initialLabsEnabled: initialLabsEnabled,
      initialV2Destination: initialV2Destination,
      homeController: homeController,
      storageExplorerController: storageExplorerController,
      smartCleanupController: smartCleanupController,
      storageTimelineController: storageTimelineController,
      recoveryController: recoveryController,
      fileInboxController: fileInboxController,
      inboxSwipeReviewService: inboxSwipeReviewService,
      dashboardController: dashboardController,
      cleanupController: cleanupController,
      fileFinderController: fileFinderController,
      duplicateController: duplicateController,
      mediaLibraryController: mediaLibraryController,
      swipeReviewService: swipeReviewService,
      folderTargetsController: folderTargetsController,
      smartSessionsController: smartSessionsController,
      audioOrganizerController: audioOrganizerController,
      documentsOrganizerController: documentsOrganizerController,
      downloadsInboxController: downloadsInboxController,
      autoCareController: autoCareController,
      automationController: automationController,
      updatesController: updatesController,
      activityController: activityController,
      developerController: developerController,
      developerCacheController: developerCacheController,
      dependencyManagerController: dependencyManagerController,
      settingsController: settingsController,
      placesController: placesController,
      externalDrivesController: externalDrivesController,
      initialOpenFolder: initialOpenFolder,
      trayService: trayService,
      fastNavigationService: fastNavigationService,
      operationJournalService: operationJournalService,
      batchMoveRunner: batchMoveRunner,
    ),
  );
}

Future<void> _checkWeeklyReviewNotification({
  required MediaIndexRepository mediaIndexRepository,
  required DesktopNotificationService notificationService,
}) async {
  try {
    final photos = await mediaIndexRepository.getAll(mediaType: 'photo');
    final weekAgo = DateTime.now().toUtc().subtract(const Duration(days: 7));
    final recentCount =
        photos.where((item) => item.dateTaken.isAfter(weekAgo)).length;
    if (recentCount > 0) {
      final estimatedMinutes = (recentCount / 28).ceil().clamp(1, 30);
      await notificationService.notifyWeeklyReview(
        newPhotoCount: recentCount,
        estimatedMinutes: estimatedMinutes,
      );
    }
  } catch (_) {
    // Weekly review check is best-effort and must never block app startup.
  }
}
