import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_destination.dart';
import 'package:storage_keeper/app/shell/app_sidebar.dart';
import 'package:storage_keeper/core/services/system_tray_service.dart';
import 'package:storage_keeper/features/activity/ui/activity_controller.dart';
import 'package:storage_keeper/features/activity/ui/activity_page.dart';
import 'package:storage_keeper/features/automation/ui/automation_controller.dart';
import 'package:storage_keeper/features/automation/ui/automation_page.dart';
import 'package:storage_keeper/features/cleanup/ui/cleanup_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/cleanup_page.dart';
import 'package:storage_keeper/features/cleanup/ui/duplicate_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/file_finder_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/dashboard_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/dashboard_page.dart';
import 'package:storage_keeper/features/developer/ui/dependency_manager_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_page.dart';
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
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';
import 'package:storage_keeper/features/updates/ui/updates_page.dart';

/// Main desktop application shell with side navigation and smooth page transitions.
class AppShell extends StatefulWidget {
  /// Creates the [AppShell].
  const AppShell({
    this.initialDestination = AppDestination.dashboard,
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

  /// Initial destination displayed when the shell mounts.
  final AppDestination initialDestination;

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

  /// Optional controller managing sorting rules in [AutomationPage].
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
  late AppDestination _selectedDestination;

  @override
  void initState() {
    super.initState();
    _selectedDestination = widget.initialDestination;
    unawaited(widget.trayService?.initialize(onAction: _handleTrayAction));
  }

  void _handleTrayAction(TrayAction action) {
    if (!mounted) {
      return;
    }
    switch (action) {
      case TrayAction.open:
        unawaited(widget.trayService?.showWindow());
      case TrayAction.quickClean:
        _selectDestination(AppDestination.cleanup);
      case TrayAction.checkUpdates:
        _selectDestination(AppDestination.updates);
        unawaited(widget.updatesController?.checkNow());
      case TrayAction.swipeReview:
        _selectDestination(AppDestination.mediaReview);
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

  Widget _buildPage(AppDestination destination) {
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
      AppDestination.automation => AutomationPage(
        key: const ValueKey(AppDestination.automation),
        controller: widget.automationController,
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
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    const numberKeys = <LogicalKeyboardKey>[
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
    ];
    final bindings = <ShortcutActivator, VoidCallback>{
      for (var i = 0; i < AppDestination.values.length && i < numberKeys.length; i++)
        SingleActivator(numberKeys[i], alt: true): () =>
            _selectDestination(AppDestination.values[i]),
    };

    return CallbackShortcuts(
      bindings: bindings,
      child: FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: Scaffold(
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FocusTraversalGroup(
                child: AppSidebar(
                  selectedDestination: _selectedDestination,
                  onDestinationSelected: _selectDestination,
                ),
              ),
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
                    child: _buildPage(_selectedDestination),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
