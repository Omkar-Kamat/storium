import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../../media_review/ui/swipe_media_player.dart';
import '../domain/file_inbox_models.dart';
import '../domain/inbox_swipe_review_models.dart';
import '../domain/inbox_swipe_review_service.dart';
import 'file_inbox_controller.dart';
import 'file_inbox_folders_dialog.dart';
import 'file_inbox_row.dart';
import 'inbox_swipe_review_controller.dart';
import 'inbox_swipe_review_page.dart';

/// Unified V2 File Inbox screen replacing separate media libraries and the
/// Downloads inbox.
class FileInboxPage extends StatefulWidget {
  /// Creates a [FileInboxPage].
  const FileInboxPage({
    required this.controller,
    this.swipeReviewService,
    this.playerFactory = defaultSwipeMediaPlayerFactory,
    super.key,
  });

  /// Controller managing File Inbox discovery, filtering, sorting, and actions.
  final FileInboxController controller;

  /// Optional service enabling desktop Swipe Review 2.0 from the File Inbox.
  final InboxSwipeReviewService? swipeReviewService;

  /// Factory creating [SwipeMediaPlayer] instances for inline audio rows.
  final SwipeMediaPlayerFactory playerFactory;

  @override
  State<FileInboxPage> createState() => _FileInboxPageState();
}

class _FileInboxPageState extends State<FileInboxPage> {
  final TextEditingController _searchController = TextEditingController();
  InboxSwipeSessionState? _savedSession;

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
    super.dispose();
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

    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final counts = ctrl.filterCounts;
        final items = ctrl.visibleItems;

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
              const SizedBox(height: AppSpacing.md),
              _buildFilterAndSortBar(context, ctrl, counts, theme),
              if (ctrl.isScanning) ...[
                const SizedBox(height: AppSpacing.sm),
                const LinearProgressIndicator(minHeight: 2),
              ],
              const SizedBox(height: AppSpacing.md),
              Expanded(
                child: _buildBody(context, ctrl, items),
              ),
            ],
          ),
        );
      },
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

    return ListView.separated(
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.xs),
      itemBuilder: (context, index) {
        final item = items[index];
        return FileInboxRow(
          key: ValueKey<String>(item.path),
          item: item,
          loadPreviewBytes: ctrl.loadPreviewBytes,
          cachedPreviewBytes: ctrl.cachedPreviewFor(item.path),
          onKeepInPlace: () => _handleKeepInPlace(item),
          onMoveToRecovery: () => _handleMoveToRecovery(item),
          onOpenInFolder: () => ctrl.openInFolder(item),
          isAudioActive: ctrl.activeAudioPath == item.path,
          onActivateAudio: () => ctrl.setActiveAudioPath(item.path),
          onDeactivateAudio: () => ctrl.setActiveAudioPath(null),
          playerFactory: widget.playerFactory,
        );
      },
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
