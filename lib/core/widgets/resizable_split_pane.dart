import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';

/// Resizable horizontal split pane for desktop master-detail and inspector
/// layouts.
///
/// Enforces [minPrimaryWidth] and [minSecondaryWidth] so neither pane can
/// overflow or collapse unintentionally. Double-clicking the divider resets
/// the secondary pane ratio to [defaultRatio].
class ResizableSplitPane extends StatefulWidget {
  /// Creates a [ResizableSplitPane].
  const ResizableSplitPane({
    required this.primary,
    required this.secondary,
    this.showSecondary = true,
    this.initialRatio = 0.30,
    this.defaultRatio = 0.30,
    this.minPrimaryWidth = 360,
    this.minSecondaryWidth = 240,
    this.onRatioChanged,
    this.onRatioChangeEnd,
    super.key,
  });

  /// Main left-hand workspace pane.
  final Widget primary;

  /// Secondary right-hand detail or inspector pane.
  final Widget secondary;

  /// Whether [secondary] is currently visible.
  final bool showSecondary;

  /// Initial fraction (`0.15` to `0.65`) of total width given to [secondary].
  final double initialRatio;

  /// Default fraction restored when double-clicking the divider.
  final double defaultRatio;

  /// Minimum width in logical pixels for [primary].
  final double minPrimaryWidth;

  /// Minimum width in logical pixels for [secondary].
  final double minSecondaryWidth;

  /// Called continuously while the user drags the divider.
  final ValueChanged<double>? onRatioChanged;

  /// Called when the user finishes dragging or resets the divider.
  final ValueChanged<double>? onRatioChangeEnd;

  @override
  State<ResizableSplitPane> createState() => _ResizableSplitPaneState();
}

class _ResizableSplitPaneState extends State<ResizableSplitPane> {
  late double _ratio;
  bool _hovered = false;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _ratio = widget.initialRatio.clamp(0.15, 0.70);
  }

  @override
  void didUpdateWidget(covariant ResizableSplitPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialRatio != widget.initialRatio && !_dragging) {
      _ratio = widget.initialRatio.clamp(0.15, 0.70);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.showSecondary) {
      return widget.primary;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        if (!totalWidth.isFinite ||
            totalWidth <
                widget.minPrimaryWidth +
                    widget.minSecondaryWidth +
                    AppSpacing.dividerHitWidth) {
          return widget.primary;
        }

        final available = totalWidth - AppSpacing.dividerHitWidth;
        final minSecRatio = (widget.minSecondaryWidth / available).clamp(
          0.15,
          0.70,
        );
        final maxSecRatio = ((available - widget.minPrimaryWidth) / available)
            .clamp(minSecRatio, 0.75);
        final effectiveRatio = _ratio.clamp(minSecRatio, maxSecRatio);
        final secondaryWidth = available * effectiveRatio;

        final colorScheme = Theme.of(context).colorScheme;
        final dividerColor = _dragging
            ? colorScheme.primary
            : _hovered
                ? colorScheme.primary.withValues(alpha: 0.6)
                : colorScheme.outlineVariant;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: widget.primary),
            Semantics(
              label: 'Resize detail panel',
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                onEnter: (_) => setState(() => _hovered = true),
                onExit: (_) => setState(() => _hovered = false),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onDoubleTap: () {
                    final reset = widget.defaultRatio.clamp(
                      minSecRatio,
                      maxSecRatio,
                    );
                    setState(() => _ratio = reset);
                    widget.onRatioChanged?.call(reset);
                    widget.onRatioChangeEnd?.call(reset);
                  },
                  onHorizontalDragStart: (_) {
                    setState(() => _dragging = true);
                  },
                  onHorizontalDragUpdate: (details) {
                    final nextWidth = (secondaryWidth - details.delta.dx)
                        .clamp(
                          widget.minSecondaryWidth,
                          available - widget.minPrimaryWidth,
                        );
                    final nextRatio = (nextWidth / available).clamp(
                      minSecRatio,
                      maxSecRatio,
                    );
                    setState(() => _ratio = nextRatio);
                    widget.onRatioChanged?.call(nextRatio);
                  },
                  onHorizontalDragEnd: (_) {
                    setState(() => _dragging = false);
                    widget.onRatioChangeEnd?.call(_ratio);
                  },
                  child: SizedBox(
                    width: AppSpacing.dividerHitWidth,
                    child: Center(
                      child: AnimatedContainer(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : AppSpacing.animDuration,
                        width: _dragging || _hovered ? 3 : 1,
                        decoration: BoxDecoration(
                          color: dividerColor,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(width: secondaryWidth, child: widget.secondary),
          ],
        );
      },
    );
  }
}
