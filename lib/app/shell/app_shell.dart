import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_sidebar.dart';
import 'package:storage_keeper/app/shell/unfinished_operation_banner.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/services/feature_flag_service.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/services/operation_journal_service.dart';
import 'package:storage_keeper/core/services/operation_recovery_models.dart';
import 'package:storage_keeper/core/services/resumable_batch_move_runner.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/services/system_tray_service.dart';
import 'package:storage_keeper/core/services/window_geometry_bridge.dart';
import 'package:storage_keeper/core/services/workspace_preferences_service.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/activity/domain/activity_models.dart';
import 'package:storage_keeper/features/activity/ui/activity_controller.dart';
import 'package:storage_keeper/features/activity/ui/activity_page.dart';
import 'package:storage_keeper/features/applications/ui/applications_controller.dart';
import 'package:storage_keeper/features/auto_care/ui/auto_care_controller.dart';
import 'package:storage_keeper/features/automation/ui/automation_controller.dart';
import 'package:storage_keeper/features/bulk_rename/domain/bulk_rename_service.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';
import 'package:storage_keeper/features/dashboard/ui/dashboard_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/home_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/home_page.dart';
import 'package:storage_keeper/features/developer/ui/dependency_manager_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/external_drives/ui/external_drives_controller.dart';
import 'package:storage_keeper/features/fast_navigation/data/local_fast_navigation_service.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_models.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_service.dart';
import 'package:storage_keeper/features/fast_navigation/ui/command_palette_dialog.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_models.dart';
import 'package:storage_keeper/features/file_inbox/domain/inbox_swipe_review_service.dart';
import 'package:storage_keeper/features/file_inbox/ui/file_inbox_controller.dart';
import 'package:storage_keeper/features/file_inbox/ui/file_inbox_page.dart';
import 'package:storage_keeper/features/file_inbox/ui/inbox_swipe_review_controller.dart';
import 'package:storage_keeper/features/file_inbox/ui/inbox_swipe_review_page.dart';
import 'package:storage_keeper/features/labs/ui/labs_page.dart';
import 'package:storage_keeper/features/media_review/domain/smart_session_service.dart';
import 'package:storage_keeper/features/places/ui/places_controller.dart';
import 'package:storage_keeper/features/places/ui/places_page.dart';
import 'package:storage_keeper/features/settings/ui/settings_controller.dart';
import 'package:storage_keeper/features/settings/ui/settings_page.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_models.dart';
import 'package:storage_keeper/features/storage/domain/storage_explorer_models.dart';
import 'package:storage_keeper/features/storage/ui/recovery_controller.dart';
import 'package:storage_keeper/features/storage/ui/smart_cleanup_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_page.dart';
import 'package:storage_keeper/features/storage/ui/storage_timeline_controller.dart';
import 'package:storage_keeper/features/updates/ui/maintain_page.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';
import 'package:storage_keeper/features/updates/ui/updates_page.dart';

/// Main desktop application shell with side navigation and smooth page transitions.
class AppShell extends StatefulWidget {
  /// Creates the [AppShell].
  const AppShell({
    this.initialV2Destination,
    this.initialLabsEnabled = false,
    this.featureFlagService,
    this.settingsService,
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
    super.key,
  });

  /// Settings key used to remember the last visited V2 destination.
  static const String lastVisitedV2DestinationKey = 'v2_last_destination';

  /// Optional initial destination displayed when the shell mounts.
  final V2Destination? initialV2Destination;

  /// Initial state for [V2FeatureFlag.labs] before async load finishes.
  final bool initialLabsEnabled;

  /// Optional feature-flag service controlling optional Labs sidebar pinning.
  final FeatureFlagService? featureFlagService;

  /// Optional settings service used to persist the last visited destination.
  final SettingsService? settingsService;

  /// Optional controller shared with [HomePage].
  final HomeController? homeController;

  /// Optional controller shared with [StorageExplorerPage].
  final StorageExplorerController? storageExplorerController;

  /// Optional controller shared with [StorageExplorerPage] Smart Cleanup mode.
  final SmartCleanupController? smartCleanupController;

  /// Optional controller shared with [StorageExplorerPage] timeline mode.
  final StorageTimelineController? storageTimelineController;

  /// Optional controller shared with [StorageExplorerPage] Recovery mode.
  final RecoveryController? recoveryController;

  /// Optional controller shared with [FileInboxPage] in Organise.
  final FileInboxController? fileInboxController;

  /// Optional service enabling Swipe Review 2.0 from [FileInboxPage].
  final InboxSwipeReviewService? inboxSwipeReviewService;

  /// Optional service providing curated Smart Sessions in the review workspace.
  final SmartSessionService? smartSessionService;

