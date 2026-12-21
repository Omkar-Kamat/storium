import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';

import '../domain/storage_category.dart';
import '../domain/storage_scan_models.dart';

/// Donut chart and category legend showing storage usage across all 7 categories.
class CategoryBreakdownChart extends StatelessWidget {
  /// Creates a [CategoryBreakdownChart].
  const CategoryBreakdownChart({
    required this.categories,
    required this.totalScannedBytes,
    super.key,
  });

  /// Usage breakdown for each [StorageCategory].
  final List<CategoryUsage> categories;

  /// Sum of bytes across all [categories].
  final int totalScannedBytes;

  static Color _colorForCategory(StorageCategory category, bool isDark) {
    return switch (category) {
      StorageCategory.images =>
        isDark ? const Color(0xFF4299E1) : const Color(0xFF2B6CB0),
      StorageCategory.videos =>
        isDark ? const Color(0xFF805AD5) : const Color(0xFF6B46C1),
      StorageCategory.audio =>
        isDark ? const Color(0xFF38B2AC) : const Color(0xFF2C7A7B),
      StorageCategory.documents =>
        isDark ? const Color(0xFF48BB78) : const Color(0xFF2F855A),
      StorageCategory.archives =>
        isDark ? const Color(0xFFED8936) : const Color(0xFFC05621),
      StorageCategory.appsAndCaches =>
        isDark ? const Color(0xFFF56565) : const Color(0xFFC53030),
      StorageCategory.other =>
        isDark ? const Color(0xFF718096) : const Color(0xFF64748B),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final sorted = List<CategoryUsage>.from(categories)
      ..sort((a, b) => b.bytes.compareTo(a.bytes));

    final slices = sorted
        .map(
          (usage) => _ChartSlice(
            usage: usage,
            color: _colorForCategory(usage.category, isDark),
          ),
        )
        .toList(growable: false);

    return Row(
      children: [
        SizedBox(
          width: 180,
          height: 180,
          child: CustomPaint(
            painter: _DonutChartPainter(
              slices: slices,
              totalBytes: totalScannedBytes,
              trackColor: theme.colorScheme.secondaryContainer,
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    ByteFormatter.format(totalScannedBytes),
                    style: theme.textTheme.titleLarge,
                  ),
                  Text(
                    'Scanned',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.xl),
        Expanded(
          child: Column(
            children: [
              for (var i = 0; i < slices.length; i++) ...[
                _CategoryLegendRow(
                  slice: slices[i],
                  totalBytes: totalScannedBytes,
                ),
                if (i < slices.length - 1) const SizedBox(height: AppSpacing.sm),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ChartSlice {
  const _ChartSlice({
    required this.usage,
    required this.color,
  });

  final CategoryUsage usage;
  final Color color;
}

class _CategoryLegendRow extends StatelessWidget {
  const _CategoryLegendRow({
    required this.slice,
    required this.totalBytes,
  });

  final _ChartSlice slice;
  final int totalBytes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final percent = totalBytes > 0
        ? (slice.usage.bytes / totalBytes * 100).toStringAsFixed(1)
        : '0.0';

    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: slice.color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            slice.usage.category.label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurface,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Text(
          '${slice.usage.fileCount} files',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(width: AppSpacing.md),
        SizedBox(
          width: 76,
          child: Text(
            ByteFormatter.format(slice.usage.bytes),
            textAlign: TextAlign.right,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurface,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        SizedBox(
          width: 48,
          child: Text(
            '$percent%',
            textAlign: TextAlign.right,
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

class _DonutChartPainter extends CustomPainter {
  const _DonutChartPainter({
    required this.slices,
    required this.totalBytes,
    required this.trackColor,
  });

  final List<_ChartSlice> slices;
  final int totalBytes;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 22.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    canvas.drawCircle(center, radius, trackPaint);

    if (totalBytes <= 0) {
      return;
    }

    var startAngle = -math.pi / 2;
    const gapAngle = 0.025;

    final nonZeroSlices =
        slices.where((slice) => slice.usage.bytes > 0).toList(growable: false);
    final totalGap = nonZeroSlices.length > 1 ? gapAngle * nonZeroSlices.length : 0.0;
    final availableSweep = (math.pi * 2) - totalGap;

    for (final slice in nonZeroSlices) {
      final sweep = (slice.usage.bytes / totalBytes) * availableSweep;
      final paint = Paint()
        ..color = slice.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.butt;

      canvas.drawArc(rect, startAngle, sweep, false, paint);
      startAngle += sweep + (nonZeroSlices.length > 1 ? gapAngle : 0.0);
    }
  }

  @override
  bool shouldRepaint(covariant _DonutChartPainter oldDelegate) {
    return oldDelegate.totalBytes != totalBytes ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.slices != slices;
  }
}
