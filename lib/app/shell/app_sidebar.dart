import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';

/// Persistent, collapsible desktop side navigation for the Storium shell.
///
/// Displays strictly the six top-level destinations (`Home`, `Storage`,
/// `Organise`, `Maintain` in the primary list; `Activity`, `Settings` pinned
/// to the footer) and supports collapsing to a compact icon rail.
class V2Sidebar extends StatelessWidget {
  /// Creates a [V2Sidebar].
  const V2Sidebar({
    required this.selectedDestination,
    required this.onDestinationSelected,
    this.isCollapsed = false,
    this.onToggleCollapsed,
    this.onOpenSearch,
    super.key,
  });

  /// Currently active destination.
  final V2Destination selectedDestination;

  /// Callback invoked when the user selects a destination.
  final ValueChanged<V2Destination> onDestinationSelected;

  /// Whether the sidebar is collapsed to compact icon-rail mode.
  final bool isCollapsed;

  /// Optional callback invoked when the user toggles collapse/expand.
  final VoidCallback? onToggleCollapsed;

  /// Optional callback to open the universal search & command palette.
  final VoidCallback? onOpenSearch;

  @override
  Widget build(BuildContext context) {
    final primary = V2Destination.primaryValues;
    final footer = V2Destination.footerValues;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final targetWidth = isCollapsed
        ? AppSpacing.sidebarCollapsedWidth
        : AppSpacing.sidebarWidth;

    return AnimatedContainer(
      duration: disableAnimations ? Duration.zero : AppSpacing.animDuration,
      curve: AppSpacing.animCurve,
      width: targetWidth,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showExpanded = !isCollapsed && constraints.maxWidth >= 160;
          return _SidebarContainer(
            isExpanded: showExpanded,
            isCollapsedState: isCollapsed,
            onToggleCollapsed: onToggleCollapsed,
            onOpenSearch: onOpenSearch,
            primaryList: ListView.separated(
              padding: EdgeInsets.symmetric(
                horizontal: showExpanded ? AppSpacing.md : AppSpacing.sm,
              ),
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
                  isExpanded: showExpanded,
                  onTap: () => onDestinationSelected(destination),
                );
              },
            ),
            footerSection: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: showExpanded ? AppSpacing.md : AppSpacing.sm,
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
                      isExpanded: showExpanded,
                      onTap: () => onDestinationSelected(footer[i]),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SidebarContainer extends StatelessWidget {
  const _SidebarContainer({
    required this.isExpanded,
    required this.isCollapsedState,
    required this.primaryList,
    this.footerSection,
    this.onToggleCollapsed,
    this.onOpenSearch,
  });

  final bool isExpanded;
  final bool isCollapsedState;
  final Widget primaryList;
  final Widget? footerSection;
  final VoidCallback? onToggleCollapsed;
  final VoidCallback? onOpenSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(
          right: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment:
            isExpanded ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          Padding(
            padding: isExpanded
                ? const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.md,
                    AppSpacing.sm,
                    AppSpacing.md,
                  )
                : const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.md,
                  ),
            child: isExpanded
                ? Row(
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
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Storium',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                            Text(
                              'Ubuntu Storage',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (onToggleCollapsed != null)
                        IconButton(
                          tooltip: 'Collapse navigation (Ctrl+B)',
                          visualDensity: VisualDensity.compact,
                          onPressed: onToggleCollapsed,
                          icon: const Icon(Icons.chevron_left, size: 20),
                        ),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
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
                      if (onToggleCollapsed != null) ...[
                        const SizedBox(height: AppSpacing.xs),
                        IconButton(
                          tooltip: isCollapsedState
                              ? 'Expand navigation (Ctrl+B)'
                              : 'Collapse navigation (Ctrl+B)',
                          visualDensity: VisualDensity.compact,
                          onPressed: onToggleCollapsed,
                          icon: Icon(
                            isCollapsedState
                                ? Icons.chevron_right
                                : Icons.chevron_left,
                            size: 20,
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
          if (onOpenSearch != null)
            Padding(
              padding: EdgeInsets.fromLTRB(
                isExpanded ? AppSpacing.md : AppSpacing.sm,
                0,
                isExpanded ? AppSpacing.md : AppSpacing.sm,
                AppSpacing.sm,
              ),
              child: Semantics(
                button: true,
                excludeSemantics: true,
                label: 'Open command palette and universal search',
                child: Tooltip(
                  message: 'Open command palette & universal search (Ctrl+K)',
                  child: isExpanded
                      ? InkWell(
                          onTap: onOpenSearch,
                          borderRadius: BorderRadius.circular(
                            AppSpacing.controlRadius,
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.md,
                              vertical: AppSpacing.sm,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerHighest
                                  .withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(
                                AppSpacing.controlRadius,
                              ),
                              border: Border.all(
                                color: colorScheme.outlineVariant,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.search,
                                  size: 16,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: AppSpacing.sm),
                                Expanded(
                                  child: Text(
                                    'Search or jump…',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                Text(
                                  'Ctrl+K',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : IconButton(
                          onPressed: onOpenSearch,
                          icon: const Icon(Icons.search, size: 20),
                        ),
                ),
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
            child: isExpanded
                ? Row(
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
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  )
                : Tooltip(
                    message: 'Local-only & recoverable',
                    child: Icon(
                      Icons.shield_outlined,
                      size: 16,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
          ),
        ],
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
    required this.isExpanded,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String shortcutHint;
  final bool isSelected;
  final bool isExpanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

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
            focusColor: colorScheme.primary.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
            child: AnimatedContainer(
              duration: disableAnimations
                  ? Duration.zero
                  : AppSpacing.animDuration,
              curve: AppSpacing.animCurve,
              decoration: BoxDecoration(
                color: isSelected
                    ? colorScheme.primaryContainer
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
              ),
              padding: EdgeInsets.symmetric(
                horizontal: isExpanded ? AppSpacing.compact : AppSpacing.sm,
                vertical: 9,
              ),
              child: isExpanded
                  ? Row(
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
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
                    )
                  : Center(
                      child: Icon(
                        isSelected ? selectedIcon : icon,
                        size: 20,
                        color: isSelected
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