  /// Optional service enabling the Bulk Rename workflow (`REN-01`–`REN-08`).
  final BulkRenameService? bulkRenameService;

  /// Optional controller shared for storage scan triggering.
  final DashboardController? dashboardController;

  /// Optional controller managing the optional Auto Care feature.
  final AutoCareController? autoCareController;

  /// Optional controller managing legacy sorting rules in Labs.
  final AutomationController? automationController;

  /// Optional controller managing read-only update checks in [UpdatesPage].
  final UpdatesController? updatesController;

  /// Optional controller managing installed application inventory and removal.
  final ApplicationsController? applicationsController;

  /// Optional controller managing read-only Git repository discovery.
  final DeveloperController? developerController;

  /// Optional controller managing Developer Cache & Build Cleaner.
  final DeveloperCacheController? developerCacheController;

  /// Optional controller managing Developer Dependency Manager.
  final DependencyManagerController? dependencyManagerController;

  /// Optional controller managing the Activity log & Weekly Report Card.
  final ActivityController? activityController;

  /// Optional controller managing application preferences in [SettingsPage].
  final SettingsController? settingsController;

  /// Optional controller managing Favourite Folders and Protected Locations.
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

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const List<LogicalKeyboardKey> _numberKeys = <LogicalKeyboardKey>[
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
  ];

  late V2Destination _selectedV2Destination;
  late bool _isLabsEnabled;
  bool _isSidebarCollapsed = false;
  WorkspaceLayoutPreferences _layoutPreferences =
      const WorkspaceLayoutPreferences();
  StorageViewMode? _pendingStorageViewMode;
  SettingsSection? _pendingSettingsSection;
  ActivityTab? _pendingActivityTab;
  bool _isCommandPaletteOpen = false;
  bool _hasUserNavigated = false;
  List<UnfinishedOperationSummary> _unfinishedOperations =
      const <UnfinishedOperationSummary>[];
  bool _isRecoveringOperation = false;
  String? _recoveryStatusMessage;

  @override
  void initState() {
    super.initState();
    _selectedV2Destination = widget.initialV2Destination ?? V2Destination.home;
    _isLabsEnabled = widget.initialLabsEnabled;
    unawaited(widget.trayService?.initialize(onAction: _handleTrayAction));
    unawaited(widget.developerController?.initialize());
    unawaited(widget.externalDrivesController?.initialize());
    final openFolder = widget.initialOpenFolder?.trim();
    if (openFolder != null && openFolder.isNotEmpty) {
      _selectedV2Destination = V2Destination.storage;
      _hasUserNavigated = true;
      unawaited(widget.storageExplorerController?.browseRoot(openFolder));
    }
    unawaited(_loadShellPreferences());
    unawaited(_detectUnfinishedOperations());
  }

  Future<void> _detectUnfinishedOperations() async {
    final journal = widget.operationJournalService;
    if (journal == null) {
      return;
    }
    try {
      final detected = await journal.detectUnfinishedOperations();
      if (!mounted || detected.isEmpty) {
        return;
      }
      setState(() {
        _unfinishedOperations = detected;
      });
    } catch (_) {
      // Non-fatal: startup detection should never block app launch.
    }
  }

  WorkspacePreferencesService? get _resolvedWorkspacePreferencesService {
    if (widget.workspacePreferencesService != null) {
      return widget.workspacePreferencesService;
    }
    final settings = widget.settingsService;
    if (settings == null) {
      return null;
    }
    return DefaultWorkspacePreferencesService(settings);
  }

