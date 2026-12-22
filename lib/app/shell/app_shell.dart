import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_destination.dart';
import 'package:storage_keeper/app/shell/app_sidebar.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/services/feature_flag_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/services/system_tray_service.dart';
import 'package:storage_keeper/features/activity/ui/activity_controller.dart';
import 'package:storage_keeper/features/activity/ui/activity_page.dart';
import 'package:storage_keeper/features/auto_care/ui/auto_care_controller.dart';
import 'package:storage_keeper/features/auto_care/ui/auto_care_page.dart';
import 'package:storage_keeper/features/automation/ui/automation_controller.dart';
import 'package:storage_keeper/features/cleanup/domain/file_finder_models.dart';
import 'package:storage_keeper/features/cleanup/ui/cleanup_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/cleanup_page.dart';
import 'package:storage_keeper/features/cleanup/ui/duplicate_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/file_finder_controller.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/dashboard/ui/dashboard_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/dashboard_page.dart';
import 'package:storage_keeper/features/dashboard/ui/home_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/home_page.dart';
import 'package:storage_keeper/features/developer/ui/dependency_manager_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_page.dart';
import 'package:storage_keeper/features/file_inbox/domain/inbox_swipe_review_service.dart';
import 'package:storage_keeper/features/file_inbox/ui/file_inbox_controller.dart';
import 'package:storage_keeper/features/file_inbox/ui/file_inbox_page.dart';
import 'package:storage_keeper/features/labs/ui/labs_page.dart';
import 'package:storage_keeper/features/media_review/domain/swipe_review_service.dart';
import 'package:storage_keeper/features/media_review/ui/audio_organizer_controller.dart';
import 'package:storage_keeper/features/media_review/ui/documents_organizer_controller.dart';
import 'package:storage_keeper/features/media_review/ui/downloads_inbox_controller.dart';
import 'package:storage_keeper/features/media_review/ui/folder_targets_controller.dart';
import 'package:storage_keeper/features/media_review/ui/media_library_controller.dart';
import 'package:storage_keeper/features/media_review/ui/media_review_page.dart';
import 'package:storage_keeper/features/media_review/ui/smart_sessions_controller.dart';
import 'package:storage_keeper/features/settings/ui/settings_controller.dart';
import 'package:storage_keeper/features/settings/ui/settings_page.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_models.dart';
import 'package:storage_keeper/features/storage/ui/recovery_controller.dart';
import 'package:storage_keeper/features/storage/ui/smart_cleanup_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_page.dart';
import 'package:storage_keeper/features/storage/ui/storage_timeline_controller.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';
import 'package:storage_keeper/features/updates/ui/updates_page.dart';

/// Main desktop application shell with side navigation and smooth page transitions.
class AppShell extends StatefulWidget {
  /// Creates the [AppShell].
  const AppShell({
    this.initialDestination = AppDestination.dashboard,
    this.initialV2Destination,
    this.initialV2NavigationEnabled = false,
    this.initialV2HomeEnabled = false,
    this.initialV2StorageEnabled = false,
    this.initialV2FileInboxEnabled = false,
    this.initialV2RecoveryEnabled = false,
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
    this.trayService,
    super.key,
  });

  /// Settings key used to remember the last visited V2 destination.
  static const String lastVisitedV2DestinationKey = 'v2_last_destination';

  /// Initial V1 destination displayed when the shell mounts.
  final AppDestination initialDestination;

  /// Optional initial V2 destination displayed when V2 navigation is active.
  final V2Destination? initialV2Destination;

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

  /// Optional feature-flag service controlling V2 navigation rollout.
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

  /// Optional controller shared with [FileInboxPage] in V2 Organise.
  final FileInboxController? fileInboxController;

  /// Optional service enabling Swipe Review 2.0 from [FileInboxPage].
  final InboxSwipeReviewService? inboxSwipeReviewService;

