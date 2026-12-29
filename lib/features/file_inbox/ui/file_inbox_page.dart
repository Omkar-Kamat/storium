import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/preview/domain/quick_look_models.dart';
import '../../../core/preview/ui/quick_look_dialog.dart';
import '../../../core/services/learned_filing_preferences_models.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../../bulk_rename/domain/bulk_rename_service.dart';
import '../../bulk_rename/ui/bulk_rename_dialog.dart';
import '../../media_review/domain/smart_session_service.dart';
import '../../media_review/ui/swipe_media_player.dart';
import '../domain/file_inbox_models.dart';
import '../domain/inbox_batch_plan_models.dart';
import '../domain/inbox_swipe_review_models.dart';
import '../domain/inbox_swipe_review_service.dart';
import 'file_inbox_controller.dart';
import 'file_inbox_folders_dialog.dart';
import 'file_inbox_row.dart';
import 'inbox_batch_plan_dialog.dart';
import 'inbox_swipe_review_controller.dart';
import 'inbox_swipe_review_page.dart';
import 'inbox_targets_sidebar.dart';

/// Unified V2 File Inbox screen replacing separate media libraries and the
/// Downloads inbox.
class FileInboxPage extends StatefulWidget {
  /// Creates a [FileInboxPage].
  const FileInboxPage({
    required this.controller,
    this.swipeReviewService,
    this.smartSessionService,
    this.bulkRenameService,
    this.playerFactory = defaultSwipeMediaPlayerFactory,
    super.key,
  });

  /// Controller managing File Inbox discovery, filtering, sorting, and actions.
  final FileInboxController controller;

  /// Optional service enabling desktop Swipe Review 2.0 from the File Inbox.
  final InboxSwipeReviewService? swipeReviewService;

  /// Optional service providing curated Smart Sessions inside the review workspace.
  final SmartSessionService? smartSessionService;

  /// Optional service enabling the Bulk Rename workflow (`REN-01`–`REN-08`).
  final BulkRenameService? bulkRenameService;

  /// Factory creating [SwipeMediaPlayer] instances for inline audio rows.
  final SwipeMediaPlayerFactory playerFactory;

  @override
  State<FileInboxPage> createState() => _FileInboxPageState();
}

