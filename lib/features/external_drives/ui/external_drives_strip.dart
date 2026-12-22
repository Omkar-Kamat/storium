import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/external_drive_models.dart';

/// Compact strip displaying connected external drives and disconnect warnings.
class ExternalDrivesStrip extends StatelessWidget {
  /// Creates an [ExternalDrivesStrip].
  const ExternalDrivesStrip({
    required this.drives,
    required this.activeDrive,
    required this.disconnectedWarning,
    required this.onAnalyseDrive,
    required this.onOrganiseDrive,
    required this.onReturnHome,
    required this.onRefresh,
    super.key,
  });

  /// Currently connected external drives.
  final List<ExternalDrive> drives;

  /// Active drive being viewed, if any.
  final ExternalDrive? activeDrive;

  /// Warning shown when the active drive disconnects mid-operation.
  final String? disconnectedWarning;

  /// Called when the user clicks **Analyse** on a drive.
  final ValueChanged<ExternalDrive> onAnalyseDrive;

  /// Called when the user clicks **Organise** on a drive.
  final ValueChanged<ExternalDrive> onOrganiseDrive;

  /// Called when the user switches back from an external drive to Home.
  final VoidCallback onReturnHome;

  /// Called when the user clicks **Refresh drives**.
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    if (drives.isEmpty && activeDrive == null && disconnectedWarning == null) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (disconnectedWarning != null)
            Container(
              margin: const EdgeInsets.only(bottom: AppSpacing.sm),
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: colors.errorContainer,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: colors.error.withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Icon(Icons.usb_off_rounded, color: colors.onErrorContainer),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      disconnectedWarning!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onErrorContainer,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  FilledButton.tonal(
                    onPressed: onReturnHome,
                    child: const Text('Return to Home'),
                  ),
                ],
              ),
            ),
          if (drives.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: colors.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.usb_rounded,
                        size: 18,
                        color: colors.primary,
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        'External drives (${drives.length})',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      if (activeDrive != null)
                        TextButton.icon(
                          onPressed: onReturnHome,
                          icon: const Icon(Icons.home_outlined, size: 16),
                          label: const Text('Back to Home'),
                        ),
                      IconButton(
                        tooltip: 'Refresh external drives',
                        onPressed: onRefresh,
                        icon: const Icon(Icons.refresh, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: drives
                        .map(
                          (drive) => _DriveTile(
                            drive: drive,
                            isActive: activeDrive?.mountPath == drive.mountPath,
                            onAnalyse: () => onAnalyseDrive(drive),
                            onOrganise: () => onOrganiseDrive(drive),
                          ),
                        )
                        .toList(growable: false),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _DriveTile extends StatelessWidget {
  const _DriveTile({
    required this.drive,
    required this.isActive,
    required this.onAnalyse,
    required this.onOrganise,
  });

  final ExternalDrive drive;
  final bool isActive;
  final VoidCallback onAnalyse;
  final VoidCallback onOrganise;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasSizes = drive.totalBytes > 0;
    final spaceSummary = hasSizes
        ? '${ByteFormatter.format(drive.freeBytes)} free of '
            '${ByteFormatter.format(drive.totalBytes)}'
        : drive.mountPath;

    return Container(
      width: 340,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: isActive
            ? colors.primaryContainer.withValues(alpha: 0.45)
            : colors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isActive
              ? colors.primary
              : colors.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.sd_storage_outlined,
                size: 18,
                color: isActive ? colors.primary : colors.onSurfaceVariant,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  drive.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (drive.isReadOnly)
                const Padding(
                  padding: EdgeInsets.only(left: AppSpacing.xs),
                  child: Chip(
                    label: Text('Read-only'),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '$spaceSummary · ${drive.fileSystemType.toUpperCase()}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          if (hasSizes) ...<Widget>[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: drive.usedFraction,
                minHeight: 5,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: onAnalyse,
                icon: const Icon(Icons.analytics_outlined, size: 16),
                label: const Text('Analyse'),
              ),
              FilledButton.tonalIcon(
                onPressed: drive.isReadOnly ? null : onOrganise,
                icon: const Icon(Icons.inbox_outlined, size: 16),
                label: const Text('Organise'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
