import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';

import '../domain/duplicate_models.dart';

/// Interactive side-by-side comparison dialog for Best Copy review (`DUP-06`–`DUP-11`).
///
/// Provides synchronised zoom & pan across both panes, plain-language
/// recommendation reasons, metadata comparison, copy protection, and manual
/// Recovery selection.
class BestCopyCompareDialog extends StatefulWidget {
  /// Creates a [BestCopyCompareDialog].
  const BestCopyCompareDialog({
    required this.group,
    required this.initialKeepPath,
    required this.isSelectedForRemoval,
    required this.isCopyProtected,
    required this.thumbnailFor,
    required this.onSetKeepPath,
    required this.onToggleRemoval,
    required this.onShowInFolder,
    this.initialRightPath,
    this.onProtectCopy,
    super.key,
  });

  /// Duplicate or similar-photo group being compared.
  final DuplicateGroup group;

  /// Currently selected Keep path for [group].
  final String initialKeepPath;

  /// Optional initial path for the right-hand comparison pane.
  final String? initialRightPath;

  /// Returns `true` if [path] is marked to move to Recovery.
  final bool Function(String path) isSelectedForRemoval;

  /// Returns `true` if [item] is protected as a backup or preferred copy.
  final bool Function(DuplicateItem item) isCopyProtected;

  /// Returns image bytes for [path], or `null` while loading.
  final Uint8List? Function(String path) thumbnailFor;

  /// Called when the user selects a different copy to keep.
  final void Function(String path) onSetKeepPath;

  /// Called when the user toggles whether a non-keep copy moves to Recovery.
  final void Function(String path, bool selected) onToggleRemoval;

  /// Optional callback to mark a copy as a protected preferred copy.
  final Future<void> Function(String path)? onProtectCopy;

  /// Called when the user clicks "Show in folder" on a copy.
  final void Function(String path) onShowInFolder;

  @override
  State<BestCopyCompareDialog> createState() => _BestCopyCompareDialogState();
}

class _BestCopyCompareDialogState extends State<BestCopyCompareDialog> {
  late final TransformationController _leftZoomController;
  late final TransformationController _rightZoomController;
  late String _leftPath;
  late String _rightPath;
  late String _keepPath;
  final Set<String> _sessionProtectedPaths = <String>{};
  bool _syncZoom = true;
  bool _isSyncing = false;
  double _zoomScale = 1.0;

  @override
  void initState() {
    super.initState();
    _keepPath = widget.initialKeepPath;
    _leftPath = widget.group.items.any((i) => i.path == _keepPath)
        ? _keepPath
        : widget.group.items.first.path;
    final fallbackRight = widget.group.items.firstWhere(
      (i) => i.path != _leftPath,
      orElse: () => widget.group.items.first,
    );
    _rightPath =
        widget.initialRightPath != null &&
            widget.initialRightPath != _leftPath &&
            widget.group.items.any((i) => i.path == widget.initialRightPath)
        ? widget.initialRightPath!
        : fallbackRight.path;

    _leftZoomController = TransformationController()
      ..addListener(_onLeftTransformChanged);
    _rightZoomController = TransformationController()
      ..addListener(_onRightTransformChanged);
  }

  @override
  void dispose() {
    _leftZoomController
      ..removeListener(_onLeftTransformChanged)
      ..dispose();
    _rightZoomController
      ..removeListener(_onRightTransformChanged)
      ..dispose();
    super.dispose();
  }

  void _onLeftTransformChanged() {
    final scale = _leftZoomController.value.getMaxScaleOnAxis();
    if ((scale - _zoomScale).abs() > 0.01 && mounted) {
      setState(() => _zoomScale = scale);
    }
    if (!_syncZoom || _isSyncing) {
      return;
    }
    _isSyncing = true;
    _rightZoomController.value = Matrix4.copy(_leftZoomController.value);
    _isSyncing = false;
  }

