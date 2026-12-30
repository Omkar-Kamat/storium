import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:storage_keeper/app/app.dart';
import 'package:storage_keeper/app/database_migration_error_screen.dart';
import 'package:storage_keeper/app/shell/app_shell.dart';
import 'package:storage_keeper/app/shell/method_channel_system_tray_service.dart';
import 'package:storage_keeper/app/shell/method_channel_window_geometry_bridge.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/auth/auth.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/operations/operations.dart';
import 'package:storage_keeper/core/preview/data/local_quick_look_service.dart';
import 'package:storage_keeper/core/preview/data/shared_thumbnail_cache.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/scanner/enumeration_models.dart';
import 'package:storage_keeper/core/scanner/filesystem_watcher.dart';
import 'package:storage_keeper/core/scanner/incremental_scan_service.dart';
import 'package:storage_keeper/core/scanner/index_scan_coordinator.dart';
import 'package:storage_keeper/core/scanner/lazy_analysis_service.dart';
import 'package:storage_keeper/core/scanner/persistent_scan_service.dart';
import 'package:storage_keeper/core/services/feature_flag_service.dart';
import 'package:storage_keeper/core/services/file_manager_integration_service.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_service.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/services/operation_journal_service.dart';
import 'package:storage_keeper/core/services/resumable_batch_move_runner.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/services/workspace_preferences_service.dart';
import 'package:storage_keeper/features/activity/data/local_activity_service.dart';
import 'package:storage_keeper/features/activity/ui/activity_controller.dart';
import 'package:storage_keeper/features/applications/data/local_application_service.dart';
import 'package:storage_keeper/features/applications/ui/applications_controller.dart';
import 'package:storage_keeper/features/auto_care/data/auto_care_file_change_trigger.dart';
import 'package:storage_keeper/features/auto_care/data/local_auto_care_service.dart';
import 'package:storage_keeper/features/auto_care/ui/auto_care_controller.dart';
import 'package:storage_keeper/features/automation/data/headless_cli_parser.dart';
import 'package:storage_keeper/features/automation/data/headless_task_runner.dart';
import 'package:storage_keeper/features/automation/data/local_automation_service.dart';
import 'package:storage_keeper/features/automation/data/local_sorting_rule_service.dart';
import 'package:storage_keeper/features/automation/data/systemd_scheduler_service.dart';
import 'package:storage_keeper/features/automation/ui/automation_controller.dart';
import 'package:storage_keeper/features/bulk_rename/data/local_bulk_rename_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_cleanup_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_duplicate_service.dart';
import 'package:storage_keeper/features/cleanup/data/perceptual_media_analysis_delegate.dart';
import 'package:storage_keeper/features/dashboard/data/default_attention_feed_engine.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/data/local_quick_care_service.dart';
import 'package:storage_keeper/features/dashboard/data/providers/downloads_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/data/providers/smart_cleanup_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/data/providers/updates_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/data/shared_index_storage_scanner.dart';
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
import 'package:storage_keeper/features/external_drives/domain/external_drive_models.dart';
import 'package:storage_keeper/features/external_drives/ui/external_drives_controller.dart';
import 'package:storage_keeper/features/fast_navigation/data/installed_apps_catalog.dart';
import 'package:storage_keeper/features/fast_navigation/data/local_fast_navigation_service.dart';
import 'package:storage_keeper/features/file_inbox/data/local_file_inbox_service.dart';
import 'package:storage_keeper/features/file_inbox/data/local_inbox_batch_service.dart';
import 'package:storage_keeper/features/file_inbox/data/local_inbox_swipe_review_service.dart';
import 'package:storage_keeper/features/file_inbox/ui/file_inbox_controller.dart';
import 'package:storage_keeper/features/media_review/data/local_downloads_inbox_service.dart';
import 'package:storage_keeper/features/media_review/data/local_smart_session_service.dart';
import 'package:storage_keeper/features/media_review/data/media_metadata_extractor.dart';
import 'package:storage_keeper/features/places/data/local_places_service.dart';
import 'package:storage_keeper/features/places/ui/places_controller.dart';
import 'package:storage_keeper/features/settings/data/local_settings_bundle_service.dart';
import 'package:storage_keeper/features/settings/ui/settings_controller.dart';
import 'package:storage_keeper/features/storage/data/local_smart_cleanup_service.dart';
import 'package:storage_keeper/features/storage/data/local_snapshot_retention_service.dart';
import 'package:storage_keeper/features/storage/data/local_storage_explorer_service.dart';
import 'package:storage_keeper/features/storage/data/local_storage_timeline_service.dart';
import 'package:storage_keeper/features/storage/ui/recovery_controller.dart';
import 'package:storage_keeper/features/storage/ui/smart_cleanup_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_timeline_controller.dart';
import 'package:storage_keeper/features/updates/data/local_update_service.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';