class _FileInboxPageState extends State<FileInboxPage> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _pageFocusNode = FocusNode();
  InboxSwipeSessionState? _savedSession;
  bool _showTargetsSidebar = true;

  @override
  void initState() {
    super.initState();
    if (!widget.controller.isInitialized) {
      widget.controller.initialize();
    }
    _loadSavedSession();
  }

  Future<void> _loadSavedSession() async {
    final svc = widget.swipeReviewService;
    if (svc == null) {
      return;
    }
    final session = await svc.loadSessionState();
    if (!mounted) {
      return;
    }
    setState(() {
      _savedSession = (session != null && session.hasPendingWork)
          ? session
          : null;
    });
  }

  Future<void> _openSwipeReview({required bool resume}) async {
    final svc = widget.swipeReviewService;
    if (svc == null) {
      return;
    }
    final items = widget.controller.visibleItems.isNotEmpty
        ? widget.controller.visibleItems
        : widget.controller.allItems;
    final reviewController = InboxSwipeReviewController(
      service: svc,
      availableItems: items,
      smartSessionService: widget.smartSessionService,
      resumedSession: resume ? _savedSession : null,
    );
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => InboxSwipeReviewPage(
          controller: reviewController,
          playerFactory: widget.playerFactory,
        ),
      ),
    );
    reviewController.dispose();
    if (!mounted) {
      return;
    }
    await widget.controller.refresh();
    await _loadSavedSession();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    _pageFocusNode.dispose();
    super.dispose();
  }

  Future<void> _openBatchPlan({
    List<FileInboxItem>? items,
    FavouriteFolderEntry? forcedTarget,
  }) async {
    final ctrl = widget.controller;
    final plan = await ctrl.buildBatchPlan(
      items: items,
      forcedTarget: forcedTarget,
    );
    if (!mounted || plan == null) {
      return;
    }
    final approved = await showDialog<InboxBatchPlan>(
      context: context,
      builder: (_) => InboxBatchPlanDialog(
        initialPlan: plan,
        controller: ctrl,
      ),
    );
    if (!mounted || approved == null) {
      return;
    }
    final result = await ctrl.executeBatchPlan(approved);
    if (!mounted || result == null) {
      return;
    }
    final parts = <String>[];
    if (result.movedCount > 0) {
      parts.add('${result.movedCount} moved');
    }
    if (result.keptCount > 0) {
      parts.add('${result.keptCount} kept');
    }
    if (result.trashedCount > 0) {
      parts.add('${result.trashedCount} moved to Recovery');
    }
    final summary = parts.isEmpty ? 'Batch plan applied.' : parts.join(', ');
    showAppToast(
      context: context,
      message: summary,
      onUndo: result.supportsBatchUndo ? ctrl.undoLastBatch : null,
    );
  }

  Future<void> _handleTargetAction(
    FavouriteFolderEntry target,
    List<FileInboxItem> droppedItems,
  ) async {
    final ctrl = widget.controller;
    final items = droppedItems.isNotEmpty ? droppedItems : ctrl.selectedItems;
    if (items.isEmpty) {
      return;
    }
    await _openBatchPlan(items: items, forcedTarget: target);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _searchFocusNode.hasFocus) {
      return KeyEventResult.ignored;
    }
    final ctrl = widget.controller;
    final key = event.logicalKey;

    if (HardwareKeyboard.instance.isControlPressed &&
        key == LogicalKeyboardKey.keyA) {
      ctrl.selectAllVisible();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && ctrl.selectedPaths.isNotEmpty) {
      ctrl.clearSelection();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space) {
      final items = ctrl.selectedItems.isNotEmpty
          ? ctrl.selectedItems
          : ctrl.visibleItems;
      if (items.isNotEmpty) {
        unawaited(_openQuickLook(items: items, initialIndex: 0));
        return KeyEventResult.handled;
      }
    }

    if (ctrl.batchService != null && ctrl.selectedItems.isNotEmpty) {
      final numberIndex = _numberKeyIndex(key);
      if (numberIndex != null && numberIndex < ctrl.folderTargets.length) {
        _handleTargetAction(ctrl.folderTargets[numberIndex], ctrl.selectedItems);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  int? _numberKeyIndex(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.digit1) return 0;
    if (key == LogicalKeyboardKey.digit2) return 1;
    if (key == LogicalKeyboardKey.digit3) return 2;
    if (key == LogicalKeyboardKey.digit4) return 3;
    if (key == LogicalKeyboardKey.digit5) return 4;
    if (key == LogicalKeyboardKey.digit6) return 5;
    if (key == LogicalKeyboardKey.digit7) return 6;
    if (key == LogicalKeyboardKey.digit8) return 7;
    if (key == LogicalKeyboardKey.digit9) return 8;
    return null;
  }

  Future<void> _openQuickLook({
    required List<FileInboxItem> items,
    required int initialIndex,
  }) async {
    if (items.isEmpty || !mounted) {
      return;
    }
    final quickItems = items
        .map(
          (item) => QuickLookItem(
            path: item.path,
            displayName: item.name,
            sizeBytes: item.sizeBytes,
            modifiedAt: item.modifiedAt,
            categoryLabel: item.kind.label,
            parentPath: item.folder,
            thumbnailPath: item.thumbnailPath,
          ),
        )
        .toList(growable: false);

    await showQuickLookDialog(
      context: context,
      items: quickItems,
      initialIndex: initialIndex,
      playerFactory: widget.playerFactory,
      actionsBuilder: (_, idx) {
        final target = items[idx];
        return <QuickLookAction>[
          QuickLookAction(
            label: 'Move to Recovery',
            icon: Icons.delete_outline,
            isDestructive: true,
            onPressed: (_, _) {
              Navigator.of(context).pop();
              unawaited(_handleMoveToRecovery(target));
            },
          ),
          QuickLookAction(
            label: 'Keep here',
            icon: Icons.check_rounded,
            isPrimary: true,
            onPressed: (_, _) {
              Navigator.of(context).pop();
              unawaited(_handleKeepInPlace(target));
            },
          ),
        ];
      },
    );
  }

  Future<void> _openFoldersDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => FileInboxFoldersDialog(controller: widget.controller),
    );
  }

  Future<void> _handleKeepInPlace(FileInboxItem item) async {
    final ok = await widget.controller.keepInPlace(item);
    if (!mounted || !ok) {
      return;
    }
    showAppToast(
      context: context,
      message: 'Kept "${item.name}" where it is.',
      onUndo: () => widget.controller.undoLast(),
    );
  }

  Future<void> _handleMoveToRecovery(FileInboxItem item) async {
    final confirmed = await showAppConfirmDialog(
      context: context,
      title: 'Move file to Recovery?',
      message:
          'Move "${item.name}" (${ByteFormatter.format(item.sizeBytes)}) to '
          'Recovery? You can restore it anytime from Activity → Recovery.',
      confirmLabel: 'Move to Recovery',
      isDestructive: true,
    );
    if (!confirmed || !mounted) {
      return;
    }
    final ok = await widget.controller.moveToRecovery(item);
    if (!mounted || !ok) {
      return;
    }
    showAppToast(
      context: context,
      message: 'Moved "${item.name}" to Recovery.',
      onUndo: () => widget.controller.undoLast(),
    );
  }

  Future<void> _handleReviewKeptAgain() async {
    final count = await widget.controller.requestAnotherReview();
    if (!mounted) {
      return;
    }
    showAppToast(
      context: context,
      message: count > 0
          ? 'Brought $count kept ${count == 1 ? 'file' : 'files'} back for review.'
          : 'No kept files to review again.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Focus(
      focusNode: _pageFocusNode,
      onKeyEvent: _handleKeyEvent,
      child: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          final ctrl = widget.controller;
          final counts = ctrl.filterCounts;
          final items = ctrl.visibleItems;
          final hasBatchService = ctrl.batchService != null;

          return Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeader(context, ctrl, theme, colorScheme),
                if (ctrl.errorMessage != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _ErrorBanner(message: ctrl.errorMessage!),
                ],
                if (ctrl.pendingPreferenceOffer != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _PreferenceOfferBanner(
                    offer: ctrl.pendingPreferenceOffer!,
                    onAccept: () =>
                        ctrl.acceptPreferenceOffer(ctrl.pendingPreferenceOffer!),
                    onDismiss: () => ctrl.dismissPreferenceOffer(
                      ctrl.pendingPreferenceOffer!,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.md),
                _buildFilterAndSortBar(context, ctrl, counts, theme),
                if (hasBatchService && ctrl.selectedPaths.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _SelectionActionBar(
                    selectedCount: ctrl.selectedPaths.length,
                    isBusy: ctrl.isExecutingBatch,
                    onPlanSelected: () => _openBatchPlan(items: ctrl.selectedItems),
                    onRenameSelected: widget.bulkRenameService == null
                        ? null
                        : () => _openBulkRename(
                              ctrl.selectedItems
                                  .map((item) => item.path)
                                  .toList(growable: false),
                            ),
                    onSelectAll: ctrl.selectAllVisible,
                    onClearSelection: ctrl.clearSelection,
                  ),
                ],
                if (ctrl.isScanning || ctrl.isExecutingBatch) ...[
                  const SizedBox(height: AppSpacing.sm),
                  const LinearProgressIndicator(minHeight: 2),
                ],
                const SizedBox(height: AppSpacing.md),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (hasBatchService && _showTargetsSidebar) ...[
                        InboxTargetsSidebar(
                          targets: ctrl.folderTargets,
                          selectedCount: ctrl.selectedPaths.length,
                          isBusy: ctrl.isExecutingBatch,
                          onFileItems: _handleTargetAction,
                          onAddFolder: ctrl.pickAndAddFolderTarget,
                          onRemoveTarget: ctrl.removeFolderTarget,
                        ),
                        const SizedBox(width: AppSpacing.md),
                      ],
                      Expanded(
                        child: _buildBody(context, ctrl, items),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    FileInboxController ctrl,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final folderCount = ctrl.watchedFolders.length;
    final folderText = folderCount == 1
        ? '1 watched folder'
        : '$folderCount watched folders';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('File Inbox', style: theme.textTheme.headlineMedium),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '${ctrl.allItems.length} waiting to be organised · $folderText',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            if (ctrl.batchService != null) ...[
              FilledButton.tonalIcon(
                onPressed: ctrl.visibleItems.isEmpty || ctrl.isExecutingBatch
                    ? null
                    : _openBatchPlan,
                icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                label: Text(
                  ctrl.selectedPaths.isNotEmpty
                      ? 'Plan batch (${ctrl.selectedPaths.length})'
                      : 'Plan batch',
                ),
              ),
              IconButton(
                tooltip: _showTargetsSidebar
                    ? 'Hide Folder Targets'
                    : 'Show Folder Targets',
                onPressed: () =>
                    setState(() => _showTargetsSidebar = !_showTargetsSidebar),
                icon: Icon(
                  _showTargetsSidebar
                      ? Icons.view_sidebar_rounded
                      : Icons.view_sidebar_outlined,
                ),
              ),
            ],
            if (widget.swipeReviewService != null &&
                (_savedSession != null || ctrl.allItems.isNotEmpty)) ...[
              if (_savedSession != null)
                FilledButton.icon(
                  onPressed: () => _openSwipeReview(resume: true),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(
                    'Resume review (${_savedSession!.currentIndex}/${_savedSession!.queuePaths.length})',
                  ),
                ),
              if (_savedSession == null)
                FilledButton.icon(
                  onPressed: ctrl.visibleItems.isEmpty && ctrl.allItems.isEmpty
                      ? null
                      : () => _openSwipeReview(resume: false),
                  icon: const Icon(Icons.swipe_rounded, size: 18),
                  label: const Text('Swipe review'),
                )
              else
                OutlinedButton.icon(
                  onPressed: ctrl.visibleItems.isEmpty && ctrl.allItems.isEmpty
                      ? null
                      : () => _openSwipeReview(resume: false),
                  icon: const Icon(Icons.swipe_rounded, size: 18),
                  label: const Text('Start fresh'),
                ),
            ],
            if (ctrl.keptCount > 0)
              OutlinedButton.icon(
                onPressed: ctrl.isScanning ? null : _handleReviewKeptAgain,
                icon: const Icon(Icons.replay_rounded, size: 18),
                label: Text('Review kept (${ctrl.keptCount})'),
              ),
            OutlinedButton.icon(
              onPressed: _openFoldersDialog,
              icon: const Icon(Icons.folder_outlined, size: 18),
              label: const Text('Choose folders'),
            ),
            FilledButton.tonalIcon(
              onPressed: ctrl.isScanning ? null : ctrl.refresh,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(ctrl.isScanning ? 'Scanning…' : 'Refresh'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildFilterAndSortBar(
    BuildContext context,
    FileInboxController ctrl,
    FileInboxFilterCounts counts,
    ThemeData theme,
  ) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final filter in FileInboxFilter.values)
          FilterChip(
            selected: ctrl.activeFilter == filter,
            label: Text('${filter.label} (${counts.countFor(filter)})'),
            onSelected: (_) => ctrl.setFilter(filter),
          ),
        const SizedBox(width: AppSpacing.sm),
        SizedBox(
          width: 220,
          child: TextField(
            controller: _searchController,
            focusNode: _searchFocusNode,
            onChanged: ctrl.setSearchQuery,
            decoration: InputDecoration(
              hintText: 'Search name or folder',
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixIcon: ctrl.searchQuery.isNotEmpty
                  ? IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close_rounded, size: 16),
                      onPressed: () {
                        _searchController.clear();
                        ctrl.setSearchQuery('');
                      },
                    )
                  : null,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.compact,
                vertical: AppSpacing.sm,
              ),
            ),
          ),
        ),
        DropdownButtonHideUnderline(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
            decoration: BoxDecoration(
              border: Border.all(
                color: theme.colorScheme.outlineVariant,
              ),
              borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
            ),
            child: DropdownButton<FileInboxSort>(
              value: ctrl.sortBy,
              isDense: true,
              onChanged: (value) {
                if (value != null) {
                  ctrl.setSort(value);
                }
              },
              items: FileInboxSort.values
                  .map(
                    (sort) => DropdownMenuItem<FileInboxSort>(
                      value: sort,
                      child: Text('Sort: ${sort.label}'),
                    ),
                  )
                  .toList(growable: false),
            ),
          ),
        ),
        DropdownButtonHideUnderline(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
            decoration: BoxDecoration(
              border: Border.all(
                color: theme.colorScheme.outlineVariant,
              ),
              borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
            ),
            child: DropdownButton<FileInboxGroupBy>(
              value: ctrl.groupBy,
              isDense: true,
              onChanged: (value) {
                if (value != null) {
                  ctrl.setGroupBy(value);
                }
              },
              items: FileInboxGroupBy.values
                  .map(
                    (group) => DropdownMenuItem<FileInboxGroupBy>(
                      value: group,
                      child: Text('Group: ${group.label}'),
                    ),
                  )
                  .toList(growable: false),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBody(
    BuildContext context,
    FileInboxController ctrl,
    List<FileInboxItem> items,
  ) {
    if (ctrl.isLoading && ctrl.allItems.isEmpty) {
      return const EmptyState.loading(
        title: 'Scanning watched folders…',
        description: 'Checking for files waiting to be organised.',
      );
    }

    if (ctrl.allItems.isEmpty && ctrl.errorMessage != null) {
      return EmptyState.error(
        title: 'Could not scan watched folders',
        description: ctrl.errorMessage!,
        onAction: ctrl.refresh,
      );
    }

    if (ctrl.watchedFolders.isEmpty) {
      return EmptyState(
        icon: Icons.folder_open_outlined,
        title: 'Choose folders to watch',
        description:
            'Select Downloads, Pictures, or any other folder you want File '
            'Inbox to check for unorganised files.',
        actionLabel: 'Choose folders',
        onAction: _openFoldersDialog,
      );
    }

    if (items.isEmpty) {
      final isFiltered =
          ctrl.activeFilter != FileInboxFilter.all ||
          ctrl.searchQuery.isNotEmpty;
      return EmptyState(
        icon: isFiltered
            ? Icons.filter_list_off_outlined
            : Icons.inbox_outlined,
        title: isFiltered ? 'No matching files' : 'Inbox is clear',
        description: isFiltered
            ? 'Try another filter or clear your search to see other waiting files.'
            : 'All files in your watched folders have been reviewed.',
        actionLabel: isFiltered
            ? 'Show all'
            : (ctrl.keptCount > 0 ? 'Review kept again' : 'Refresh'),
        onAction: isFiltered
            ? () {
                _searchController.clear();
                ctrl.setSearchQuery('');
                ctrl.setFilter(FileInboxFilter.all);
              }
            : (ctrl.keptCount > 0 ? _handleReviewKeptAgain : ctrl.refresh),
      );
    }

    final hasBatchService = ctrl.batchService != null;

    if (ctrl.groupBy == FileInboxGroupBy.none) {
      return ListView.separated(
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.xs),
        itemBuilder: (context, index) =>
            _buildRow(ctrl, items[index], hasBatchService),
      );
    }

    final groups = ctrl.groupedItems;
    return ListView.builder(
      itemCount: groups.length,
      itemBuilder: (context, groupIdx) {
        final group = groups[groupIdx];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _GroupHeader(
              group: group,
              onSelectGroup: hasBatchService
                  ? () => ctrl.selectGroup(group)
                  : null,
              onPlanGroup: hasBatchService
                  ? () => _openBatchPlan(items: group.items)
                  : null,
            ),
            const SizedBox(height: AppSpacing.xs),
            for (final item in group.items) ...[
              _buildRow(ctrl, item, hasBatchService),
              const SizedBox(height: AppSpacing.xs),
            ],
            const SizedBox(height: AppSpacing.sm),
          ],
        );
      },
    );
  }

  Future<void> _openBulkRename(List<String> paths) async {
    final service = widget.bulkRenameService;
    if (service == null || paths.isEmpty) {
      return;
    }
    final result = await showBulkRenameDialog(
      context: context,
      service: service,
      paths: paths,
    );
    if (!mounted) {
      return;
    }
    if (result != null && result.renamedCount > 0) {
      await widget.controller.refresh();
    }
  }

  Widget _buildRow(
    FileInboxController ctrl,
    FileInboxItem item,
    bool hasBatchService,
  ) {
    return FileInboxRow(
      key: ValueKey<String>(item.path),
      item: item,
      loadPreviewBytes: ctrl.loadPreviewBytes,
      cachedPreviewBytes: ctrl.cachedPreviewFor(item.path),
      onKeepInPlace: () => _handleKeepInPlace(item),
      onMoveToRecovery: () => _handleMoveToRecovery(item),
      onOpenInFolder: () => ctrl.openInFolder(item),
      onQuickLook: () {
        final items = ctrl.isSelected(item.path) && ctrl.selectedItems.isNotEmpty
            ? ctrl.selectedItems
            : ctrl.visibleItems;
        final idx = items
            .indexWhere((i) => i.path == item.path)
            .clamp(0, items.isEmpty ? 0 : items.length - 1);
        unawaited(_openQuickLook(items: items, initialIndex: idx));
      },
      onRename: widget.bulkRenameService == null
          ? null
          : () {
              final paths =
                  ctrl.isSelected(item.path) && ctrl.selectedItems.isNotEmpty
                  ? ctrl.selectedItems.map((i) => i.path).toList(growable: false)
                  : <String>[item.path];
              unawaited(_openBulkRename(paths));
            },
      isAudioActive: ctrl.activeAudioPath == item.path,
      onActivateAudio: () => ctrl.setActiveAudioPath(item.path),
      onDeactivateAudio: () => ctrl.setActiveAudioPath(null),
      isSelected: ctrl.isSelected(item.path),
      onToggleSelect: hasBatchService
          ? () => ctrl.toggleSelection(
              item.path,
              range: HardwareKeyboard.instance.isShiftPressed,
            )
          : null,
      dragItemsProvider: hasBatchService
          ? () => ctrl.isSelected(item.path) && ctrl.selectedItems.isNotEmpty
                ? ctrl.selectedItems
                : <FileInboxItem>[item]
          : null,
      playerFactory: widget.playerFactory,
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.group,
    this.onSelectGroup,
    this.onPlanGroup,
  });

  final FileInboxGroup group;
  final VoidCallback? onSelectGroup;
  final VoidCallback? onPlanGroup;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.compact,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${group.label} · ${group.items.length} '
              '(${ByteFormatter.format(group.totalBytes)})',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (onSelectGroup != null)
            TextButton(
              onPressed: onSelectGroup,
              child: const Text('Select group'),
            ),
          if (onPlanGroup != null)
            TextButton(
              onPressed: onPlanGroup,
              child: const Text('Plan group'),
            ),
        ],
      ),
    );
  }
}

