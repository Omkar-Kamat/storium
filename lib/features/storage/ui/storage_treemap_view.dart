import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/app_context_menu.dart';
import '../domain/storage_explorer_models.dart';
import '../domain/treemap_layout.dart';
import 'storage_category_overview_bar.dart';

/// Interactive squarified treemap backed by directory aggregates and entries
/// from the shared index (EXP-01 to EXP-04, EXP-06).
class StorageTreemapView extends StatefulWidget {
  /// Creates a [StorageTreemapView].
  const StorageTreemapView({
    required this.entries,
    required this.totalBytes,
    required this.selectedEntry,
    required this.onSelectEntry,
    required this.onOpenFolder,
    this.onSendToSwipeReview,
    this.onSendToFileInbox,
    this.onSendToSmartCleanup,
    this.contextMenuItemsBuilder,
    super.key,
  });

  /// Current folder/filter entries to lay out proportionally.
  final List<ExplorerEntry> entries;

  /// Total bytes in the current scope.
  final int totalBytes;

  /// Currently selected entry synchronized with the ordinary file list.
  final ExplorerEntry? selectedEntry;

  /// Called when the user selects an entry tile.
  final ValueChanged<ExplorerEntry> onSelectEntry;

  /// Called when the user drills down into a folder tile (double-click or Open).
  final ValueChanged<ExplorerEntry> onOpenFolder;

  /// Optional callback to send the selected file/folder to Swipe Review.
  final ValueChanged<ExplorerEntry>? onSendToSwipeReview;

  /// Optional callback to send the selected file/folder to File Inbox.
  final ValueChanged<ExplorerEntry>? onSendToFileInbox;

  /// Optional callback to open Smart Cleanup.
  final VoidCallback? onSendToSmartCleanup;

  /// Optional builder for right-click context menu items on a tile's entry.
  final List<AppContextMenuItem> Function(ExplorerEntry entry)?
      contextMenuItemsBuilder;

  @override
  State<StorageTreemapView> createState() => _StorageTreemapViewState();
}

class _StorageTreemapViewState extends State<StorageTreemapView> {
  TreemapNode? _hoveredNode;
  Offset? _doubleTapPosition;
  List<TreemapNode> _cachedNodes = const <TreemapNode>[];
  Size _cachedSize = Size.zero;
  List<ExplorerEntry> _cachedEntries = const <ExplorerEntry>[];

  List<TreemapNode> _nodesFor(Size size) {
    if (size == _cachedSize && identical(widget.entries, _cachedEntries)) {
      return _cachedNodes;
    }
    _cachedSize = size;
    _cachedEntries = widget.entries;
    _cachedNodes = SquarifiedTreemapLayout.compute(
      entries: widget.entries,
      width: size.width,
      height: size.height,
    );
    return _cachedNodes;
  }

  TreemapNode? _hitTest(Offset localPosition) {
    for (final node in _cachedNodes) {
      if (node.containsPoint(localPosition.dx, localPosition.dy)) {
        return node;
      }
    }
    return null;
  }