Future<void> main(List<String> args) async {
  if (isRunningAsRoot()) {
    stderr.writeln(
      'Storium cannot be run as root (AUTH-06). '
      'Run Storium as your normal desktop user; administrator tasks use Polkit.',
    );
    exit(1);
  }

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
  const migrationService = InstallationMigrationService();
  final migrationDetection = migrationService.detectInstallation();
  migrationService.migrateLegacyDataDirectoryIfNeeded();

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
  final scanSnapshotsRepository = SqliteScanSnapshotsRepository(database);
  final storageSnapshotsRepository = SqliteStorageSnapshotsRepository(database);
  final snapshotRetentionService = LocalSnapshotRetentionService(
    settingsService: settingsService,
    snapshotsRepository: storageSnapshotsRepository,
  );
  final protectedLocationsRepository =
      SqliteProtectedLocationsRepository(database);
  final safetyPolicy = DefaultSafetyPolicy(
    settingsService: settingsService,
    protectedLocationsRepository: protectedLocationsRepository,
  );
  final indexVolumeRepository = SqliteIndexVolumeRepository(database);
  final driveProfileRepository = SqliteDriveProfileRepository(database);
  final indexScanSessionRepository = SqliteIndexScanSessionRepository(database);
  final unifiedIndexRepository = SqliteUnifiedIndexRepository(database);
  final operationJournalRepository = SqliteOperationJournalRepository(database);
  final indexOperationUpdater = SqliteIndexOperationUpdater(
    database: database,
    indexRepository: unifiedIndexRepository,
  );
  final holdingDirPath =
      '${const AppDataPathResolver().resolveUserTrashDirectory().path}/files';
  late final LinuxExternalDriveService externalDriveService;
  final operationPipeline = DefaultOperationPipeline(
    safetyPolicy: safetyPolicy,
    fileSystem: LocalOperationFileSystem(),
    journalRepository: operationJournalRepository,
    actionLogRepository: actionLogRepository,
    trashIndexRepository: trashIndexRepository,
    holdingDirectoryPath: holdingDirPath,
    indexUpdater: indexOperationUpdater,
    driveVerifier: (
      path, {
      int? expectedDeviceId,
      bool requireWritable = false,
    }) async {
      final check = await externalDriveService.verifyDriveForPath(
        path,
        expectedDeviceId: expectedDeviceId,
        requireWritable: requireWritable,
      );
      return (
        isAvailable: check.isAvailable,
        reason: check.reason,
        isReadOnly: check.isReadOnly,
      );
    },
  );
  final operationScheduler = DefaultOperationScheduler(
    pipeline: operationPipeline,
  );
  final safeTrashService = DefaultSafeTrashService(
    trashIndexRepository: trashIndexRepository,
    actionLogRepository: actionLogRepository,
    settingsService: settingsService,
    safetyPolicy: safetyPolicy,
    protectedLocationsRepository: protectedLocationsRepository,
    journalRepository: operationJournalRepository,
    indexUpdater: indexOperationUpdater,
    operationPipeline: operationPipeline,
    operationScheduler: operationScheduler,
  );

  await migrationService.completePostSchemaMigration(
    database,
    detection: migrationDetection,
    onMigrateHolding: () async {
      final result = await safeTrashService.migrateV1HoldingItems();
      return result.migratedCount;
    },
    onMigrateAutomation: () => SystemdSchedulerService().cleanupLegacyUnits(),
    verifyRecoveryFilesOnDisk: false,
  );

  final inboxItemsRepository = SqliteInboxItemsRepository(database);
  final reviewedMarkersRepository = SqliteReviewedMarkersRepository(database);
  final persistentScanService = DefaultPersistentScanService(
    database: database,
    volumeRepository: indexVolumeRepository,
    sessionRepository: indexScanSessionRepository,
    indexRepository: unifiedIndexRepository,
  );
  final incrementalScanService = DefaultIncrementalScanService(
    database: database,
    volumeRepository: indexVolumeRepository,
    sessionRepository: indexScanSessionRepository,
    indexRepository: unifiedIndexRepository,
  );
  final indexScanCoordinator = DefaultIndexScanCoordinator(
    database: database,
    volumeRepository: indexVolumeRepository,
    sessionRepository: indexScanSessionRepository,
    indexRepository: unifiedIndexRepository,
    persistentScanService: persistentScanService,
    incrementalScanService: incrementalScanService,
    settingsService: settingsService,
  );
  final lazyAnalysisService = DefaultLazyAnalysisService(
    database: database,
    indexRepository: unifiedIndexRepository,
    coordinator: indexScanCoordinator,
    mediaDelegate: const PerceptualMediaAnalysisDelegate(),
  );
  final indexWatcher = InotifyFilesystemWatcher();
  final storageScanner = SharedIndexStorageScanner(
    unifiedIndexRepository: unifiedIndexRepository,
    indexVolumeRepository: indexVolumeRepository,
    indexScanSessionRepository: indexScanSessionRepository,
    coordinator: indexScanCoordinator,
    settingsService: settingsService,
    scanSnapshotsRepository: scanSnapshotsRepository,
    storageSnapshotsRepository: storageSnapshotsRepository,
    snapshotRetentionService: snapshotRetentionService,
    protectedLocationsRepository: protectedLocationsRepository,
    watcher: indexWatcher,
  );

  final cleanupService = LocalCleanupService(
    safeTrashService: safeTrashService,
    protectedLocationsRepository: protectedLocationsRepository,
    settingsService: settingsService,
    safetyPolicy: safetyPolicy,
  );

  final adminSessionService = DefaultAdminSessionService(
    settingsService: settingsService,
  );
  final updateService = LocalUpdateService(
    settingsService: settingsService,
    actionLogRepository: actionLogRepository,
    cleanupService: cleanupService,
    safetyPolicy: safetyPolicy,
    adminSessionService: adminSessionService,
  );
  final updatesController = UpdatesController(
    service: updateService,
    notificationService: notificationService,
    adminSessionService: adminSessionService,
  );
  final applicationService = LocalApplicationService(
    settingsService: settingsService,
    adminSessionService: adminSessionService,
    unifiedIndexRepository: unifiedIndexRepository,
    safeTrashService: safeTrashService,
    actionLogRepository: actionLogRepository,
    safetyPolicy: safetyPolicy,
  );
  final applicationsController = ApplicationsController(
    service: applicationService,
    adminSessionService: adminSessionService,
    onRebootDetected: () => unawaited(updatesController.checkNow()),
  );

  final developerService = LocalDeveloperRepoService(
    settingsService: settingsService,
    unifiedIndexRepository: unifiedIndexRepository,
  );
  final gitMaintenanceService = LocalGitMaintenanceService(
    actionLogRepository: actionLogRepository,
    settingsService: settingsService,
    safetyPolicy: safetyPolicy,
  );
  final developerCacheService = LocalDeveloperCacheService(
    safeTrashService: safeTrashService,
    actionLogRepository: actionLogRepository,
    settingsService: settingsService,
    unifiedIndexRepository: unifiedIndexRepository,
    safetyPolicy: safetyPolicy,
    operationPipeline: operationPipeline,
    operationScheduler: operationScheduler,
  );
  final dependencyManagerService = LocalDependencyManagerService(
    actionLogRepository: actionLogRepository,
    settingsService: settingsService,
    safetyPolicy: safetyPolicy,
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
    safetyPolicy: safetyPolicy,
  );

  final dashboardController = DashboardController(
    scanner: storageScanner,
    automationService: automationService,
    notificationService: notificationService,
  );

  final favouriteFoldersRepository = SqliteFavouriteFoldersRepository(database);
  final duplicateService = LocalDuplicateService(
    safeTrashService: safeTrashService,
    settingsService: settingsService,
    protectedLocationsRepository: protectedLocationsRepository,
    favouriteFoldersRepository: favouriteFoldersRepository,
    unifiedIndexRepository: unifiedIndexRepository,
    indexScanCoordinator: indexScanCoordinator,
    lazyAnalysisService: lazyAnalysisService,
  );

  final rulesRepository = SqliteRulesRepository(database);
  final fileMover = SafeFileMover(
    actionLogRepository: actionLogRepository,
    safetyPolicy: safetyPolicy,
    settingsService: settingsService,
    protectedLocationsRepository: protectedLocationsRepository,
    journalRepository: operationJournalRepository,
    trashIndexRepository: trashIndexRepository,
    operationPipeline: operationPipeline,
    operationScheduler: operationScheduler,
  );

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

  final downloadsInboxService = LocalDownloadsInboxService(
    safeTrashService: safeTrashService,
    settingsService: settingsService,
    actionLogRepository: actionLogRepository,
    sortingRuleService: sortingRuleService,
    fileMover: fileMover,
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
    updateService: updateService,
    operationPipeline: operationPipeline,
    operationScheduler: operationScheduler,
    scanCacheRepository: scanCacheRepository,
    unifiedIndexRepository: unifiedIndexRepository,
    indexScanCoordinator: indexScanCoordinator,
    protectedLocationsRepository: protectedLocationsRepository,
    settingsService: settingsService,
  );
  final smartCleanupController = SmartCleanupController(
    service: smartCleanupService,
    thumbnailLoader: duplicateService.loadThumbnail,
    protectLocation: (path, {label}) => protectedLocationsRepository.upsert(
      ProtectedLocationEntry(
        path: ProtectedLocationChecker.normalizePath(path),
        label: label ?? 'Preferred copy',
        createdAt: DateTime.now().toUtc(),
      ),
    ),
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
  externalDriveService = LinuxExternalDriveService(
    indexVolumeRepository: indexVolumeRepository,
    driveProfileRepository: driveProfileRepository,
    unifiedIndexRepository: unifiedIndexRepository,
    isDriveBusy: (mountPath, volumeKey) {
      return operationScheduler.activeAndQueued.any(
        (op) =>
            !op.state.isTerminal &&
            op.affectedPaths.any(
              (p) => p == mountPath || p.startsWith('$mountPath/'),
            ),
      );
    },
    onReconcileDrive: (drive, profile) async {
      final excludedAbsolute = profile.scanPreferences.excludedPaths
          .map((rel) => rel.startsWith('/') ? rel : '${drive.mountPath}/$rel')
          .toList(growable: false);
      final perfProfile = switch (profile.scanPreferences.resourceProfile) {
        'background' => ScanPerformanceProfile.lowPower,
        'fast' => ScanPerformanceProfile.maxSpeed,
        _ => ScanPerformanceProfile.balanced,
      };
      final result = await incrementalScanService.refresh(
        IncrementalRefreshRequest(
          rootPath: drive.mountPath,
          forceReconciliation: true,
          volumeKey: drive.volumeKey,
          mountPath: drive.mountPath,
          volumeLabel: drive.label,
          filesystemType: drive.fileSystemType,
          isRemovable: drive.isRemovable,
          protectedPaths: excludedAbsolute,
          performanceProfile: perfProfile,
        ),
      );
      return DriveReconcileResult(
        succeeded: true,
        message: 'Reconciled ${drive.label}: '
            '${result.createdCount} added, ${result.changedCount} updated, '
            '${result.deletedCount} removed.',
        addedCount: result.createdCount,
        updatedCount: result.changedCount,
        removedCount: result.deletedCount,
      );
    },
  );
  final storageTimelineService = LocalStorageTimelineService(
    snapshotsRepository: scanSnapshotsRepository,
    storageSnapshotsRepository: storageSnapshotsRepository,
    retentionService: snapshotRetentionService,
  );
  final quickCareService = LocalQuickCareService(
    smartCleanupService: smartCleanupService,
    updateService: updateService,
    downloadsInboxService: downloadsInboxService,
  );
  final homeController = HomeController(
    attentionFeedEngine: attentionFeedEngine,
    storageScanner: storageScanner,
    updateService: updateService,
    automationService: automationService,
    autoCareSettingsRepository: autoCareSettingsRepository,
    safeTrashService: safeTrashService,
    diskSpaceProvider: const LinuxDiskSpaceProvider(),
    externalDriveService: externalDriveService,
    storageTimelineService: storageTimelineService,
    settingsService: settingsService,
    quickCareService: quickCareService,
  );

  final sharedThumbnailCache = SharedThumbnailCache();
  final quickLookService = LocalQuickLookService(
    thumbnailCache: sharedThumbnailCache,
  );

  final storageExplorerService = LocalStorageExplorerService(
    scanCacheRepository: scanCacheRepository,
    unifiedIndexRepository: unifiedIndexRepository,
    indexScanSessionRepository: indexScanSessionRepository,
    protectedLocationsRepository: protectedLocationsRepository,
    safeTrashService: safeTrashService,
    settingsService: settingsService,
    quickLookService: quickLookService,
  );
  final externalDrivesController = ExternalDrivesController(
    service: externalDriveService,
  );
  final storageExplorerController = StorageExplorerController(
    service: storageExplorerService,
    externalDrivesController: externalDrivesController,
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
  final activityController = ActivityController(
    service: activityService,
    operationScheduler: operationScheduler,
    dashboardController: dashboardController,
    updatesController: updatesController,
    adminSessionService: adminSessionService,
    notificationFeed: notificationService,
    recoveryController: recoveryController,
  );
  final fileInboxService = LocalFileInboxService(
    inboxItemsRepository: inboxItemsRepository,
    reviewedMarkersRepository: reviewedMarkersRepository,
    settingsService: settingsService,
    safeTrashService: safeTrashService,
    protectedLocationsRepository: protectedLocationsRepository,
    unifiedIndexRepository: unifiedIndexRepository,
    indexScanCoordinator: indexScanCoordinator,
    thumbnailCache: sharedThumbnailCache,
  );
  final filingPreferencesRepository = SqliteFilingPreferencesRepository(
    database,
  );
  final learnedFilingPreferencesService = LocalLearnedFilingPreferencesService(
    preferencesRepository: filingPreferencesRepository,
    settingsService: settingsService,
    folderPicker: fileInboxService.pickFolder,
  );
  final fileManagerIntegrationService = LocalFileManagerIntegrationService(
    operationPipeline: operationPipeline,
    operationScheduler: operationScheduler,
    safetyPolicy: safetyPolicy,
  );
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
    adminSessionService: adminSessionService,
  );
  final inboxBatchService = LocalInboxBatchService(
    fileInboxService: fileInboxService,
    favouriteFoldersRepository: favouriteFoldersRepository,
    inboxItemsRepository: inboxItemsRepository,
    reviewedMarkersRepository: reviewedMarkersRepository,
    operationPipeline: operationPipeline,
    operationScheduler: operationScheduler,
    settingsService: settingsService,
    protectedLocationsRepository: protectedLocationsRepository,
    learnedFilingPreferencesService: learnedFilingPreferencesService,
  );
  final fileInboxController = FileInboxController(
    service: fileInboxService,
    externalDrivesController: externalDrivesController,
    batchService: inboxBatchService,
  );
  final autoCareService = LocalAutoCareService(
    autoCareSettingsRepository: autoCareSettingsRepository,
    settingsService: settingsService,
    actionLogRepository: actionLogRepository,
    notificationService: notificationService,
    schedulerService: schedulerService,
    smartCleanupService: smartCleanupService,
    cleanupService: cleanupService,
    safeTrashService: safeTrashService,
    protectedLocationsRepository: protectedLocationsRepository,
    updateService: updateService,
    fileInboxService: fileInboxService,
    adminSessionService: adminSessionService,
    sortingRuleService: sortingRuleService,
    learnedFilingPreferencesService: learnedFilingPreferencesService,
    safeFileMover: fileMover,
    safetyPolicy: safetyPolicy,
  );
  final autoCareController = AutoCareController(service: autoCareService);
  final homeRootPath = Platform.environment['HOME'];
  if (homeRootPath != null && homeRootPath.isNotEmpty) {
    final fileChangeTrigger = AutoCareFileChangeTrigger(
      watcher: indexWatcher,
      shouldSuppressRefresh: () async {
        final config = await autoCareService.loadConfig();
        return config.isPaused;
      },
      onRefreshIndex: (dirtyDirs, needsReconciliation) async {
        await indexScanCoordinator
            .openRoot(IndexScanCoordinatorRequest(rootPath: homeRootPath))
            .drain<void>();
      },
      onRefreshRecommendations: () async {
        await attentionFeedEngine.refresh();
      },
    );
    fileChangeTrigger.start();
  }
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
    quickLookService: quickLookService,
  );
  final smartSessionService = LocalSmartSessionService();
  final bulkRenameService = LocalBulkRenameService(
    operationPipeline: operationPipeline,
    operationScheduler: operationScheduler,
    safetyPolicy: safetyPolicy,
    indexRepository: unifiedIndexRepository,
    metadataExtractor: const MediaMetadataExtractor(),
  );

  final featureFlagService = DefaultFeatureFlagService(settingsService);
  final initialLabsEnabled = await featureFlagService.isEnabled(
    V2FeatureFlag.labs,
  );
  final savedV2DestinationName = await settingsService.getString(
    AppShell.lastVisitedV2DestinationKey,
  );
  final initialV2Destination =
      V2Destination.fromName(savedV2DestinationName) ?? V2Destination.home;
  final workspacePreferencesService =
      DefaultWorkspacePreferencesService(settingsService);
  final windowGeometryBridge = MethodChannelWindowGeometryBridge();

  final fastNavigationService = LocalFastNavigationService(
    scanCacheRepository: scanCacheRepository,
    unifiedIndexRepository: unifiedIndexRepository,
    indexVolumeRepository: indexVolumeRepository,
    favouriteFoldersRepository: favouriteFoldersRepository,
    protectedLocationsRepository: protectedLocationsRepository,
    settingsService: settingsService,
    attentionFeedEngine: attentionFeedEngine,
    recommendationsLoader: () async => homeController.feedItems.isNotEmpty
        ? homeController.feedItems
        : await attentionFeedEngine.getActiveFeed(),
    developerRepoService: developerService,
    projectsLoader: () async => developerController.allRepositories,
    installedAppsCatalog: LinuxInstalledAppsCatalog(),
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
      initialLabsEnabled: initialLabsEnabled,
      initialV2Destination: initialV2Destination,
      homeController: homeController,
      storageExplorerController: storageExplorerController,
      smartCleanupController: smartCleanupController,
      storageTimelineController: storageTimelineController,
      recoveryController: recoveryController,
      fileInboxController: fileInboxController,
      inboxSwipeReviewService: inboxSwipeReviewService,
      smartSessionService: smartSessionService,
      bulkRenameService: bulkRenameService,
      dashboardController: dashboardController,
      autoCareController: autoCareController,
      automationController: automationController,
      updatesController: updatesController,
      applicationsController: applicationsController,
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
      quickLookService: quickLookService,
      workspacePreferencesService: workspacePreferencesService,
      windowGeometryBridge: windowGeometryBridge,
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
