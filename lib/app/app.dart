import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_shell.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/preview/domain/quick_look_service.dart';
import 'package:storage_keeper/core/preview/ui/quick_look_service_scope.dart';
import 'package:storage_keeper/core/services/feature_flag_service.dart';
import 'package:storage_keeper/core/services/operation_journal_service.dart';
import 'package:storage_keeper/core/services/resumable_batch_move_runner.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/services/system_tray_service.dart';
import 'package:storage_keeper/core/services/window_geometry_bridge.dart';
import 'package:storage_keeper/core/services/workspace_preferences_service.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/activity/ui/activity_controller.dart';
import 'package:storage_keeper/features/applications/ui/applications_controller.dart';
import 'package:storage_keeper/features/auto_care/ui/auto_care_controller.dart';
import 'package:storage_keeper/features/automation/ui/automation_controller.dart';
import 'package:storage_keeper/features/bulk_rename/domain/bulk_rename_service.dart';
import 'package:storage_keeper/features/dashboard/ui/dashboard_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/home_controller.dart';
import 'package:storage_keeper/features/developer/ui/dependency_manager_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/external_drives/ui/external_drives_controller.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_service.dart';
import 'package:storage_keeper/features/file_inbox/domain/inbox_swipe_review_service.dart';
import 'package:storage_keeper/features/file_inbox/ui/file_inbox_controller.dart';
import 'package:storage_keeper/features/media_review/domain/smart_session_service.dart';
import 'package:storage_keeper/features/places/ui/places_controller.dart';
import 'package:storage_keeper/features/settings/ui/settings_controller.dart';
import 'package:storage_keeper/features/storage/ui/recovery_controller.dart';
import 'package:storage_keeper/features/storage/ui/smart_cleanup_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_timeline_controller.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';

/// Root widget for the Storage Keeper desktop application.
class StorageKeeperApp extends StatelessWidget {
  /// Creates the root [StorageKeeperApp] widget.
  const StorageKeeperApp({
    this.themeMode = ThemeMode.system,
    this.featureFlagService,
    this.settingsService,
    this.initialLabsEnabled = false,
    this.initialV2Destination,
    this.homeController,
    this.storageExplorerController,
    this.smartCleanupController,
    this.storageTimelineController,
    this.recoveryController,
    this.fileInboxController,
    this.inboxSwipeReviewService,
    this.smartSessionService,
    this.bulkRenameService,
    this.dashboardController,
    this.autoCareController,
    this.automationController,
    this.updatesController,
    this.applicationsController,
    this.activityController,
    this.developerController,
    this.developerCacheController,
    this.dependencyManagerController,
    this.settingsController,
    this.placesController,
    this.externalDrivesController,
    this.initialOpenFolder,
    this.trayService,
    this.fastNavigationService,
    this.operationJournalService,
    this.batchMoveRunner,
    this.workspacePreferencesService,
    this.windowGeometryBridge,
    this.quickLookService,
    super.key,
  });

  /// Theme mode used by [MaterialApp], defaulting to [ThemeMode.system].
  final ThemeMode themeMode;

  /// Optional feature-flag service controlling V2 navigation rollout.
  final FeatureFlagService? featureFlagService;

  /// Optional settings service used to persist the last visited destination.
  final SettingsService? settingsService;

  /// Initial state for [V2FeatureFlag.labs] before async load finishes.
  final bool initialLabsEnabled;

  /// Optional initial destination displayed when the shell mounts.
  final V2Destination? initialV2Destination;

  /// Optional controller wired to the V2 Home screen.
  final HomeController? homeController;

  /// Optional controller wired to the V2 Storage Explorer screen.
  final StorageExplorerController? storageExplorerController;

  /// Optional controller wired to the V2 Smart Cleanup view.
  final SmartCleanupController? smartCleanupController;

  /// Optional controller wired to the V2 Storage Timeline view.
  final StorageTimelineController? storageTimelineController;

  /// Optional controller wired to the V2 Recovery view.
  final RecoveryController? recoveryController;

  /// Optional controller wired to the V2 File Inbox screen.
  final FileInboxController? fileInboxController;

  /// Optional service enabling Swipe Review 2.0 from the File Inbox.
  final InboxSwipeReviewService? inboxSwipeReviewService;

  /// Optional service providing curated Smart Sessions in the review workspace.
  final SmartSessionService? smartSessionService;

  /// Optional service enabling the Bulk Rename workflow (`REN-01`–`REN-08`).
  final BulkRenameService? bulkRenameService;

  /// Optional controller wired for storage scan triggering.
  final DashboardController? dashboardController;

  /// Optional controller wired to the optional Auto Care feature.
  final AutoCareController? autoCareController;

  /// Optional controller wired to legacy Automation rules in Labs.
  final AutomationController? automationController;

  /// Optional controller wired to the Updates screen.
  final UpdatesController? updatesController;

  /// Optional controller wired to the Applications area in Maintain.
  final ApplicationsController? applicationsController;

  /// Optional controller wired to the Activity screen.
  final ActivityController? activityController;

  /// Optional controller wired to the Developer screen.
  final DeveloperController? developerController;

  /// Optional controller wired to the Developer Cache & Build Cleaner.
  final DeveloperCacheController? developerCacheController;

  /// Optional controller wired to the Developer Dependency Manager.
  final DependencyManagerController? dependencyManagerController;

  /// Optional controller wired to the Settings screen.
  final SettingsController? settingsController;

  /// Optional controller wired to the Places screen.
  final PlacesController? placesController;

  /// Optional controller tracking connected external drives.
  final ExternalDrivesController? externalDrivesController;

  /// Optional folder path passed at launch (e.g. from Ubuntu Files).
  final String? initialOpenFolder;

  /// Optional desktop system tray & window bridge.
  final SystemTrayService? trayService;

  /// Optional fast navigation & universal search service (`Ctrl+K`).
  final FastNavigationService? fastNavigationService;

  /// Optional journal service for detecting and rolling back unfinished ops.
  final OperationJournalService? operationJournalService;

  /// Optional runner for resuming interrupted batch file moves.
  final ResumableBatchMoveRunner? batchMoveRunner;

  /// Optional service persisting sidebar, window, panel, and view preferences.
  final WorkspacePreferencesService? workspacePreferencesService;

  /// Optional bridge restoring and observing native desktop window geometry.
  final WindowGeometryBridge? windowGeometryBridge;

  /// Optional shared Quick Look preview service (`QLK-01` to `QLK-08`).
  final QuickLookService? quickLookService;

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp(
      title: 'Storage Keeper',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: AppShell(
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
        workspacePreferencesService: workspacePreferencesService,
        windowGeometryBridge: windowGeometryBridge,
      ),
    );
    final previewService = quickLookService;
    if (previewService == null) {
      return app;
    }
    return QuickLookServiceScope(
      service: previewService,
      child: app,
    );
  }
}
