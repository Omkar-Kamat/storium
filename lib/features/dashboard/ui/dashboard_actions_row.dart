import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';

/// Three prominent Dashboard action cards: Clean now, Update now, Sort my media.
class DashboardActionsRow extends StatelessWidget {
  /// Creates a [DashboardActionsRow].
  const DashboardActionsRow({
    required this.onCleanNow,
    required this.onUpdateNow,
    required this.onSortMedia,
    super.key,
  });

  /// Invoked when the user taps **Clean now**.
  final VoidCallback onCleanNow;

  /// Invoked when the user taps **Update now**.
  final VoidCallback onUpdateNow;

  /// Invoked when the user taps **Sort my media**.
  final VoidCallback onSortMedia;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _LargeActionTile(
            title: 'Clean now',
            subtitle: 'Review junk, caches & duplicates',
            icon: Icons.cleaning_services_outlined,
            isPrimary: true,
            onTap: onCleanNow,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: _LargeActionTile(
            title: 'Update now',
            subtitle: 'Check system & app updates',
            icon: Icons.system_update_alt_outlined,
            onTap: onUpdateNow,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: _LargeActionTile(
            title: 'Sort my media',
            subtitle: 'Swipe & organize photos & videos',
            icon: Icons.photo_library_outlined,
            onTap: onSortMedia,
          ),
        ),
      ],
    );
  }
}

class _LargeActionTile extends StatelessWidget {
  const _LargeActionTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.isPrimary = false,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final bool isPrimary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final backgroundColor =
        isPrimary ? colorScheme.primaryContainer : colorScheme.surface;
    final borderColor =
        isPrimary ? colorScheme.primary.withValues(alpha: 0.35) : colorScheme.outlineVariant;
    final iconBackground =
        isPrimary ? colorScheme.primary : colorScheme.secondaryContainer;
    final iconColor =
        isPrimary ? colorScheme.onPrimary : colorScheme.primary;

    return Card(
      color: backgroundColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        side: BorderSide(color: borderColor),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconBackground,
                  borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Icon(
                Icons.arrow_forward_rounded,
                size: 18,
                color: colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