  Future<void> _loadShellPreferences() async {
    final flagService = widget.featureFlagService;
    final settingsService = widget.settingsService;
    final prefsService = _resolvedWorkspacePreferencesService;

    var nextLabs = _isLabsEnabled;
    if (flagService != null) {
      nextLabs = await flagService.isEnabled(V2FeatureFlag.labs);
    }

    V2Destination? restoredDestination;
    if (settingsService != null &&
        widget.initialV2Destination == null &&
        !_hasUserNavigated) {
      final savedName = await settingsService.getString(
        AppShell.lastVisitedV2DestinationKey,
      );
      restoredDestination = V2Destination.fromName(savedName);
    }

    WorkspaceLayoutPreferences? loadedLayout;
    if (prefsService != null) {
      loadedLayout = await prefsService.load();
      final geometryBridge = widget.windowGeometryBridge;
      if (geometryBridge != null) {
        unawaited(
          geometryBridge.initialize(
            initialGeometry: loadedLayout.windowGeometry,
            onGeometryChanged: (geometry) {
              unawaited(prefsService.setWindowGeometry(geometry));
            },
          ),
        );
      }
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _isLabsEnabled = nextLabs;
      if (loadedLayout != null) {
        _layoutPreferences = loadedLayout;
        _isSidebarCollapsed = loadedLayout.sidebarCollapsed;
      }
      if (restoredDestination != null && !_hasUserNavigated) {
        _selectedV2Destination = restoredDestination;
      }
    });
  }

  void _toggleSidebarCollapsed() {
    final next = !_isSidebarCollapsed;
    setState(() {
      _isSidebarCollapsed = next;
    });
    unawaited(
      _resolvedWorkspacePreferencesService?.setSidebarCollapsed(
        collapsed: next,
      ),
    );
  }

  Future<void> _refreshFeatureFlags() async {
    final flagService = widget.featureFlagService;
    if (flagService == null) {
      return;
    }
    final nextLabs = await flagService.isEnabled(V2FeatureFlag.labs);
    if (!mounted) {
      return;
    }
    setState(() {
      _isLabsEnabled = nextLabs;
    });
  }

  void _handleTrayAction(TrayAction action) {
    if (!mounted) {
      return;
    }
    switch (action) {
      case TrayAction.open:
        unawaited(widget.trayService?.showWindow());
      case TrayAction.quickClean:
        _selectV2Destination(V2Destination.storage);
      case TrayAction.checkUpdates:
        _selectV2Destination(V2Destination.maintain);
        unawaited(widget.updatesController?.checkNow());
      case TrayAction.swipeReview:
        _selectV2Destination(V2Destination.organise);
      case TrayAction.quit:
        unawaited(widget.trayService?.quit());
    }
  }

  void _selectV2Destination(V2Destination destination) {
    _hasUserNavigated = true;
    unawaited(
      widget.settingsService?.setString(
        AppShell.lastVisitedV2DestinationKey,
        destination.name,
      ),
    );
    if (destination == _selectedV2Destination) {
      return;
    }
    setState(() {
      _selectedV2Destination = destination;
    });
    if (destination == V2Destination.home) {
      unawaited(widget.homeController?.refreshInBackground());
    }
  }

  void _openRecommendation(RecommendationAction action) {
    switch (action.destination) {
      case 'storage':
        final tab = action.parameters['tab'];
        final mode = action.parameters['mode'];
        if (widget.smartCleanupController != null) {
          if (mode == 'hibernation' &&
              widget.developerController != null &&
              widget.developerCacheController != null &&
              widget.developerController!.scanFolders.isNotEmpty) {
            _pendingStorageViewMode = StorageViewMode.hibernation;
          } else if (mode == 'smart_cleanup' ||
              tab == 'duplicates' ||
              tab == 'cleanup') {
            _pendingStorageViewMode = StorageViewMode.smartCleanup;
            final group = _parseSmartCleanupGroup(action.parameters['group']);
            final filter = _parseSmartCleanupFilter(
              action.parameters['filter'] ??
                  (tab == 'duplicates'
                      ? 'duplicates'
                      : tab == 'cleanup'
                          ? 'cachesAndBuildOutput'
                          : null),
            );
            widget.smartCleanupController!.setGroupAndFilter(
              group: group,
              filter: filter,
            );
          }
        }
        _selectV2Destination(V2Destination.storage);
      case 'organise':
        _selectV2Destination(V2Destination.organise);
      case 'maintain':
        widget.updatesController?.setSecurityOnly(
          action.parameters['filter'] == 'security',
        );
        _selectV2Destination(V2Destination.maintain);
      case 'labs':
        _openLabsScreen();
      default:
        _selectV2Destination(V2Destination.home);
    }
  }

  Widget _buildV2Page(V2Destination destination) {
    return switch (destination) {
      V2Destination.home => HomePage(
        key: const ValueKey(V2Destination.home),
        controller: widget.homeController,
        onOpenRecommendation: _openRecommendation,
      ),
      V2Destination.storage => widget.storageExplorerController == null
          ? const Center(
              key: ValueKey(V2Destination.storage),
              child: EmptyState.disconnected(
                icon: Icons.folder_open_outlined,
                title: 'Storage Explorer unavailable',
                description: 'Storage explorer service is not connected.',
              ),
            )
          : StorageExplorerPage(
              key: const ValueKey(V2Destination.storage),
              controller: widget.storageExplorerController!,
              smartCleanupController: widget.smartCleanupController,
              timelineController: widget.storageTimelineController,
              recoveryController: widget.recoveryController,
              bulkRenameService: widget.bulkRenameService,
              developerController: widget.developerController,
              hibernationController: widget.developerCacheController,
              externalDrivesController: widget.externalDrivesController,
              onOrganiseExternalDrive: (drive) {
                _selectV2Destination(V2Destination.organise);
                unawaited(
                  widget.fileInboxController?.addWatchedFolder(drive.mountPath),
                );
              },
              onSendToSwipeReview: widget.inboxSwipeReviewService == null
                  ? null
                  : _openSwipeReviewFromExplorer,
              onSendToFileInbox: widget.fileInboxController == null
                  ? null
                  : (entry) {
                      final folderPath =
                          entry.isFolder ? entry.path : entry.parentPath;
                      _selectV2Destination(V2Destination.organise);
                      unawaited(
                        widget.fileInboxController?.addWatchedFolder(
                          folderPath,
                        ),
                      );
                    },
              showHibernation:
                  widget.developerController?.scanFolders.isNotEmpty ?? false,
              onManageDevFolders: () =>
                  _selectV2Destination(V2Destination.settings),
              initialViewMode:
                  _pendingStorageViewMode ?? StorageViewMode.explorer,
              workspacePreferencesService: _resolvedWorkspacePreferencesService,
              initialDetailPanelRatio: _layoutPreferences.panelRatioFor(
                'storage_preview',
              ),
              onRefreshStorage: widget.dashboardController == null
                  ? null
                  : () => widget.dashboardController!.startScan(
                        forceFullRescan: true,
                      ),
            ),
      V2Destination.organise => widget.fileInboxController == null
          ? const Center(
              key: ValueKey(V2Destination.organise),
              child: EmptyState.disconnected(
                icon: Icons.inbox_outlined,
                title: 'File Inbox unavailable',
                description: 'File inbox service is not connected.',
              ),
            )
          : FileInboxPage(
              key: const ValueKey(V2Destination.organise),
              controller: widget.fileInboxController!,
              swipeReviewService: widget.inboxSwipeReviewService,
              smartSessionService: widget.smartSessionService,
              bulkRenameService: widget.bulkRenameService,
            ),
      V2Destination.maintain => MaintainPage(
        key: const ValueKey(V2Destination.maintain),
        updatesController: widget.updatesController,
        applicationsController: widget.applicationsController,
      ),
      V2Destination.activity => ActivityPage(
        key: const ValueKey(V2Destination.activity),
        controller: widget.activityController,
        initialTab: _pendingActivityTab,
        onNotificationAction: _handleNotificationAction,
      ),
      V2Destination.settings => SettingsPage(
        key: const ValueKey(V2Destination.settings),
        controller: widget.settingsController,
        autoCareController: widget.autoCareController,
        developerController: widget.developerController,
        onOpenPlaces: widget.placesController == null ? null : _openPlacesScreen,
        onOpenLabs: _openLabsScreen,
        initialSection: _pendingSettingsSection,
      ),
    };
  }

  Map<ShortcutActivator, VoidCallback> _buildShortcuts() {
    final ordered = <V2Destination>[
      ...V2Destination.primaryValues,
      ...V2Destination.footerValues,
    ];
    return <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.keyK, control: true):
          _openCommandPalette,
      const SingleActivator(LogicalKeyboardKey.keyB, control: true):
          _toggleSidebarCollapsed,
      const SingleActivator(LogicalKeyboardKey.comma, control: true): () =>
          _selectV2Destination(V2Destination.settings),
      const SingleActivator(LogicalKeyboardKey.f5): _refreshCurrentDestination,
      const SingleActivator(LogicalKeyboardKey.keyR, control: true):
          _refreshCurrentDestination,
      for (var i = 0; i < ordered.length && i < _numberKeys.length; i++)
        SingleActivator(_numberKeys[i], alt: true): () =>
            _selectV2Destination(ordered[i]),
      const SingleActivator(LogicalKeyboardKey.keyL, alt: true, shift: true):
          _openLabsScreen,
    };
  }

  void _refreshCurrentDestination() {
    switch (_selectedV2Destination) {
      case V2Destination.home:
        unawaited(widget.homeController?.refreshInBackground());
      case V2Destination.storage:
        unawaited(widget.storageExplorerController?.load(forceReloadIndex: true));
      case V2Destination.organise:
        unawaited(widget.fileInboxController?.refresh());
      case V2Destination.maintain:
        unawaited(widget.updatesController?.checkNow());
      case V2Destination.activity:
        unawaited(widget.activityController?.refresh());
      case V2Destination.settings:
        unawaited(widget.settingsController?.initialize());
    }
    if (mounted) {
      showAppToast(
        context: context,
        message: 'Refreshing ${_selectedV2Destination.label}…',
        icon: Icons.refresh,
        duration: const Duration(seconds: 2),
      );
    }
  }

  FastNavigationService get _resolvedFastNavigationService =>
      widget.fastNavigationService ??
      LocalFastNavigationService(
        recommendationsLoader: widget.homeController == null
            ? null
            : () async => widget.homeController!.feedItems,
      );

  Future<void> _openCommandPalette() async {
    if (_isCommandPaletteOpen || !mounted) {
      return;
    }
    _isCommandPaletteOpen = true;
    try {
      final selected = await showCommandPaletteDialog(
        context: context,
        service: _resolvedFastNavigationService,
        includeLabs: _isLabsEnabled,
        includeHibernation:
            widget.developerController?.scanFolders.isNotEmpty ?? false,
      );
      if (selected != null && mounted) {
        await _handleFastNavigationItem(selected);
      }
    } finally {
      _isCommandPaletteOpen = false;
    }
  }

  Future<void> _handleFastNavigationItem(FastNavigationItem item) async {
    switch (item.category) {
      case FastNavigationCategory.action:
        await _executeFastAction(item.actionKind);
      case FastNavigationCategory.screen:
        _navigateToScreenTarget(item.screenTarget);
      case FastNavigationCategory.setting:
        _pendingSettingsSection = item.settingsSection;
        _selectV2Destination(V2Destination.settings);
      case FastNavigationCategory.recommendation:
        if (item.recommendationAction != null) {
          _openRecommendation(item.recommendationAction!);
        }
      case FastNavigationCategory.favourite:
      case FastNavigationCategory.folder:
        _pendingStorageViewMode = StorageViewMode.explorer;
        _selectV2Destination(V2Destination.storage);
        if (item.path != null && widget.storageExplorerController != null) {
          await widget.storageExplorerController!.navigateTo(item.path!);
        }
      case FastNavigationCategory.project:
        if (widget.developerController != null) {
          _selectV2Destination(V2Destination.maintain);
        } else {
          _pendingStorageViewMode = StorageViewMode.explorer;
          _selectV2Destination(V2Destination.storage);
          if (item.path != null && widget.storageExplorerController != null) {
            await widget.storageExplorerController!.navigateTo(item.path!);
          }
        }
      case FastNavigationCategory.app:
        _selectV2Destination(V2Destination.maintain);
      case FastNavigationCategory.file:
        _pendingStorageViewMode = StorageViewMode.explorer;
        _selectV2Destination(V2Destination.storage);
        if (item.path != null && widget.storageExplorerController != null) {
          final folder = item.parentFolderPath;
          if (folder != null && folder.isNotEmpty) {
            await widget.storageExplorerController!.navigateTo(folder);
          } else {
            await widget.storageExplorerController!.load();
          }
          final entries =
              widget.storageExplorerController!.snapshot?.entries;
          if (entries != null) {
            for (final entry in entries) {
              if (entry.path == item.path) {
                await widget.storageExplorerController!.selectEntry(entry);
                break;
              }
            }
          }
        }
    }
  }

  Future<void> _executeFastAction(FastNavigationActionKind? action) async {
    switch (action) {
      case FastNavigationActionKind.cleanNow:
        if (widget.smartCleanupController != null) {
          _pendingStorageViewMode = StorageViewMode.smartCleanup;
          unawaited(widget.smartCleanupController!.load());
        }
        _selectV2Destination(V2Destination.storage);
      case FastNavigationActionKind.startQuickReview:
        _selectV2Destination(V2Destination.organise);
        final swipeService = widget.inboxSwipeReviewService;
        final inboxController = widget.fileInboxController;
        if (swipeService != null && inboxController != null && mounted) {
          if (inboxController.allItems.isEmpty) {
            await inboxController.refresh();
          }
          if (!mounted) {
            return;
          }
          final reviewController = InboxSwipeReviewController(
            service: swipeService,
            availableItems: inboxController.visibleItems.isNotEmpty
                ? inboxController.visibleItems
                : inboxController.allItems,
            smartSessionService: widget.smartSessionService,
          );
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => InboxSwipeReviewPage(
                controller: reviewController,
              ),
            ),
          );
          reviewController.dispose();
          if (mounted) {
            await inboxController.refresh();
          }
        }
      case FastNavigationActionKind.checkUpdates:
        _selectV2Destination(V2Destination.maintain);
        if (widget.updatesController != null) {
          unawaited(widget.updatesController!.checkNow());
        }
      case FastNavigationActionKind.scanStorage:
        _selectV2Destination(V2Destination.home);
        unawaited(widget.dashboardController?.startScan(forceFullRescan: true));
      case FastNavigationActionKind.openRecovery:
        _pendingActivityTab = ActivityTab.recovery;
        _selectV2Destination(V2Destination.activity);
      case FastNavigationActionKind.openTimeline:
        _pendingStorageViewMode = StorageViewMode.timeline;
        _selectV2Destination(V2Destination.storage);
      case FastNavigationActionKind.openAutoCare:
        _pendingSettingsSection = SettingsSection.autoCare;
        _selectV2Destination(V2Destination.settings);
      case FastNavigationActionKind.toggleSidebar:
        _toggleSidebarCollapsed();
      case FastNavigationActionKind.refreshCurrent:
        _refreshCurrentDestination();
      case FastNavigationActionKind.openActivity:
        _pendingActivityTab = ActivityTab.operationsAndHistory;
        _selectV2Destination(V2Destination.activity);
      case FastNavigationActionKind.openSettings:
        _pendingSettingsSection = null;
        _selectV2Destination(V2Destination.settings);
      case FastNavigationActionKind.openPlaces:
        _openPlacesScreen();
      case null:
        break;
    }
  }

  void _navigateToScreenTarget(FastNavigationScreenTarget? target) {
    if (target == null) {
      return;
    }

    switch (target) {
      case FastNavigationScreenTarget.home:
        _selectV2Destination(V2Destination.home);
      case FastNavigationScreenTarget.storage:
        _pendingStorageViewMode = StorageViewMode.explorer;
        _selectV2Destination(V2Destination.storage);
      case FastNavigationScreenTarget.smartCleanup:
        _pendingStorageViewMode = StorageViewMode.smartCleanup;
        _selectV2Destination(V2Destination.storage);
      case FastNavigationScreenTarget.timeline:
        _pendingStorageViewMode = StorageViewMode.timeline;
        _selectV2Destination(V2Destination.storage);
      case FastNavigationScreenTarget.recovery:
        _pendingActivityTab = ActivityTab.recovery;
        _selectV2Destination(V2Destination.activity);
      case FastNavigationScreenTarget.hibernation:
        _pendingStorageViewMode = StorageViewMode.hibernation;
        _selectV2Destination(V2Destination.storage);
      case FastNavigationScreenTarget.organise:
        _selectV2Destination(V2Destination.organise);
      case FastNavigationScreenTarget.maintain:
        _selectV2Destination(V2Destination.maintain);
      case FastNavigationScreenTarget.activity:
        _pendingActivityTab = ActivityTab.operationsAndHistory;
        _selectV2Destination(V2Destination.activity);
      case FastNavigationScreenTarget.settings:
        _pendingSettingsSection = null;
        _selectV2Destination(V2Destination.settings);
      case FastNavigationScreenTarget.places:
        _openPlacesScreen();
      case FastNavigationScreenTarget.autoCare:
        _pendingSettingsSection = SettingsSection.autoCare;
        _selectV2Destination(V2Destination.settings);
      case FastNavigationScreenTarget.labs:
        _openLabsScreen();
    }
  }

  void _handleNotificationAction(NotificationActionTarget target) {
    switch (target) {
      case NotificationActionTarget.openActivity:
        _pendingActivityTab = ActivityTab.operationsAndHistory;
        _selectV2Destination(V2Destination.activity);
      case NotificationActionTarget.openRecovery:
        _pendingActivityTab = ActivityTab.recovery;
        _selectV2Destination(V2Destination.activity);
      case NotificationActionTarget.openMaintain:
        _selectV2Destination(V2Destination.maintain);
      case NotificationActionTarget.openOrganise:
        _selectV2Destination(V2Destination.organise);
      case NotificationActionTarget.openHome:
        _selectV2Destination(V2Destination.home);
      case NotificationActionTarget.openDeveloper:
        _openLabsScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final sidebar = V2Sidebar(
      selectedDestination: _selectedV2Destination,
      onDestinationSelected: _selectV2Destination,
      isCollapsed: _isSidebarCollapsed,
      onToggleCollapsed: _toggleSidebarCollapsed,
      onOpenSearch: _openCommandPalette,
    );

    final activePage = _buildV2Page(_selectedV2Destination);

    return CallbackShortcuts(
      bindings: _buildShortcuts(),
      child: Focus(
        autofocus: true,
        child: FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: Scaffold(
            body: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FocusTraversalGroup(child: sidebar),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      UnfinishedOperationBanner(
                        operations: _unfinishedOperations,
                        isBusy: _isRecoveringOperation,
                        statusMessage: _recoveryStatusMessage,
                        onResume: _resumeUnfinishedOperation,
                        onRollback: _rollbackUnfinishedOperation,
                        onDiscard: _discardUnfinishedOperation,
                        onDismiss: () {
                          setState(() {
                            _unfinishedOperations =
                                const <UnfinishedOperationSummary>[];
                            _recoveryStatusMessage = null;
                          });
                        },
                      ),
                      if (widget.activityController != null &&
                          _selectedV2Destination != V2Destination.activity)
                        _NonBlockingOperationsStrip(
                          controller: widget.activityController!,
                          onOpenActivity: () {
                            _pendingActivityTab =
                                ActivityTab.operationsAndHistory;
                            _selectV2Destination(V2Destination.activity);
                          },
                        ),
                      Expanded(
                        child: FocusTraversalGroup(
                          child: AnimatedSwitcher(
                            duration: disableAnimations
                                ? Duration.zero
                                : const Duration(milliseconds: 220),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, animation) {
                              if (disableAnimations) {
                                return child;
                              }
                              final slideAnimation = Tween<Offset>(
                                begin: const Offset(0, 0.015),
                                end: Offset.zero,
                              ).animate(animation);

                              return FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: slideAnimation,
                                  child: child,
                                ),
                              );
                            },
                            child: activePage,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _resumeUnfinishedOperation(
    UnfinishedOperationSummary summary,
  ) async {
    setState(() {
      _isRecoveringOperation = true;
      _recoveryStatusMessage = null;
    });
    try {
      switch (summary.kind) {
        case LongOperationKind.storageScan:
          _selectV2Destination(V2Destination.home);
          unawaited(
            widget.dashboardController?.startScan(
              rootPath: summary.rootOrTarget,
            ),
          );
          if (mounted) {
            setState(() {
              _unfinishedOperations = _unfinishedOperations
                  .where((op) => op.id != summary.id)
                  .toList(growable: false);
              _recoveryStatusMessage = 'Resumed storage scan.';
            });
          }
        case LongOperationKind.reviewSession:
          final swipeService = widget.inboxSwipeReviewService;
          final inboxController = widget.fileInboxController;
          _selectV2Destination(V2Destination.organise);
          if (swipeService != null && inboxController != null && mounted) {
            if (inboxController.allItems.isEmpty) {
              await inboxController.refresh();
            }
            final saved = await swipeService.loadSessionState();
            if (!mounted) {
              return;
            }
            setState(() {
              _unfinishedOperations = _unfinishedOperations
                  .where((op) => op.id != summary.id)
                  .toList(growable: false);
            });
            final reviewController = InboxSwipeReviewController(
              service: swipeService,
              availableItems: inboxController.visibleItems.isNotEmpty
                  ? inboxController.visibleItems
                  : inboxController.allItems,
              smartSessionService: widget.smartSessionService,
              resumedSession: saved,
            );
            await Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) =>
                    InboxSwipeReviewPage(controller: reviewController),
              ),
            );
            reviewController.dispose();
            if (mounted) {
              await inboxController.refresh();
            }
          }
        case LongOperationKind.batchMove:
        case LongOperationKind.batchRecovery:
        case LongOperationKind.batchRestore:
          final journal = widget.operationJournalService;
          final runner = widget.batchMoveRunner;
          if (journal != null && runner != null) {
            final record = await journal.getRecord(summary.id);
            if (record != null) {
              final session = await runner.resumeBatch(record);
              final finalRecord = await session.result;
              if (!mounted) {
                return;
              }
              if (finalRecord.status == LongOperationStatus.completed) {
                setState(() {
                  _unfinishedOperations = _unfinishedOperations
                      .where((op) => op.id != summary.id)
                      .toList(growable: false);
                  _recoveryStatusMessage =
                      'Resumed and finished ${finalRecord.title} (${finalRecord.completedCount} moved).';
                });
              } else {
                final refreshed = await journal.detectUnfinishedOperations();
                if (!mounted) {
                  return;
                }
                setState(() {
                  _unfinishedOperations = refreshed;
                  _recoveryStatusMessage = finalRecord.errorMessage;
                });
              }
            }
          }
      }
    } finally {
      if (mounted) {
        setState(() {
          _isRecoveringOperation = false;
        });
      }
    }
  }

  Future<void> _rollbackUnfinishedOperation(
    UnfinishedOperationSummary summary,
  ) async {
    final journal = widget.operationJournalService;
    if (journal == null) {
      return;
    }
    setState(() {
      _isRecoveringOperation = true;
      _recoveryStatusMessage = null;
    });
    try {
      final result = await journal.rollbackOperation(summary.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _unfinishedOperations = _unfinishedOperations
            .where((op) => op.id != summary.id)
            .toList(growable: false);
        _recoveryStatusMessage = result.isClean
            ? 'Rolled back ${result.revertedCount} ${result.revertedCount == 1 ? 'item' : 'items'} using the action log.'
            : 'Rolled back ${result.revertedCount} items (${result.failedCount} could not be reverted).';
      });
      unawaited(widget.fileInboxController?.refresh());
      unawaited(widget.recoveryController?.load());
    } finally {
      if (mounted) {
        setState(() {
          _isRecoveringOperation = false;
        });
      }
    }
  }

  Future<void> _discardUnfinishedOperation(
    UnfinishedOperationSummary summary,
  ) async {
    final journal = widget.operationJournalService;
    if (journal == null) {
      return;
    }
    setState(() {
      _isRecoveringOperation = true;
      _recoveryStatusMessage = null;
    });
    try {
      await journal.discardOperation(summary.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _unfinishedOperations = _unfinishedOperations
            .where((op) => op.id != summary.id)
            .toList(growable: false);
        _recoveryStatusMessage = 'Discarded ${summary.title.toLowerCase()}.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isRecoveringOperation = false;
        });
      }
    }
  }

  void _openPlacesScreen() {
    final controller = widget.placesController;
    if (controller == null || !mounted) {
      _pendingSettingsSection = SettingsSection.places;
      _selectV2Destination(V2Destination.settings);
      return;
    }
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PlacesPage(controller: controller),
        ),
      ),
    );
  }

  void _openLabsScreen() {
    if (!mounted) {
      return;
    }
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('Labs & Experimental Tools')),
            body: LabsPage(
              developerController: widget.developerController,
              developerCacheController: widget.developerCacheController,
              dependencyManagerController: widget.dependencyManagerController,
              automationController: widget.automationController,
              updatesController: widget.updatesController,
              featureFlagService: widget.featureFlagService,
              onFlagsChanged: () => unawaited(_refreshFeatureFlags()),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openSwipeReviewFromExplorer(List<ExplorerEntry> entries) async {
    final swipeService = widget.inboxSwipeReviewService;
    if (swipeService == null || !mounted) {
      return;
    }
    final now = DateTime.now().toUtc();
    final items = entries
        .where((e) => !e.isFolder)
        .map(
          (e) => FileInboxItem(
            path: e.path,
            name: e.name,
            folder: e.parentPath,
            sourceFolderLabel: e.parentPath.split('/').last,
            kind: switch (e.category) {
              StorageCategory.images => FileInboxKind.photo,
              StorageCategory.videos => FileInboxKind.video,
              StorageCategory.audio => FileInboxKind.audio,
              StorageCategory.documents => FileInboxKind.document,
              StorageCategory.archives => FileInboxKind.archive,
              _ => FileInboxKind.other,
            },
            sizeBytes: e.sizeBytes,
            modifiedAt: e.modifiedAt,
            detectedAt: now,
          ),
        )
        .toList(growable: false);
    if (items.isEmpty) {
      return;
    }
    final reviewController = InboxSwipeReviewController(
      service: swipeService,
      availableItems: items,
      smartSessionService: widget.smartSessionService,
    );
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => InboxSwipeReviewPage(controller: reviewController),
      ),
    );
    reviewController.dispose();
    if (mounted) {
      await widget.storageExplorerController?.load(forceReloadIndex: true);
    }
  }

  SmartCleanupGroup? _parseSmartCleanupGroup(String? name) {
    if (name == null) {
      return null;
    }
    for (final group in SmartCleanupGroup.values) {
      if (group.name == name) {
        return group;
      }
    }
    return null;
  }

  SmartCleanupFilter? _parseSmartCleanupFilter(String? name) {
    if (name == null) {
      return null;
    }
    for (final filter in SmartCleanupFilter.values) {
      if (filter.name == name) {
        return filter;
      }
    }
    return null;
  }
}

