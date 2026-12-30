import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/external_drive_models.dart';

/// Compact strip displaying connected external drives, offline drive
/// catalogues (`DRV-04`, `DRV-05`), safe eject (`DRV-09`), forget drive
/// (`DRV-10`), and disconnect/mismatch warnings (`DRV-06`).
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
    this.offlineProfiles = const <DriveProfile>[],
    this.statusMessage,
    this.onEjectDrive,
    this.onReconcileDrive,
    this.onEditDriveSettings,
    this.onForgetDrive,
    this.profileForDrive,
    super.key,
  });

  /// Currently connected external drives.
  final List<ExternalDrive> drives;

  /// Active drive being viewed, if any.
  final ExternalDrive? activeDrive;

  /// Warning shown when the active drive disconnects or mismatches.
  final String? disconnectedWarning;

  /// Optional status feedback from eject, reconcile, or forget actions.
  final String? statusMessage;

  /// Offline known drive profiles (`DRV-04`, `DRV-05`).
  final List<DriveProfile> offlineProfiles;

  /// Optional lookup returning the [DriveProfile] for a connected [ExternalDrive].
  final DriveProfile? Function(ExternalDrive drive)? profileForDrive;

  /// Called when the user clicks **Analyse** on a drive.
  final ValueChanged<ExternalDrive> onAnalyseDrive;

  /// Called when the user clicks **Organise** on a drive.
  final ValueChanged<ExternalDrive> onOrganiseDrive;

  /// Called when the user switches back from an external drive to Home.
  final VoidCallback onReturnHome;

  /// Called when the user clicks **Refresh drives**.
  final VoidCallback onRefresh;

  /// Called when the user clicks **Safe eject** on a connected drive (`DRV-09`).
  final ValueChanged<ExternalDrive>? onEjectDrive;

  /// Called when the user clicks **Reconcile** on a connected drive (`DRV-08`).
  final ValueChanged<ExternalDrive>? onReconcileDrive;

  /// Called when the user clicks **Scan settings** on a drive (`DRV-02`).
  final ValueChanged<DriveProfile>? onEditDriveSettings;

  /// Called when the user confirms **Forget drive** (`DRV-10`).
  final ValueChanged<DriveProfile>? onForgetDrive;

  @override
  Widget build(BuildContext context) {
    if (drives.isEmpty &&
        offlineProfiles.isEmpty &&
        activeDrive == null &&
        disconnectedWarning == null) {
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
          if (statusMessage != null)
            Container(
              margin: const EdgeInsets.only(bottom: AppSpacing.sm),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                statusMessage!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSecondaryContainer,
                ),
              ),
            ),
          if (drives.isNotEmpty || offlineProfiles.isNotEmpty)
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
                        drives.isNotEmpty
                            ? 'External drives (${drives.length})'
                            : 'Offline drives (${offlineProfiles.length})',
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
                  if (drives.isNotEmpty) ...<Widget>[
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: drives
                          .map(
                            (drive) => _DriveTile(
                              drive: drive,
                              profile: profileForDrive?.call(drive),
                              isActive:
                                  activeDrive?.mountPath == drive.mountPath,
                              onAnalyse: () => onAnalyseDrive(drive),
                              onOrganise: () => onOrganiseDrive(drive),
                              onEject: onEjectDrive == null
                                  ? null
                                  : () => onEjectDrive!(drive),
                              onReconcile: onReconcileDrive == null
                                  ? null
                                  : () => onReconcileDrive!(drive),
                              onEditSettings: onEditDriveSettings,
                            ),
                          )
                          .toList(growable: false),
                    ),
                  ],
                  if (offlineProfiles.isNotEmpty) ...<Widget>[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'Offline catalogues (searchable in Cmd+K · never deleted automatically)',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: offlineProfiles
                          .map(
                            (profile) => _OfflineDriveTile(
                              profile: profile,
                              onEditSettings: onEditDriveSettings == null
                                  ? null
                                  : () => onEditDriveSettings!(profile),
                              onForget: onForgetDrive == null
                                  ? null
                                  : () => onForgetDrive!(profile),
                            ),
                          )
                          .toList(growable: false),
                    ),
                  ],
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
    this.profile,
    this.onEject,
    this.onReconcile,
    this.onEditSettings,
  });

  final ExternalDrive drive;
  final DriveProfile? profile;
  final bool isActive;
  final VoidCallback onAnalyse;
  final VoidCallback onOrganise;
  final VoidCallback? onEject;
  final VoidCallback? onReconcile;
  final ValueChanged<DriveProfile>? onEditSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasSizes = drive.totalBytes > 0;
    final spaceSummary = hasSizes
        ? '${ByteFormatter.format(drive.freeBytes)} free of '
            '${ByteFormatter.format(drive.totalBytes)}'
        : drive.mountPath;
    final caps = drive.effectiveCapabilities;

    return Container(
      width: 360,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: isActive
            ? colors.primaryContainer.withValues(alpha: 0.45)
            : colors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: drive.hasIdentityMismatch
              ? colors.error
              : (isActive
                    ? colors.primary
                    : colors.outlineVariant.withValues(alpha: 0.6)),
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
                color: drive.hasIdentityMismatch
                    ? colors.error
                    : (isActive ? colors.primary : colors.onSurfaceVariant),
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
              if (drive.hasIdentityMismatch)
                Padding(
                  padding: const EdgeInsets.only(left: AppSpacing.xs),
                  child: Chip(
                    backgroundColor: colors.errorContainer,
                    label: Text(
                      'Identity mismatch',
                      style: TextStyle(color: colors.onErrorContainer),
                    ),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '$spaceSummary · ${drive.fileSystemType.toUpperCase()}'
            '${caps.maxFileSizeBytes != null ? ' · 4 GB max file' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          if (drive.hasIdentityCollision)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Duplicate drive identifier detected — separated safely.',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.tertiary,
                ),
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
                onPressed: drive.isModificationBlocked ? null : onOrganise,
                icon: const Icon(Icons.inbox_outlined, size: 16),
                label: const Text('Organise'),
              ),
              if (onEject != null)
                IconButton(
                  tooltip: 'Safe eject ${drive.label}',
                  onPressed: onEject,
                  icon: const Icon(Icons.eject_rounded, size: 18),
                ),
              if (onReconcile != null)
                IconButton(
                  tooltip: 'Reconcile index',
                  onPressed: drive.hasIdentityMismatch ? null : onReconcile,
                  icon: const Icon(Icons.sync_rounded, size: 18),
                ),
              if (onEditSettings != null && profile != null)
                IconButton(
                  tooltip: 'Drive scan settings',
                  onPressed: () => onEditSettings!(profile!),
                  icon: const Icon(Icons.tune_rounded, size: 18),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OfflineDriveTile extends StatelessWidget {
  const _OfflineDriveTile({
    required this.profile,
    this.onEditSettings,
    this.onForget,
  });

  final DriveProfile profile;
  final VoidCallback? onEditSettings;
  final VoidCallback? onForget;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final catalogSummary = profile.indexedEntryCount > 0
        ? '${profile.indexedEntryCount} items · '
            '${ByteFormatter.format(profile.indexedBytes)}'
        : 'No cached items yet';

    return Container(
      width: 340,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.usb_off_outlined,
            size: 18,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        profile.displayName.isEmpty
                            ? (profile.lastMountPath ?? profile.volumeKey)
                            : profile.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    const Chip(
                      label: Text('Offline'),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ],
                ),
                Text(
                  '$catalogSummary · ${profile.filesystemType.toUpperCase()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (onEditSettings != null)
            IconButton(
              tooltip: 'Drive scan settings',
              onPressed: onEditSettings,
              icon: const Icon(Icons.tune_rounded, size: 18),
            ),
          if (onForget != null)
            IconButton(
              tooltip: 'Forget drive',
              onPressed: onForget,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
            ),
        ],
      ),
    );
  }
}