  TreemapNode? _nodeForSelected() {
    final selected = widget.selectedEntry;
    if (selected == null) {
      return null;
    }
    for (final node in _cachedNodes) {
      if (node.entry?.path == selected.path) {
        return node;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final activeNode = _hoveredNode ?? _nodeForSelected();
    final activeEntry = activeNode?.entry ?? widget.selectedEntry;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildInfoBar(
            context,
            theme,
            colorScheme,
            activeNode: activeNode,
            activeEntry: activeEntry,
          ),
          const Divider(height: 1),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(
                  math.max(0, constraints.maxWidth),
                  math.max(0, constraints.maxHeight),
                );
                final nodes = _nodesFor(size);
                if (nodes.isEmpty) {
                  return Center(
                    child: Text(
                      'No sized items to display in treemap.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  );
                }

                return Semantics(
                  label: 'Storage treemap with ${nodes.length} proportional areas',
                  child: MouseRegion(
                    cursor: _hoveredNode != null
                        ? SystemMouseCursors.click
                        : SystemMouseCursors.basic,
                    onHover: (event) {
                      final hit = _hitTest(event.localPosition);
                      if (hit != _hoveredNode) {
                        setState(() => _hoveredNode = hit);
                      }
                    },
                    onExit: (_) {
                      if (_hoveredNode != null) {
                        setState(() => _hoveredNode = null);
                      }
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (details) {
                        final hit = _hitTest(details.localPosition);
                        final entry = hit?.entry;
                        if (entry != null) {
                          widget.onSelectEntry(entry);
                        }
                      },
                      onDoubleTapDown: (details) {
                        _doubleTapPosition = details.localPosition;
                      },
                      onDoubleTap: () {
                        final pos = _doubleTapPosition;
                        _doubleTapPosition = null;
                        if (pos == null) {
                          return;
                        }
                        final hit = _hitTest(pos);
                        final entry = hit?.entry;
                        if (entry != null && entry.isFolder) {
                          widget.onOpenFolder(entry);
                        }
                      },
                      onSecondaryTapUp: (details) {
                        final hit = _hitTest(details.localPosition);
                        final entry = hit?.entry;
                        final builder = widget.contextMenuItemsBuilder;
                        if (entry != null && builder != null) {
                          widget.onSelectEntry(entry);
                          final items = builder(entry);
                          if (items.isNotEmpty) {
                            showAppContextMenu(
                              context: context,
                              globalPosition: details.globalPosition,
                              items: items,
                            );
                          }
                        }
                      },
                      child: CustomPaint(
                        key: const ValueKey<String>('storage_treemap_canvas'),
                        size: size,
                        painter: _TreemapPainter(
                          nodes: nodes,
                          selectedPath: widget.selectedEntry?.path,
                          hoveredPath: _hoveredNode?.entry?.path ??
                              (_hoveredNode?.isAggregatedOther == true
                                  ? _hoveredNode?.label
                                  : null),
                          isDark: isDark,
                          borderColor: colorScheme.surface,
                          selectionBorderColor: colorScheme.onSurface,
                          hoverOverlayColor: colorScheme.onSurface.withValues(
                            alpha: 0.10,
                          ),
                          textColor: Colors.white,
                          otherTileColor: colorScheme.surfaceContainerHighest,
                          otherTextColor: colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoBar(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme, {
    required TreemapNode? activeNode,
    required ExplorerEntry? activeEntry,
  }) {
    final String title;
    final String subtitle;
    if (activeNode != null && activeNode.isAggregatedOther) {
      final pct = (activeNode.fractionOfParent * 100).toStringAsFixed(1);
      title = activeNode.label;
      subtitle =
          '${ByteFormatter.format(activeNode.sizeBytes)} ($pct%) · ${activeNode.fileCount} files';
    } else if (activeEntry != null) {
      final share = widget.totalBytes > 0
          ? (activeEntry.sizeBytes / widget.totalBytes * 100)
                .toStringAsFixed(1)
          : '0.0';
      title = activeEntry.name;
      final kindLabel = activeEntry.isFolder
          ? 'Folder · ${activeEntry.fileCount} files'
          : activeEntry.category.label;
      subtitle =
          '${ByteFormatter.format(activeEntry.sizeBytes)} ($share%) · $kindLabel · ${_formatDate(activeEntry.modifiedAt)}';
    } else {
      title = 'Space map';
      subtitle =
          'Click an area to select, double-click a folder to drill down (${ByteFormatter.format(widget.totalBytes)})';
    }

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      color: colorScheme.surfaceContainerLow,
      child: Row(
        children: [
          Icon(
            activeEntry?.isFolder == true
                ? Icons.folder_outlined
                : Icons.grid_view_outlined,
            size: 16,
            color: colorScheme.primary,
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: RichText(
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              text: TextSpan(
                style: theme.textTheme.bodySmall,
                children: [
                  TextSpan(
                    text: title,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const TextSpan(text: '  '),
                  TextSpan(
                    text: subtitle,
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          if (activeEntry != null) ...[
            if (activeEntry.isFolder)
              TextButton.icon(
                onPressed: () => widget.onOpenFolder(activeEntry),
                icon: const Icon(Icons.subdirectory_arrow_right, size: 14),
                label: const Text('Open'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            if (widget.onSendToSwipeReview != null ||
                widget.onSendToFileInbox != null ||
                widget.onSendToSmartCleanup != null)
              PopupMenuButton<String>(
                tooltip: 'Send selected area to review workflow',
                onSelected: (value) {
                  switch (value) {
                    case 'swipe':
                      widget.onSendToSwipeReview?.call(activeEntry);
                    case 'inbox':
                      widget.onSendToFileInbox?.call(activeEntry);
                    case 'cleanup':
                      widget.onSendToSmartCleanup?.call();
                  }
                },
                itemBuilder: (context) => [
                  if (widget.onSendToSwipeReview != null)
                    const PopupMenuItem<String>(
                      value: 'swipe',
                      child: Text('Review in Swipe Review'),
                    ),
                  if (widget.onSendToFileInbox != null)
                    const PopupMenuItem<String>(
                      value: 'inbox',
                      child: Text('Send to File Inbox'),
                    ),
                  if (widget.onSendToSmartCleanup != null)
                    const PopupMenuItem<String>(
                      value: 'cleanup',
                      child: Text('Review in Smart Cleanup'),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.rate_review_outlined,
                        size: 14,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Review',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  static String _formatDate(DateTime dateTime) {
    final local = dateTime.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}

class _TreemapPainter extends CustomPainter {
  const _TreemapPainter({
    required this.nodes,
    required this.selectedPath,
    required this.hoveredPath,
    required this.isDark,
    required this.borderColor,
    required this.selectionBorderColor,
    required this.hoverOverlayColor,
    required this.textColor,
    required this.otherTileColor,
    required this.otherTextColor,
  });

  final List<TreemapNode> nodes;
  final String? selectedPath;
  final String? hoveredPath;
  final bool isDark;
  final Color borderColor;
  final Color selectionBorderColor;
  final Color hoverOverlayColor;
  final Color textColor;
  final Color otherTileColor;
  final Color otherTextColor;

  @override
  void paint(Canvas canvas, Size size) {
    final fillPaint = Paint()..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..color = borderColor
      ..strokeWidth = 1.5;
    final selectedPaint = Paint()
      ..style = PaintingStyle.stroke
      ..color = selectionBorderColor
      ..strokeWidth = 2.5;
    final hoverPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = hoverOverlayColor;

    TreemapNode? selectedNode;

    for (final node in nodes) {
      if (node.width <= 0.5 || node.height <= 0.5) {
        continue;
      }
      final rect = Rect.fromLTWH(node.x, node.y, node.width, node.height);
      final baseColor = node.isAggregatedOther
          ? otherTileColor
          : StorageCategoryOverviewBar.colorForCategory(node.category, isDark);
      fillPaint.color = node.entry?.isFolder == true
          ? baseColor
          : baseColor.withValues(alpha: 0.82);
      canvas.drawRect(rect, fillPaint);

      final isHovered =
          hoveredPath != null &&
          ((node.entry?.path == hoveredPath) ||
              (node.isAggregatedOther && node.label == hoveredPath));
      if (isHovered) {
        canvas.drawRect(rect, hoverPaint);
      }

      canvas.drawRect(rect, borderPaint);

      if (selectedPath != null && node.entry?.path == selectedPath) {
        selectedNode = node;
      }

      if (node.width >= 56 && node.height >= 26) {
        _paintLabel(
          canvas,
          rect,
          node,
          node.isAggregatedOther ? otherTextColor : textColor,
        );
      }
    }

    if (selectedNode != null) {
      final rect = Rect.fromLTWH(
        selectedNode.x + 1,
        selectedNode.y + 1,
        math.max(0, selectedNode.width - 2),
        math.max(0, selectedNode.height - 2),
      );
      canvas.drawRect(rect, selectedPaint);
    }
  }

  void _paintLabel(
    Canvas canvas,
    Rect rect,
    TreemapNode node,
    Color color,
  ) {
    final maxWidth = rect.width - 10;
    if (maxWidth <= 8) {
      return;
    }
    final sizeText = ByteFormatter.format(node.sizeBytes);
    final showTwoLines = rect.height >= 40;
    final labelText = showTwoLines
        ? '${node.label}\n$sizeText'
        : node.label;

    final tp = TextPainter(
      text: TextSpan(
        text: labelText,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          height: 1.25,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: showTwoLines ? 2 : 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);

    canvas.save();
    canvas.clipRect(rect.deflate(2));
    tp.paint(canvas, Offset(rect.left + 5, rect.top + 4));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TreemapPainter oldDelegate) {
    return oldDelegate.nodes != nodes ||
        oldDelegate.selectedPath != selectedPath ||
        oldDelegate.hoveredPath != hoveredPath ||
        oldDelegate.isDark != isDark;
  }
}
