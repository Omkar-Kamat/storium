import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/preview/domain/quick_look_models.dart';
import '../../../core/preview/ui/quick_look_dialog.dart';
import '../../../core/services/workspace_preferences_service.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/app_confirm_dialog.dart';
import '../../../core/widgets/app_context_menu.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/resizable_split_pane.dart';
import '../../../core/widgets/stat_row.dart';
import '../../bulk_rename/domain/bulk_rename_service.dart';
import '../../bulk_rename/ui/bulk_rename_dialog.dart';
import '../../dashboard/domain/storage_category.dart';
import '../../developer/ui/developer_cache_controller.dart';
import '../../developer/ui/developer_controller.dart';
import '../../developer/ui/project_hibernation_view.dart';
import '../../external_drives/domain/external_drive_models.dart';
import '../../external_drives/ui/drive_settings_dialog.dart';
import '../../external_drives/ui/external_drives_controller.dart';
import '../../external_drives/ui/external_drives_strip.dart';
import '../domain/storage_explorer_models.dart';
import 'explorer_preview_panel.dart';
import 'recovery_controller.dart';
import 'recovery_view.dart';
import 'smart_cleanup_controller.dart';
import 'smart_cleanup_view.dart';
import 'storage_category_overview_bar.dart';
import 'storage_explorer_controller.dart';
import 'storage_space_accounting_bar.dart';
import 'storage_timeline_controller.dart';
import 'storage_timeline_view.dart';
import 'storage_treemap_view.dart';

/// Layout mode within the Explorer sub-view.
enum ExplorerLayoutMode {
  /// Synchronized treemap above the ordinary file list.
  split('Split'),

  /// Full-height interactive treemap.
  treemap('Treemap'),

  /// Ordinary file list only.
  list('List');

  const ExplorerLayoutMode(this.label);

  /// Display label.
  final String label;
}

/// Active sub-view within [StorageExplorerPage].
enum StorageViewMode {
  /// Interactive drive/folder/file browser.
  explorer,

  /// Unified Smart Cleanup view (Regenerable, Needs review, Protected).
  smartCleanup,

  /// Historical "Where did my free space go?" snapshot timeline.
  timeline,

  /// V2 Recovery center (active items, batch restore, history, permanent clear).
  recovery,

  /// Optional Project Hibernation module (shown when dev folders are chosen).
  hibernation,
}

/// Unified V2 Storage Explorer: drive category overview, folder/file drill-down,
/// Smart Cleanup, Storage Timeline, search, sorting, inline preview, Space Quick Look,
/// and right-click actions.
class StorageExplorerPage extends StatefulWidget {
  /// Creates a [StorageExplorerPage].
  const StorageExplorerPage({
    required this.controller,
    this.smartCleanupController,
    this.timelineController,
    this.recoveryController,
    this.bulkRenameService,
    this.developerController,
    this.hibernationController,
    this.externalDrivesController,
    this.onOrganiseExternalDrive,
    this.onSendToSwipeReview,
    this.onSendToFileInbox,
    this.showHibernation = false,
    this.onManageDevFolders,
    this.initialViewMode = StorageViewMode.explorer,
    this.onRefreshStorage,
    this.workspacePreferencesService,
    this.initialDetailPanelRatio = 0.30,
    super.key,
  });

  /// Controller managing explorer state and safe actions.
  final StorageExplorerController controller;

  /// Optional controller for the unified Smart Cleanup view.
  final SmartCleanupController? smartCleanupController;

  /// Optional controller for the "Where did my free space go?" timeline view.
  final StorageTimelineController? timelineController;

  /// Optional controller for the V2 Recovery center.
  final RecoveryController? recoveryController;

  /// Optional service enabling the Bulk Rename workflow (`REN-01`–`REN-08`).
  final BulkRenameService? bulkRenameService;

  /// Optional developer controller providing chosen development folders & repos.
  final DeveloperController? developerController;

  /// Optional controller for Project Hibernation.
  final DeveloperCacheController? hibernationController;

  /// Optional controller for connected external drives.
  final ExternalDrivesController? externalDrivesController;

  /// Optional callback to open an external drive in File Inbox for organising.
  final ValueChanged<ExternalDrive>? onOrganiseExternalDrive;

  /// Optional callback to send selected file(s)/folder files into Swipe Review.
  final Future<void> Function(List<ExplorerEntry> entries)? onSendToSwipeReview;

  /// Optional callback to send a selected file/folder to File Inbox (Organise).
  final ValueChanged<ExplorerEntry>? onSendToFileInbox;

  /// Whether to surface the optional Project Hibernation module.
  final bool showHibernation;

  /// Optional callback to open development folder settings.
  final VoidCallback? onManageDevFolders;

  /// Initial view mode when opening the Storage destination.
  final StorageViewMode initialViewMode;

  /// Optional callback to trigger a background storage rescan.
  final Future<void> Function()? onRefreshStorage;

  /// Optional preferences service used to remember detail panel width.
  final WorkspacePreferencesService? workspacePreferencesService;

  /// Initial detail panel width ratio when [ExplorerPreviewPanel] is visible.
  final double initialDetailPanelRatio;

  @override
  State<StorageExplorerPage> createState() => _StorageExplorerPageState();
}

