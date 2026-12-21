import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// Displays live installation/cleanup progress, readable logs, and retry
/// controls when an operation fails or is interrupted.
class UpdateInstallProgressCard extends StatefulWidget {
  /// Creates an [UpdateInstallProgressCard].
  const UpdateInstallProgressCard({
    required this.isRunning,
    required this.progress,
    required this.logs,
    this.installResult,
    this.cleanupResult,
    this.canRetry = false,
    this.onRetry,
    super.key,
  });

  /// Whether an installation or cleanup task is currently active.
  final bool isRunning;

  /// Latest progress snapshot, if any.
  final UpdateInstallProgress? progress;

  /// Streamed readable log lines.
  final List<String> logs;

  /// Most recent update installation result, if any.
  final UpdateInstallResult? installResult;

  /// Most recent post-update cleanup result, if any.
  final PostUpdateCleanupResult? cleanupResult;

  /// Whether a Retry button should be shown for a failed/cancelled install.
  final bool canRetry;

  /// Called when the user clicks Retry.
  final VoidCallback? onRetry;

  @override
  State<UpdateInstallProgressCard> createState() =>
      _UpdateInstallProgressCardState();
}

class _UpdateInstallProgressCardState extends State<UpdateInstallProgressCard> {
  bool _showLogs = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final progress = widget.progress;
    final installResult = widget.installResult;
    final cleanupResult = widget.cleanupResult;

    final errorMessage =
        installResult?.errorMessage ?? cleanupResult?.errorMessage;
    final isFailure =
        (installResult != null && !installResult.isSuccess) ||
            (cleanupResult != null && !cleanupResult.isSuccess);
    final isSuccess =
        !widget.isRunning &&
        ((installResult != null && installResult.isSuccess) ||
            (cleanupResult != null && cleanupResult.isSuccess));

    final statusIcon = widget.isRunning
        ? Icons.downloading_outlined
        : isFailure
            ? Icons.warning_amber_rounded
            : Icons.check_circle_outline;
    final statusColor = widget.isRunning
        ? colorScheme.primary
        : isFailure
            ? colorScheme.error
            : colorScheme.primary;

    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(statusIcon, color: statusColor, size: 20),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  progress?.stepLabel ??
                      (isSuccess ? 'Operation completed.' : 'Status'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: isFailure ? colorScheme.error : colorScheme.onSurface,
                  ),
                ),
              ),
              if (widget.canRetry && widget.onRetry != null) ...[
                const SizedBox(width: AppSpacing.sm),
                FilledButton.icon(
                  onPressed: widget.onRetry,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Retry'),
                ),
              ],
              if (widget.logs.isNotEmpty) ...[
                const SizedBox(width: AppSpacing.sm),
                TextButton.icon(
                  onPressed: () => setState(() => _showLogs = !_showLogs),
                  icon: Icon(
                    _showLogs ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                  ),
                  label: Text(_showLogs ? 'Hide logs' : 'Show logs'),
                ),
              ],
            ],
          ),
          if (widget.isRunning) ...[
            const SizedBox(height: AppSpacing.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: progress?.phase == UpdateInstallPhase.authenticating
                    ? null
                    : progress?.fraction,
                minHeight: 6,
              ),
            ),
          ],
          if (errorMessage != null && errorMessage.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.sm + 2),
              decoration: BoxDecoration(
                color: colorScheme.errorContainer.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
              ),
              child: Text(
                errorMessage,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
          if (_showLogs && widget.logs.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 160),
              padding: const EdgeInsets.all(AppSpacing.sm + 2),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: SingleChildScrollView(
                reverse: true,
                child: SelectableText(
                  widget.logs.join('\n'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
