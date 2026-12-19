import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';

/// A rounded primary action button styled with the application's single accent colour.
class PrimaryButton extends StatelessWidget {
  /// Creates a [PrimaryButton].
  const PrimaryButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    super.key,
  });

  /// Text label displayed inside the button.
  final String label;

  /// Callback invoked when the button is pressed; `null` disables the button.
  final VoidCallback? onPressed;

  /// Optional leading icon displayed next to [label].
  final IconData? icon;

  /// Whether to show a compact progress indicator instead of [icon].
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final effectiveOnPressed = isLoading ? null : onPressed;

    if (isLoading) {
      return FilledButton.icon(
        onPressed: effectiveOnPressed,
        icon: SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Theme.of(context).colorScheme.onPrimary,
          ),
        ),
        label: Text(label),
      );
    }

    if (icon != null) {
      return FilledButton.icon(
        onPressed: effectiveOnPressed,
        icon: Icon(icon, size: 18),
        label: Padding(
          padding: const EdgeInsets.only(left: AppSpacing.xs / 2),
          child: Text(label),
        ),
      );
    }

    return FilledButton(
      onPressed: effectiveOnPressed,
      child: Text(label),
    );
  }
}
