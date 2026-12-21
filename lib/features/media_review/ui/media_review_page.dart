import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/widgets.dart';
import '../domain/media_models.dart';
import '../domain/swipe_review_service.dart';
import 'media_detail_dialog.dart';
import 'media_folders_dialog.dart';
import 'media_grid_tile.dart';
import 'media_library_controller.dart';
import 'swipe_media_player.dart';
import 'swipe_review_controller.dart';
import 'swipe_review_page.dart';

/// Media Library index & virtualized grid screen (powers swipe review).
class MediaReviewPage extends StatefulWidget {
  /// Creates the [MediaReviewPage].
  const MediaReviewPage({
    this.controller,
    this.swipeReviewService,
    this.playerFactory = defaultSwipeMediaPlayerFactory,
    super.key,
  });

  /// Optional controller managing media indexing and grid state.
  final MediaLibraryController? controller;

  /// Optional service powering full-screen swipe review.
  final SwipeReviewService? swipeReviewService;

  /// Factory creating [SwipeMediaPlayer] instances for video/audio cards.
  final SwipeMediaPlayerFactory playerFactory;

  @override
  State<MediaReviewPage> createState() => _MediaReviewPageState();
}

class _MediaReviewPageState extends State<MediaReviewPage> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final ctrl = widget.controller;
    if (ctrl != null && !ctrl.isInitialized) {
      ctrl.initialize();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    if (ctrl == null) {
      return _buildUnconfiguredScaffold(context);
    }

    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final theme = Theme.of(context);
        final items = ctrl.filteredItems;
        final counts = ctrl.typeCounts;

        return Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(context, ctrl, theme),
              if (ctrl.isIndexing && ctrl.progress != null) ...[
                const SizedBox(height: AppSpacing.md),
                _buildProgressBanner(ctrl.progress!),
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
              const SizedBox(height: AppSpacing.md),
              Expanded(
                child: _buildGridContent(context, ctrl, items),
              ),
            ],
          ),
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
        OutlinedButton.icon(
          onPressed: () => _openFoldersDialog(context, ctrl),
          icon: const Icon(Icons.folder_outlined),
          label: const Text('Folders'),
        ),
        if (widget.swipeReviewService != null &&
            ctrl.filteredItems.isNotEmpty) ...[
          const SizedBox(width: AppSpacing.sm),
          FilledButton.icon(
            onPressed: () => _openSwipeReview(context, ctrl),
            icon: const Icon(Icons.swipe_rounded),
            label: Text('Swipe Review (${ctrl.filteredItems.length})'),
          ),
        ],
        const SizedBox(width: AppSpacing.sm),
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
        return MediaGridTile(
          key: ValueKey<String>(item.path),
          item: item,
          thumbnailBytes: ctrl.thumbnailBytesFor(item),
          isLoadingThumbnail: ctrl.isThumbnailLoading(item.path),
          onTap: () => _openDetailDialog(context, ctrl, item),
        );
      },
    );
  }

  void _openSwipeReview(
    BuildContext context,
    MediaLibraryController ctrl,
  ) {
    final swipeService = widget.swipeReviewService;
    if (swipeService == null || ctrl.filteredItems.isEmpty) {
      return;
    }
    final swipeController = SwipeReviewController(
      items: ctrl.filteredItems,
      service: swipeService,
      onItemsTrashed: ctrl.removeTrashedPaths,
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SwipeReviewPage(
          controller: swipeController,
          playerFactory: widget.playerFactory,
        ),
      ),
    );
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
