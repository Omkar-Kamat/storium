import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';

/// An entry displayed inside a native-style desktop context menu.
class AppContextMenuItem {
  /// Creates an [AppContextMenuItem].
  const AppContextMenuItem({
    required this.label,
    required this.onSelected,
    this.icon,
    this.shortcutHint,
    this.isDestructive = false,
    this.enabled = true,
    this.isDividerBefore = false,
  });

  /// Plain-language action label.
  final String label;

  /// Callback invoked when the menu item is clicked.
  final VoidCallback onSelected;

  /// Optional leading icon.
  final IconData? icon;

  /// Optional right-aligned keyboard shortcut hint (e.g., `'Del'`).
  final String? shortcutHint;

  /// Whether the item performs a destructive action (uses muted warning/error tone).
  final bool isDestructive;

  /// Whether the item can be clicked.
  final bool enabled;

  /// Whether to render a divider immediately before this item.
  final bool isDividerBefore;
}

/// Shows a native-style desktop context menu at [globalPosition].
Future<void> showAppContextMenu({
  required BuildContext context,
  required Offset globalPosition,
  required List<AppContextMenuItem> items,
}) async {
  if (items.isEmpty) {
    return;
  }

  final overlay =
      Overlay.of(context).context.findRenderObject() as RenderBox?;
  if (overlay == null) {
    return;
  }

  final theme = Theme.of(context);
  final colorScheme = theme.colorScheme;
  final position = RelativeRect.fromRect(
    Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
    Offset.zero & overlay.size,
  );

  final selectedIndex = await showMenu<int>(
    context: context,
    position: position,
    elevation: 3,
    items: <PopupMenuEntry<int>>[
      for (var i = 0; i < items.length; i++) ...[
        if (items[i].isDividerBefore && i > 0) const PopupMenuDivider(),
        PopupMenuItem<int>(
          value: i,
          enabled: items[i].enabled,
          height: 36,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.compact,
            vertical: AppSpacing.xs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (items[i].icon != null) ...[
                Icon(
                  items[i].icon,
                  size: 16,
                  color: !items[i].enabled
                      ? colorScheme.onSurfaceVariant.withValues(alpha: 0.45)
                      : items[i].isDestructive
                          ? colorScheme.error
                          : colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppSpacing.sm),
              ],
              Flexible(
                child: Text(
                  items[i].label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: !items[i].enabled
                        ? colorScheme.onSurfaceVariant.withValues(alpha: 0.45)
                        : items[i].isDestructive
                            ? colorScheme.error
                            : colorScheme.onSurface,
                  ),
                ),
              ),
              if (items[i].shortcutHint != null) ...[
                const SizedBox(width: AppSpacing.md),
                Text(
                  items[i].shortcutHint!,
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ],
          ),
        ),
      ],
    ],
  );

  if (selectedIndex != null &&
      selectedIndex >= 0 &&
      selectedIndex < items.length) {
    items[selectedIndex].onSelected();
  }
}

/// Wraps [child] to open a native-style right-click context menu.
class AppContextMenuRegion extends StatelessWidget {
  /// Creates an [AppContextMenuRegion].
  const AppContextMenuRegion({
    required this.itemsBuilder,
    required this.child,
    super.key,
  });

  /// Builds the menu items when the user right-clicks [child].
  final List<AppContextMenuItem> Function() itemsBuilder;

  /// Child widget receiving secondary-click events.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: (details) {
        final items = itemsBuilder();
        if (items.isNotEmpty) {
          showAppContextMenu(
            context: context,
            globalPosition: details.globalPosition,
            items: items,
          );
        }
      },
      child: child,
    );
  }
}