class _SelectionActionBar extends StatelessWidget {
  const _SelectionActionBar({
    required this.selectedCount,
    required this.isBusy,
    required this.onPlanSelected,
    required this.onSelectAll,
    required this.onClearSelection,
    this.onRenameSelected,
  });

  final int selectedCount;
  final bool isBusy;
  final VoidCallback onPlanSelected;
  final VoidCallback? onRenameSelected;
  final VoidCallback onSelectAll;
  final VoidCallback onClearSelection;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(color: colorScheme.primary.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Text(
            '$selectedCount selected · Press 1–9 or drag to a Folder Target',
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          TextButton(
            onPressed: isBusy ? null : onSelectAll,
            child: const Text('Select all'),
          ),
          TextButton(
            onPressed: isBusy ? null : onClearSelection,
            child: const Text('Clear'),
          ),
          if (onRenameSelected != null) ...[
            const SizedBox(width: AppSpacing.xs),
            OutlinedButton.icon(
              onPressed: isBusy ? null : onRenameSelected,
              icon: const Icon(Icons.drive_file_rename_outline, size: 16),
              label: const Text('Rename'),
            ),
          ],
          const SizedBox(width: AppSpacing.xs),
          FilledButton.icon(
            onPressed: isBusy ? null : onPlanSelected,
            icon: const Icon(Icons.playlist_add_check_rounded, size: 16),
            label: const Text('Plan selected'),
          ),
        ],
      ),
    );
  }
}

class _PreferenceOfferBanner extends StatelessWidget {
  const _PreferenceOfferBanner({
    required this.offer,
    required this.onAccept,
    required this.onDismiss,
  });

  final FilingPreferenceOffer offer;
  final VoidCallback onAccept;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      ),
      child: Row(
        children: [
          Icon(Icons.lightbulb_outline_rounded, color: colorScheme.primary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              '${offer.promptText} (${offer.destinationLabel})',
              style: theme.textTheme.bodySmall,
            ),
          ),
          TextButton(onPressed: onDismiss, child: const Text('Not now')),
          const SizedBox(width: AppSpacing.xs),
          FilledButton.tonal(onPressed: onAccept, child: const Text('Remember')),
        ],
      ),
    );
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
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.compact,
        vertical: AppSpacing.sm,
      ),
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
