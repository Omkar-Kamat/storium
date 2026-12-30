import 'dart:math' as math;

import '../../dashboard/domain/storage_category.dart';
import 'storage_explorer_models.dart';

/// Positioned rectangle produced by [SquarifiedTreemapLayout] (EXP-01).
class TreemapNode {
  /// Creates a [TreemapNode].
  const TreemapNode({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.label,
    required this.sizeBytes,
    required this.fileCount,
    required this.category,
    required this.fractionOfParent,
    this.entry,
    this.isAggregatedOther = false,
    this.aggregatedCount = 0,
  });

  /// Left coordinate in layout space.
  final double x;

  /// Top coordinate in layout space.
  final double y;

  /// Rectangle width in layout space.
  final double width;

  /// Rectangle height in layout space.
  final double height;

  /// Display label for this tile.
  final String label;

  /// Total byte size represented by this tile.
  final int sizeBytes;

  /// Number of files represented by this tile.
  final int fileCount;

  /// Dominant storage category for color coding.
  final StorageCategory category;

  /// Share of total layout bytes in `[0.0, 1.0]`.
  final double fractionOfParent;

  /// Backing [ExplorerEntry], or `null` when [isAggregatedOther] is `true`.
  final ExplorerEntry? entry;

  /// Whether this tile aggregates smaller tail entries.
  final bool isAggregatedOther;

  /// Number of tail entries aggregated when [isAggregatedOther] is `true`.
  final int aggregatedCount;

  /// Whether `(px, py)` lies inside this rectangle.
  bool containsPoint(double px, double py) {
    return px >= x && px <= x + width && py >= y && py <= y + height;
  }
}

/// Pure-Dart squarified treemap layout engine (EXP-01).
///
/// Sorts positive-size entries descending, caps visible tiles at [maxTiles]
/// with a single aggregated tail tile for any remaining items so dense
/// directories (and 1M-file indexes) render in sub-millisecond time.
abstract final class SquarifiedTreemapLayout {
  /// Default maximum number of individual tiles before tail aggregation.
  static const int defaultMaxTiles = 48;

