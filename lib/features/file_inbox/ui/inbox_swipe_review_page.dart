import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/services/learned_filing_preferences_models.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../../media_review/ui/swipe_media_player.dart';
import '../domain/file_inbox_models.dart';
import '../domain/inbox_swipe_review_models.dart';
import 'inbox_folder_targets_panel.dart';
import 'inbox_full_preview_dialog.dart';
import 'inbox_review_tray_panel.dart';
import 'inbox_swipe_card_view.dart';
import 'inbox_swipe_review_controller.dart';

/// Desktop-first Swipe Review 2.0 screen reading from the File Inbox.
class InboxSwipeReviewPage extends StatefulWidget {
  /// Creates an [InboxSwipeReviewPage].
  const InboxSwipeReviewPage({
    required this.controller,
    this.playerFactory = defaultSwipeMediaPlayerFactory,
    super.key,
  });

  /// Controller managing the review queue, multi-step undo, favourite folders,
  /// Review Tray, and resumable session persistence.
  final InboxSwipeReviewController controller;

  /// Factory creating [SwipeMediaPlayer] instances for video/audio previews.
  final SwipeMediaPlayerFactory playerFactory;

  @override
  State<InboxSwipeReviewPage> createState() => _InboxSwipeReviewPageState();
}

class _InboxSwipeReviewPageState extends State<InboxSwipeReviewPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  final FocusNode _focusNode = FocusNode();

  Offset _dragOffset = Offset.zero;
  Offset _animStartOffset = Offset.zero;
  Offset _animEndOffset = Offset.zero;
  InboxSwipeDecision? _pendingDecision;
  bool _isAnimating = false;
  bool _showFolders = true;
  bool _showTray = true;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 210),
    )..addListener(_onAnimTick);
    if (!widget.controller.isInitialized) {
      widget.controller.initialize();
    }
  }

  @override
  void dispose() {
    _animController.removeListener(_onAnimTick);
    _animController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onAnimTick() {
    if (!mounted) {
      return;
    }
    final curve = _pendingDecision != null
        ? Curves.easeOutCubic
        : Curves.easeOutBack;
    final t = curve.transform(_animController.value);
    setState(() {
      _dragOffset = Offset.lerp(_animStartOffset, _animEndOffset, t)!;
    });
  }

  Future<void> _animateDecision(InboxSwipeDecision decision) async {
    if (_isAnimating ||
        widget.controller.isComplete ||
        widget.controller.isBusy) {
      return;
    }

    final size = MediaQuery.sizeOf(context);
    final target = switch (decision) {
      InboxSwipeDecision.removeToTray => Offset(
        -size.width * 0.9,
        _dragOffset.dy * 0.3,
      ),
      InboxSwipeDecision.keep => Offset(
        size.width * 0.9,
        _dragOffset.dy * 0.3,
      ),
      InboxSwipeDecision.later => Offset(
        _dragOffset.dx * 0.25,
        size.height * 0.8,
      ),
      InboxSwipeDecision.fileToFolder => Offset(
        -size.width * 0.9,
        _dragOffset.dy * 0.3,
      ),
    };

    setState(() {
      _isAnimating = true;
      _pendingDecision = decision;
      _animStartOffset = _dragOffset;
      _animEndOffset = target;
    });

    await _animController.forward(from: 0);
    if (!mounted) {
      return;
    }

    switch (decision) {
      case InboxSwipeDecision.removeToTray:
        await widget.controller.removeCurrentToTray();
      case InboxSwipeDecision.keep:
        await widget.controller.keepCurrent();
      case InboxSwipeDecision.later:
        await widget.controller.deferCurrentLater();
      case InboxSwipeDecision.fileToFolder:
        break;
    }

    if (!mounted) {
      return;
    }
    setState(() {
      _dragOffset = Offset.zero;
      _pendingDecision = null;
      _isAnimating = false;
    });
  }

  Future<void> _snapBack() async {
    setState(() {
      _isAnimating = true;
      _pendingDecision = null;
      _animStartOffset = _dragOffset;
      _animEndOffset = Offset.zero;
    });
    await _animController.forward(from: 0);
    if (!mounted) {
      return;
    }
    setState(() {
      _dragOffset = Offset.zero;
      _isAnimating = false;
    });
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_isAnimating || widget.controller.isComplete) {
      return;
    }
    setState(() {
      _dragOffset += details.delta;
    });
  }

  void _onPanEnd(DragEndDetails details) {
    if (_isAnimating || widget.controller.isComplete) {
      return;
    }
    const threshold = 110.0;
    final dx = _dragOffset.dx;
    final dy = _dragOffset.dy;

    if (dx.abs() >= dy.abs()) {
      if (dx <= -threshold) {
        _animateDecision(InboxSwipeDecision.removeToTray);
        return;
      }
      if (dx >= threshold) {
        _animateDecision(InboxSwipeDecision.keep);
        return;
      }
    } else if (dy >= threshold) {
      _animateDecision(InboxSwipeDecision.later);
      return;
    }
    _snapBack();
  }

  Future<void> _handleFileItems(
    FavouriteFolderEntry target,
    List<FileInboxItem> items,
  ) async {
    final ok = await widget.controller.fileItemsToFolder(items, target: target);
    if (!mounted) {
      return;
    }
    if (ok) {
      showAppToast(
        context: context,
        message:
            'Filed ${items.length == 1 ? '"${items.first.name}"' : '${items.length} files'} into "${target.label}".',
        onUndo: () => widget.controller.undoLast(),
      );
    }
  }

  Future<void> _openFullPreview(
    FileInboxItem item, {
    bool showDecisionButtons = true,
  }) async {
    final action = await showDialog<InboxPreviewAction>(
      context: context,
      builder: (_) => InboxFullPreviewDialog(
        item: item,
        controller: widget.controller,
        playerFactory: widget.playerFactory,
        showDecisionButtons: showDecisionButtons,
      ),
    );
    if (!mounted || action == null) {
      return;
    }
    if (widget.controller.viewMode == InboxReviewMode.single &&
        widget.controller.currentItem?.path == item.path) {
      switch (action) {
        case InboxPreviewAction.remove:
          await _animateDecision(InboxSwipeDecision.removeToTray);
        case InboxPreviewAction.keep:
          await _animateDecision(InboxSwipeDecision.keep);
      }
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final primaryContext = FocusManager.instance.primaryFocus?.context;
    if (primaryContext?.widget is EditableText) {
      return KeyEventResult.ignored;
    }

    final ctrl = widget.controller;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.keyZ) {
      ctrl.undoLast();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyG) {
      ctrl.setViewMode(
        ctrl.viewMode == InboxReviewMode.single
            ? InboxReviewMode.grid
            : InboxReviewMode.single,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space) {
      final item = ctrl.currentItem;
      if (item != null && ctrl.viewMode == InboxReviewMode.single) {
        _openFullPreview(item);
        return KeyEventResult.handled;
      }
    }

    final digitIndex = _digitShortcutIndex(key);
    if (digitIndex != null) {
      ctrl.fileToFavouriteIndex(digitIndex).then((filed) {
        if (filed && mounted && digitIndex < ctrl.favouriteFolders.length) {
          showAppToast(
            context: context,
            message: 'Filed into "${ctrl.favouriteFolders[digitIndex].label}".',
            onUndo: ctrl.undoLast,
          );
        }
      });
      return KeyEventResult.handled;
    }

    if (ctrl.viewMode == InboxReviewMode.single && !ctrl.isComplete) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        _animateDecision(InboxSwipeDecision.removeToTray);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        _animateDecision(InboxSwipeDecision.keep);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        _animateDecision(InboxSwipeDecision.later);
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  int? _digitShortcutIndex(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.digit1 || key == LogicalKeyboardKey.numpad1) {
      return 0;
    }
    if (key == LogicalKeyboardKey.digit2 || key == LogicalKeyboardKey.numpad2) {
      return 1;
    }
    if (key == LogicalKeyboardKey.digit3 || key == LogicalKeyboardKey.numpad3) {
      return 2;
    }
    if (key == LogicalKeyboardKey.digit4 || key == LogicalKeyboardKey.numpad4) {
      return 3;
    }
    if (key == LogicalKeyboardKey.digit5 || key == LogicalKeyboardKey.numpad5) {
      return 4;
    }
    if (key == LogicalKeyboardKey.digit6 || key == LogicalKeyboardKey.numpad6) {
      return 5;
    }
    if (key == LogicalKeyboardKey.digit7 || key == LogicalKeyboardKey.numpad7) {
      return 6;
    }
    if (key == LogicalKeyboardKey.digit8 || key == LogicalKeyboardKey.numpad8) {
      return 7;
    }
    if (key == LogicalKeyboardKey.digit9 || key == LogicalKeyboardKey.numpad9) {
      return 8;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: colorScheme.surfaceContainerLowest,
        body: ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) {
            final ctrl = widget.controller;
            return Column(
              children: [
                _buildTopBar(context, ctrl, theme, colorScheme),
                LinearProgressIndicator(value: ctrl.progress, minHeight: 3),
                if (ctrl.errorMessage != null)
                  Container(
                    width: double.infinity,
                    color: colorScheme.errorContainer,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.xs,
                    ),
                    child: Text(
                      ctrl.errorMessage!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                if (ctrl.pendingOffer != null)
                  _buildPreferenceOfferBanner(
                    context,
                    ctrl,
                    ctrl.pendingOffer!,
                    theme,
                    colorScheme,
                  ),
                Expanded(
                  child: Row(
                    children: [
                      if (_showFolders)
                        InboxFolderTargetsPanel(
                          controller: ctrl,
                          isEnabled: !ctrl.isComplete,
                          onFileItems: _handleFileItems,
                        ),
                      Expanded(
                        child: ctrl.isComplete
                            ? _buildCompletionView(context, ctrl, theme)
                            : ctrl.viewMode == InboxReviewMode.single
                            ? _buildSingleReviewArea(
                                context,
                                ctrl,
                                theme,
                                colorScheme,
                              )
                            : _buildGridReviewArea(
                                context,
                                ctrl,
                                theme,
                                colorScheme,
                              ),
                      ),
                      if (_showTray) InboxReviewTrayPanel(controller: ctrl),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildPreferenceOfferBanner(
    BuildContext context,
    InboxSwipeReviewController ctrl,
    FilingPreferenceOffer offer,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.45),
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: Wrap(
        spacing: AppSpacing.md,
        runSpacing: AppSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(
            Icons.lightbulb_outline_rounded,
            size: 18,
            color: colorScheme.primary,
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  offer.promptText,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  'Destination: ${offer.destinationLabel} (${offer.destinationPath})',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          FilledButton.tonal(
            onPressed: ctrl.isBusy ? null : ctrl.acceptPendingOffer,
            child: const Text('Remember'),
          ),
          TextButton(
            onPressed: ctrl.isBusy ? null : ctrl.dismissPendingOffer,
            child: const Text('Not now'),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    InboxSwipeReviewController ctrl,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back to File Inbox',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: AppSpacing.xs),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Swipe Review',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${ctrl.reviewedCount} of ${ctrl.totalCount} reviewed',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const Spacer(),
          SegmentedButton<InboxReviewMode>(
            segments: const [
              ButtonSegment<InboxReviewMode>(
                value: InboxReviewMode.single,
                icon: Icon(Icons.view_carousel_outlined, size: 16),
                label: Text('Single'),
              ),
              ButtonSegment<InboxReviewMode>(
                value: InboxReviewMode.grid,
                icon: Icon(Icons.grid_view_rounded, size: 16),
                label: Text('Grid'),
              ),
            ],
            selected: <InboxReviewMode>{ctrl.viewMode},
            onSelectionChanged: (selection) {
              if (selection.isNotEmpty) {
                ctrl.setViewMode(selection.first);
              }
            },
          ),
          const SizedBox(width: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: ctrl.canUndo && !ctrl.isBusy ? ctrl.undoLast : null,
            icon: const Icon(Icons.undo_rounded, size: 18),
            label: Text(
              ctrl.undoCount > 0 ? 'Undo (${ctrl.undoCount})' : 'Undo (Z)',
            ),
          ),
          if (!ctrl.isComplete) ...[
            const SizedBox(width: AppSpacing.xs),
            OutlinedButton.icon(
              onPressed: ctrl.isBusy
                  ? null
                  : () async {
                      await ctrl.pauseAndSaveSession();
                      if (context.mounted) {
                        Navigator.of(context).pop();
                      }
                    },
              icon: const Icon(Icons.pause_rounded, size: 18),
              label: const Text('Pause'),
            ),
            const SizedBox(width: AppSpacing.xs),
            TextButton(
              onPressed: ctrl.isBusy
                  ? null
                  : () async {
                      await ctrl.cancelSession();
                      if (context.mounted) {
                        Navigator.of(context).pop();
                      }
                    },
              child: const Text('Cancel'),
            ),
          ],
          const SizedBox(width: AppSpacing.xs),
          IconButton(
            tooltip: _showFolders ? 'Hide Folder Targets' : 'Show Folder Targets',
            icon: Icon(
              _showFolders
                  ? Icons.drive_file_move_rounded
                  : Icons.drive_file_move_outlined,
            ),
            onPressed: () => setState(() => _showFolders = !_showFolders),
          ),
          IconButton(
            tooltip: _showTray ? 'Hide Review Tray' : 'Show Review Tray',
            icon: Icon(
              _showTray
                  ? Icons.delete_sweep_rounded
                  : Icons.delete_sweep_outlined,
            ),
            onPressed: () => setState(() => _showTray = !_showTray),
          ),
        ],
      ),
    );
  }

  Widget _buildSingleReviewArea(
    BuildContext context,
    InboxSwipeReviewController ctrl,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final current = ctrl.currentItem!;
    final upcoming = ctrl.upcomingItems;

    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 680,
                  maxHeight: 540,
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    for (var i = upcoming.length - 1; i >= 0; i--)
                      Transform.translate(
                        offset: Offset(0, (i + 1) * 8.0),
                        child: Transform.scale(
                          scale: 1.0 - ((i + 1) * 0.03),
                          child: IgnorePointer(
                            child: InboxSwipeCardView(
                              key: ValueKey<String>(
                                'upcoming_${upcoming[i].path}',
                              ),
                              item: upcoming[i],
                              previewBytes: ctrl.cachedPreviewFor(
                                upcoming[i].path,
                              ),
                              dragOffset: Offset.zero,
                              isTopCard: false,
                              playerFactory: widget.playerFactory,
                            ),
                          ),
                        ),
                      ),
                    GestureDetector(
                      onPanUpdate: _onPanUpdate,
                      onPanEnd: _onPanEnd,
                      child: Transform.translate(
                        offset: _dragOffset,
                        child: Transform.rotate(
                          angle: (_dragOffset.dx / 2400).clamp(-0.22, 0.22),
                          child: InboxSwipeCardView(
                            key: ValueKey<String>('active_${current.path}'),
                            item: current,
                            previewBytes: ctrl.cachedPreviewFor(current.path),
                            dragOffset: _dragOffset,
                            isTopCard: true,
                            onOpenFullPreview: () => _openFullPreview(current),
                            playerFactory: widget.playerFactory,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (ctrl.currentSuggestion != null) ...[
            _buildSuggestionBar(
              ctrl,
              ctrl.currentSuggestion!,
              theme,
              colorScheme,
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            alignment: WrapAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: ctrl.isBusy
                    ? null
                    : () => _animateDecision(InboxSwipeDecision.removeToTray),
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: colorScheme.error,
                  size: 18,
                ),
                label: Text(
                  'Remove (←)',
                  style: TextStyle(color: colorScheme.error),
                ),
              ),
              OutlinedButton.icon(
                onPressed: ctrl.isBusy
                    ? null
                    : () => _animateDecision(InboxSwipeDecision.later),
                icon: const Icon(Icons.schedule_rounded, size: 18),
                label: const Text('Later (↓)'),
              ),
              FilledButton.icon(
                onPressed: ctrl.isBusy
                    ? null
                    : () => _animateDecision(InboxSwipeDecision.keep),
                icon: const Icon(Icons.check_rounded, size: 18),
                label: const Text('Keep (→)'),
              ),
              OutlinedButton.icon(
                onPressed: () => _openFullPreview(current),
                icon: const Icon(Icons.fullscreen_rounded, size: 18),
                label: const Text('Full preview (Space)'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Keys: ← Remove · → Keep · ↓ Later · Z Undo · 1–9 File · Space Preview · G Grid',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuggestionBar(
    InboxSwipeReviewController ctrl,
    FilingDestinationSuggestion suggestion,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(
            Icons.auto_awesome_outlined,
            size: 16,
            color: colorScheme.primary,
          ),
          Text(
            'Suggested: ${suggestion.destinationLabel}',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            '· ${suggestion.reasonLabel}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          FilledButton.tonalIcon(
            onPressed: ctrl.isBusy ? null : ctrl.confirmSuggestedMove,
            icon: const Icon(Icons.drive_file_move_outlined, size: 16),
            label: Text('Move to ${suggestion.destinationLabel}'),
          ),
        ],
      ),
    );
  }

  Widget _buildGridReviewArea(
    BuildContext context,
    InboxSwipeReviewController ctrl,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final items = ctrl.remainingItems;
    final selected = ctrl.selectedPaths;

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            border: Border(
              bottom: BorderSide(color: colorScheme.outlineVariant),
            ),
          ),
          child: Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                selected.isEmpty
                    ? '${items.length} remaining'
                    : '${selected.length} selected',
                style: theme.textTheme.labelLarge,
              ),
              TextButton(
                onPressed: items.isEmpty ? null : ctrl.selectAllRemaining,
                child: const Text('Select all'),
              ),
              if (selected.isNotEmpty) ...[
                TextButton(
                  onPressed: ctrl.clearSelection,
                  child: const Text('Clear'),
                ),
                OutlinedButton.icon(
                  onPressed: ctrl.isBusy ? null : ctrl.keepSelected,
                  icon: const Icon(Icons.check_rounded, size: 16),
                  label: const Text('Keep selected'),
                ),
                OutlinedButton.icon(
                  onPressed: ctrl.isBusy ? null : ctrl.removeSelectedToTray,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    color: colorScheme.error,
                    size: 16,
                  ),
                  label: Text(
                    'Remove selected',
                    style: TextStyle(color: colorScheme.error),
                  ),
                ),
                if (ctrl.favouriteFolders.isNotEmpty)
                  PopupMenuButton<FavouriteFolderEntry>(
                    enabled: !ctrl.isBusy,
                    onSelected: (target) => _handleFileItems(
                      target,
                      ctrl.selectedItems,
                    ),
                    itemBuilder: (_) => ctrl.favouriteFolders
                        .map(
                          (folder) => PopupMenuItem<FavouriteFolderEntry>(
                            value: folder,
                            child: Text(folder.label),
                          ),
                        )
                        .toList(growable: false),
                    child: const Chip(
                      avatar: Icon(
                        Icons.drive_file_move_outlined,
                        size: 16,
                      ),
                      label: Text('File selected to…'),
                    ),
                  ),
              ],
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(AppSpacing.md),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 210,
              mainAxisSpacing: AppSpacing.sm,
              crossAxisSpacing: AppSpacing.sm,
              childAspectRatio: 0.85,
            ),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final isSelected = selected.contains(item.path);
              final preview = ctrl.cachedPreviewFor(item.path);
              if (preview == null) {
                ctrl.loadPreviewBytes(item);
              }
              final dragItems = isSelected && ctrl.selectedItems.isNotEmpty
                  ? ctrl.selectedItems
                  : <FileInboxItem>[item];

              return Draggable<List<FileInboxItem>>(
                data: dragItems,
                feedback: Material(
                  elevation: 6,
                  borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.sm,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(
                        AppSpacing.controlRadius,
                      ),
                    ),
                    child: Text(
                      dragItems.length == 1
                          ? item.name
                          : '${dragItems.length} files',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onPrimaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                child: _GridReviewTile(
                  key: ValueKey<String>('grid_${item.path}'),
                  item: item,
                  previewBytes: preview,
                  isSelected: isSelected,
                  onToggleSelect: () => ctrl.toggleSelection(item.path),
                  onPreview: () => _openFullPreview(
                    item,
                    showDecisionButtons: false,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCompletionView(
    BuildContext context,
    InboxSwipeReviewController ctrl,
    ThemeData theme,
  ) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: AppCard(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.task_alt_rounded,
                size: 48,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Review complete',
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Kept: ${ctrl.keptCount} · Filed: ${ctrl.filedCount} · '
                'Moved to Recovery: ${ctrl.trashedCount}'
                '${ctrl.savedBytes > 0 ? ' (${ByteFormatter.format(ctrl.savedBytes)} held in Recovery)' : ''}',
                style: theme.textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
              if (ctrl.reviewTray.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  '${ctrl.reviewTray.length} ${ctrl.reviewTray.length == 1 ? 'file is' : 'files are'} still waiting in the Review Tray.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                alignment: WrapAlignment.center,
                children: [
                  if (ctrl.laterItems.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: ctrl.reviewLaterItemsNow,
                      icon: const Icon(Icons.schedule_rounded, size: 18),
                      label: Text(
                        'Review later (${ctrl.laterItems.length})',
                      ),
                    ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Back to File Inbox'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GridReviewTile extends StatelessWidget {
  const _GridReviewTile({
    required this.item,
    required this.previewBytes,
    required this.isSelected,
    required this.onToggleSelect,
    required this.onPreview,
    super.key,
  });

  final FileInboxItem item;
  final Uint8List? previewBytes;
  final bool isSelected;
  final VoidCallback onToggleSelect;
  final VoidCallback onPreview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: isSelected
          ? colorScheme.primaryContainer.withValues(alpha: 0.35)
          : colorScheme.surface,
      borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      child: InkWell(
        onTap: onToggleSelect,
        onDoubleTap: onPreview,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
            border: Border.all(
              color: isSelected
                  ? colorScheme.primary
                  : colorScheme.outlineVariant,
              width: isSelected ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(AppSpacing.controlRadius - 1),
                      ),
                      child: previewBytes != null && previewBytes!.isNotEmpty
                          ? Image.memory(previewBytes!, fit: BoxFit.cover)
                          : ColoredBox(
                              color: colorScheme.surfaceContainerHighest,
                              child: Icon(
                                _iconForKind(item.kind),
                                size: 36,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                    ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Checkbox(
                        value: isSelected,
                        onChanged: (_) => onToggleSelect(),
                      ),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: IconButton.filledTonal(
                        tooltip: 'Full preview',
                        iconSize: 16,
                        visualDensity: VisualDensity.compact,
                        onPressed: onPreview,
                        icon: const Icon(Icons.fullscreen_rounded),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(AppSpacing.xs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${item.kind.label} · ${ByteFormatter.format(item.sizeBytes)}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _iconForKind(FileInboxKind kind) {
    return switch (kind) {
      FileInboxKind.photo => Icons.photo_outlined,
      FileInboxKind.video => Icons.videocam_outlined,
      FileInboxKind.audio => Icons.audiotrack_outlined,
      FileInboxKind.document => Icons.description_outlined,
      FileInboxKind.archive => Icons.folder_zip_outlined,
      FileInboxKind.other => Icons.insert_drive_file_outlined,
    };
  }
}