class _NonBlockingOperationsStrip extends StatelessWidget {
  const _NonBlockingOperationsStrip({
    required this.controller,
    required this.onOpenActivity,
  });

  final ActivityController controller;
  final VoidCallback onOpenActivity;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final ops = controller.liveOperations;
        if (ops.isEmpty) {
          return const SizedBox.shrink();
        }
        final primary = ops.first;
        final isPaused = primary.state == ActivityOperationState.paused;
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;

        return Material(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.xs,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.sync,
                      size: 16,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        ops.length == 1
                            ? '${primary.title} — ${primary.subtitle}'
                            : '${primary.title} (+${ops.length - 1} more in queue)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    if (primary.supportsPause &&
                        primary.state != ActivityOperationState.queued &&
                        primary.state != ActivityOperationState.cancelling)
                      TextButton(
                        onPressed: () => unawaited(
                          isPaused
                              ? controller.resumeOperation(primary)
                              : controller.pauseOperation(primary),
                        ),
                        child: Text(isPaused ? 'Resume' : 'Pause'),
                      ),
                    if (primary.supportsCancel &&
                        primary.state != ActivityOperationState.cancelling)
                      TextButton(
                        onPressed: () =>
                            unawaited(controller.cancelOperation(primary)),
                        child: const Text('Cancel'),
                      ),
                    TextButton(
                      onPressed: onOpenActivity,
                      child: const Text('View in Activity'),
                    ),
                  ],
                ),
              ),
              LinearProgressIndicator(
                value: primary.progress,
                minHeight: 2,
              ),
            ],
          ),
        );
      },
    );
  }
}
