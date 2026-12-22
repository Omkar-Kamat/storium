import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/folder_target_models.dart';
import '../domain/media_models.dart';
import '../domain/swipe_review_models.dart';
import 'folder_targets_controller.dart';
import 'folder_targets_panel.dart';
import 'name_clash_dialog.dart';
import 'review_tray_panel.dart';
import 'smart_sessions_controller.dart';
import 'swipe_card_view.dart';
import 'swipe_media_player.dart';
import 'swipe_review_controller.dart';

/// Full-screen Tinder-style swipe review screen for photos, videos, and audio.
class SwipeReviewPage extends StatefulWidget {
  /// Creates a [SwipeReviewPage].
  const SwipeReviewPage({
    required this.controller,
    this.folderTargetsController,
    this.smartSessionsController,
    this.onLibraryChanged,
    this.playerFactory = defaultSwipeMediaPlayerFactory,
    super.key,
  });

  /// Controller managing the card stack, preloading, undo, and Review Tray.
  final SwipeReviewController controller;

  /// Optional controller managing destination folder targets for drag-to-file.
  final FolderTargetsController? folderTargetsController;

  /// Optional controller providing confirmation-gated folder suggestions.
  final SmartSessionsController? smartSessionsController;

  /// Optional callback invoked when a file is moved to a folder target.
  final VoidCallback? onLibraryChanged;

  /// Factory creating [SwipeMediaPlayer] instances for video/audio cards.
  final SwipeMediaPlayerFactory playerFactory;

  @override
  State<SwipeReviewPage> createState() => _SwipeReviewPageState();
}

