import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/widgets.dart';
import '../domain/folder_target_models.dart';
import '../domain/media_models.dart';
import '../domain/swipe_review_service.dart';
import 'audio_organizer_controller.dart';
import 'audio_organizer_view.dart';
import 'documents_organizer_controller.dart';
import 'documents_organizer_view.dart';
import 'downloads_inbox_controller.dart';
import 'downloads_inbox_view.dart';
import 'folder_targets_controller.dart';
import 'folder_targets_panel.dart';
import 'media_detail_dialog.dart';
import 'media_folders_dialog.dart';
import 'media_grid_tile.dart';
import 'media_library_controller.dart';
import 'name_clash_dialog.dart';
import 'session_picker_dialog.dart';
import 'smart_sessions_controller.dart';
import 'swipe_media_player.dart';
import 'swipe_review_controller.dart';
import 'swipe_review_page.dart';

/// Top-level sorting modes inside [MediaReviewPage].
enum MediaReviewSection {
  /// Photo, video, and media library grid + swipe review.
  library('Media Library'),

  /// Audio grouping, quality/duplicate flagging, and playback.
  audio('Audio'),

  /// Documents and PDFs sorted by type and age with inline preview.
  documents('Documents'),

  /// One-by-one Downloads inbox triage.
  downloadsInbox('Downloads Inbox');

  const MediaReviewSection(this.label);

  /// Display label.
  final String label;
}

/// Media Library index & virtualized grid screen (powers swipe review),
/// plus Audio, Documents, and Downloads Inbox sorting workflows.
class MediaReviewPage extends StatefulWidget {
  /// Creates the [MediaReviewPage].
  const MediaReviewPage({
    this.controller,
    this.swipeReviewService,
    this.folderTargetsController,
    this.smartSessionsController,
    this.audioOrganizerController,
    this.documentsOrganizerController,
    this.downloadsInboxController,
    this.initialSection = MediaReviewSection.library,
    this.playerFactory = defaultSwipeMediaPlayerFactory,
    super.key,
  });

  /// Optional controller managing media indexing and grid state.
  final MediaLibraryController? controller;

  /// Optional service powering full-screen swipe review.
  final SwipeReviewService? swipeReviewService;

  /// Optional controller managing folder drop targets for swipe and bulk drag.
  final FolderTargetsController? folderTargetsController;

  /// Optional controller managing ready-made smart review sessions.
  final SmartSessionsController? smartSessionsController;

  /// Optional controller managing the Audio Organizer view.
  final AudioOrganizerController? audioOrganizerController;

  /// Optional controller managing the Documents Organizer view.
  final DocumentsOrganizerController? documentsOrganizerController;

  /// Optional controller managing the Downloads Inbox view.
  final DownloadsInboxController? downloadsInboxController;

  /// Initial section displayed when mounted.
  final MediaReviewSection initialSection;

  /// Factory creating [SwipeMediaPlayer] instances for video/audio cards.
  final SwipeMediaPlayerFactory playerFactory;

  @override
  State<MediaReviewPage> createState() => _MediaReviewPageState();
}

class _MediaReviewPageState extends State<MediaReviewPage> {
  final TextEditingController _searchController = TextEditingController();
  bool _showFolderTargets = false;
  late MediaReviewSection _section;

