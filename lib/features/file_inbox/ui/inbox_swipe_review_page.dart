import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/preview/domain/quick_look_models.dart';
import '../../../core/preview/ui/quick_look_dialog.dart';
import '../../../core/services/learned_filing_preferences_models.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../../media_review/domain/smart_session_models.dart';
import '../../media_review/ui/swipe_media_player.dart';
import '../domain/file_inbox_models.dart';
import '../domain/inbox_swipe_review_models.dart';
import 'inbox_filmstrip_view.dart';
import 'inbox_folder_targets_panel.dart';
import 'inbox_review_tray_panel.dart';
import 'inbox_swipe_card_view.dart';
import 'inbox_swipe_review_controller.dart';
import 'review_commit_summary_dialog.dart';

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
            'Staged ${items.length == 1 ? '"${items.first.name}"' : '${items.length} files'} for "${target.label}".',
        onUndo: () => widget.controller.undoLast(),
      );
    }
  }

  Future<void> _openCommitSummary(InboxSwipeReviewController ctrl) async {
    if (!ctrl.hasStagedChanges) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ReviewCommitSummaryDialog(controller: ctrl),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    final result = await ctrl.commitStagedDecisions();
    if (!mounted || result.totalCommitted == 0) {
      return;
    }
    final parts = <String>[];
    if (result.trashedCount > 0) {
      parts.add('${result.trashedCount} moved to Recovery');
    }
    if (result.filedCount > 0) {
      parts.add('${result.filedCount} filed');
    }
    if (result.keptCount > 0) {
      parts.add('${result.keptCount} kept');
    }
    showAppToast(
      context: context,
      message: 'Committed: ${parts.join(', ')}.',
    );
  }

  Future<void> _openFullPreview(
    FileInboxItem item, {
    bool showDecisionButtons = true,
  }) async {
    final ctrl = widget.controller;
    final selectedItems = ctrl.selectedItems;
    final sourceItems = selectedItems.isNotEmpty
        ? selectedItems
        : (ctrl.remainingItems.isNotEmpty
            ? ctrl.remainingItems
            : <FileInboxItem>[item]);
    final initialIdx = sourceItems
        .indexWhere((entry) => entry.path == item.path)
        .clamp(0, sourceItems.length - 1);

    final quickItems = sourceItems
        .map(
          (entry) => QuickLookItem(
            path: entry.path,
            displayName: entry.name,
            sizeBytes: entry.sizeBytes,
            modifiedAt: entry.modifiedAt,
            categoryLabel: entry.kind.label,
            parentPath: entry.folder,
            thumbnailPath: entry.thumbnailPath,
          ),
        )
        .toList(growable: false);

    await showQuickLookDialog(
      context: context,
      items: quickItems,
      initialIndex: initialIdx,
      playerFactory: widget.playerFactory,
      actionsBuilder: showDecisionButtons
          ? (_, idx) {
              final target = sourceItems[idx];
              return <QuickLookAction>[
                QuickLookAction(
                  label: 'Remove',
                  icon: Icons.delete_outline_rounded,
                  isDestructive: true,
                  onPressed: (_, _) {
                    Navigator.of(context).pop();
                    if (ctrl.viewMode != InboxReviewMode.grid &&
                        ctrl.currentItem?.path == target.path) {
                      if (ctrl.viewMode == InboxReviewMode.single) {
                        _animateDecision(InboxSwipeDecision.removeToTray);
                      } else {
                        ctrl.removeCurrentToTray();
                      }
                    } else {
                      ctrl.stageDecisionForItem(
                        target,
                        InboxSwipeDecision.removeToTray,
                      );
                    }
                  },
                ),
                QuickLookAction(
                  label: 'Keep',
                  icon: Icons.check_rounded,
                  isPrimary: true,
                  onPressed: (_, _) {
                    Navigator.of(context).pop();
                    if (ctrl.viewMode != InboxReviewMode.grid &&
                        ctrl.currentItem?.path == target.path) {
                      if (ctrl.viewMode == InboxReviewMode.single) {
                        _animateDecision(InboxSwipeDecision.keep);
                      } else {
                        ctrl.keepCurrent();
                      }
                    } else {
                      ctrl.stageDecisionForItem(
                        target,
                        InboxSwipeDecision.keep,
                      );
                    }
                  },
                ),
              ];
            }
          : null,
    );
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
    final isControl = HardwareKeyboard.instance.isControlPressed;
    final isShift = HardwareKeyboard.instance.isShiftPressed;

    if ((key == LogicalKeyboardKey.keyZ && isControl && isShift) ||
        key == LogicalKeyboardKey.keyY) {
      ctrl.redoLast();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyZ) {
      ctrl.undoLast();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyG) {
      ctrl.setViewMode(
        ctrl.viewMode == InboxReviewMode.grid
            ? InboxReviewMode.single
            : InboxReviewMode.grid,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      ctrl.setViewMode(InboxReviewMode.filmstrip);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space) {
      final item = ctrl.viewMode == InboxReviewMode.grid &&
              ctrl.selectedItems.isNotEmpty
          ? ctrl.selectedItems.first
          : (ctrl.currentItem ??
              (ctrl.remainingItems.isNotEmpty
                  ? ctrl.remainingItems.first
                  : null));
      if (item != null) {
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
            message:
                'Staged for "${ctrl.favouriteFolders[digitIndex].label}".',
            onUndo: ctrl.undoLast,
          );
        }
      });
      return KeyEventResult.handled;
    }

    if (ctrl.viewMode != InboxReviewMode.grid && !ctrl.isComplete) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        if (ctrl.viewMode == InboxReviewMode.single) {
          _animateDecision(InboxSwipeDecision.removeToTray);
        } else {
          ctrl.removeCurrentToTray();
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        if (ctrl.viewMode == InboxReviewMode.single) {
          _animateDecision(InboxSwipeDecision.keep);
        } else {
          ctrl.keepCurrent();
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        if (ctrl.viewMode == InboxReviewMode.single) {
          _animateDecision(InboxSwipeDecision.later);
        } else {
          ctrl.deferCurrentLater();
        }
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
                            : switch (ctrl.viewMode) {
                                InboxReviewMode.single =>
                                  _buildSingleReviewArea(
                                    context,
                                    ctrl,
                                    theme,
                                    colorScheme,
                                  ),
                                InboxReviewMode.grid => _buildGridReviewArea(
                                  context,
                                  ctrl,
                                  theme,
                                  colorScheme,
                                ),
                                InboxReviewMode.filmstrip =>
                                  InboxFilmstripView(
                                    controller: ctrl,
                                    playerFactory: widget.playerFactory,
                                    onRemoveCurrent: ctrl.removeCurrentToTray,
                                    onKeepCurrent: ctrl.keepCurrent,
                                    onLaterCurrent: ctrl.deferCurrentLater,
                                    onOpenFullPreview: _openFullPreview,
                                    groupBanner: _buildCurrentGroupBanner(
                                      context,
                                      ctrl,
                                      theme,
                                      colorScheme,
                                    ),
                                  ),
                              },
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
                ctrl.activeSmartSession?.title ?? 'Review Workspace',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${ctrl.reviewedCount} of ${ctrl.totalCount} reviewed'
                '${ctrl.hasStagedChanges ? ' · ${ctrl.stagedActionCount} staged' : ''}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                if (ctrl.smartSessionService != null)
                  PopupMenuButton<SmartSessionKind?>(
                    tooltip: 'Switch Smart Session',
                    enabled: !ctrl.isBusy,
                    onSelected: (kind) {
                      if (kind == null) {
                        ctrl.resetToAllItems();
                      } else {
                        ctrl.startSmartSession(kind);
                      }
                    },
                    itemBuilder: (_) => <PopupMenuEntry<SmartSessionKind?>>[
                      PopupMenuItem<SmartSessionKind?>(
                        child: Text(
                          'All items (${ctrl.allAvailableItems.length})',
                        ),
                      ),
                      const PopupMenuDivider(),
                      for (final session in ctrl.smartSessions)
                        PopupMenuItem<SmartSessionKind?>(
                          value: session.kind,
                          enabled: session.itemCount > 0,
                          child: Text(
                            '${session.title} (${session.itemCount} · ${session.estimatedTimeLabel})',
                          ),
                        ),
                    ],
                    child: Chip(
                      avatar: const Icon(Icons.auto_awesome_outlined, size: 16),
                      label: Text(
                        ctrl.activeSmartSession?.title ?? 'Smart sessions',
                      ),
                    ),
                  ),
                FilterChip(
                  label: const Text('Group related'),
                  avatar: const Icon(Icons.workspaces_outlined, size: 16),
                  selected: ctrl.isGroupedMode,
                  onSelected: ctrl.isBusy ? null : ctrl.setGroupedMode,
                ),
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
                    ButtonSegment<InboxReviewMode>(
                      value: InboxReviewMode.filmstrip,
                      icon: Icon(Icons.view_week_outlined, size: 16),
                      label: Text('Filmstrip'),
                    ),
                  ],
                  selected: <InboxReviewMode>{ctrl.viewMode},
                  onSelectionChanged: (selection) {
                    if (selection.isNotEmpty) {
                      ctrl.setViewMode(selection.first);
                    }
                  },
                ),
                OutlinedButton.icon(
                  onPressed: ctrl.canUndo && !ctrl.isBusy
                      ? ctrl.undoLast
                      : null,
                  icon: const Icon(Icons.undo_rounded, size: 18),
                  label: Text(
                    ctrl.undoCount > 0 ? 'Undo (${ctrl.undoCount})' : 'Undo (Z)',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: ctrl.canRedo && !ctrl.isBusy
                      ? ctrl.redoLast
                      : null,
                  icon: const Icon(Icons.redo_rounded, size: 18),
                  label: Text(
                    ctrl.redoCount > 0 ? 'Redo (${ctrl.redoCount})' : 'Redo (Y)',
                  ),
                ),
                if (!ctrl.isComplete) ...[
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
                IconButton(
                  tooltip: _showFolders
                      ? 'Hide Folder Targets'
                      : 'Show Folder Targets',
                  icon: Icon(
                    _showFolders
                        ? Icons.drive_file_move_rounded
                        : Icons.drive_file_move_outlined,
                  ),
                  onPressed: () =>
                      setState(() => _showFolders = !_showFolders),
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
    final groupBanner = _buildCurrentGroupBanner(
      context,
      ctrl,
      theme,
      colorScheme,
    );

    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        children: [
          if (groupBanner != null) ...[
            groupBanner,
            const SizedBox(height: AppSpacing.sm),
          ],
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
            'Keys: ← Remove · → Keep · ↓ Later · Z Undo · Y Redo · 1–9 File · Space Preview · G Grid · F Filmstrip',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget? _buildCurrentGroupBanner(
    BuildContext context,
    InboxSwipeReviewController ctrl,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final group = ctrl.currentGroup;
    if (group == null || !group.isMultiItem) {
      return null;
    }
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colorScheme.tertiaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(
            Icons.workspaces_outlined,
            size: 16,
            color: colorScheme.tertiary,
          ),
          Text(
            '${group.title} (${group.items.length} items · ${ByteFormatter.format(group.totalBytes)})',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            '· ${group.reason}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          TextButton(
            onPressed: ctrl.isBusy ? null : () => ctrl.keepGroup(group),
            child: const Text('Keep group'),
          ),
          TextButton(
            onPressed: ctrl.isBusy
                ? null
                : () => ctrl.keepFirstAndRemoveRestInGroup(group),
            child: const Text('Keep 1st, stage rest'),
          ),
          TextButton(
            onPressed: ctrl.isBusy ? null : () => ctrl.removeGroupToTray(group),
            child: Text(
              'Stage group',
              style: TextStyle(color: colorScheme.error),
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
          child: ctrl.isGroupedMode
              ? _buildGroupedGridList(context, ctrl, theme, colorScheme)
              : GridView.builder(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 210,
                    mainAxisSpacing: AppSpacing.sm,
                    crossAxisSpacing: AppSpacing.sm,
                    childAspectRatio: 0.85,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, index) => _buildDraggableGridTile(
                    context,
                    ctrl,
                    items[index],
                    selected,
                    theme,
                    colorScheme,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildGroupedGridList(
    BuildContext context,
    InboxSwipeReviewController ctrl,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final groups = ctrl.groups;
    final selected = ctrl.selectedPaths;

    return ListView.builder(
      padding: const EdgeInsets.all(AppSpacing.md),
      itemCount: groups.length,
      itemBuilder: (context, index) {
        final group = groups[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                  border: Border.all(color: colorScheme.outlineVariant),
                ),
                child: Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${group.title} (${group.items.length})',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      group.reason,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    TextButton(
                      onPressed: () => ctrl.selectGroup(group),
                      child: const Text('Select group'),
                    ),
                    TextButton(
                      onPressed: ctrl.isBusy
                          ? null
                          : () => ctrl.keepGroup(group),
                      child: const Text('Keep group'),
                    ),
                    if (group.isMultiItem)
                      TextButton(
                        onPressed: ctrl.isBusy
                            ? null
                            : () => ctrl.keepFirstAndRemoveRestInGroup(group),
                        child: const Text('Keep 1st, stage rest'),
                      ),
                    TextButton(
                      onPressed: ctrl.isBusy
                          ? null
                          : () => ctrl.removeGroupToTray(group),
                      child: Text(
                        'Stage group',
                        style: TextStyle(color: colorScheme.error),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 210,
                  mainAxisSpacing: AppSpacing.sm,
                  crossAxisSpacing: AppSpacing.sm,
                  childAspectRatio: 0.85,
                ),
                itemCount: group.items.length,
                itemBuilder: (context, itemIndex) => _buildDraggableGridTile(
                  context,
                  ctrl,
                  group.items[itemIndex],
                  selected,
                  theme,
                  colorScheme,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDraggableGridTile(
    BuildContext context,
    InboxSwipeReviewController ctrl,
    FileInboxItem item,
    Set<String> selected,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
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
            borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
          ),
          child: Text(
            dragItems.length == 1 ? item.name : '${dragItems.length} files',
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
              if (ctrl.hasStagedChanges) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  '${ctrl.stagedActionCount} staged ${ctrl.stagedActionCount == 1 ? 'decision is' : 'decisions are'} waiting to be committed '
                  '(Recovery: ${ctrl.reviewTray.length}, File: ${ctrl.stagedFiles.length}, Keep: ${ctrl.stagedKeeps.length}).',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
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
                  if (ctrl.hasStagedChanges)
                    FilledButton.icon(
                      onPressed: ctrl.isBusy
                          ? null
                          : () => _openCommitSummary(ctrl),
                      icon: const Icon(Icons.fact_check_rounded, size: 18),
                      label: Text(
                        'Review & Commit (${ctrl.stagedActionCount})',
                      ),
                    ),
                  if (ctrl.laterItems.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: ctrl.reviewLaterItemsNow,
                      icon: const Icon(Icons.schedule_rounded, size: 18),
                      label: Text(
                        'Review later (${ctrl.laterItems.length})',
                      ),
                    ),
                  OutlinedButton(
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
