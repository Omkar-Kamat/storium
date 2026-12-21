import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// List card for a single [PendingUpdate] with optional selection checkbox.
class UpdateListTile extends StatelessWidget {
  /// Creates an [UpdateListTile].
  const UpdateListTile({
    required this.update,
    this.isSelected = false,
    this.enabled = true,
    this.onToggleSelected,
    super.key,
  });

  /// Pending update to display.
  final PendingUpdate update;

  /// Whether this update is currently selected for installation.
  final bool isSelected;

  /// Whether selection interaction is enabled.
  final bool enabled;

  /// Called when the user toggles selection for this update.
  final VoidCallback? onToggleSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final sizeText = update.sizeBytes != null
        ? ByteFormatter.format(update.sizeBytes!)
        : 'Size unknown';

    final (sourceLabel, sourceIcon) = switch (update.source) {
      UpdateSource.system => ('System', Icons.terminal_outlined),
      UpdateSource.snap => ('Snap', Icons.apps_outlined),
      UpdateSource.flatpak => ('Flatpak', Icons.inventory_2_outlined),
      UpdateSource.developer => ('Dev Toolchain', Icons.code_outlined),
    };

    return AppCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm + 4,
      ),
      child: Row(
        children: [
          if (onToggleSelected != null) ...[
            Checkbox(
              value: isSelected,
              onChanged: enabled ? (_) => onToggleSelected!() : null,
            ),
            const SizedBox(width: AppSpacing.xs),
          ],
          DecoratedBox(
            decoration: BoxDecoration(
              color: update.isSecurity
                  ? colorScheme.errorContainer
                  : colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.sm + 2),
              child: Icon(
                update.isSecurity ? Icons.shield_outlined : sourceIcon,
                size: 20,
                color: update.isSecurity
                    ? colorScheme.onErrorContainer
                    : colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      update.name,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    _Badge(
                      label: sourceLabel,
                      background: colorScheme.surfaceContainerHighest,
                      foreground: colorScheme.onSurfaceVariant,
                    ),
                    if (update.isSecurity)
                      _Badge(
                        label: 'Security',
                        background: colorScheme.errorContainer,
                        foreground: colorScheme.onErrorContainer,
                      ),
                    if (update.requiresRestart)
                      _Badge(
                        label: 'Restart required',
                        background: colorScheme.tertiaryContainer,
                        foreground: colorScheme.onTertiaryContainer,
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '${update.currentVersion}  →  ${update.newVersion}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (update.packageName != update.name ||
                    (update.notes != null && update.notes!.isNotEmpty)) ...[
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (update.packageName != update.name) update.packageName,
                      if (update.notes != null && update.notes!.isNotEmpty)
                        update.notes!,
                    ].join(' · '),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (update.releaseNotes != null ||
                    update.releaseNotesUrl != null ||
                    update.rollbackNote != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  _ToolchainNotesBox(
                    releaseNotes: update.releaseNotes,
                    releaseNotesUrl: update.releaseNotesUrl,
                    rollbackNote: update.rollbackNote,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Text(
            sizeText,
            style: theme.textTheme.labelLarge?.copyWith(
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolchainNotesBox extends StatelessWidget {
  const _ToolchainNotesBox({
    this.releaseNotes,
    this.releaseNotesUrl,
    this.rollbackNote,
  });

  final String? releaseNotes;
  final String? releaseNotesUrl;
  final String? rollbackNote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs + 2,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (releaseNotes != null && releaseNotes!.isNotEmpty)
            Text(
              releaseNotesUrl != null && releaseNotesUrl!.isNotEmpty
                  ? 'Release notes: $releaseNotes ($releaseNotesUrl)'
                  : 'Release notes: $releaseNotes',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          if (rollbackNote != null && rollbackNote!.isNotEmpty) ...[
            if (releaseNotes != null && releaseNotes!.isNotEmpty)
              const SizedBox(height: 2),
            Text(
              rollbackNote!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.primary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: foreground,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}
