import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_shell.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/services/feature_flag_service.dart';
import 'package:storage_keeper/core/services/operation_journal_service.dart';
import 'package:storage_keeper/core/services/resumable_batch_move_runner.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/services/system_tray_service.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/activity/ui/activity_controller.dart';
import 'package:storage_keeper/features/auto_care/ui/auto_care_controller.dart';
import 'package:storage_keeper/features/automation/ui/automation_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/cleanup_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/duplicate_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/file_finder_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/dashboard_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/home_controller.dart';
import 'package:storage_keeper/features/developer/ui/dependency_manager_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/external_drives/ui/external_drives_controller.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_service.dart';
import 'package:storage_keeper/features/file_inbox/domain/inbox_swipe_review_service.dart';
import 'package:storage_keeper/features/file_inbox/ui/file_inbox_controller.dart';
import 'package:storage_keeper/features/media_review/domain/swipe_review_service.dart';
import 'package:storage_keeper/features/media_review/ui/audio_organizer_controller.dart';
import 'package:storage_keeper/features/media_review/ui/documents_organizer_controller.dart';
import 'package:storage_keeper/features/media_review/ui/downloads_inbox_controller.dart';
import 'package:storage_keeper/features/media_review/ui/folder_targets_controller.dart';
import 'package:storage_keeper/features/media_review/ui/media_library_controller.dart';
import 'package:storage_keeper/features/media_review/ui/smart_sessions_controller.dart';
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
    this.initialV2NavigationEnabled = false,
    this.initialV2HomeEnabled = false,
    this.initialV2StorageEnabled = false,
    this.initialV2FileInboxEnabled = false,
    this.initialV2RecoveryEnabled = false,
    this.initialLabsEnabled = false,
    this.initialV2Destination,
    this.homeController,
    this.storageExplorerController,
    this.smartCleanupController,
    this.storageTimelineController,
    this.recoveryController,
    this.fileInboxController,
    this.inboxSwipeReviewService,
    this.dashboardController,
    this.cleanupController,
    this.fileFinderController,
    this.duplicateController,
    this.mediaLibraryController,
    this.swipeReviewService,
    this.folderTargetsController,
    this.smartSessionsController,
    this.audioOrganizerController,
    this.documentsOrganizerController,
    this.downloadsInboxController,
    this.autoCareController,
    this.automationController,
    this.updatesController,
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
    super.key,
  });

  /// Theme mode used by [MaterialApp], defaulting to [ThemeMode.system].
  final ThemeMode themeMode;

  /// Optional feature-flag service controlling V2 navigation rollout.
  final FeatureFlagService? featureFlagService;

  /// Optional settings service used to persist the last visited destination.
  final SettingsService? settingsService;

  /// Initial state for [V2FeatureFlag.newNavigation] before async load finishes.
  final bool initialV2NavigationEnabled;

  /// Initial state for [V2FeatureFlag.newHome] before async load finishes.
  final bool initialV2HomeEnabled;

  /// Initial state for [V2FeatureFlag.newStorage] before async load finishes.
  final bool initialV2StorageEnabled;

  /// Initial state for [V2FeatureFlag.fileInbox] before async load finishes.
  final bool initialV2FileInboxEnabled;

  /// Initial state for [V2FeatureFlag.recovery] before async load finishes.
  final bool initialV2RecoveryEnabled;

  /// Initial state for [V2FeatureFlag.labs] before async load finishes.
  final bool initialLabsEnabled;

  /// Optional initial V2 destination displayed when V2 navigation is active.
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

  /// Optional controller wired to the Dashboard screen.
  final DashboardController? dashboardController;

  /// Optional controller wired to the Cleanup screen.
  final CleanupController? cleanupController;

  /// Optional controller wired to the Biggest & Forgotten files tools.
  final FileFinderController? fileFinderController;

  /// Optional controller wired to the Duplicates tool.
  final DuplicateController? duplicateController;

  /// Optional controller wired to the Media Library screen.
  final MediaLibraryController? mediaLibraryController;

  /// Optional service wired to full-screen Swipe Review.
  final SwipeReviewService? swipeReviewService;

  /// Optional controller wired to Media Review folder targets.
  final FolderTargetsController? folderTargetsController;

  /// Optional controller wired to Media Review smart sessions.
  final SmartSessionsController? smartSessionsController;

  /// Optional controller wired to Audio Organizer.
  final AudioOrganizerController? audioOrganizerController;

  /// Optional controller wired to Documents Organizer.
  final DocumentsOrganizerController? documentsOrganizerController;

  /// Optional controller wired to Downloads Inbox.
  final DownloadsInboxController? downloadsInboxController;

  /// Optional controller wired to the optional Auto Care feature.
  final AutoCareController? autoCareController;

  /// Optional controller wired to legacy Automation rules in Labs.
  final AutomationController? automationController;

  /// Optional controller wired to the Updates screen.
  final UpdatesController? updatesController;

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

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Storage Keeper',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: AppShell(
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
}
