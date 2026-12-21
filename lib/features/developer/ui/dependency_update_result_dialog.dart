import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/features/developer/domain/dependency_models.dart';

/// Dialog displaying the branch, test result, and `git diff` of a dependency
/// update, with a one-click Revert action.
class DependencyUpdateResultDialog extends StatelessWidget {
  /// Creates a [DependencyUpdateResultDialog].
  const DependencyUpdateResultDialog({
    required this.result,
    required this.onRevert,
    this.isReverting = false,
    super.key,
  });

  /// Outcome of the dependency update attempt.
  final DependencyUpdateResult result;

  /// Callback invoked when the user clicks Revert.
  final VoidCallback onRevert;

  /// Whether a revert operation is currently in progress.
  final bool isReverting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            result.refusalReason != null
                ? Icons.block_outlined
                : result.succeeded
                    ? Icons.check_circle_outline
                    : Icons.error_outline,
            color: result.refusalReason != null || !result.succeeded
                ? colorScheme.error
                : colorScheme.primary,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              result.reverted
                  ? 'Reverted ${result.packageName}'
                  : 'Update ${result.packageName}',
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 680,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (result.refusalReason != null) ...[
                _InfoBanner(
                  color: colorScheme.errorContainer,
                  textColor: colorScheme.onErrorContainer,
                  text: result.refusalReason!,
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              if (result.errorMessage != null &&
                  result.refusalReason == null) ...[
                _InfoBanner(
                  color: colorScheme.errorContainer,
                  textColor: colorScheme.onErrorContainer,
                  text: result.errorMessage!,
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              if (result.branchName != null) ...[
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: [
                    Chip(
                      avatar: const Icon(Icons.call_split, size: 16),
                      label: Text('Branch: ${result.branchName}'),
                    ),
                    if (result.previousBranch != null)
                      Chip(
                        label: Text('From: ${result.previousBranch}'),
                      ),
                    if (result.testsPassed != null)
                      Chip(
                        avatar: Icon(
                          result.testsPassed!
                              ? Icons.verified_outlined
                              : Icons.warning_amber_outlined,
                          size: 16,
                          color: result.testsPassed!
                              ? colorScheme.primary
                              : colorScheme.error,
                        ),
                        label: Text(
                          result.testsPassed!
                              ? 'Tests Passed'
                              : 'Tests Failed',
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              if (result.updateCommand != null) ...[
                Text(
                  'Command: ${result.updateCommand}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
              if (result.testCommand != null) ...[
                Text(
                  'Tests: ${result.testCommand}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              if (result.gitDiff.trim().isNotEmpty) ...[
                Text('Git Diff', style: theme.textTheme.titleSmall),
                const SizedBox(height: AppSpacing.xs),
                _MonospaceBox(text: result.gitDiff),
                const SizedBox(height: AppSpacing.md),
              ],
              if (result.testOutput.trim().isNotEmpty) ...[
                Text('Test Output', style: theme.textTheme.titleSmall),
                const SizedBox(height: AppSpacing.xs),
                _MonospaceBox(text: result.testOutput),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (result.branchName != null && !result.reverted)
          OutlinedButton.icon(
            onPressed: isReverting ? null : onRevert,
            icon: const Icon(Icons.undo, size: 18),
            label: Text(isReverting ? 'Reverting...' : 'Revert Update'),
          ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({
    required this.color,
    required this.textColor,
    required this.text,
  });

  final Color color;
  final Color textColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(text, style: TextStyle(color: textColor)),
    );
  }
}

class _MonospaceBox extends StatelessWidget {
  const _MonospaceBox({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 200),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: SingleChildScrollView(
        child: SelectableText(
          text,
          style: theme.textTheme.bodySmall?.copyWith(
            fontFamily: 'monospace',
          ),
        ),
      ),
    );
  }
}