  void _onRightTransformChanged() {
    final scale = _rightZoomController.value.getMaxScaleOnAxis();
    if ((scale - _zoomScale).abs() > 0.01 && mounted) {
      setState(() => _zoomScale = scale);
    }
    if (!_syncZoom || _isSyncing) {
      return;
    }
    _isSyncing = true;
    _leftZoomController.value = Matrix4.copy(_rightZoomController.value);
    _isSyncing = false;
  }

  void _setZoomScale(double targetScale) {
    final clamped = targetScale.clamp(0.5, 6.0);
    final matrix = Matrix4.identity()..scaleByDouble(clamped, clamped, 1.0, 1.0);
    _isSyncing = true;
    _leftZoomController.value = Matrix4.copy(matrix);
    if (_syncZoom) {
      _rightZoomController.value = Matrix4.copy(matrix);
    }
    _isSyncing = false;
    setState(() => _zoomScale = clamped);
  }

  void _resetZoom() {
    _isSyncing = true;
    _leftZoomController.value = Matrix4.identity();
    _rightZoomController.value = Matrix4.identity();
    _isSyncing = false;
    setState(() => _zoomScale = 1.0);
  }

  bool _isProtected(DuplicateItem item) =>
      widget.isCopyProtected(item) || _sessionProtectedPaths.contains(item.path);

