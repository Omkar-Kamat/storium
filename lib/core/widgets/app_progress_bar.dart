import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';

/// A rounded linear progress bar with optional label and trailing value text.
class AppProgressBar extends StatelessWidget {
  /// Creates an [AppProgressBar].
  const AppProgressBar({
    required this.value,
    this.label,
    this.valueText,
    this.height = 8,
    super.key,
  });

  /// Normalized progress value between `0.0` and `1.0`.
  final double value;

  /// Optional label displayed above the left end of the bar.
  final String? label;

  /// Optional formatted value displayed above the right end of the bar.
  final String? valueText;

  /// Height of the progress track in logical pixels.
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final clamped = value.clamp(0.0, 1.0);
    final hasHeader = label != null || valueText != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasHeader) ...[
          Row(
            children: [
              if (label != null)
                Expanded(
                  child: Text(
                    label!,
                    style: theme.textTheme.labelMedium,
                  ),
                )
              else
                const Spacer(),
              if (valueText != null)
                Text(
                  valueText!,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurface,
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        ClipRRect(
          borderRadius: BorderRadius.circular(height),
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: clamped),
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            builder: (context, animatedValue, _) {
              return LinearProgressIndicator(
                value: animatedValue,
                minHeight: height,
                backgroundColor: colorScheme.secondaryContainer,
                valueColor: AlwaysStoppedAnimation<Color>(colorScheme.primary),
              );
            },
          ),
        ),
      ],
    );
  }
}
