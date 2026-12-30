import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../features/media_review/ui/swipe_media_player.dart';
import '../../theme/app_spacing.dart';
import '../../utils/byte_formatter.dart';
import '../../widgets/app_toast.dart';
import '../domain/quick_look_models.dart';
import '../domain/quick_look_service.dart';
import 'quick_look_service_scope.dart';

/// Optional extra action button shown in the Quick Look footer.
class QuickLookAction {
  /// Creates a [QuickLookAction].
  const QuickLookAction({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.isPrimary = false,
    this.isDestructive = false,
  });

  /// Button label.
  final String label;

  /// Leading icon.
  final IconData icon;

  /// Callback invoked with the currently displayed [QuickLookItem].
  final void Function(QuickLookItem item, int index) onPressed;

  /// Whether to render as a filled primary button.
  final bool isPrimary;

  /// Whether to tint as destructive.
  final bool isDestructive;
}

/// Opens the Universal Quick Look modal for [items] starting at [initialIndex].
Future<void> showQuickLookDialog({
  required BuildContext context,
  required List<QuickLookItem> items,
  int initialIndex = 0,
  QuickLookService? service,
  SwipeMediaPlayerFactory? playerFactory,
  List<QuickLookAction> Function(QuickLookItem item, int index)? actionsBuilder,
  ValueChanged<int>? onIndexChanged,
  VoidCallback? onClose,
}) {
  if (items.isEmpty) {
    return Future<void>.value();
  }
  final resolvedService = service ?? QuickLookServiceScope.of(context);
  final resolvedPlayerFactory =
      playerFactory ?? QuickLookServiceScope.playerFactoryOf(context);
  final clampedIndex = initialIndex.clamp(0, items.length - 1);

  return showDialog<void>(
    context: context,
    builder: (dialogContext) => QuickLookDialog(
      items: items,
      initialIndex: clampedIndex,
      service: resolvedService,
      playerFactory: resolvedPlayerFactory,
      actionsBuilder: actionsBuilder,
      onIndexChanged: onIndexChanged,
      onClose: () {
        Navigator.of(dialogContext).pop();
        onClose?.call();
      },
    ),
  );
}

/// Universal Quick Look dialog supporting images, video, audio, PDF, and text
/// with keyboard navigation, lazy loading, native Open With actions, and safe
/// resource disposal (`QLK-01` to `QLK-08`).
class QuickLookDialog extends StatefulWidget {
  /// Creates a [QuickLookDialog].
  const QuickLookDialog({
    required this.items,
    required this.onClose,
    this.initialIndex = 0,
    this.service,
    this.playerFactory = defaultSwipeMediaPlayerFactory,
    this.actionsBuilder,
    this.onIndexChanged,
    super.key,
  });

  /// Selection or list of items to preview.
  final List<QuickLookItem> items;

  /// Starting item index in [items].
  final int initialIndex;

  /// Shared preview service. Falls back to [QuickLookServiceScope.of] if null.
  final QuickLookService? service;

  /// Factory for video/audio playback.
  final SwipeMediaPlayerFactory playerFactory;

  /// Optional extra contextual actions per item (e.g. Protect, Move to Recovery, Keep).
  final List<QuickLookAction> Function(QuickLookItem item, int index)?
      actionsBuilder;

  /// Optional callback fired when keyboard/button navigation changes index.
  final ValueChanged<int>? onIndexChanged;

  /// Called when the user closes Quick Look (`Space`, `Esc`, or Close button).
  final VoidCallback onClose;

  @override
  State<QuickLookDialog> createState() => _QuickLookDialogState();
}

class _QuickLookDialogState extends State<QuickLookDialog> {
  final FocusNode _dialogFocusNode = FocusNode(debugLabel: 'quick_look_dialog');
  late int _currentIndex;
  int _loadSequence = 0;