  DuplicateItem _itemFor(String path) => widget.group.items.firstWhere(
    (item) => item.path == path,
    orElse: () => widget.group.items.first,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final leftItem = _itemFor(_leftPath);
    final rightItem = _itemFor(_rightPath);
    final reasons = widget.group.recommendationReasons;
    final zoomPercent = (_zoomScale * 100).round();

    return Dialog(
      insetPadding: const EdgeInsets.all(AppSpacing.lg),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 780),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.group.kind == DuplicateKind.exact
                              ? 'Side-by-side comparison · Exact duplicates'
                              : 'Side-by-side comparison · ${widget.group.similarityPercent}% match',
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Compare resolution, quality, metadata, and location before choosing which copy to keep.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close comparison',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              if (reasons.isNotEmpty ||
                  widget.group.keepExplanation.isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: colorScheme.primary.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Why ${widget.group.items.first.name} is recommended:',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (reasons.isNotEmpty)
                        Wrap(
                          spacing: AppSpacing.sm,
                          runSpacing: 4,
                          children: [
                            for (final reason in reasons)
                              Text(
                                '• $reason',
                                style: theme.textTheme.bodySmall,
                              ),
                          ],
                        )
                      else
                        Text(
                          widget.group.keepExplanation,
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    selected: _syncZoom,
                    avatar: Icon(
                      _syncZoom ? Icons.link : Icons.link_off,
                      size: 16,
                    ),
                    label: const Text('Sync zoom'),
                    onSelected: (selected) {
                      setState(() {
                        _syncZoom = selected;
                        if (selected) {
                          _isSyncing = true;
                          _rightZoomController.value = Matrix4.copy(
                            _leftZoomController.value,
                          );
                          _isSyncing = false;
                        }
                      });
                    },
                  ),
                  IconButton(
                    tooltip: 'Zoom out',
                    onPressed: () => _setZoomScale(_zoomScale - 0.5),
                    icon: const Icon(Icons.zoom_out),
                  ),
                  Text(
                    '$zoomPercent%',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Zoom in',
                    onPressed: () => _setZoomScale(_zoomScale + 0.5),
                    icon: const Icon(Icons.zoom_in),
                  ),
                  TextButton(
                    onPressed: _resetZoom,
                    child: const Text('Fit (100%)'),
                  ),
                  TextButton(
                    onPressed: () => _setZoomScale(2.0),
                    child: const Text('200%'),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: _ComparisonPane(
                        paneLabel: 'Left copy',
                        group: widget.group,
                        item: leftItem,
                        allItems: widget.group.items,
                        isKeep: leftItem.path == _keepPath,
                        isSuggestedKeep:
                            leftItem.path == widget.group.suggestedKeepPath,
                        isProtected: _isProtected(leftItem),
                        isMarkedForRemoval:
                            widget.isSelectedForRemoval(leftItem.path),
                        thumbnail: leftItem.isImage
                            ? widget.thumbnailFor(leftItem.path)
                            : null,
                        zoomController: _leftZoomController,
                        onSelectCopy: (path) => setState(() => _leftPath = path),
                        onSetKeep: () {
                          widget.onSetKeepPath(leftItem.path);
                          setState(() => _keepPath = leftItem.path);
                        },
                        onProtectCopy: widget.onProtectCopy == null
                            ? null
                            : () {
                                setState(() {
                                  _sessionProtectedPaths.add(leftItem.path);
                                  _keepPath = leftItem.path;
                                });
                                unawaited(widget.onProtectCopy!(leftItem.path));
                              },
                        onToggleRemoval: (selected) {
                          widget.onToggleRemoval(leftItem.path, selected);
                          setState(() {});
                        },
                        onShowInFolder: () =>
                            widget.onShowInFolder(leftItem.path),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: _ComparisonPane(
                        paneLabel: 'Right copy',
                        group: widget.group,
                        item: rightItem,
                        allItems: widget.group.items,
                        isKeep: rightItem.path == _keepPath,
                        isSuggestedKeep:
                            rightItem.path == widget.group.suggestedKeepPath,
                        isProtected: _isProtected(rightItem),
                        isMarkedForRemoval:
                            widget.isSelectedForRemoval(rightItem.path),
                        thumbnail: rightItem.isImage
                            ? widget.thumbnailFor(rightItem.path)
                            : null,
                        zoomController: _rightZoomController,
                        onSelectCopy: (path) =>
                            setState(() => _rightPath = path),
                        onSetKeep: () {
                          widget.onSetKeepPath(rightItem.path);
                          setState(() => _keepPath = rightItem.path);
                        },
                        onProtectCopy: widget.onProtectCopy == null
                            ? null
                            : () {
                                setState(() {
                                  _sessionProtectedPaths.add(rightItem.path);
                                  _keepPath = rightItem.path;
                                });
                                unawaited(
                                  widget.onProtectCopy!(rightItem.path),
                                );
                              },
                        onToggleRemoval: (selected) {
                          widget.onToggleRemoval(rightItem.path, selected);
                          setState(() {});
                        },
                        onShowInFolder: () =>
                            widget.onShowInFolder(rightItem.path),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Icon(
                    Icons.shield_outlined,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      'Checked copies stay untouched until you approve the Recovery plan.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Done comparing'),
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

class _ComparisonPane extends StatelessWidget {
  const _ComparisonPane({
    required this.paneLabel,
    required this.group,
    required this.item,
    required this.allItems,
    required this.isKeep,
    required this.isSuggestedKeep,
    required this.isProtected,
    required this.isMarkedForRemoval,
    required this.thumbnail,
    required this.zoomController,
    required this.onSelectCopy,
    required this.onSetKeep,
    required this.onProtectCopy,
    required this.onToggleRemoval,
    required this.onShowInFolder,
  });

  final String paneLabel;
  final DuplicateGroup group;
  final DuplicateItem item;
  final List<DuplicateItem> allItems;
  final bool isKeep;
  final bool isSuggestedKeep;
  final bool isProtected;
  final bool isMarkedForRemoval;
  final Uint8List? thumbnail;
  final TransformationController zoomController;
  final ValueChanged<String> onSelectCopy;
  final VoidCallback onSetKeep;
  final VoidCallback? onProtectCopy;
  final ValueChanged<bool> onToggleRemoval;
  final VoidCallback onShowInFolder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: isKeep
            ? colorScheme.primaryContainer.withValues(alpha: 0.16)
            : colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isKeep ? colorScheme.primary : colorScheme.outlineVariant,
          width: isKeep ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                paneLabel,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: allItems.length > 2
                    ? DropdownButton<String>(
                        value: item.path,
                        isExpanded: true,
                        isDense: true,
                        underline: const SizedBox.shrink(),
                        items: [
                          for (final candidate in allItems)
                            DropdownMenuItem<String>(
                              value: candidate.path,
                              child: Text(
                                candidate.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            onSelectCopy(value);
                          }
                        },
                      )
                    : Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
              ),
              IconButton(
                tooltip: 'Show in folder',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.folder_open_outlined, size: 18),
                onPressed: onShowInFolder,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Container(
                width: double.infinity,
                color: colorScheme.surfaceContainerHighest,
                child: thumbnail != null
                    ? InteractiveViewer(
                        transformationController: zoomController,
                        minScale: 0.5,
                        maxScale: 6.0,
                        child: Center(
                          child: Image.memory(
                            thumbnail!,
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) => Icon(
                              Icons.broken_image_outlined,
                              size: 40,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      )
                    : Center(
                        child: Icon(
                          item.isImage
                              ? Icons.image_outlined
                              : Icons.insert_drive_file_outlined,
                          size: 48,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              if (isSuggestedKeep)
                _Badge(
                  label: 'Suggested',
                  background: colorScheme.primary.withValues(alpha: 0.14),
                  foreground: colorScheme.primary,
                ),
              if (item.isEditedHint)
                _Badge(
                  label: 'Edited',
                  background: colorScheme.tertiaryContainer,
                  foreground: colorScheme.onTertiaryContainer,
                ),
              if (item.isPreferredLocation)
                _Badge(
                  label: 'Preferred folder',
                  background: colorScheme.secondaryContainer,
                  foreground: colorScheme.onSecondaryContainer,
                ),
              if (isProtected)
                _Badge(
                  label: 'Protected backup',
                  background: colorScheme.primaryContainer,
                  foreground: colorScheme.onPrimaryContainer,
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          _CompareMetaRow(
            label: 'Resolution',
            value: item.resolutionLabel ?? (item.isImage ? 'Unknown' : '—'),
          ),
          _CompareMetaRow(
            label: 'Quality',
            value: item.qualityLabel.isNotEmpty
                ? item.qualityLabel
                : ByteFormatter.format(item.sizeBytes),
          ),
          _CompareMetaRow(
            label: 'Size',
            value: ByteFormatter.format(item.sizeBytes),
          ),
          _CompareMetaRow(
            label: 'Metadata',
            value: item.metadataSummary.isNotEmpty
                ? item.metadataSummary
                : _formatDate(item.modifiedAt),
          ),
          _CompareMetaRow(
            label: 'Location',
            value: item.folderPath,
          ),
          if (group.kind == DuplicateKind.similarPhoto)
            _CompareMetaRow(
              label: 'Match',
              value: '${item.similarityToAnchor}%',
            ),
          if (isProtected)
            _CompareMetaRow(
              label: 'Protection',
              value: item.protectionReason.isNotEmpty
                  ? item.protectionReason
                  : 'Protected as preferred copy',
            ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: isKeep
                    ? FilledButton.tonalIcon(
                        onPressed: null,
                        icon: const Icon(Icons.check_circle_outline, size: 16),
                        label: const Text('Keeping'),
                      )
                    : OutlinedButton(
                        onPressed: onSetKeep,
                        child: const Text('Keep this'),
                      ),
              ),
              if (!isProtected && onProtectCopy != null) ...[
                const SizedBox(width: AppSpacing.xs),
                IconButton(
                  tooltip: 'Protect as preferred copy',
                  onPressed: onProtectCopy,
                  icon: const Icon(Icons.shield_outlined, size: 18),
                ),
              ],
              if (!isKeep) ...[
                const SizedBox(width: AppSpacing.xs),
                Tooltip(
                  message: isProtected
                      ? 'Protected backup or preferred copy cannot be moved'
                      : 'Move to Recovery',
                  child: Checkbox(
                    value: !isProtected && isMarkedForRemoval,
                    onChanged: isProtected
                        ? null
                        : (checked) => onToggleRemoval(checked ?? false),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _CompareMetaRow extends StatelessWidget {
  const _CompareMetaRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
