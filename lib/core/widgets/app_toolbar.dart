import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/services/workspace_preferences_service.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/app_context_menu.dart';

/// Shared desktop workspace toolbar supporting a leading summary/title,
/// optional search/filter slot, list/grid layout toggle, primary actions,
/// and progressive-disclosure overflow actions.
class AppToolbar extends StatelessWidget {
  /// Creates an [AppToolbar].
  const AppToolbar({
    this.leading,
    this.title,
    this.subtitle,
    this.searchField,
    this.layoutMode,
    this.onLayoutModeChanged,
    this.actions = const <Widget>[],
    this.overflowActions = const <AppContextMenuItem>[],
    this.overflowTooltip = 'More actions',
    super.key,
  });

  /// Custom leading widget (overrides [title]/[subtitle] when provided).
  final Widget? leading;

  /// Optional toolbar title when [leading] is omitted.
  final String? title;

  /// Optional secondary summary text under [title].
  final String? subtitle;

  /// Optional compact search or filter widget.
  final Widget? searchField;

  /// Current list/grid layout mode. When non-null with [onLayoutModeChanged],
  /// renders a segmented list/grid toggle.
  final WorkspaceViewLayoutMode? layoutMode;

  /// Callback invoked when the user switches between list and grid views.
  final ValueChanged<WorkspaceViewLayoutMode>? onLayoutModeChanged;

  /// Primary visible action widgets.
  final List<Widget> actions;

  /// Secondary/advanced actions tucked behind a progressive-disclosure menu.
  final List<AppContextMenuItem> overflowActions;

  /// Tooltip for the overflow actions button.
  final String overflowTooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.compact,
          vertical: AppSpacing.xs + 2,
        ),
        child: Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            if (leading != null)
              leading!
            else if (title != null || subtitle != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (title != null)
                    Text(title!, style: theme.textTheme.titleSmall),
                  if (subtitle != null)
                    Text(subtitle!, style: theme.textTheme.bodySmall),
                ],
              ),
            if (searchField != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260, minWidth: 160),
                child: searchField!,
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (layoutMode != null && onLayoutModeChanged != null) ...[
                  SegmentedButton<WorkspaceViewLayoutMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment<WorkspaceViewLayoutMode>(
                        value: WorkspaceViewLayoutMode.list,
                        icon: Icon(Icons.view_list_outlined, size: 18),
                        tooltip: 'List view',
                      ),
                      ButtonSegment<WorkspaceViewLayoutMode>(
                        value: WorkspaceViewLayoutMode.grid,
                        icon: Icon(Icons.grid_view_outlined, size: 18),
                        tooltip: 'Grid view',
                      ),
                    ],
                    selected: <WorkspaceViewLayoutMode>{layoutMode!},
                    onSelectionChanged: (selection) {
                      if (selection.isNotEmpty) {
                        onLayoutModeChanged!(selection.first);
                      }
                    },
                  ),
                  if (actions.isNotEmpty || overflowActions.isNotEmpty)
                    const SizedBox(width: AppSpacing.sm),
                ],
                for (var i = 0; i < actions.length; i++) ...[
                  if (i > 0) const SizedBox(width: AppSpacing.xs),
                  actions[i],
                ],
                if (overflowActions.isNotEmpty) ...[
                  if (actions.isNotEmpty) const SizedBox(width: AppSpacing.xs),
                  PopupMenuButton<int>(
                    tooltip: overflowTooltip,
                    icon: const Icon(Icons.more_horiz, size: 20),
                    onSelected: (index) {
                      if (index >= 0 && index < overflowActions.length) {
                        overflowActions[index].onSelected();
                      }
                    },
                    itemBuilder: (context) => [
                      for (var i = 0; i < overflowActions.length; i++) ...[
                        if (overflowActions[i].isDividerBefore && i > 0)
                          const PopupMenuDivider(),
                        PopupMenuItem<int>(
                          value: i,
                          enabled: overflowActions[i].enabled,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (overflowActions[i].icon != null) ...[
                                Icon(
                                  overflowActions[i].icon,
                                  size: 16,
                                  color: overflowActions[i].isDestructive
                                      ? colorScheme.error
                                      : colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: AppSpacing.sm),
                              ],
                              Text(
                                overflowActions[i].label,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: overflowActions[i].isDestructive
                                      ? colorScheme.error
                                      : null,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