class _SwipeReviewPageState extends State<SwipeReviewPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  final FocusNode _focusNode = FocusNode();
  final Set<String> _precachedPaths = <String>{};

  Offset _dragOffset = Offset.zero;
  Offset _animStartOffset = Offset.zero;
  Offset _animEndOffset = Offset.zero;
  SwipeDecision? _pendingDecision;
  bool _isAnimating = false;
  bool _showTray = true;
  bool _showFolders = true;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(_onAnimTick);
    widget.controller.addListener(_onControllerChanged);
    final foldersCtrl = widget.folderTargetsController;
    if (foldersCtrl != null && !foldersCtrl.isInitialized) {
      foldersCtrl.initialize();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _animController.removeListener(_onAnimTick);
    _animController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    _precacheUpcomingPhotos();
  }

  void _precacheUpcomingPhotos() {
    if (!mounted) {
      return;
    }
    final candidates = <MediaItem>[
      if (widget.controller.currentItem != null) widget.controller.currentItem!,
      ...widget.controller.upcomingItems,
    ];
    for (final item in candidates) {
      if (item.type != MediaType.photo || _precachedPaths.contains(item.path)) {
        continue;
      }
      final bytes = widget.controller.preloadedBytesFor(item);
      if (bytes != null && bytes.isNotEmpty) {
        _precachedPaths.add(item.path);
        precacheImage(MemoryImage(bytes), context);
      }
    }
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

  Future<void> _animateOut(SwipeDecision decision) async {
    if (_isAnimating ||
        widget.controller.isComplete ||
        widget.controller.isTrashing) {
      return;
    }

    final size = MediaQuery.sizeOf(context);
    final target = switch (decision) {
      SwipeDecision.delete => Offset(-size.width * 1.15, _dragOffset.dy * 0.4),
      SwipeDecision.keep => Offset(size.width * 1.15, _dragOffset.dy * 0.4),
      SwipeDecision.later => Offset(_dragOffset.dx * 0.3, size.height * 1.05),
      SwipeDecision.filed => Offset(-size.width * 1.15, _dragOffset.dy * 0.4),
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

    widget.controller.applyDecision(decision);
    setState(() {
      _isAnimating = false;
      _pendingDecision = null;
      _dragOffset = Offset.zero;
    });
  }

  Future<void> _springBack() async {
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
      _isAnimating = false;
      _dragOffset = Offset.zero;
    });
  }

  void _onPanStart(DragStartDetails details) {
    if (_isAnimating || widget.controller.isComplete) {
      return;
    }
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
    _evaluateSwipeRelease(details.velocity);
  }

  void _evaluateSwipeRelease(Velocity velocity) {
    if (_isAnimating || widget.controller.isComplete) {
      return;
    }

    final dx = _dragOffset.dx;
    final dy = _dragOffset.dy;
    final vx = velocity.pixelsPerSecond.dx;
    final vy = velocity.pixelsPerSecond.dy;

    if (dx.abs() >= dy.abs()) {
      if (dx < -105 || (dx < -40 && vx < -650)) {
        _animateOut(SwipeDecision.delete);
        return;
      }
      if (dx > 105 || (dx > 40 && vx > 650)) {
        _animateOut(SwipeDecision.keep);
        return;
      }
    } else if (dy > 95 || (dy > 35 && vy > 650)) {
      _animateOut(SwipeDecision.later);
      return;
    }

    _springBack();
  }

  Future<void> _fileItemsToFolder(
    FolderTarget target,
    List<MediaItem> items,
  ) async {
    final foldersCtrl = widget.folderTargetsController;
    final current = widget.controller.currentItem;
    if (foldersCtrl == null || items.isEmpty || current == null) {
      return;
    }

    setState(() {
      _dragOffset = Offset.zero;
    });

    final result = await foldersCtrl.moveItems(
      items,
      target: target,
      onNameClash: (sourcePath, destinationPath) => showNameClashDialog(
        context: context,
        sourcePath: sourcePath,
        destinationPath: destinationPath,
      ),
    );

    if (!mounted) {
      return;
    }

    if (result.movedItems.isNotEmpty &&
        result.movedItems.first.originalPath == current.path) {
      widget.controller.recordFiledDecision(
        result.movedItems.first,
        targetName: target.name,
      );
      widget.onLibraryChanged?.call();
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }

    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _animateOut(SwipeDecision.delete);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _animateOut(SwipeDecision.keep);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _animateOut(SwipeDecision.later);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyZ) {
      widget.controller.undo();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  (SwipeDecision?, double) _computeDragFeedback() {
    if (_pendingDecision != null) {
      return (_pendingDecision, 1.0);
    }

    final dx = _dragOffset.dx;
    final dy = _dragOffset.dy;

    if (dx.abs() >= dy.abs()) {
      if (dx < -16) {
        return (SwipeDecision.delete, (dx.abs() / 115).clamp(0.0, 1.0));
      }
      if (dx > 16) {
        return (SwipeDecision.keep, (dx.abs() / 115).clamp(0.0, 1.0));
      }
    } else if (dy > 16) {
      return (SwipeDecision.later, (dy / 105).clamp(0.0, 1.0));
    }

    return (null, 0.0);
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        body: SafeArea(
          child: ListenableBuilder(
            listenable: Listenable.merge(<Listenable?>[
              widget.controller,
              widget.folderTargetsController,
            ]),
            builder: (context, _) {
              final ctrl = widget.controller;
              final foldersCtrl = widget.folderTargetsController;
              return Column(
                children: [
                  _buildTopBar(context, ctrl),
                  if (ctrl.lastTrashResult != null)
                    _buildTrashBanner(context, ctrl),
                  if (foldersCtrl?.statusMessage != null)
                    _buildFolderStatusBanner(
                      context,
                      foldersCtrl!,
                    ),
                  if (ctrl.errorMessage != null)
                    _buildErrorBanner(context, ctrl.errorMessage!),
                  if (foldersCtrl?.errorMessage != null)
                    _buildErrorBanner(
                      context,
                      foldersCtrl!.errorMessage!,
                      onDismiss: foldersCtrl.clearMessages,
                    ),
                  Expanded(
                    child: Row(
                      children: [
                        if (foldersCtrl != null && _showFolders)
                          FolderTargetsPanel(
                            controller: foldersCtrl,
                            isDropEnabled:
                                !ctrl.isComplete && !_isAnimating && !ctrl.isTrashing,
                            onDropItems: _fileItemsToFolder,
                            onTapTarget: ctrl.currentItem == null
                                ? null
                                : (target) => _fileItemsToFolder(
                                      target,
                                      <MediaItem>[ctrl.currentItem!],
                                    ),
                          ),
                        Expanded(
                          child: Column(
                            children: [
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    AppSpacing.xl,
                                    AppSpacing.md,
                                    AppSpacing.xl,
                                    AppSpacing.sm,
                                  ),
                                  child: ctrl.isComplete
                                      ? _buildCompletionView(context, ctrl)
                                      : _buildCardStack(context, ctrl),
                                ),
                              ),
                              if (!ctrl.isComplete &&
                                  ctrl.currentItem != null &&
                                  widget.smartSessionsController != null &&
                                  foldersCtrl != null)
                                _buildFolderSuggestionBar(
                                  context,
                                  ctrl,
                                  foldersCtrl,
                                ),
                              _buildActionBar(context, ctrl),
                            ],
                          ),
                        ),
                        if (_showTray) ReviewTrayPanel(controller: ctrl),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, SwipeReviewController ctrl) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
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
            tooltip: 'Back to Media Library',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: AppSpacing.xs),
          Text(
            ctrl.sessionTitle ?? 'Swipe Review',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: AppSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      '${ctrl.reviewedCount} / ${ctrl.totalCount}',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: ctrl.progress,
                          minHeight: 8,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.compact,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.savings_outlined,
                    size: 16,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Moved to Recovery: ${ByteFormatter.format(ctrl.spaceSavedBytes)}',
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: ctrl.canUndo ? ctrl.undo : null,
            icon: const Icon(Icons.undo_rounded, size: 18),
            label: const Text('Undo (Z)'),
          ),
          if (widget.folderTargetsController != null) ...[
            const SizedBox(width: AppSpacing.sm),
            FilledButton.tonalIcon(
              onPressed: () => setState(() => _showFolders = !_showFolders),
              icon: const Icon(Icons.folder_outlined, size: 18),
              label: Text(
                'Folders (${widget.folderTargetsController!.targets.length})',
              ),
            ),
          ],
          const SizedBox(width: AppSpacing.sm),
          FilledButton.tonalIcon(
            onPressed: () => setState(() => _showTray = !_showTray),
            icon: const Icon(Icons.delete_sweep_outlined, size: 18),
            label: Text('Tray (${ctrl.reviewTray.length})'),
          ),
        ],
      ),
    );
  }

  Widget _buildTrashBanner(BuildContext context, SwipeReviewController ctrl) {
    final result = ctrl.lastTrashResult!;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      color: colorScheme.primaryContainer.withValues(alpha: 0.45),
      child: Row(
        children: [
          Icon(Icons.check_circle_outline_rounded, color: colorScheme.primary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              'Moved ${result.trashedCount} item(s) '
              '(${ByteFormatter.format(result.bytesMovedToTrash)}) to Safe Trash.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          IconButton(
            tooltip: 'Dismiss',
            onPressed: ctrl.clearTrashResult,
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _buildFolderStatusBanner(
    BuildContext context,
    FolderTargetsController foldersCtrl,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      color: colorScheme.primaryContainer.withValues(alpha: 0.45),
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
          IconButton(
            tooltip: 'Dismiss',
            onPressed: foldersCtrl.clearMessages,
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(
    BuildContext context,
    String message, {
    VoidCallback? onDismiss,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      color: colorScheme.errorContainer,
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onErrorContainer,
              ),
            ),
          ),
          if (onDismiss != null)
            IconButton(
              tooltip: 'Dismiss',
              onPressed: onDismiss,
              icon: Icon(
                Icons.close_rounded,
                size: 18,
                color: colorScheme.onErrorContainer,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCardStack(BuildContext context, SwipeReviewController ctrl) {
    final topItem = ctrl.currentItem!;
    final upcoming = ctrl.upcomingItems;
    final hint = ctrl.hintFor(topItem);
    final (dragDecision, dragIntensity) = _computeDragFeedback();
    final rotationAngle = (_dragOffset.dx / 380).clamp(-0.35, 0.35);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 680),
        child: Column(
          children: [
            if (hint != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  hint,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
            ],
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  for (var i = upcoming.length - 1; i >= 0; i--)
                    _buildBackgroundCard(upcoming[i], depth: i + 1, ctrl: ctrl),
                  _buildTopCardWidget(
                    topItem,
                    ctrl,
                    dragDecision,
                    dragIntensity,
                    rotationAngle,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopCardWidget(
    MediaItem topItem,
    SwipeReviewController ctrl,
    SwipeDecision? dragDecision,
    double dragIntensity,
    double rotationAngle,
  ) {
    final card = SwipeCardView(
      key: ValueKey<String>(topItem.path),
      item: topItem,
      isTopCard: true,
      playerFactory: widget.playerFactory,
      preloadedBytes: ctrl.preloadedBytesFor(topItem),
      isPreloading: ctrl.isPreloading(topItem),
      dragDecision: dragDecision,
      dragIntensity: dragIntensity,
    );

    final transformedCard = Transform.translate(
      offset: _dragOffset,
      child: Transform.rotate(
        angle: rotationAngle,
        child: card,
      ),
    );

    if (widget.folderTargetsController == null) {
      return Transform.translate(
        offset: _dragOffset,
        child: Transform.rotate(
          angle: rotationAngle,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: _onPanStart,
            onPanUpdate: _onPanUpdate,
            onPanEnd: _onPanEnd,
            child: card,
          ),
        ),
      );
    }

    return Draggable<List<MediaItem>>(
      data: <MediaItem>[topItem],
      dragAnchorStrategy: pointerDragAnchorStrategy,
      maxSimultaneousDrags: (_isAnimating || ctrl.isComplete) ? 0 : 1,
      onDragUpdate: (details) {
        if (_isAnimating || ctrl.isComplete) {
          return;
        }
        setState(() {
          _dragOffset += details.delta;
        });
      },
      onDragEnd: (details) {
        if (details.wasAccepted) {
          if (mounted) {
            setState(() {
              _dragOffset = Offset.zero;
            });
          }
          return;
        }
        _evaluateSwipeRelease(details.velocity);
      },
      feedback: _SwipeDragFeedbackPill(item: topItem),
      childWhenDragging: transformedCard,
      child: transformedCard,
    );
  }

  Widget _buildBackgroundCard(
    MediaItem item, {
    required int depth,
    required SwipeReviewController ctrl,
  }) {
    final scale = (1.0 - depth * 0.035).clamp(0.85, 1.0);
    final translateY = depth * 12.0;

    return IgnorePointer(
      child: Transform.translate(
        offset: Offset(0, translateY),
        child: Transform.scale(
          scale: scale,
          child: SwipeCardView(
            key: ValueKey<String>('bg_${item.path}'),
            item: item,
            isTopCard: false,
            playerFactory: widget.playerFactory,
            preloadedBytes: ctrl.preloadedBytesFor(item),
            isPreloading: ctrl.isPreloading(item),
          ),
        ),
      ),
    );
  }

  Widget _buildActionBar(BuildContext context, SwipeReviewController ctrl) {
    final disabled = ctrl.isComplete || _isAnimating || ctrl.isTrashing;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.xs,
        AppSpacing.xl,
        AppSpacing.md,
      ),
      child: Wrap(
        spacing: AppSpacing.md,
        runSpacing: AppSpacing.sm,
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton.icon(
            onPressed: disabled ? null : () => _animateOut(SwipeDecision.delete),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFDC2626),
              side: const BorderSide(color: Color(0xFFDC2626)),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            ),
            icon: const Icon(Icons.close_rounded),
            label: const Text('Delete (←)'),
          ),
          OutlinedButton.icon(
            onPressed: disabled ? null : () => _animateOut(SwipeDecision.later),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFD97706),
              side: const BorderSide(color: Color(0xFFD97706)),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            ),
            icon: const Icon(Icons.schedule_rounded),
            label: const Text('Decide later (↓)'),
          ),
          FilledButton.icon(
            onPressed: disabled ? null : () => _animateOut(SwipeDecision.keep),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF16A34A),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            ),
            icon: const Icon(Icons.check_rounded),
            label: const Text('Keep (→)'),
          ),
          Text(
            'Shortcuts: ← Delete · ↓ Later · → Keep · Z Undo',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFolderSuggestionBar(
    BuildContext context,
    SwipeReviewController ctrl,
    FolderTargetsController foldersCtrl,
  ) {
    final item = ctrl.currentItem;
    final sessionsCtrl = widget.smartSessionsController;
    if (item == null || sessionsCtrl == null) {
      return const SizedBox.shrink();
    }
    final suggestion = sessionsCtrl.suggestFolderForItem(
      item,
      foldersCtrl.targets,
    );
    if (suggestion == null) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final disabled = _isAnimating || ctrl.isTrashing || foldersCtrl.isBusy;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        0,
        AppSpacing.xl,
        AppSpacing.xs,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: colorScheme.secondaryContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: colorScheme.outlineVariant,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.auto_awesome_outlined,
              size: 16,
              color: colorScheme.primary,
            ),
            const SizedBox(width: AppSpacing.xs),
            Flexible(
              child: Text(
                'Suggested folder: ${suggestion.target.name}/'
                '${suggestion.suggestedSubfolderLabel} '
                '(${suggestion.reason})',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            FilledButton.tonalIcon(
              onPressed: disabled
                  ? null
                  : () => _fileItemsToFolder(
                        suggestion.targetWithSuggestedDateMode,
                        <MediaItem>[item],
                      ),
              icon: const Icon(Icons.drive_file_move_outlined, size: 16),
              label: const Text('Confirm Move'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompletionView(
    BuildContext context,
    SwipeReviewController ctrl,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final heading = ctrl.sessionTitle != null
        ? '${ctrl.sessionTitle} complete'
        : 'Review pass complete';

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.task_alt_rounded,
                  size: 56,
                  color: colorScheme.primary,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  heading,
                  style: theme.textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Reviewed ${ctrl.totalCount} '
                  '${ctrl.totalCount == 1 ? 'item' : 'items'}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  alignment: WrapAlignment.center,
                  children: [
                    _SummaryStatChip(
                      icon: Icons.check_circle_outline_rounded,
                      label: 'Kept',
                      value: '${ctrl.keptCount}',
                      accentColor: const Color(0xFF16A34A),
                    ),
                    _SummaryStatChip(
                      icon: Icons.drive_file_move_outlined,
                      label: 'Filed',
                      value: '${ctrl.filedCount}',
                      accentColor: colorScheme.primary,
                    ),
                    _SummaryStatChip(
                      icon: Icons.delete_outline_rounded,
                      label: 'Deleted',
                      value: '${ctrl.deletedCount}',
                      accentColor: colorScheme.error,
                    ),
                    _SummaryStatChip(
                      icon: Icons.savings_outlined,
                      label: 'Moved to Recovery',
                      value: ByteFormatter.format(ctrl.spaceSavedBytes),
                      accentColor: colorScheme.primary,
                    ),
                  ],
                ),
                if (ctrl.reviewTray.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    '${ctrl.reviewTray.length} item(s) still staged in Review '
                    'Tray — confirm to move them to Recovery.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  alignment: WrapAlignment.center,
                  children: [
                    if (ctrl.reviewTray.isNotEmpty)
                      FilledButton.icon(
                        onPressed:
                            ctrl.isTrashing ? null : ctrl.confirmDeleteAll,
                        icon: const Icon(Icons.delete_sweep_outlined),
                        label: Text(
                          'Confirm delete all (${ctrl.reviewTray.length})',
                        ),
                      ),
                    if (ctrl.laterItems.isNotEmpty)
                      FilledButton.tonalIcon(
                        onPressed: ctrl.reviewLaterItems,
                        icon: const Icon(Icons.replay_rounded),
                        label: Text(
                          'Review ${ctrl.laterItems.length} Decide Later',
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                      label: const Text('Back to Media Library'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SummaryStatChip extends StatelessWidget {
  const _SummaryStatChip({
    required this.icon,
    required this.label,
    required this.value,
    required this.accentColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 118),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20, color: accentColor),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _SwipeDragFeedbackPill extends StatelessWidget {
  const _SwipeDragFeedbackPill({required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(12),
      color: colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.drive_file_move_outlined,
              size: 18,
              color: colorScheme.onPrimaryContainer,
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
