import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// Displays package manager availability (APT, Snap, Flatpak) and reboot notices.
class SourceStatusBanner extends StatelessWidget {
  /// Creates a [SourceStatusBanner].
  const SourceStatusBanner({
    required this.snapshot,
    super.key,
  });

  /// Snapshot containing per-source statuses and reboot flag.
  final UpdateCheckSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (snapshot.systemRebootRequired) ...[
          AppCard(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm + 2,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.restart_alt_rounded,
                  color: colorScheme.error,
                  size: 20,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'A system restart is already pending from a previous update.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.error,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: snapshot.sourceStatuses
              .map((status) => _SourceChip(status: status))
              .toList(growable: false),
        ),
      ],
    );
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({required this.status});

  final SourceCheckStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final label = switch (status.source) {
      UpdateSource.system => 'System (APT)',
      UpdateSource.snap => 'Snap',
      UpdateSource.flatpak => 'Flatpak',
    };

    final (icon, detail, tint) = switch (status.status) {
      PackageManagerStatus.available => (
          Icons.check_circle_outline,
          '${status.updateCount} pending',
          colorScheme.primary,
        ),
      PackageManagerStatus.missing => (
          Icons.remove_circle_outline,
          'Not installed',
          colorScheme.onSurfaceVariant,
        ),
      PackageManagerStatus.error => (
          Icons.error_outline,
          status.message ?? 'Check failed',
          colorScheme.error,
        ),
    };

    return Tooltip(
      message: status.message ?? '$label: $detail',
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm + 4,
          vertical: AppSpacing.xs + 2,
        ),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: tint),
            const SizedBox(width: AppSpacing.xs + 2),
            Text(
              '$label · $detail',
              style: theme.textTheme.labelMedium?.copyWith(
                color: colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