class _StorageExplorerPageState extends State<StorageExplorerPage> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _listScrollController = ScrollController();
  final FocusNode _listFocusNode = FocusNode(debugLabel: 'storage_explorer_list');
  final FocusNode _searchFocusNode = FocusNode(
    debugLabel: 'storage_explorer_search',
  );
  Timer? _searchDebounce;
  late StorageViewMode _viewMode;
  ExplorerLayoutMode _explorerLayout = ExplorerLayoutMode.split;

  bool get _hasHibernationModule =>
      widget.hibernationController != null &&
      widget.developerController != null &&
      (widget.showHibernation ||
          widget.developerController!.scanFolders.isNotEmpty);

  Future<void> _loadHibernationData({bool forceRescan = false}) async {
    final dev = widget.developerController;
    final hib = widget.hibernationController;
    if (dev == null || hib == null) {
      return;
    }
    await dev.initialize();
    await hib.initialize();
    if (forceRescan || (dev.allRepositories.isEmpty && dev.scanFolders.isNotEmpty)) {
      await dev.scan();
    }
    await hib.scanAll(dev.allRepositories);
  }

  @override
  void initState() {
    super.initState();
    _viewMode = _resolveInitialMode(widget.initialViewMode);
    unawaited(widget.controller.load());
    if (widget.recoveryController != null) {
      unawaited(widget.recoveryController!.load());
    }
    if (_viewMode == StorageViewMode.timeline &&
        widget.timelineController != null) {
      unawaited(widget.timelineController!.load());
    } else if (_viewMode == StorageViewMode.smartCleanup &&
        widget.smartCleanupController != null) {
      unawaited(widget.smartCleanupController!.load());
    } else if (_viewMode == StorageViewMode.hibernation &&
        _hasHibernationModule) {
      unawaited(_loadHibernationData());
    }
  }

  StorageViewMode _resolveInitialMode(StorageViewMode requested) {
    if (requested == StorageViewMode.timeline &&
        widget.timelineController == null) {
      return StorageViewMode.explorer;
    }
    if (requested == StorageViewMode.smartCleanup &&
        widget.smartCleanupController == null) {
      return StorageViewMode.explorer;
    }
    if (requested == StorageViewMode.recovery &&
        widget.recoveryController == null) {
      return StorageViewMode.explorer;
    }
    if (requested == StorageViewMode.hibernation && !_hasHibernationModule) {
      return StorageViewMode.explorer;
    }
    return requested;
  }

  @override
  void didUpdateWidget(covariant StorageExplorerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialViewMode != widget.initialViewMode) {
      _setViewMode(_resolveInitialMode(widget.initialViewMode));
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _listScrollController.dispose();
    _listFocusNode.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 120), () {
      if (mounted) {
        unawaited(widget.controller.setSearchQuery(value));
      }
    });
  }

  Future<void> _handleRefresh() async {
    if (_viewMode == StorageViewMode.smartCleanup &&
        widget.smartCleanupController != null) {
      await widget.smartCleanupController!.load(forceRefresh: true);
      return;
    }
    if (_viewMode == StorageViewMode.recovery &&
        widget.recoveryController != null) {
      await widget.recoveryController!.load();
      return;
    }
    if (_viewMode == StorageViewMode.hibernation && _hasHibernationModule) {
      await _loadHibernationData(forceRescan: true);
      return;
    }
    if (widget.onRefreshStorage != null) {
      await widget.onRefreshStorage!();
    }
    await widget.controller.load(forceReloadIndex: true);
    if (widget.timelineController != null) {
      await widget.timelineController!.load(autoRecordIfEmpty: false);
    }
    if (widget.recoveryController != null) {
      await widget.recoveryController!.load();
    }
  }

  void _setViewMode(StorageViewMode mode) {
    if (mode == _viewMode) {
      return;
    }
    setState(() {
      _viewMode = mode;
    });
    if (mode == StorageViewMode.timeline && widget.timelineController != null) {
      unawaited(widget.timelineController!.load());
    } else if (mode == StorageViewMode.smartCleanup &&
        widget.smartCleanupController != null) {
      unawaited(widget.smartCleanupController!.load());
    } else if (mode == StorageViewMode.recovery &&
        widget.recoveryController != null) {
      unawaited(widget.recoveryController!.load());
    } else if (mode == StorageViewMode.hibernation && _hasHibernationModule) {
      unawaited(_loadHibernationData());
    }
  }

  Future<void> _openFolderFromTimeline(String folderPath) async {
    setState(() {
      _viewMode = StorageViewMode.explorer;
    });
    await widget.controller.navigateTo(folderPath);
  }

  Future<void> _openFileFromTimeline(String parentPath, String filePath) async {
    setState(() {
      _viewMode = StorageViewMode.explorer;
    });
    await widget.controller.navigateToFile(parentPath, filePath);
  }

  Future<void> _openCategoryFromTimeline(StorageCategory category) async {
    setState(() {
      _viewMode = StorageViewMode.explorer;
    });
    if (widget.controller.selectedCategory != category) {
      await widget.controller.toggleCategory(category);
    }
  }

  Future<void> _confirmMoveToRecovery(ExplorerEntry entry) async {
    if (entry.isProtected) {
      showAppToast(
        context: context,
        message: 'Protected locations cannot be moved to Recovery.',
        icon: Icons.shield_outlined,
      );
      return;
    }

    final noun = entry.isFolder
        ? 'folder "${entry.name}" (${entry.fileCount} files, ${ByteFormatter.format(entry.sizeBytes)})'
        : '"${entry.name}" (${ByteFormatter.format(entry.sizeBytes)})';
    final confirmed = await showAppConfirmDialog(
      context: context,
      title: 'Move to Recovery?',
      message: 'Move $noun to Recovery?',
      detailNote:
          'Moved to Recovery (still on disk). You can restore it anytime from Recovery or Undo.',
      confirmLabel: 'Move to Recovery',
      isDestructive: true,
    );
    if (!confirmed || !mounted) {
      return;
    }

    final trashed = await widget.controller.moveToRecovery(entry);
    if (!mounted) {
      return;
    }
    if (trashed == null) {
      showAppToast(
        context: context,
        message:
            widget.controller.errorMessage ?? 'Could not move item to Recovery.',
        icon: Icons.error_outline,
      );
      return;
    }

    showAppToast(
      context: context,
      message: 'Moved "${entry.name}" to Recovery (still on disk)',
      icon: Icons.delete_outline,
      onUndo: () {
        unawaited(widget.controller.undoMoveToRecovery(trashed));
      },
    );
  }

  Future<void> _handleProtectToggle(ExplorerEntry entry) async {
    if (entry.isSystemProtected) {
      return;
    }
    if (entry.isProtected) {
      await widget.controller.removeFromProtectedLocations(entry);
      if (mounted) {
        showAppToast(
          context: context,
          message: 'Removed "${entry.name}" from protected locations',
          icon: Icons.shield_outlined,
        );
      }
    } else {
      await widget.controller.addToProtectedLocations(entry);
      if (mounted) {
        showAppToast(
          context: context,
          message: 'Added "${entry.name}" to protected locations',
          icon: Icons.shield,
        );
      }
    }
  }

  Future<void> _handleShowInFolder(ExplorerEntry entry) async {
    final opened = await widget.controller.showInFolder(entry);
    if (!mounted) {
      return;
    }
    if (!opened) {
      showAppToast(
        context: context,
        message: 'Could not open folder for "${entry.name}".',
        icon: Icons.folder_off_outlined,
      );
    }
  }

  Future<void> _selectFromTreemap(ExplorerEntry entry) async {
    await widget.controller.selectEntry(entry);
    if (!mounted) {
      return;
    }
    final entries = widget.controller.snapshot?.entries;
    if (entries != null && _listScrollController.hasClients) {
      final index = entries.indexWhere((e) => e.path == entry.path);
      if (index >= 0) {
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);
        final rowExtent = (56.0 * textScale).clamp(56.0, 96.0);
        final targetOffset = index * rowExtent;
        final maxScroll = _listScrollController.position.maxScrollExtent;
        _listScrollController.jumpTo(targetOffset.clamp(0.0, maxScroll));
      }
    }
  }

  Future<void> _handleSendToSwipeReview(ExplorerEntry entry) async {
    final callback = widget.onSendToSwipeReview;
    if (callback == null) {
      return;
    }
    final files = await widget.controller.collectFilesForReview(entry);
    if (!mounted) {
      return;
    }
    if (files.isEmpty) {
      showAppToast(
        context: context,
        message: 'No indexed files found in "${entry.name}" to review.',
        icon: Icons.info_outline,
      );
      return;
    }
    await callback(files);
  }

  void _handleSendToFileInbox(ExplorerEntry entry) {
    widget.onSendToFileInbox?.call(entry);
  }

  void _handleSendToSmartCleanup() {
    if (widget.smartCleanupController != null) {
      _setViewMode(StorageViewMode.smartCleanup);
    }
  }

  Future<void> _handleBulkRename(ExplorerEntry entry) async {
    final service = widget.bulkRenameService;
    if (service == null) {
      return;
    }
    final entries = widget.controller.snapshot?.entries ?? const <ExplorerEntry>[];
    final targetPaths = entry.isFolder
        ? <String>[entry.path]
        : entries
            .where((e) => !e.isFolder && !e.isProtected)
            .map((e) => e.path)
            .toList(growable: false);
    final paths = targetPaths.isEmpty ? <String>[entry.path] : targetPaths;
    final result = await showBulkRenameDialog(
      context: context,
      service: service,
      paths: paths,
    );
    if (!mounted) {
      return;
    }
    if (result != null && result.renamedCount > 0) {
      await widget.controller.load(forceReloadIndex: true);
    }
  }

  List<AppContextMenuItem> _buildContextMenuItems(ExplorerEntry entry) {
    return <AppContextMenuItem>[
      if (entry.isFolder)
        AppContextMenuItem(
          label: 'Open folder',
          icon: Icons.folder_open,
          onSelected: () => unawaited(widget.controller.openEntry(entry)),
        )
      else
        AppContextMenuItem(
          label: 'Quick Look',
          icon: Icons.visibility_outlined,
          shortcutHint: 'Space',
          onSelected: () => unawaited(widget.controller.openQuickLook(entry)),
        ),
      if (widget.onSendToSwipeReview != null)
        AppContextMenuItem(
          label: 'Review in Swipe Review',
          icon: Icons.swipe_outlined,
          isDividerBefore: true,
          onSelected: () => unawaited(_handleSendToSwipeReview(entry)),
        ),
      if (widget.onSendToFileInbox != null)
        AppContextMenuItem(
          label: 'Send to File Inbox',
          icon: Icons.inbox_outlined,
          onSelected: () => _handleSendToFileInbox(entry),
        ),
      if (widget.smartCleanupController != null)
        AppContextMenuItem(
          label: 'Review in Smart Cleanup',
          icon: Icons.cleaning_services_outlined,
          onSelected: _handleSendToSmartCleanup,
        ),
      AppContextMenuItem(
        label: 'Show in folder',
        icon: Icons.launch_outlined,
        isDividerBefore: true,
        onSelected: () => unawaited(_handleShowInFolder(entry)),
      ),
      if (widget.bulkRenameService != null && !entry.isProtected)
        AppContextMenuItem(
          label: 'Bulk rename...',
          icon: Icons.drive_file_rename_outline,
          onSelected: () => unawaited(_handleBulkRename(entry)),
        ),
      AppContextMenuItem(
        label: entry.isSystemProtected
            ? 'System protected'
            : entry.isProtected
                ? 'Remove from protected locations'
                : 'Add to protected locations',
        icon: entry.isProtected ? Icons.shield : Icons.shield_outlined,
        enabled: !entry.isSystemProtected,
        onSelected: () => unawaited(_handleProtectToggle(entry)),
      ),
      AppContextMenuItem(
        label: 'Move to Recovery',
        icon: Icons.delete_outline,
        isDestructive: true,
        enabled: !entry.isProtected,
        onSelected: () => unawaited(_confirmMoveToRecovery(entry)),
      ),
    ];
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (_searchFocusNode.hasFocus) {
      return KeyEventResult.ignored;
    }
    final entries = widget.controller.snapshot?.entries ?? const <ExplorerEntry>[];
    final selected = widget.controller.selectedEntry;
    if (event.logicalKey == LogicalKeyboardKey.space) {
      if (selected != null && !selected.isFolder) {
        unawaited(widget.controller.toggleQuickLook());
        return KeyEventResult.handled;
      }
    } else if (event.logicalKey == LogicalKeyboardKey.escape &&
        widget.controller.isQuickLookOpen) {
      widget.controller.closeQuickLook();
      return KeyEventResult.handled;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
        entries.isNotEmpty) {
      final idx = selected == null
          ? -1
          : entries.indexWhere((e) => e.path == selected.path);
      final nextIdx = (idx + 1).clamp(0, entries.length - 1);
      unawaited(widget.controller.selectEntry(entries[nextIdx]));
      return KeyEventResult.handled;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
        entries.isNotEmpty) {
      final idx = selected == null
          ? entries.length
          : entries.indexWhere((e) => e.path == selected.path);
      final prevIdx = (idx - 1).clamp(0, entries.length - 1);
      unawaited(widget.controller.selectEntry(entries[prevIdx]));
      return KeyEventResult.handled;
    } else if (event.logicalKey == LogicalKeyboardKey.enter &&
        selected != null) {
      if (selected.isFolder) {
        unawaited(widget.controller.openEntry(selected));
      } else {
        unawaited(widget.controller.toggleQuickLook());
      }
      return KeyEventResult.handled;
    } else if (event.logicalKey == LogicalKeyboardKey.backspace &&
        widget.controller.canNavigateUp) {
      unawaited(widget.controller.navigateUp());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final snapshot = controller.snapshot;
        final selectedEntry = controller.selectedEntry;

        return Focus(
          focusNode: _listFocusNode,
          onKeyEvent: _handleKeyEvent,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeader(context, controller),
                    const SizedBox(height: AppSpacing.md),
                    if (_viewMode == StorageViewMode.explorer &&
                        widget.externalDrivesController != null)
                      ListenableBuilder(
                        listenable: widget.externalDrivesController!,
                        builder: (context, _) {
                          final drivesCtrl = widget.externalDrivesController!;
                          return ExternalDrivesStrip(
                            drives: drivesCtrl.drives,
                            offlineProfiles: drivesCtrl.offlineProfiles,
                            activeDrive: drivesCtrl.activeDrive,
                            disconnectedWarning:
                                drivesCtrl.disconnectedWarning,
                            statusMessage: drivesCtrl.statusMessage,
                            profileForDrive: drivesCtrl.profileForDrive,
                            onAnalyseDrive: (drive) {
                              drivesCtrl.setActiveDrive(drive);
                              unawaited(
                                widget.controller.browseRoot(drive.mountPath),
                              );
                            },
                            onOrganiseDrive: (drive) {
                              drivesCtrl.setActiveDrive(drive);
                              widget.onOrganiseExternalDrive?.call(drive);
                            },
                            onReturnHome: () {
                              drivesCtrl.clearActiveDrive();
                              unawaited(widget.controller.browseRoot(null));
                            },
                            onRefresh: () => unawaited(drivesCtrl.refresh()),
                            onEjectDrive: (drive) {
                              unawaited(drivesCtrl.safeEjectDrive(drive));
                            },
                            onReconcileDrive: (drive) {
                              final key = drive.volumeKey ?? drive.mountPath;
                              unawaited(drivesCtrl.reconcileDrive(key));
                            },
                            onEditDriveSettings: (profile) async {
                              final updated = await DriveSettingsDialog.show(
                                context,
                                profile: profile,
                              );
                              if (updated != null) {
                                await drivesCtrl.updateScanPreferences(
                                  profile.volumeKey,
                                  updated,
                                );
                              }
                            },
                            onForgetDrive: (profile) async {
                              final confirmed = await showDialog<bool>(
                                context: context,
                                builder: (_) => AppConfirmDialog(
                                  title: 'Forget ${profile.displayName}?',
                                  message:
                                      'This removes the drive profile, scan exclusions, '
                                      'and offline search catalogue for this drive. '
                                      'Files on the drive itself will not be touched.',
                                  confirmLabel: 'Forget drive',
                                  isDestructive: true,
                                ),
                              );
                              if (confirmed == true) {
                                await drivesCtrl.forgetDrive(profile.volumeKey);
                              }
                            },
                          );
                        },
                      ),
                    if (_viewMode == StorageViewMode.smartCleanup &&
                        widget.smartCleanupController != null)
                      Expanded(
                        child: SmartCleanupView(
                          controller: widget.smartCleanupController!,
                        ),
                      )
                    else if (_viewMode == StorageViewMode.timeline &&
                        widget.timelineController != null)
                      Expanded(
                        child: StorageTimelineView(
                          controller: widget.timelineController!,
                          onOpenFolder: _openFolderFromTimeline,
                          onOpenFile: _openFileFromTimeline,
                          onOpenCategory: _openCategoryFromTimeline,
                        ),
                      )
                    else if (_viewMode == StorageViewMode.recovery &&
                        widget.recoveryController != null)
                      Expanded(
                        child: RecoveryView(
                          controller: widget.recoveryController!,
                        ),
                      )
                    else if (_viewMode == StorageViewMode.hibernation &&
                        _hasHibernationModule)
                      Expanded(
                        child: ListenableBuilder(
                          listenable: widget.developerController!,
                          builder: (context, _) => SingleChildScrollView(
                            child: ProjectHibernationView(
                              controller: widget.hibernationController!,
                              repositories:
                                  widget.developerController!.allRepositories,
                              onRescan: () =>
                                  _loadHibernationData(forceRescan: true),
                              onManageFolders: widget.onManageDevFolders,
                            ),
                          ),
                        ),
                      )
                    else ...[
                      if (snapshot != null) ...[
                        _buildSummaryStrip(snapshot),
                        const SizedBox(height: AppSpacing.sm),
                        StorageSpaceAccountingBar(
                          breakdown: snapshot.spaceBreakdown,
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        StorageCategoryOverviewBar(
                          categories: snapshot.categories,
                          totalBytes: snapshot.totalScannedBytes,
                          selectedCategory: controller.selectedCategory,
                          onCategorySelected: (cat) =>
                              unawaited(controller.toggleCategory(cat)),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        _buildNavigationAndFilterBar(
                          context,
                          controller,
                          snapshot,
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                      if (controller.errorMessage != null) ...[
                        _ErrorBanner(message: controller.errorMessage!),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                      Expanded(
                        child: _buildBody(context, controller, snapshot),
                      ),
                    ],
                  ],
                ),
              ),
              if (controller.isQuickLookOpen &&
                  selectedEntry != null &&
                  !selectedEntry.isFolder)
                Positioned.fill(
                  child: GestureDetector(
                    onTap: controller.closeQuickLook,
                    child: ColoredBox(
                      color: Colors.black54,
                      child: Center(
                        child: GestureDetector(
                          onTap: () {},
                          child: _buildUniversalQuickLook(
                            controller,
                            selectedEntry,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildUniversalQuickLook(
    StorageExplorerController controller,
    ExplorerEntry selectedEntry,
  ) {
    final allEntries = controller.snapshot?.entries ?? const <ExplorerEntry>[];
    final fileEntries =
        allEntries.where((entry) => !entry.isFolder).toList(growable: false);
    final itemsSource =
        fileEntries.isNotEmpty ? fileEntries : <ExplorerEntry>[selectedEntry];
    final initialIdx = itemsSource
        .indexWhere((entry) => entry.path == selectedEntry.path)
        .clamp(0, itemsSource.length - 1);

    return QuickLookDialog(
      items: itemsSource
          .map(
            (entry) => QuickLookItem(
              path: entry.path,
              displayName: entry.name,
              sizeBytes: entry.sizeBytes,
              modifiedAt: entry.modifiedAt,
              extension: entry.extension,
              categoryLabel: entry.category.label,
              parentPath: entry.parentPath,
              isFolder: entry.isFolder,
              isProtected: entry.isProtected,
            ),
          )
          .toList(growable: false),
      initialIndex: initialIdx,
      onIndexChanged: (idx) {
        if (idx >= 0 && idx < itemsSource.length) {
          unawaited(controller.selectEntry(itemsSource[idx]));
        }
      },
      actionsBuilder: (_, idx) {
        final target = itemsSource[idx];
        return <QuickLookAction>[
          if (!target.isSystemProtected)
            QuickLookAction(
              label: target.isProtected ? 'Unprotect' : 'Protect',
              icon: target.isProtected ? Icons.shield : Icons.shield_outlined,
              onPressed: (_, _) => unawaited(_handleProtectToggle(target)),
            ),
          if (!target.isProtected)
            QuickLookAction(
              label: 'Move to Recovery',
              icon: Icons.delete_outline,
              isPrimary: true,
              onPressed: (_, _) => unawaited(_confirmMoveToRecovery(target)),
            ),
        ];
      },
      onClose: controller.closeQuickLook,
    );
  }

  Widget _buildHeader(
    BuildContext context,
    StorageExplorerController controller,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Storage', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 2),
              Text(
                'Explore your drive by category, folder, and file. Press Space to Quick Look.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (widget.smartCleanupController != null ||
            widget.timelineController != null ||
            _hasHibernationModule) ...[
          SegmentedButton<StorageViewMode>(
            segments: <ButtonSegment<StorageViewMode>>[
              const ButtonSegment<StorageViewMode>(
                value: StorageViewMode.explorer,
                icon: Icon(Icons.folder_open, size: 16),
                label: Text('Explorer'),
              ),
              if (widget.smartCleanupController != null)
                const ButtonSegment<StorageViewMode>(
                  value: StorageViewMode.smartCleanup,
                  icon: Icon(Icons.cleaning_services_outlined, size: 16),
                  label: Text('Smart Cleanup'),
                ),
              if (widget.timelineController != null)
                const ButtonSegment<StorageViewMode>(
                  value: StorageViewMode.timeline,
                  icon: Icon(Icons.timeline, size: 16),
                  label: Text('Where space went'),
                ),
              if (_hasHibernationModule)
                const ButtonSegment<StorageViewMode>(
                  value: StorageViewMode.hibernation,
                  icon: Icon(Icons.bedtime_outlined, size: 16),
                  label: Text('Hibernation'),
                ),
            ],
            selected: <StorageViewMode>{_viewMode},
            onSelectionChanged: (selection) {
              if (selection.isNotEmpty) {
                _setViewMode(selection.first);
              }
            },
          ),
          const SizedBox(width: AppSpacing.sm),
        ],
        OutlinedButton.icon(
          onPressed: controller.isLoading ? null : _handleRefresh,
          icon: const Icon(Icons.refresh, size: 16),
          label: const Text('Refresh'),
        ),
      ],
    );
  }

  Widget _buildSummaryStrip(ExplorerViewSnapshot snapshot) {
    final volume = snapshot.volumeStats;
    final availableLabel = volume.totalBytes > 0
        ? ByteFormatter.format(volume.freeBytes)
        : '—';
    final usedLabel = volume.totalBytes > 0
        ? '${ByteFormatter.format(volume.usedBytes)} of ${ByteFormatter.format(volume.totalBytes)}'
        : '—';
    final recoverySummary = widget.recoveryController?.spaceSummary;

    return StatRow(
      items: [
        StatRowItem(
          label: 'Available storage',
          value: availableLabel,
          icon: Icons.sd_storage_outlined,
        ),
        StatRowItem(
          label: 'Used on drive',
          value: usedLabel,
          icon: Icons.pie_chart_outline,
        ),
        StatRowItem(
          label: 'In this view',
          value: ByteFormatter.format(snapshot.totalScannedBytes),
          subtitle: '${snapshot.totalFileCount} files',
          icon: Icons.folder_outlined,
        ),
        if (recoverySummary != null) ...[
          StatRowItem(
            label: 'Could be recovered',
            value: ByteFormatter.format(recoverySummary.potentialSavingsBytes),
            icon: Icons.savings_outlined,
          ),
          StatRowItem(
            label: 'Held in Recovery',
            value: ByteFormatter.format(recoverySummary.heldInRecoveryBytes),
            subtitle: 'Still on disk',
            icon: Icons.restore_from_trash_outlined,
          ),
          StatRowItem(
            label: 'Actually freed',
            value: ByteFormatter.format(recoverySummary.actuallyRecoveredBytes),
            subtitle: 'Permanently cleared',
            icon: Icons.cleaning_services_outlined,
          ),
        ],
      ],
    );
  }

  Widget _buildNavigationAndFilterBar(
    BuildContext context,
    StorageExplorerController controller,
    ExplorerViewSnapshot snapshot,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton(
              onPressed: controller.canNavigateUp
                  ? () => unawaited(controller.navigateUp())
                  : null,
              tooltip: 'Up one folder',
              icon: const Icon(Icons.arrow_upward, size: 18),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < snapshot.breadcrumbs.length; i++) ...[
                      if (i > 0)
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      TextButton(
                        onPressed: i == snapshot.breadcrumbs.length - 1
                            ? null
                            : () => unawaited(
                                  controller.navigateTo(
                                    snapshot.breadcrumbs[i].path,
                                  ),
                                ),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: AppSpacing.xs,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          snapshot.breadcrumbs[i].label,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: i == snapshot.breadcrumbs.length - 1
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: i == snapshot.breadcrumbs.length - 1
                                ? colorScheme.onSurface
                                : colorScheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 38),
                child: TextField(
                  controller: _searchController,
                  focusNode: _searchFocusNode,
                  onChanged: _onSearchChanged,
                  decoration: InputDecoration(
                    hintText: 'Search files and folders...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: _searchController.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () {
                              _searchController.clear();
                              unawaited(controller.setSearchQuery(''));
                            },
                          ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            DropdownButton<ExplorerSortField>(
              value: controller.sortField,
              onChanged: (field) {
                if (field != null) {
                  unawaited(controller.setSort(field));
                }
              },
              items: [
                for (final field in ExplorerSortField.values)
                  DropdownMenuItem<ExplorerSortField>(
                    value: field,
                    child: Text('Sort: ${field.label}'),
                  ),
              ],
            ),
            const SizedBox(width: AppSpacing.xs),
            IconButton(
              onPressed: () => unawaited(
                controller.setSort(
                  controller.sortField,
                  direction:
                      controller.sortDirection ==
                              ExplorerSortDirection.descending
                          ? ExplorerSortDirection.ascending
                          : ExplorerSortDirection.descending,
                ),
              ),
              tooltip:
                  controller.sortDirection == ExplorerSortDirection.descending
                      ? 'Sort descending'
                      : 'Sort ascending',
              icon: Icon(
                controller.sortDirection == ExplorerSortDirection.descending
                    ? Icons.arrow_downward
                    : Icons.arrow_upward,
                size: 18,
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            SegmentedButton<ExplorerLayoutMode>(
              showSelectedIcon: false,
              segments: const <ButtonSegment<ExplorerLayoutMode>>[
                ButtonSegment<ExplorerLayoutMode>(
                  value: ExplorerLayoutMode.split,
                  label: Text('Split'),
                ),
                ButtonSegment<ExplorerLayoutMode>(
                  value: ExplorerLayoutMode.treemap,
                  label: Text('Treemap'),
                ),
                ButtonSegment<ExplorerLayoutMode>(
                  value: ExplorerLayoutMode.list,
                  label: Text('List'),
                ),
              ],
              selected: <ExplorerLayoutMode>{_explorerLayout},
              onSelectionChanged: (selection) {
                if (selection.isNotEmpty) {
                  setState(() => _explorerLayout = selection.first);
                }
              },
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownButton<ExplorerSizeFilter>(
              value: controller.sizeFilter,
              isDense: true,
              onChanged: (value) {
                if (value != null) {
                  unawaited(controller.setSizeFilter(value));
                }
              },
              items: [
                for (final f in ExplorerSizeFilter.values)
                  DropdownMenuItem<ExplorerSizeFilter>(
                    value: f,
                    child: Text('Size: ${f.label}'),
                  ),
              ],
            ),
            DropdownButton<ExplorerAgeFilter>(
              value: controller.ageFilter,
              isDense: true,
              onChanged: (value) {
                if (value != null) {
                  unawaited(controller.setAgeFilter(value));
                }
              },
              items: [
                for (final f in ExplorerAgeFilter.values)
                  DropdownMenuItem<ExplorerAgeFilter>(
                    value: f,
                    child: Text('Age: ${f.label}'),
                  ),
              ],
            ),
            DropdownButton<StorageCategory?>(
              value: controller.selectedCategory,
              isDense: true,
              onChanged: (value) {
                if (value == null) {
                  if (controller.selectedCategory != null) {
                    unawaited(
                      controller.toggleCategory(controller.selectedCategory),
                    );
                  }
                } else if (value != controller.selectedCategory) {
                  unawaited(controller.toggleCategory(value));
                }
              },
              items: [
                const DropdownMenuItem<StorageCategory?>(
                  child: Text('Type: All'),
                ),
                for (final cat in StorageCategory.values)
                  DropdownMenuItem<StorageCategory?>(
                    value: cat,
                    child: Text('Type: ${cat.label}'),
                  ),
              ],
            ),
            if (controller.locationFilter != null)
              InputChip(
                label: Text(
                  'Location: ${controller.locationFilter!.split('/').last}',
                ),
                onDeleted: () => unawaited(controller.setLocationFilter(null)),
              )
            else if (controller.selectedEntry?.isFolder == true)
              ActionChip(
                avatar: const Icon(Icons.filter_alt_outlined, size: 14),
                label: Text('Scope to ${controller.selectedEntry!.name}'),
                onPressed: () => unawaited(
                  controller.setLocationFilter(controller.selectedEntry!.path),
                ),
              ),
            if (controller.hasActiveFilters)
              TextButton.icon(
                onPressed: () {
                  _searchController.clear();
                  unawaited(controller.clearAllFilters());
                },
                icon: const Icon(Icons.clear_all, size: 16),
                label: const Text('Clear filters'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildBody(
    BuildContext context,
    StorageExplorerController controller,
    ExplorerViewSnapshot? snapshot,
  ) {
    if (controller.isLoading && snapshot == null) {
      return const EmptyState.loading(
        title: 'Loading storage index…',
        description: 'Reading folder sizes and indexed files.',
      );
    }

    if (snapshot == null && controller.errorMessage != null) {
      return EmptyState.error(
        title: 'Could not load folder',
        description: controller.errorMessage!,
        onAction: () => unawaited(_handleRefresh()),
      );
    }

    if (snapshot == null || snapshot.entries.isEmpty) {
      final hasFilters = controller.hasActiveFilters;
      return EmptyState(
        icon: Icons.folder_open_outlined,
        title: hasFilters
            ? 'No matching files or folders'
            : 'No scanned files in this folder',
        description: hasFilters
            ? 'Try clearing your search or filters.'
            : 'Run a storage scan to explore folders and files here.',
        actionLabel: hasFilters ? 'Clear filters' : 'Refresh scan',
        onAction: hasFilters
            ? () {
                _searchController.clear();
                unawaited(controller.clearAllFilters());
              }
            : () => unawaited(_handleRefresh()),
      );
    }

    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final rowExtent = (56.0 * textScale).clamp(56.0, 96.0);
    final selected = controller.selectedEntry;
    final showSidePreview =
        selected != null && MediaQuery.sizeOf(context).width >= 860;

    final treemapWidget = StorageTreemapView(
      entries: snapshot.entries,
      totalBytes: snapshot.totalScannedBytes,
      selectedEntry: selected,
      onSelectEntry: (entry) => unawaited(_selectFromTreemap(entry)),
      onOpenFolder: (entry) => unawaited(controller.navigateTo(entry.path)),
      onSendToSwipeReview: widget.onSendToSwipeReview == null
          ? null
          : (entry) => unawaited(_handleSendToSwipeReview(entry)),
      onSendToFileInbox:
          widget.onSendToFileInbox == null ? null : _handleSendToFileInbox,
      onSendToSmartCleanup:
          widget.smartCleanupController == null ? null : _handleSendToSmartCleanup,
      contextMenuItemsBuilder: _buildContextMenuItems,
    );

    final listCard = Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: ListView.builder(
        controller: _listScrollController,
        itemCount: snapshot.entries.length,
        itemExtent: rowExtent,
        itemBuilder: (context, index) {
          final entry = snapshot.entries[index];
          final isSelected = selected?.path == entry.path;
          return _ExplorerRow(
            entry: entry,
            isSelected: isSelected,
            onTap: () {
              _listFocusNode.requestFocus();
              if (entry.isFolder) {
                unawaited(controller.openEntry(entry));
              } else {
                unawaited(controller.selectEntry(entry));
              }
            },
            contextMenuItemsBuilder: () => _buildContextMenuItems(entry),
          );
        },
      ),
    );

    final previewPanel = selected == null
        ? const SizedBox.shrink()
        : ExplorerPreviewPanel(
            entry: selected,
            previewData: controller.previewData,
            isLoading: controller.isLoadingPreview,
            scopeTotalBytes: snapshot.totalScannedBytes,
            onQuickLook: () => unawaited(controller.openQuickLook(selected)),
            onOpenFolder: selected.isFolder
                ? () => unawaited(controller.navigateTo(selected.path))
                : null,
            onSendToSwipeReview: widget.onSendToSwipeReview == null
                ? null
                : () => unawaited(_handleSendToSwipeReview(selected)),
            onSendToFileInbox: widget.onSendToFileInbox == null
                ? null
                : () => _handleSendToFileInbox(selected),
            onSendToSmartCleanup: widget.smartCleanupController == null
                ? null
                : _handleSendToSmartCleanup,
            onShowInFolder: () => unawaited(_handleShowInFolder(selected)),
            onProtect: selected.isSystemProtected
                ? null
                : () => unawaited(_handleProtectToggle(selected)),
            onMoveToRecovery: selected.isProtected
                ? null
                : () => unawaited(_confirmMoveToRecovery(selected)),
          );

    if (_explorerLayout == ExplorerLayoutMode.treemap) {
      return ResizableSplitPane(
        primary: treemapWidget,
        showSecondary: showSidePreview,
        initialRatio: widget.initialDetailPanelRatio,
        minPrimaryWidth: 400,
        minSecondaryWidth: 260,
        onRatioChangeEnd: (ratio) {
          unawaited(
            widget.workspacePreferencesService?.setPanelRatio(
              'storage_preview',
              ratio,
            ),
          );
        },
        secondary: previewPanel,
      );
    }

    final splitOrList = ResizableSplitPane(
      primary: listCard,
      showSecondary: showSidePreview,
      initialRatio: widget.initialDetailPanelRatio,
      minPrimaryWidth: 400,
      minSecondaryWidth: 260,
      onRatioChangeEnd: (ratio) {
        unawaited(
          widget.workspacePreferencesService?.setPanelRatio(
            'storage_preview',
            ratio,
          ),
        );
      },
      secondary: previewPanel,
    );

    if (_explorerLayout == ExplorerLayoutMode.list) {
      return splitOrList;
    }

    return Column(
      children: [
        SizedBox(height: 136, child: treemapWidget),
        const SizedBox(height: AppSpacing.xs),
        Expanded(child: splitOrList),
      ],
    );
  }
}

class _ExplorerRow extends StatelessWidget {
  const _ExplorerRow({
    required this.entry,
    required this.isSelected,
    required this.onTap,
    required this.contextMenuItemsBuilder,
  });

  final ExplorerEntry entry;
  final bool isSelected;
  final VoidCallback onTap;
  final List<AppContextMenuItem> Function() contextMenuItemsBuilder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final categoryColor = StorageCategoryOverviewBar.colorForCategory(
      entry.category,
      isDark,
    );

    return AppContextMenuRegion(
      itemsBuilder: contextMenuItemsBuilder,
      child: Material(
        color: isSelected
            ? colorScheme.primaryContainer.withValues(alpha: 0.45)
            : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  entry.isFolder
                      ? Icons.folder
                      : _iconForCategory(entry.category),
                  size: 20,
                  color: entry.isFolder ? colorScheme.primary : categoryColor,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              entry.name,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: entry.isFolder
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (entry.isProtected) ...[
                            const SizedBox(width: AppSpacing.xs),
                            Icon(
                              Icons.shield_outlined,
                              size: 14,
                              color: colorScheme.primary,
                            ),
                          ],
                        ],
                      ),
                      Text(
                        entry.isFolder
                            ? '${entry.fileCount} files · ${entry.category.label}'
                            : '${entry.category.label} · ${_formatAge(entry.modifiedAt)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  ByteFormatter.format(entry.sizeBytes),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (entry.isFolder) ...[
                  const SizedBox(width: AppSpacing.xs),
                  Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  IconData _iconForCategory(StorageCategory category) {
    return switch (category) {
      StorageCategory.images => Icons.image_outlined,
      StorageCategory.videos => Icons.videocam_outlined,
      StorageCategory.audio => Icons.audiotrack_outlined,
      StorageCategory.documents => Icons.description_outlined,
      StorageCategory.archives => Icons.archive_outlined,
      StorageCategory.appsAndCaches => Icons.apps_outlined,
      StorageCategory.other => Icons.insert_drive_file_outlined,
    };
  }

  String _formatAge(DateTime dateTime) {
    final local = dateTime.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      ),
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: colorScheme.onErrorContainer,
        ),
      ),
    );
  }
}