  /// Optional controller shared with [DashboardPage].
  final DashboardController? dashboardController;

  /// Optional controller shared with [CleanupPage].
  final CleanupController? cleanupController;

  /// Optional controller shared with [CleanupPage] for Biggest & Forgotten files.
  final FileFinderController? fileFinderController;

  /// Optional controller shared with [CleanupPage] for Duplicates.
  final DuplicateController? duplicateController;

  /// Optional controller shared with [MediaReviewPage].
  final MediaLibraryController? mediaLibraryController;

  /// Optional service powering full-screen Swipe Review.
  final SwipeReviewService? swipeReviewService;

  /// Optional controller managing folder drop targets for media review.
  final FolderTargetsController? folderTargetsController;

  /// Optional controller managing ready-made smart review sessions.
  final SmartSessionsController? smartSessionsController;

  /// Optional controller managing the Audio Organizer view.
  final AudioOrganizerController? audioOrganizerController;

  /// Optional controller managing the Documents Organizer view.
  final DocumentsOrganizerController? documentsOrganizerController;

  /// Optional controller managing the Downloads Inbox view.
  final DownloadsInboxController? downloadsInboxController;

  /// Optional controller managing the optional Auto Care feature.
  final AutoCareController? autoCareController;

  /// Optional controller managing legacy sorting rules in Labs.
  final AutomationController? automationController;

  /// Optional controller managing read-only update checks in [UpdatesPage].
  final UpdatesController? updatesController;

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

  /// Optional desktop system tray & window bridge.
  final SystemTrayService? trayService;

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

  late AppDestination _selectedDestination;
  late V2Destination _selectedV2Destination;
  late bool _isV2Navigation;
  late bool _isV2HomeEnabled;
  late bool _isV2StorageEnabled;
  late bool _isV2FileInboxEnabled;
  late bool _isV2RecoveryEnabled;
  bool _isV2HibernationEnabled = false;
  late bool _isLabsEnabled;
  MediaReviewSection? _pendingMediaSection;
  StorageViewMode? _pendingStorageViewMode;
  bool _hasUserNavigated = false;

  @override
  void initState() {
    super.initState();
    _selectedDestination = widget.initialDestination;
    _selectedV2Destination = widget.initialV2Destination ?? V2Destination.home;
    _isV2Navigation = widget.initialV2NavigationEnabled;
    _isV2HomeEnabled = widget.initialV2HomeEnabled;
    _isV2StorageEnabled = widget.initialV2StorageEnabled;
    _isV2FileInboxEnabled = widget.initialV2FileInboxEnabled;
    _isV2RecoveryEnabled = widget.initialV2RecoveryEnabled;
    _isLabsEnabled = widget.initialLabsEnabled;
    unawaited(widget.trayService?.initialize(onAction: _handleTrayAction));
    unawaited(widget.developerController?.initialize());
    unawaited(_loadShellPreferences());
  }