  /// Computes positioned [TreemapNode]s within a `[width] x [height]` box.
  static List<TreemapNode> compute({
    required List<ExplorerEntry> entries,
    required double width,
    required double height,
    int maxTiles = defaultMaxTiles,
  }) {
    if (width <= 0 || height <= 0 || entries.isEmpty) {
      return const <TreemapNode>[];
    }

    final positive = entries
        .where((e) => e.sizeBytes > 0)
        .toList(growable: true);
    if (positive.isEmpty) {
      return const <TreemapNode>[];
    }

    positive.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));

    final items = <_TreemapInput>[];
    final cap = maxTiles < 2 ? 2 : maxTiles;
    if (positive.length <= cap) {
      for (final e in positive) {
        items.add(
          _TreemapInput(
            label: e.name,
            sizeBytes: e.sizeBytes,
            fileCount: e.fileCount,
            category: e.category,
            entry: e,
          ),
        );
      }
    } else {
      final headCount = cap - 1;
      for (var i = 0; i < headCount; i++) {
        final e = positive[i];
        items.add(
          _TreemapInput(
            label: e.name,
            sizeBytes: e.sizeBytes,
            fileCount: e.fileCount,
            category: e.category,
            entry: e,
          ),
        );
      }
      var otherBytes = 0;
      var otherFiles = 0;
      final tailCount = positive.length - headCount;
      for (var i = headCount; i < positive.length; i++) {
        otherBytes += positive[i].sizeBytes;
        otherFiles += positive[i].fileCount;
      }
      if (otherBytes > 0) {
        items.add(
          _TreemapInput(
            label: 'Other ($tailCount items)',
            sizeBytes: otherBytes,
            fileCount: otherFiles,
            category: StorageCategory.other,
            isAggregatedOther: true,
            aggregatedCount: tailCount,
          ),
        );
      }
    }

    final totalBytes = items.fold<int>(0, (sum, item) => sum + item.sizeBytes);
    if (totalBytes <= 0) {
      return const <TreemapNode>[];
    }

    final totalArea = width * height;
    final scaled = <_ScaledItem>[
      for (final item in items)
        _ScaledItem(
          input: item,
          area: (item.sizeBytes / totalBytes) * totalArea,
        ),
    ];

    final nodes = <TreemapNode>[];
    _squarify(
      remaining: scaled,
      row: <_ScaledItem>[],
      x: 0,
      y: 0,
      w: width,
      h: height,
      totalBytes: totalBytes,
      out: nodes,
    );
    return nodes;
  }

  static void _squarify({
    required List<_ScaledItem> remaining,
    required List<_ScaledItem> row,
    required double x,
    required double y,
    required double w,
    required double h,
    required int totalBytes,
    required List<TreemapNode> out,
  }) {
    var curX = x;
    var curY = y;
    var curW = w;
    var curH = h;
    var idx = 0;
    final currentRow = List<_ScaledItem>.from(row);

    while (idx < remaining.length) {
      final candidate = remaining[idx];
      final shortSide = math.min(curW, curH);
      if (shortSide <= 0) {
        break;
      }

      if (currentRow.isEmpty) {
        currentRow.add(candidate);
        idx++;
        continue;
      }

      final currentWorst = _worstRatio(currentRow, shortSide);
      final nextRow = <_ScaledItem>[...currentRow, candidate];
      final nextWorst = _worstRatio(nextRow, shortSide);

      if (nextWorst <= currentWorst) {
        currentRow.add(candidate);
        idx++;
      } else {
        final rect = _layoutRow(
          row: currentRow,
          x: curX,
          y: curY,
          w: curW,
          h: curH,
          totalBytes: totalBytes,
          out: out,
        );
        curX = rect.x;
        curY = rect.y;
        curW = rect.w;
        curH = rect.h;
        currentRow.clear();
      }
    }

    if (currentRow.isNotEmpty) {
      _layoutRow(
        row: currentRow,
        x: curX,
        y: curY,
        w: curW,
        h: curH,
        totalBytes: totalBytes,
        out: out,
      );
    }
  }

  static double _worstRatio(List<_ScaledItem> row, double shortSide) {
    if (row.isEmpty || shortSide <= 0) {
      return double.infinity;
    }
    var sum = 0.0;
    var minArea = double.infinity;
    var maxArea = 0.0;
    for (final item in row) {
      sum += item.area;
      if (item.area < minArea) minArea = item.area;
      if (item.area > maxArea) maxArea = item.area;
    }
    if (sum <= 0 || minArea <= 0) {
      return double.infinity;
    }
    final s2 = shortSide * shortSide;
    final sum2 = sum * sum;
    return math.max((s2 * maxArea) / sum2, sum2 / (s2 * minArea));
  }

  static _RectBounds _layoutRow({
    required List<_ScaledItem> row,
    required double x,
    required double y,
    required double w,
    required double h,
    required int totalBytes,
    required List<TreemapNode> out,
  }) {
    final sumArea = row.fold<double>(0.0, (s, item) => s + item.area);
    final horizontal = w >= h;

    if (horizontal) {
      final rowWidth = h > 0 ? sumArea / h : 0.0;
      var offsetY = y;
      for (final item in row) {
        final itemHeight = rowWidth > 0 ? item.area / rowWidth : 0.0;
        out.add(
          TreemapNode(
            x: x,
            y: offsetY,
            width: rowWidth,
            height: itemHeight,
            label: item.input.label,
            sizeBytes: item.input.sizeBytes,
            fileCount: item.input.fileCount,
            category: item.input.category,
            fractionOfParent: item.input.sizeBytes / totalBytes,
            entry: item.input.entry,
            isAggregatedOther: item.input.isAggregatedOther,
            aggregatedCount: item.input.aggregatedCount,
          ),
        );
        offsetY += itemHeight;
      }
      return _RectBounds(
        x: x + rowWidth,
        y: y,
        w: math.max(0.0, w - rowWidth),
        h: h,
      );
    } else {
      final rowHeight = w > 0 ? sumArea / w : 0.0;
      var offsetX = x;
      for (final item in row) {
        final itemWidth = rowHeight > 0 ? item.area / rowHeight : 0.0;
        out.add(
          TreemapNode(
            x: offsetX,
            y: y,
            width: itemWidth,
            height: rowHeight,
            label: item.input.label,
            sizeBytes: item.input.sizeBytes,
            fileCount: item.input.fileCount,
            category: item.input.category,
            fractionOfParent: item.input.sizeBytes / totalBytes,
            entry: item.input.entry,
            isAggregatedOther: item.input.isAggregatedOther,
            aggregatedCount: item.input.aggregatedCount,
          ),
        );
        offsetX += itemWidth;
      }
      return _RectBounds(
        x: x,
        y: y + rowHeight,
        w: w,
        h: math.max(0.0, h - rowHeight),
      );
    }
  }
}

class _TreemapInput {
  const _TreemapInput({
    required this.label,
    required this.sizeBytes,
    required this.fileCount,
    required this.category,
    this.entry,
    this.isAggregatedOther = false,
    this.aggregatedCount = 0,
  });

  final String label;
  final int sizeBytes;
  final int fileCount;
  final StorageCategory category;
  final ExplorerEntry? entry;
  final bool isAggregatedOther;
  final int aggregatedCount;
}

class _ScaledItem {
  const _ScaledItem({required this.input, required this.area});

  final _TreemapInput input;
  final double area;
}

class _RectBounds {
  const _RectBounds({
    required this.x,
    required this.y,
    required this.w,
    required this.h,
  });

  final double x;
  final double y;
  final double w;
  final double h;
}
