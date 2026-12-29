import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/primary_button.dart';

/// A calm centered placeholder for screens or sections with no items, loading,
/// disconnected, or error states.
class EmptyState extends StatelessWidget {
  /// Creates an [EmptyState].
  const EmptyState({
    required this.icon,
    required this.title,
    required this.description,
    this.actionLabel,
    this.onAction,
    this.isLoading = false,
    this.isError = false,
    super.key,
  });

  /// Creates a calm loading state with a labelled progress indicator.
  const EmptyState.loading({
    required this.title,
    required this.description,
    this.icon = Icons.sync,
    this.actionLabel,
    this.onAction,
    super.key,
  }) : isLoading = true,
       isError = false;

  /// Creates a plain-language error state with an optional retry action.
  const EmptyState.error({
    required this.title,
    required this.description,
    this.icon = Icons.error_outline,
    this.actionLabel = 'Try again',
    this.onAction,
    super.key,
  }) : isLoading = false,
       isError = true;

  /// Creates a disconnected/unavailable state with optional reconnect action.
  const EmptyState.disconnected({
    required this.title,
    required this.description,
    this.icon = Icons.link_off_outlined,
    this.actionLabel,
    this.onAction,
    super.key,
  }) : isLoading = false,
       isError = false;

  /// Icon displayed inside a soft rounded badge above [title].
  final IconData icon;

  /// Concise heading explaining the state.
  final String title;

  /// Calm, helpful explanation or next-step guidance.
  final String description;

  /// Optional label for a primary call-to-action button.
  final String? actionLabel;

  /// Callback invoked when the optional action button is pressed.
  final VoidCallback? onAction;

  /// Whether to render a progress indicator instead of [icon].
  final bool isLoading;

  /// Whether to style the badge as an error state.
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final badgeBackground = isError
        ? colorScheme.errorContainer
        : colorScheme.secondaryContainer;
    final badgeForeground = isError
        ? colorScheme.onErrorContainer
        : colorScheme.onSurfaceVariant;

    return Semantics(
      container: true,
      liveRegion: isLoading || isError,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: badgeBackground,
                    borderRadius:
                        BorderRadius.circular(AppSpacing.controlRadius),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.compact),
                    child: isLoading
                        ? SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: colorScheme.primary,
                            ),
                          )
                        : Icon(
                            icon,
                            size: 24,
                            color: badgeForeground,
                          ),
                  ),
                ),
                const SizedBox(height: AppSpacing.compact),
                Text(
                  title,
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  description,
                  style: theme.textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                if (actionLabel != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  PrimaryButton(
                    label: actionLabel!,
                    onPressed: onAction,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