  Future<void> _loadShellPreferences() async {
    final flagService = widget.featureFlagService;
    final settingsService = widget.settingsService;

    var nextV2Nav = _isV2Navigation;
    var nextV2Home = _isV2HomeEnabled;
    var nextV2Storage = _isV2StorageEnabled;
    var nextV2FileInbox = _isV2FileInboxEnabled;
    var nextV2Recovery = _isV2RecoveryEnabled;
    var nextV2Hibernation = _isV2HibernationEnabled;
    var nextLabs = _isLabsEnabled;
    if (flagService != null) {
      nextV2Nav = await flagService.isEnabled(V2FeatureFlag.newNavigation);
      nextV2Home = await flagService.isEnabled(V2FeatureFlag.newHome);
      nextV2Storage = await flagService.isEnabled(V2FeatureFlag.newStorage);
      nextV2FileInbox = await flagService.isEnabled(V2FeatureFlag.fileInbox);
      nextV2Recovery = await flagService.isEnabled(V2FeatureFlag.recovery);
      nextV2Hibernation = await flagService.isEnabled(V2FeatureFlag.hibernation);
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
      if (restoredDestination == V2Destination.labs && !nextLabs) {
        restoredDestination = V2Destination.home;
      }
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _isV2Navigation = nextV2Nav;
      _isV2HomeEnabled = nextV2Home;
      _isV2StorageEnabled = nextV2Storage;
      _isV2FileInboxEnabled = nextV2FileInbox;
      _isV2RecoveryEnabled = nextV2Recovery;
      _isV2HibernationEnabled = nextV2Hibernation;
      _isLabsEnabled = nextLabs;
      if (restoredDestination != null && !_hasUserNavigated) {
        _selectedV2Destination = restoredDestination;
      }
    });
  }

  Future<void> _refreshFeatureFlags() async {
    final flagService = widget.featureFlagService;
    if (flagService == null) {
      return;
    }
    final nextV2Nav = await flagService.isEnabled(V2FeatureFlag.newNavigation);
    final nextV2Home = await flagService.isEnabled(V2FeatureFlag.newHome);
    final nextV2Storage = await flagService.isEnabled(V2FeatureFlag.newStorage);
    final nextV2FileInbox = await flagService.isEnabled(V2FeatureFlag.fileInbox);
    final nextV2Recovery = await flagService.isEnabled(V2FeatureFlag.recovery);
    final nextV2Hibernation =
        await flagService.isEnabled(V2FeatureFlag.hibernation);
    final nextLabs = await flagService.isEnabled(V2FeatureFlag.labs);
    if (!mounted) {
      return;
    }
    setState(() {
      _isV2Navigation = nextV2Nav;
      _isV2HomeEnabled = nextV2Home;
      _isV2StorageEnabled = nextV2Storage;
      _isV2FileInboxEnabled = nextV2FileInbox;
      _isV2RecoveryEnabled = nextV2Recovery;
      _isV2HibernationEnabled = nextV2Hibernation;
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
        if (_isV2Navigation) {
          _selectV2Destination(V2Destination.storage);
        } else {
          _selectDestination(AppDestination.cleanup);
        }
      case TrayAction.checkUpdates:
        if (_isV2Navigation) {
          _selectV2Destination(V2Destination.maintain);
        } else {
          _selectDestination(AppDestination.updates);
        }
        unawaited(widget.updatesController?.checkNow());
      case TrayAction.swipeReview:
        if (_isV2Navigation) {
          _selectV2Destination(V2Destination.organise);
        } else {
          _selectDestination(AppDestination.mediaReview);
        }
      case TrayAction.quit:
        unawaited(widget.trayService?.quit());
    }
  }

  void _selectDestination(AppDestination destination) {
    if (destination == _selectedDestination) {
      return;
    }
    setState(() {
      _selectedDestination = destination;
    });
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
  }

  Widget _buildV1Page(AppDestination destination) {
    return switch (destination) {
      AppDestination.dashboard => DashboardPage(
        key: const ValueKey(AppDestination.dashboard),
        controller: widget.dashboardController,
        onCleanNow: () => _selectDestination(AppDestination.cleanup),
        onUpdateNow: () => _selectDestination(AppDestination.updates),
        onSortMedia: () => _selectDestination(AppDestination.mediaReview),
      ),
      AppDestination.cleanup => CleanupPage(
        key: const ValueKey(AppDestination.cleanup),
        controller: widget.cleanupController,
        fileFinderController: widget.fileFinderController,
        duplicateController: widget.duplicateController,
      ),
      AppDestination.mediaReview => MediaReviewPage(
        key: const ValueKey(AppDestination.mediaReview),
        controller: widget.mediaLibraryController,
        swipeReviewService: widget.swipeReviewService,
        folderTargetsController: widget.folderTargetsController,
        smartSessionsController: widget.smartSessionsController,
        audioOrganizerController: widget.audioOrganizerController,
        documentsOrganizerController: widget.documentsOrganizerController,
        downloadsInboxController: widget.downloadsInboxController,
      ),
      AppDestination.updates => UpdatesPage(
        key: const ValueKey(AppDestination.updates),
        controller: widget.updatesController,
      ),
      AppDestination.automation => AutoCarePage(
        key: const ValueKey(AppDestination.automation),
        controller: widget.autoCareController,
      ),
      AppDestination.activity => ActivityPage(
        key: const ValueKey(AppDestination.activity),
        controller: widget.activityController,
      ),
      AppDestination.developer => DeveloperPage(
        key: const ValueKey(AppDestination.developer),
        controller: widget.developerController,
        cacheController: widget.developerCacheController,
        dependencyController: widget.dependencyManagerController,
      ),
      AppDestination.settings => SettingsPage(
        key: const ValueKey(AppDestination.settings),
        controller: widget.settingsController,
        autoCareController: widget.autoCareController,
      ),
    };
  }

  void _openRecommendation(RecommendationAction action) {
    switch (action.destination) {
      case 'storage':
        final tab = action.parameters['tab'];
        final mode = action.parameters['mode'];
        if (_isV2StorageEnabled && widget.smartCleanupController != null) {
          if (mode == 'hibernation' &&
              widget.developerController != null &&
              widget.developerCacheController != null &&
              (_isV2HibernationEnabled ||
                  widget.developerController!.scanFolders.isNotEmpty)) {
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
        } else {
          if (tab == 'duplicates') {
            widget.fileFinderController?.setActiveTab(CleanupTab.duplicates);
          } else if (tab == 'cleanup') {
            widget.fileFinderController?.setActiveTab(CleanupTab.junk);
          }
        }
        _selectV2Destination(V2Destination.storage);
      case 'organise':
        final tab = action.parameters['tab'];
        if (tab == 'downloads') {
          _pendingMediaSection = MediaReviewSection.downloadsInbox;
        }
        _selectV2Destination(V2Destination.organise);
      case 'maintain':
        widget.updatesController?.setSecurityOnly(
          action.parameters['filter'] == 'security',
        );
        _selectV2Destination(V2Destination.maintain);
      case 'labs':
        _selectV2Destination(V2Destination.labs);
      default:
        _selectV2Destination(V2Destination.home);
    }
  }

  Widget _buildV2Page(V2Destination destination) {
    return switch (destination) {
      V2Destination.home => _isV2HomeEnabled
          ? HomePage(
              key: const ValueKey(V2Destination.home),
              controller: widget.homeController,
              onOpenRecommendation: _openRecommendation,
            )
          : DashboardPage(
              key: const ValueKey(V2Destination.home),
              controller: widget.dashboardController,
              onCleanNow: () => _selectV2Destination(V2Destination.storage),
              onUpdateNow: () => _selectV2Destination(V2Destination.maintain),
              onSortMedia: () => _selectV2Destination(V2Destination.organise),
            ),
      V2Destination.storage =>
        (_isV2StorageEnabled && widget.storageExplorerController != null)
            ? StorageExplorerPage(
                key: const ValueKey(V2Destination.storage),
                controller: widget.storageExplorerController!,
                smartCleanupController: widget.smartCleanupController,
                timelineController: widget.storageTimelineController,
                recoveryController: _isV2RecoveryEnabled
                    ? widget.recoveryController
                    : null,
                developerController: widget.developerController,
                hibernationController: widget.developerCacheController,
                showHibernation: _isV2HibernationEnabled ||
                    (widget.developerController?.scanFolders.isNotEmpty ??
                        false),
                onManageDevFolders: () =>
                    _selectV2Destination(V2Destination.settings),
                initialViewMode:
                    _pendingStorageViewMode ?? StorageViewMode.explorer,
                onRefreshStorage: widget.dashboardController == null
                    ? null
                    : () => widget.dashboardController!.startScan(
                          forceFullRescan: true,
                        ),
              )
            : CleanupPage(
                key: const ValueKey(V2Destination.storage),
                controller: widget.cleanupController,
                fileFinderController: widget.fileFinderController,
                duplicateController: widget.duplicateController,
              ),
      V2Destination.organise =>
        (_isV2FileInboxEnabled && widget.fileInboxController != null)
            ? FileInboxPage(
                key: const ValueKey(V2Destination.organise),
                controller: widget.fileInboxController!,
                swipeReviewService: widget.inboxSwipeReviewService,
              )
            : MediaReviewPage(
                key: const ValueKey(V2Destination.organise),
                controller: widget.mediaLibraryController,
                swipeReviewService: widget.swipeReviewService,
                folderTargetsController: widget.folderTargetsController,
                smartSessionsController: widget.smartSessionsController,
                audioOrganizerController: widget.audioOrganizerController,
                documentsOrganizerController:
                    widget.documentsOrganizerController,
                downloadsInboxController: widget.downloadsInboxController,
                initialSection:
                    _pendingMediaSection ?? MediaReviewSection.library,
              ),
      V2Destination.maintain => UpdatesPage(
        key: const ValueKey(V2Destination.maintain),
        controller: widget.updatesController,
        isMaintainMode: true,
      ),
      V2Destination.activity => ActivityPage(
        key: const ValueKey(V2Destination.activity),
        controller: widget.activityController,
      ),
      V2Destination.settings => SettingsPage(
        key: const ValueKey(V2Destination.settings),
        controller: widget.settingsController,
        autoCareController: widget.autoCareController,
        developerController: widget.developerController,
        onOpenLabs: () => _selectV2Destination(V2Destination.labs),
      ),
      V2Destination.labs => LabsPage(
        key: const ValueKey(V2Destination.labs),
        developerController: widget.developerController,
        developerCacheController: widget.developerCacheController,
        dependencyManagerController: widget.dependencyManagerController,
        automationController: widget.automationController,
        updatesController: widget.updatesController,
        featureFlagService: widget.featureFlagService,
        onFlagsChanged: () => unawaited(_refreshFeatureFlags()),
      ),
    };
  }

  Map<ShortcutActivator, VoidCallback> _buildShortcuts() {
    if (_isV2Navigation) {
      final ordered = <V2Destination>[
        ...V2Destination.primaryValues,
        ...V2Destination.footerValues,
        if (_isLabsEnabled) V2Destination.labs,
      ];
      return <ShortcutActivator, VoidCallback>{
        for (var i = 0; i < ordered.length && i < _numberKeys.length; i++)
          SingleActivator(_numberKeys[i], alt: true): () =>
              _selectV2Destination(ordered[i]),
        const SingleActivator(LogicalKeyboardKey.keyL, alt: true, shift: true):
            () => _selectV2Destination(V2Destination.labs),
      };
    }

    return <ShortcutActivator, VoidCallback>{
      for (
        var i = 0;
        i < AppDestination.values.length && i < _numberKeys.length;
        i++
      )
        SingleActivator(_numberKeys[i], alt: true): () =>
            _selectDestination(AppDestination.values[i]),
    };
  }

  @override
  Widget build(BuildContext context) {
    final sidebar = _isV2Navigation
        ? V2Sidebar(
            selectedDestination: _selectedV2Destination,
            onDestinationSelected: _selectV2Destination,
            showLabs: _isLabsEnabled,
          )
        : AppSidebar(
            selectedDestination: _selectedDestination,
            onDestinationSelected: _selectDestination,
          );

    final activePage = _isV2Navigation
        ? _buildV2Page(_selectedV2Destination)
        : _buildV1Page(_selectedDestination);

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
                child: FocusTraversalGroup(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) {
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
      ),
      ),
    );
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