  @override
  void initState() {
    super.initState();
    _section = widget.initialSection;
    final ctrl = widget.controller;
    if (ctrl != null && !ctrl.isInitialized) {
      ctrl.initialize();
    }
    final foldersCtrl = widget.folderTargetsController;
    if (foldersCtrl != null && !foldersCtrl.isInitialized) {
      foldersCtrl.initialize();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool get _hasExtendedSections =>
      widget.audioOrganizerController != null ||
      widget.documentsOrganizerController != null ||
      widget.downloadsInboxController != null;

  Widget _buildSectionSwitcher() {
    final segments = <ButtonSegment<MediaReviewSection>>[
      const ButtonSegment<MediaReviewSection>(
        value: MediaReviewSection.library,
        icon: Icon(Icons.photo_library_outlined, size: 18),
        label: Text('Media Library'),
      ),
      if (widget.audioOrganizerController != null)
        const ButtonSegment<MediaReviewSection>(
          value: MediaReviewSection.audio,
          icon: Icon(Icons.audiotrack_outlined, size: 18),
          label: Text('Audio'),
        ),
      if (widget.documentsOrganizerController != null)
        const ButtonSegment<MediaReviewSection>(
          value: MediaReviewSection.documents,
          icon: Icon(Icons.description_outlined, size: 18),
          label: Text('Documents'),
        ),
      if (widget.downloadsInboxController != null)
        const ButtonSegment<MediaReviewSection>(
          value: MediaReviewSection.downloadsInbox,
          icon: Icon(Icons.inbox_outlined, size: 18),
          label: Text('Downloads Inbox'),
        ),
    ];

    return SegmentedButton<MediaReviewSection>(
      segments: segments,
      selected: <MediaReviewSection>{_section},
      onSelectionChanged: (selected) {
        if (selected.isNotEmpty) {
          setState(() => _section = selected.first);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    if (ctrl == null && !_hasExtendedSections) {
      return _buildUnconfiguredScaffold(context);
    }

    if (_section != MediaReviewSection.library) {
      return Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_hasExtendedSections) ...[
              _buildSectionSwitcher(),
              const SizedBox(height: AppSpacing.md),
            ],
            Expanded(
              child: switch (_section) {
                MediaReviewSection.audio => AudioOrganizerView(
                    controller: widget.audioOrganizerController!,
                    playerFactory: widget.playerFactory,
                    onPickDestinationFolder:
                        widget.folderTargetsController?.service.pickFolder ??
                            widget.downloadsInboxController?.pickFolder,
                  ),
                MediaReviewSection.documents => DocumentsOrganizerView(
                    controller: widget.documentsOrganizerController!,
                    onPickDestinationFolder:
                        widget.folderTargetsController?.service.pickFolder ??
                            widget.downloadsInboxController?.pickFolder,
                  ),
                MediaReviewSection.downloadsInbox => DownloadsInboxView(
                    controller: widget.downloadsInboxController!,
                  ),
                MediaReviewSection.library => const SizedBox.shrink(),
              },
            ),
          ],
        ),
      );
    }

    if (ctrl == null) {
      return _buildUnconfiguredScaffold(context);
    }

    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable?>[
        ctrl,
        widget.folderTargetsController,
      ]),
      builder: (context, _) {
        final theme = Theme.of(context);
        final items = ctrl.filteredItems;
        final counts = ctrl.typeCounts;
        final foldersCtrl = widget.folderTargetsController;
        final showTargets =
            foldersCtrl != null && (_showFolderTargets || ctrl.isSelectionMode);

        return Row(
          children: [
            if (showTargets)
              FolderTargetsPanel(
                controller: foldersCtrl,
                onDropItems: (target, droppedItems) =>
                    _handleGridMove(ctrl, foldersCtrl, target, droppedItems),
                onTapTarget: ctrl.selectedCount > 0
                    ? (target) => _handleGridMove(
                          ctrl,
                          foldersCtrl,
                          target,
                          ctrl.selectedItems,
                        )
                    : null,
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_hasExtendedSections) ...[
                      _buildSectionSwitcher(),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    _buildHeader(context, ctrl, theme),
                    if (ctrl.isIndexing && ctrl.progress != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      _buildProgressBanner(ctrl.progress!),
                    ],
                    if (foldersCtrl?.statusMessage != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      _buildFolderStatusBanner(context, ctrl, foldersCtrl!),
                    ],
                    if (foldersCtrl?.errorMessage != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        foldersCtrl!.errorMessage!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ],
                    if (ctrl.errorMessage != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        ctrl.errorMessage!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.md),
                    _buildFilterToolbar(ctrl, counts),
                    if (ctrl.isSelectionMode) ...[
                      const SizedBox(height: AppSpacing.sm),
                      _buildSelectionBar(context, ctrl),
                    ],
                    const SizedBox(height: AppSpacing.md),
                    Expanded(
                      child: _buildGridContent(context, ctrl, items),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    MediaLibraryController ctrl,
    ThemeData theme,
  ) {
    final includedCount = ctrl.config.includedFolders.length;
    final excludedCount = ctrl.config.excludedFolders.length;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Media Library',
                style: theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '${ctrl.allItems.length} indexed items · '
                '$includedCount included · $excludedCount never-touch folders',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Flexible(
          child: Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: () => _openFoldersDialog(context, ctrl),
                icon: const Icon(Icons.folder_outlined),
                label: const Text('Folders'),
              ),
              if (widget.folderTargetsController != null)
                OutlinedButton.icon(
                  onPressed: () =>
                      setState(() => _showFolderTargets = !_showFolderTargets),
                  icon: const Icon(Icons.drive_file_move_outlined),
                  label: Text(
                    _showFolderTargets ? 'Hide Targets' : 'Folder Targets',
                  ),
                ),
              if (ctrl.filteredItems.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: ctrl.toggleSelectionMode,
                  icon: Icon(
                    ctrl.isSelectionMode
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                  ),
                  label: Text(ctrl.isSelectionMode ? 'Done' : 'Select'),
                ),
              if (widget.swipeReviewService != null &&
                  widget.smartSessionsController != null &&
                  ctrl.allItems.isNotEmpty)
                FilledButton.tonalIcon(
                  onPressed: () => _openSmartSessionPicker(context, ctrl),
                  icon: const Icon(Icons.auto_awesome_rounded),
                  label: const Text('Smart Sessions'),
                ),
              if (widget.swipeReviewService != null &&
                  ctrl.filteredItems.isNotEmpty)
                FilledButton.icon(
                  onPressed: () => _openSwipeReview(context, ctrl),
                  icon: const Icon(Icons.swipe_rounded),
                  label: Text('Swipe Review (${ctrl.filteredItems.length})'),
                ),
              if (ctrl.isIndexing)
                OutlinedButton.icon(
                  onPressed: ctrl.cancelIndexing,
                  icon: const Icon(Icons.stop_outlined),
                  label: const Text('Cancel'),
                )
              else
                PrimaryButton(
                  label: 'Scan Media',
                  icon: Icons.refresh_rounded,
                  onPressed: ctrl.config.includedFolders.isEmpty
                      ? () => _openFoldersDialog(context, ctrl)
                      : () => ctrl.startIndexing(),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildProgressBanner(MediaIndexProgress progress) {
    final folderText = progress.currentFolder.isEmpty
        ? 'Preparing scan...'
        : 'Scanning ${progress.currentFolder}';
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppProgressBar(
            value: progress.isComplete ? 1.0 : 0.5,
            label: folderText,
            valueText:
                '${progress.indexedItems} media found · ${progress.scannedFiles} files checked',
          ),
        ],
      ),
    );
  }

  Widget _buildFilterToolbar(
    MediaLibraryController ctrl,
    Map<MediaType, int> counts,
  ) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilterChip(
          label: Text('All (${ctrl.allItems.length})'),
          selected: ctrl.selectedType == null,
          onSelected: (_) => ctrl.setTypeFilter(null),
        ),
        for (final type in MediaType.values)
          FilterChip(
            label: Text('${type.pluralLabel} (${counts[type] ?? 0})'),
            selected: ctrl.selectedType == type,
            onSelected: (_) => ctrl.setTypeFilter(type),
          ),
        SizedBox(
          width: 220,
          child: TextField(
            controller: _searchController,
            onChanged: ctrl.setSearchQuery,
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 18),
              hintText: 'Filter by name or folder',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        DropdownButton<MediaSortField>(
          value: ctrl.sortField,
          onChanged: (value) {
            if (value != null) {
              ctrl.setSort(value);
            }
          },
          items: [
            for (final field in MediaSortField.values)
              DropdownMenuItem(
                value: field,
                child: Text('Sort: ${field.label}'),
              ),
          ],
        ),
        IconButton(
          tooltip: ctrl.ascending ? 'Ascending' : 'Descending',
          onPressed: () => ctrl.setSort(
            ctrl.sortField,
            ascending: !ctrl.ascending,
          ),
          icon: Icon(
            ctrl.ascending
                ? Icons.arrow_upward_rounded
                : Icons.arrow_downward_rounded,
          ),
        ),
      ],
    );
  }

  Widget _buildGridContent(
    BuildContext context,
    MediaLibraryController ctrl,
    List<MediaItem> items,
  ) {
    if (ctrl.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (ctrl.config.includedFolders.isEmpty && ctrl.allItems.isEmpty) {
      return AppCard(
        child: EmptyState(
          icon: Icons.photo_library_outlined,
          title: 'Choose media folders to index',
          description:
              'Select which folders to include and any folders Storium should never touch.',
          actionLabel: 'Choose Folders',
          onAction: () => _openFoldersDialog(context, ctrl),
        ),
      );
    }

    if (items.isEmpty) {
      return AppCard(
        child: EmptyState(
          icon: Icons.perm_media_outlined,
          title: 'No media items indexed yet',
          description: ctrl.allItems.isEmpty
              ? 'Run Scan Media to index photos, videos, and audio from your selected folders.'
              : 'No items match the current filter or search query.',
          actionLabel: ctrl.allItems.isEmpty ? 'Scan Media' : 'Clear Filter',
          onAction: ctrl.allItems.isEmpty
              ? () => ctrl.startIndexing()
              : () {
                  _searchController.clear();
                  ctrl.setSearchQuery('');
                  ctrl.setTypeFilter(null);
                },
        ),
      );
    }

    return GridView.builder(
      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 200,
        mainAxisSpacing: AppSpacing.sm,
        crossAxisSpacing: AppSpacing.sm,
        childAspectRatio: 0.86,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final isSelected = ctrl.isSelected(item.path);
        final dragPayload = widget.folderTargetsController == null
            ? null
            : (isSelected && ctrl.selectedItems.isNotEmpty
                ? ctrl.selectedItems
                : <MediaItem>[item]);

        return MediaGridTile(
          key: ValueKey<String>(item.path),
          item: item,
          thumbnailBytes: ctrl.thumbnailBytesFor(item),
          isLoadingThumbnail: ctrl.isThumbnailLoading(item.path),
          isSelected: isSelected,
          showSelectionControl: ctrl.isSelectionMode,
          dragItems: dragPayload,
          onToggleSelect: () => ctrl.toggleItemSelection(item),
          onTap: ctrl.isSelectionMode
              ? () => ctrl.toggleItemSelection(item)
              : () => _openDetailDialog(context, ctrl, item),
        );
      },
    );
  }

  Future<void> _openSmartSessionPicker(
    BuildContext context,
    MediaLibraryController ctrl,
  ) async {
    final sessionsCtrl = widget.smartSessionsController;
    final swipeService = widget.swipeReviewService;
    if (sessionsCtrl == null || swipeService == null) {
      return;
    }

    final selectedKind = await showSessionPickerDialog(
      context: context,
      controller: sessionsCtrl,
      allItems: ctrl.allItems,
    );
    if (selectedKind == null || !context.mounted) {
      return;
    }

    final deck = await sessionsCtrl.buildDeck(selectedKind, ctrl.allItems);
    if (deck == null || deck.items.isEmpty || !context.mounted) {
      return;
    }

    _openSwipeReview(
      context,
      ctrl,
      customItems: deck.items,
      sessionTitle: deck.title,
      itemHints: deck.itemHints,
    );
  }

  void _openSwipeReview(
    BuildContext context,
    MediaLibraryController ctrl, {
    List<MediaItem>? customItems,
    String? sessionTitle,
    Map<String, String> itemHints = const <String, String>{},
  }) {
    final swipeService = widget.swipeReviewService;
    final items = customItems ?? ctrl.filteredItems;
    if (swipeService == null || items.isEmpty) {
      return;
    }
    final foldersCtrl = widget.folderTargetsController;
    final swipeController = SwipeReviewController(
      items: items,
      service: swipeService,
      sessionTitle: sessionTitle,
      itemHints: itemHints,
      onItemsTrashed: ctrl.removeTrashedPaths,
      onUndoFiledMove: foldersCtrl == null
          ? null
          : (records) async {
              final result = await foldersCtrl.undoMoveRecords(records);
              if (result.restoredItems.isNotEmpty) {
                await ctrl.reloadFromRepository();
              }
              return result;
            },
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SwipeReviewPage(
          controller: swipeController,
          folderTargetsController: foldersCtrl,
          smartSessionsController: widget.smartSessionsController,
          onLibraryChanged: ctrl.reloadFromRepository,
          playerFactory: widget.playerFactory,
        ),
      ),
    );
  }

  Widget _buildSelectionBar(
    BuildContext context,
    MediaLibraryController ctrl,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '${ctrl.selectedCount} selected — drag any selected tile to a folder target',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          TextButton(
            onPressed: ctrl.selectAllFiltered,
            child: const Text('Select all'),
          ),
          TextButton(
            onPressed: ctrl.clearSelection,
            child: const Text('Clear'),
          ),
          if (widget.swipeReviewService != null && ctrl.selectedCount > 0)
            FilledButton.tonalIcon(
              onPressed: () => _openSwipeReview(
                context,
                ctrl,
                customItems: ctrl.selectedItems,
              ),
              icon: const Icon(Icons.swipe_rounded, size: 16),
              label: Text('Swipe selected (${ctrl.selectedCount})'),
            ),
        ],
      ),
    );
  }

  Widget _buildFolderStatusBanner(
    BuildContext context,
    MediaLibraryController ctrl,
    FolderTargetsController foldersCtrl,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.drive_file_move_outlined, color: colorScheme.primary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              foldersCtrl.statusMessage!,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          if (foldersCtrl.canUndoLastMove)
            TextButton.icon(
              onPressed: () async {
                await foldersCtrl.undoLastMove();
                await ctrl.reloadFromRepository();
              },
              icon: const Icon(Icons.undo_rounded, size: 16),
              label: const Text('Undo'),
            ),
          IconButton(
            tooltip: 'Dismiss',
            onPressed: foldersCtrl.clearMessages,
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }

  Future<void> _handleGridMove(
    MediaLibraryController ctrl,
    FolderTargetsController foldersCtrl,
    FolderTarget target,
    List<MediaItem> items,
  ) async {
    if (items.isEmpty) {
      return;
    }
    final result = await foldersCtrl.moveItems(
      items,
      target: target,
      onNameClash: (sourcePath, destinationPath) => showNameClashDialog(
        context: context,
        sourcePath: sourcePath,
        destinationPath: destinationPath,
        isBulk: items.length > 1,
      ),
    );
    if (result.movedItems.isNotEmpty) {
      await ctrl.reloadFromRepository();
      if (ctrl.selectedCount > 0) {
        ctrl.clearSelection();
      }
    }
  }

  void _openFoldersDialog(BuildContext context, MediaLibraryController ctrl) {
    showDialog<void>(
      context: context,
      builder: (_) => MediaFoldersDialog(controller: ctrl),
    );
  }

  void _openDetailDialog(
    BuildContext context,
    MediaLibraryController ctrl,
    MediaItem item,
  ) {
    showDialog<void>(
      context: context,
      builder: (_) => MediaDetailDialog(item: item, controller: ctrl),
    );
  }

  Widget _buildUnconfiguredScaffold(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Media Library', style: theme.textTheme.headlineMedium),
          const SizedBox(height: AppSpacing.lg),
          const AppCard(
            child: EmptyState(
              icon: Icons.photo_library_outlined,
              title: 'Media index not configured',
              description:
                  'Attach a MediaLibraryController to index and browse local media.',
            ),
          ),
        ],
      ),
    );
  }
}