  QuickLookService? _service;
  QuickLookPreviewPayload? _payload;
  Uint8List? _eagerThumbnail;
  bool _isLoading = true;
  SwipeMediaPlayer? _activePlayer;
  String? _playerError;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.items.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.items.length - 1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _dialogFocusNode.requestFocus();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final resolved = widget.service ?? QuickLookServiceScope.of(context);
    if (_service != resolved) {
      _service = resolved;
      if (widget.items.isNotEmpty) {
        unawaited(_loadCurrentItem());
      }
    }
  }

  @override
  void didUpdateWidget(covariant QuickLookDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.items.isEmpty) {
      _disposeActivePlayer();
      return;
    }
    final oldPath = oldWidget.items.isEmpty
        ? null
        : oldWidget.items[_currentIndex.clamp(0, oldWidget.items.length - 1)].path;
    final clamped = widget.initialIndex.clamp(0, widget.items.length - 1);
    final newPath = widget.items[clamped].path;
    if (oldWidget.items.length != widget.items.length || oldPath != newPath) {
      _currentIndex = clamped;
      unawaited(_loadCurrentItem());
    }
  }

  @override
  void dispose() {
    _loadSequence++;
    _disposeActivePlayer();
    _dialogFocusNode.dispose();
    super.dispose();
  }

  QuickLookItem get _currentItem => widget.items[_currentIndex];

  void _disposeActivePlayer() {
    final player = _activePlayer;
    _activePlayer = null;
    _playerError = null;
    if (player != null) {
      player.dispose();
    }
  }

  Future<void> _loadCurrentItem() async {
    if (!mounted || widget.items.isEmpty || _service == null) {
      return;
    }
    final seq = ++_loadSequence;
    final item = _currentItem;
    final service = _service!;

    // Release previous media player immediately on navigation (`QLK-06`).
    _disposeActivePlayer();

    final cachedThumb = service.getCachedThumbnail(
      item.path,
      sizeBytes: item.sizeBytes,
      modifiedAt: item.modifiedAt,
    );

    setState(() {
      _isLoading = true;
      _payload = null;
      _eagerThumbnail = cachedThumb;
      _playerError = null;
    });

    final payload = await service.loadPreview(item);
    if (!mounted || seq != _loadSequence) {
      return;
    }

    SwipeMediaPlayer? nextPlayer;
    String? nextPlayerError;
    if ((payload.kind == QuickLookMediaKind.video ||
            payload.kind == QuickLookMediaKind.audio) &&
        !payload.isDisconnected &&
        !payload.isCorrupt) {
      try {
        final player = widget.playerFactory();
        await player.open(item.path, muted: false, loop: false);
        if (!mounted || seq != _loadSequence) {
          player.dispose();
          return;
        }
        nextPlayer = player;
      } catch (error) {
        nextPlayerError = 'Could not play media file: $error';
      }
    }

    setState(() {
      _isLoading = false;
      _payload = payload;
      _eagerThumbnail = payload.thumbnailBytes ?? cachedThumb;
      _activePlayer = nextPlayer;
      _playerError = nextPlayerError;
    });
  }

  void _goToPrevious() {
    if (_currentIndex <= 0) {
      return;
    }
    setState(() {
      _currentIndex--;
    });
    widget.onIndexChanged?.call(_currentIndex);
    unawaited(_loadCurrentItem());
  }

  void _goToNext() {
    if (_currentIndex >= widget.items.length - 1) {
      return;
    }
    setState(() {
      _currentIndex++;
    });
    widget.onIndexChanged?.call(_currentIndex);
    unawaited(_loadCurrentItem());
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.escape) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowUp) {
      _goToPrevious();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowDown) {
      _goToNext();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _openDefault() async {
    final service = _service;
    if (service == null) {
      return;
    }
    final ok = await service.openDefault(_currentItem.path);
    if (!mounted || ok) {
      return;
    }
    showAppToast(
      context: context,
      message: 'Could not open "${_currentItem.displayName}".',
      icon: Icons.error_outline,
    );
  }

  Future<void> _openWith(QuickLookOpenWithApp app) async {
    final service = _service;
    if (service == null) {
      return;
    }
    final ok = await service.openWithApp(_currentItem.path, app);
    if (!mounted || ok) {
      return;
    }
    showAppToast(
      context: context,
      message: 'Could not open with ${app.name}.',
      icon: Icons.error_outline,
    );
  }

  Future<void> _showInFolder() async {
    final service = _service;
    if (service == null) {
      return;
    }
    final ok = await service.showInFolder(_currentItem.path);
    if (!mounted || ok) {
      return;
    }
    showAppToast(
      context: context,
      message: 'Containing folder is no longer available.',
      icon: Icons.error_outline,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final item = _currentItem;
    final payload = _payload;
    final hasMultiple = widget.items.length > 1;
    final isDisconnected = item.isOffline || (payload?.isDisconnected ?? false);
    final openWithApps = payload?.openWithApps ?? const <QuickLookOpenWithApp>[];
    final extraActions =
        widget.actionsBuilder?.call(item, _currentIndex) ?? const <QuickLookAction>[];

    return Focus(
      focusNode: _dialogFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Dialog(
        insetPadding: const EdgeInsets.all(AppSpacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: 960,
            maxHeight: 720,
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(
                  theme: theme,
                  colorScheme: colorScheme,
                  item: item,
                  payload: payload,
                  hasMultiple: hasMultiple,
                ),
                const SizedBox(height: AppSpacing.xs),
                _buildMetadataStrip(
                  theme: theme,
                  colorScheme: colorScheme,
                  item: item,
                  payload: payload,
                ),
                const SizedBox(height: AppSpacing.md),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                      border: Border.all(
                        color: colorScheme.outlineVariant.withValues(alpha: 0.45),
                      ),
                    ),
                    child: _buildPreviewContent(
                      theme: theme,
                      colorScheme: colorScheme,
                      item: item,
                      payload: payload,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                _buildFooter(
                  theme: theme,
                  colorScheme: colorScheme,
                  item: item,
                  isDisconnected: isDisconnected,
                  openWithApps: openWithApps,
                  extraActions: extraActions,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required QuickLookItem item,
    required QuickLookPreviewPayload? payload,
    required bool hasMultiple,
  }) {
    final kindLabel = payload?.kind.label ??
        (_service?.classify(item).label ?? 'File');

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.displayName,
                style: theme.textTheme.titleLarge,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                [
                  kindLabel,
                  if (item.sizeBytes > 0) ByteFormatter.format(item.sizeBytes),
                  if (item.categoryLabel != null &&
                      item.categoryLabel!.isNotEmpty)
                    item.categoryLabel!,
                  if (item.modifiedAt != null)
                    'Modified ${_formatDate(item.modifiedAt!)}',
                ].join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        if (hasMultiple) ...[
          IconButton(
            onPressed: _currentIndex > 0 ? _goToPrevious : null,
            tooltip: 'Previous (Left / Up)',
            icon: const Icon(Icons.chevron_left),
          ),
          Text(
            '${_currentIndex + 1} / ${widget.items.length}',
            style: theme.textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          IconButton(
            onPressed:
                _currentIndex < widget.items.length - 1 ? _goToNext : null,
            tooltip: 'Next (Right / Down)',
            icon: const Icon(Icons.chevron_right),
          ),
          const SizedBox(width: AppSpacing.xs),
        ],
        IconButton(
          onPressed: widget.onClose,
          tooltip: 'Close (Space / Esc)',
          icon: const Icon(Icons.close),
        ),
      ],
    );
  }

  Widget _buildMetadataStrip({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required QuickLookItem item,
    required QuickLookPreviewPayload? payload,
  }) {
    final width = payload?.width ?? item.width;
    final height = payload?.height ?? item.height;
    final durationMs = payload?.durationMs ?? item.durationMs;
    final chips = <Widget>[
      _MetadataChip(
        icon: Icons.folder_outlined,
        label: item.resolvedParentPath,
      ),
      if (width != null && height != null && width > 0 && height > 0)
        _MetadataChip(
          icon: Icons.aspect_ratio_outlined,
          label: '$width × $height px',
        ),
      if (durationMs != null && durationMs > 0)
        _MetadataChip(
          icon: Icons.schedule_outlined,
          label: _formatDuration(Duration(milliseconds: durationMs)),
        ),
      if (payload?.mimeType != null)
        _MetadataChip(
          icon: Icons.description_outlined,
          label: payload!.mimeType!,
        ),
      if (item.isProtected)
        _MetadataChip(
          icon: Icons.shield_outlined,
          label: 'Protected',
          color: colorScheme.primary,
        ),
      if (item.isOffline || (payload?.isDisconnected ?? false))
        _MetadataChip(
          icon: Icons.cloud_off_outlined,
          label: 'Unavailable',
          color: colorScheme.error,
        ),
      for (final entry in item.extraMetadata.entries)
        _MetadataChip(
          icon: Icons.info_outline,
          label: '${entry.key}: ${entry.value}',
        ),
    ];

    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: chips,
    );
  }

  Widget _buildPreviewContent({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required QuickLookItem item,
    required QuickLookPreviewPayload? payload,
  }) {
    if (_isLoading) {
      if (_eagerThumbnail != null && _eagerThumbnail!.isNotEmpty) {
        return Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: Image.memory(
                _eagerThumbnail!,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
            const Positioned(
              right: AppSpacing.md,
              bottom: AppSpacing.md,
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            ),
          ],
        );
      }
      return const Center(child: CircularProgressIndicator());
    }

    if (payload == null) {
      return const _QuickLookPlaceholder(
        icon: Icons.insert_drive_file_outlined,
        title: 'Preview unavailable',
        message: 'Could not load preview for this item.',
      );
    }

    if (payload.isDisconnected) {
      return _QuickLookPlaceholder(
        icon: Icons.portable_wifi_off_outlined,
        title: 'File unavailable',
        message: payload.errorMessage ??
            'This file is on a disconnected drive or no longer exists.',
      );
    }

    if (payload.isCorrupt) {
      return _QuickLookPlaceholder(
        icon: Icons.broken_image_outlined,
        title: 'Cannot preview file',
        message: payload.errorMessage ??
            'This file appears to be empty or corrupted.',
      );
    }

    if (_playerError != null) {
      return _QuickLookPlaceholder(
        icon: Icons.error_outline,
        title: 'Playback unavailable',
        message: _playerError!,
      );
    }

    switch (payload.kind) {
      case QuickLookMediaKind.image:
        final bytes = payload.imageBytes ?? payload.thumbnailBytes;
        if (bytes != null && bytes.isNotEmpty) {
          return InteractiveViewer(
            minScale: 0.5,
            maxScale: 6.0,
            child: Center(
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const _QuickLookPlaceholder(
                  icon: Icons.broken_image_outlined,
                  title: 'Cannot decode image',
                  message:
                      'Could not decode image preview. The file may be corrupted.',
                ),
              ),
            ),
          );
        }
        return _QuickLookPlaceholder(
          icon: Icons.image_not_supported_outlined,
          title: 'Image preview skipped',
          message: payload.errorMessage ?? 'Could not display this image.',
        );

      case QuickLookMediaKind.video:
        if (_activePlayer != null) {
          return _QuickLookVideoAudioStage(
            player: _activePlayer!,
            isVideo: true,
            title: item.displayName,
            coverArtBytes: _eagerThumbnail,
          );
        }
        return const _QuickLookPlaceholder(
          icon: Icons.movie_outlined,
          title: 'Video preview unavailable',
          message: 'Could not initialise video playback.',
        );

      case QuickLookMediaKind.audio:
        if (_activePlayer != null) {
          return _QuickLookVideoAudioStage(
            player: _activePlayer!,
            isVideo: false,
            title: item.displayName,
            coverArtBytes: _eagerThumbnail,
          );
        }
        return const _QuickLookPlaceholder(
          icon: Icons.audiotrack_outlined,
          title: 'Audio preview unavailable',
          message: 'Could not initialise audio playback.',
        );

      case QuickLookMediaKind.pdf:
      case QuickLookMediaKind.text:
        if (payload.textContent != null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: SelectableText(
                    payload.textContent!.isEmpty
                        ? '(Empty file)'
                        : payload.textContent!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      height: 1.45,
                    ),
                  ),
                ),
              ),
              if (payload.isTruncated)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.xs,
                  ),
                  color: colorScheme.surfaceContainerHighest
                      .withValues(alpha: 0.45),
                  child: Text(
                    payload.kind == QuickLookMediaKind.pdf
                        ? 'Showing extracted text from the first pages (scripts disabled).'
                        : 'Preview truncated; scripts and active content are never executed.',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          );
        }
        return _QuickLookPlaceholder(
          icon: payload.kind == QuickLookMediaKind.pdf
              ? Icons.picture_as_pdf_outlined
              : Icons.description_outlined,
          title: payload.kind == QuickLookMediaKind.pdf
              ? 'No extractable PDF text'
              : 'Preview unavailable',
          message: payload.errorMessage ??
              'Could not extract text from this document.',
        );

      case QuickLookMediaKind.folder:
        return _QuickLookPlaceholder(
          icon: Icons.folder_outlined,
          title: item.displayName,
          message: item.extraMetadata.isNotEmpty
              ? item.extraMetadata.values.join(' · ')
              : 'Folder at ${item.resolvedParentPath}',
        );

      case QuickLookMediaKind.unsupported:
        return _QuickLookPlaceholder(
          icon: Icons.insert_drive_file_outlined,
          title: 'No inline preview',
          message: payload.errorMessage ??
              'Use Open or Open With below to view this file in a native application.',
        );
    }
  }

  Widget _buildFooter({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required QuickLookItem item,
    required bool isDisconnected,
    required List<QuickLookOpenWithApp> openWithApps,
    required List<QuickLookAction> extraActions,
  }) {
    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          children: [
            OutlinedButton.icon(
              onPressed: _showInFolder,
              icon: const Icon(Icons.folder_open_outlined, size: 16),
              label: const Text('Show in folder'),
            ),
            if (!item.isFolder) ...[
              OutlinedButton.icon(
                onPressed: isDisconnected ? null : _openDefault,
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Open'),
              ),
              if (openWithApps.isNotEmpty && !isDisconnected)
                PopupMenuButton<QuickLookOpenWithApp>(
                  tooltip: 'Open with another application',
                  onSelected: _openWith,
                  itemBuilder: (_) => openWithApps
                      .map(
                        (app) => PopupMenuItem<QuickLookOpenWithApp>(
                          value: app,
                          child: Row(
                            children: [
                              Icon(
                                app.isDefault
                                    ? Icons.star_outline
                                    : Icons.apps_outlined,
                                size: 16,
                              ),
                              const SizedBox(width: AppSpacing.xs),
                              Flexible(
                                child: Text(
                                  app.isDefault
                                      ? '${app.name} (Default)'
                                      : app.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(growable: false),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(color: colorScheme.outline),
                      borderRadius:
                          BorderRadius.circular(AppSpacing.controlRadius),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Open With',
                          style: theme.textTheme.labelLarge,
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.arrow_drop_down, size: 18),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
        if (extraActions.isNotEmpty)
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final action in extraActions)
                if (action.isPrimary)
                  FilledButton.icon(
                    onPressed: () => action.onPressed(item, _currentIndex),
                    icon: Icon(action.icon, size: 16),
                    label: Text(action.label),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: () => action.onPressed(item, _currentIndex),
                    icon: Icon(
                      action.icon,
                      size: 16,
                      color: action.isDestructive ? colorScheme.error : null,
                    ),
                    label: Text(
                      action.label,
                      style: action.isDestructive
                          ? TextStyle(color: colorScheme.error)
                          : null,
                    ),
                  ),
            ],
          ),
      ],
    );
  }

  static String _formatDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static String _formatDuration(Duration duration) =>
      _formatQuickLookDuration(duration);
}

String _formatQuickLookDuration(Duration duration) {
  final minutes = duration.inMinutes;
  final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

class _MetadataChip extends StatelessWidget {
  const _MetadataChip({
    required this.icon,
    required this.label,
    this.color,
  });

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final effectiveColor = color ?? theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: effectiveColor),
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: effectiveColor,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickLookPlaceholder extends StatelessWidget {
  const _QuickLookPlaceholder({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: colorScheme.onSurfaceVariant),
            const SizedBox(height: AppSpacing.sm),
            Text(
              title,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.xs),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Text(
                message,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickLookVideoAudioStage extends StatelessWidget {
  const _QuickLookVideoAudioStage({
    required this.player,
    required this.isVideo,
    required this.title,
    this.coverArtBytes,
  });

  final SwipeMediaPlayer player;
  final bool isVideo;
  final String title;
  final Uint8List? coverArtBytes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AnimatedBuilder(
      animation: player,
      builder: (context, _) {
        final durationMs = player.duration.inMilliseconds;
        final posMs = player.position.inMilliseconds.clamp(
          0,
          durationMs > 0 ? durationMs : 1,
        );

        return Column(
          children: [
            Expanded(
              child: isVideo
                  ? Stack(
                      fit: StackFit.expand,
                      children: [
                        Container(
                          color: Colors.black,
                          child: player.buildVideoSurface(),
                        ),
                        if (!player.isReady && coverArtBytes != null)
                          Center(
                            child: Image.memory(
                              coverArtBytes!,
                              fit: BoxFit.contain,
                            ),
                          ),
                      ],
                    )
                  : Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (coverArtBytes != null &&
                              coverArtBytes!.isNotEmpty)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(
                                AppSpacing.cardRadius,
                              ),
                              child: Image.memory(
                                coverArtBytes!,
                                width: 200,
                                height: 200,
                                fit: BoxFit.cover,
                              ),
                            )
                          else
                            Container(
                              width: 140,
                              height: 140,
                              decoration: BoxDecoration(
                                color: colorScheme.primaryContainer
                                    .withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(
                                  AppSpacing.cardRadius,
                                ),
                              ),
                              child: Icon(
                                Icons.graphic_eq_rounded,
                                size: 64,
                                color: colorScheme.primary,
                              ),
                            ),
                          const SizedBox(height: AppSpacing.md),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.lg,
                            ),
                            child: Text(
                              title,
                              style: theme.textTheme.titleMedium,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.xs,
              ),
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              child: Row(
                children: [
                  IconButton(
                    tooltip: player.isPlaying ? 'Pause' : 'Play',
                    icon: Icon(
                      player.isPlaying ? Icons.pause : Icons.play_arrow,
                    ),
                    onPressed: () => unawaited(player.togglePlayPause()),
                  ),
                  IconButton(
                    tooltip: player.isMuted ? 'Unmute' : 'Mute',
                    icon: Icon(
                      player.isMuted ? Icons.volume_off : Icons.volume_up,
                    ),
                    onPressed: () => unawaited(player.toggleMute()),
                  ),
                  Expanded(
                    child: Slider(
                      value: durationMs > 0 ? posMs / durationMs : 0.0,
                      onChanged: durationMs > 0
                          ? (value) => unawaited(
                                player.seek(
                                  Duration(
                                    milliseconds: (value * durationMs).round(),
                                  ),
                                ),
                              )
                          : null,
                    ),
                  ),
                  Text(
                    '${_formatQuickLookDuration(player.position)} / '
                    '${_formatQuickLookDuration(player.duration)}',
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
