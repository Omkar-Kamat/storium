import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_destination.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';

/// Persistent desktop side navigation for switching between V1 destinations.
class AppSidebar extends StatelessWidget {
  /// Creates an [AppSidebar].
  const AppSidebar({
    required this.selectedDestination,
    required this.onDestinationSelected,
    super.key,
  });

  /// Currently active destination.
  final AppDestination selectedDestination;

  /// Callback invoked when the user selects a destination.
  final ValueChanged<AppDestination> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    return _SidebarContainer(
      primaryList: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        itemCount: AppDestination.values.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.xs),
        itemBuilder: (context, index) {
          final destination = AppDestination.values[index];
          return _SidebarItem(
            label: destination.label,
            icon: destination.icon,
            selectedIcon: destination.selectedIcon,
            shortcutHint: 'Alt+${index + 1}',
            isSelected: destination == selectedDestination,
            onTap: () => onDestinationSelected(destination),
          );
        },
      ),
    );
  }
}

/// Persistent desktop side navigation for the Version 2 shell.
///
/// Displays the four primary destinations (`Home`, `Storage`, `Organise`,
/// `Maintain`) in the main list and pins `Activity` and `Settings` (plus
/// optional `Labs` when enabled) to the footer.
class V2Sidebar extends StatelessWidget {
  /// Creates a [V2Sidebar].
  const V2Sidebar({
    required this.selectedDestination,
    required this.onDestinationSelected,
    this.showLabs = false,
    super.key,
  });

  /// Currently active V2 destination.
  final V2Destination selectedDestination;

  /// Callback invoked when the user selects a destination.
  final ValueChanged<V2Destination> onDestinationSelected;

  /// Whether the hidden `Labs` destination is pinned to the footer.
  final bool showLabs;

  @override
  Widget build(BuildContext context) {
    final primary = V2Destination.primaryValues;
    final footer = <V2Destination>[
      ...V2Destination.footerValues,
      if (showLabs) V2Destination.labs,
    ];

    return _SidebarContainer(
      primaryList: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        itemCount: primary.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.xs),
        itemBuilder: (context, index) {
          final destination = primary[index];
          return _SidebarItem(
            label: destination.label,
            icon: destination.icon,
            selectedIcon: destination.selectedIcon,
            shortcutHint: 'Alt+${index + 1}',
            isSelected: destination == selectedDestination,
            onTap: () => onDestinationSelected(destination),
          );
        },
      ),
      footerSection: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < footer.length; i++) ...[
              if (i > 0) const SizedBox(height: AppSpacing.xs),
              _SidebarItem(
                label: footer[i].label,
                icon: footer[i].icon,
                selectedIcon: footer[i].selectedIcon,
                shortcutHint: 'Alt+${primary.length + i + 1}',
                isSelected: footer[i] == selectedDestination,
                onTap: () => onDestinationSelected(footer[i]),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SidebarContainer extends StatelessWidget {
  const _SidebarContainer({
    required this.primaryList,
    this.footerSection,
  });

  final Widget primaryList;
  final Widget? footerSection;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return SizedBox(
      width: AppSpacing.sidebarWidth,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colorScheme.surface,
          border: Border(
            right: BorderSide(color: colorScheme.outlineVariant),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.md,
              ),
              child: Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colorScheme.primary,
                      borderRadius: BorderRadius.circular(
                        AppSpacing.controlRadius,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      child: Icon(
                        Icons.inventory_2_outlined,
                        size: 20,
                        color: colorScheme.onPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Storium',
                          style: theme.textTheme.titleMedium,
                        ),
                        Text(
                          'Storage Keeper',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            const SizedBox(height: AppSpacing.md),
            Expanded(child: primaryList),
            if (footerSection != null) ...[
              const Divider(height: 1),
              footerSection!,
            ],
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                children: [
                  Icon(
                    Icons.shield_outlined,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'Local-only & recoverable',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.shortcutHint,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String shortcutHint;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Semantics(
      selected: isSelected,
      button: true,
      label: label,
      child: Tooltip(
        message: '$label ($shortcutHint)',
        waitDuration: const Duration(milliseconds: 500),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
            child: AnimatedContainer(
              duration: AppSpacing.animDuration,
              curve: AppSpacing.animCurve,
              decoration: BoxDecoration(
                color: isSelected
                    ? colorScheme.primaryContainer
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.compact,
                vertical: 9,
              ),
              child: Row(
                children: [
                  Icon(
                    isSelected ? selectedIcon : icon,
                    size: 18,
                    color: isSelected
                        ? colorScheme.onPrimaryContainer
                        : colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: AppSpacing.compact),
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: isSelected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: isSelected
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
