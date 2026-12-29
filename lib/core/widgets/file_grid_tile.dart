import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/app_context_menu.dart';

/// Shared desktop grid tile supporting selection, preview/icon leading,
/// metadata, and right-click context menus.
class FileGridTile extends StatefulWidget {
  /// Creates a [FileGridTile].
  const FileGridTile({
    required this.title,
    this.subtitle,
    this.sizeText,
    this.icon = Icons.insert_drive_file_outlined,
    this.preview,
    this.isSelected = false,
    this.showCheckbox = false,
    this.onSelectedChanged,
    this.onTap,
    this.contextMenuItemsBuilder,
    super.key,
  });

  /// Primary file or folder name.
  final String title;

  /// Optional secondary line (e.g., modified date or type).
  final String? subtitle;

  /// Optional size label (e.g., `'42.1 MB'`).
  final String? sizeText;

  /// Fallback icon displayed when [preview] is omitted.
  final IconData icon;

  /// Optional custom preview widget (e.g., thumbnail).
  final Widget? preview;

  /// Whether this tile is currently selected.
  final bool isSelected;

  /// Whether to render a corner selection checkbox.
  final bool showCheckbox;

  /// Callback invoked when the checkbox or selection state toggles.
  final ValueChanged<bool>? onSelectedChanged;

  /// Callback invoked when the tile is clicked.
  final VoidCallback? onTap;

  /// Optional builder for right-click context menu items.
  final List<AppContextMenuItem> Function()? contextMenuItemsBuilder;

  @override
  State<FileGridTile> createState() => _FileGridTileState();
}

class _FileGridTileState extends State<FileGridTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    final backgroundColor = widget.isSelected
        ? colorScheme.primaryContainer.withValues(alpha: 0.45)
        : _hovered
            ? colorScheme.secondaryContainer.withValues(alpha: 0.65)
            : colorScheme.surface;

    final borderColor = widget.isSelected
        ? colorScheme.primary
        : colorScheme.outlineVariant;

    Widget content = Semantics(
      selected: widget.isSelected,
      button: widget.onTap != null || widget.onSelectedChanged != null,
      label: widget.sizeText != null
          ? '${widget.title}, ${widget.sizeText}'
          : widget.title,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          onTap: widget.onTap ??
              (widget.onSelectedChanged != null
                  ? () => widget.onSelectedChanged!(!widget.isSelected)
                  : null),
          borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
          child: AnimatedContainer(
            duration: disableAnimations
                ? Duration.zero
                : AppSpacing.animDuration,
            curve: AppSpacing.animCurve,
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
              border: Border.all(
                color: borderColor,
                width: widget.isSelected ? 1.5 : 1,
              ),
            ),
            padding: const EdgeInsets.all(AppSpacing.compact),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerHighest
                                .withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(
                              AppSpacing.badgeRadius,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              AppSpacing.badgeRadius,
                            ),
                            child: widget.preview ??
                                Center(
                                  child: Icon(
                                    widget.icon,
                                    size: 32,
                                    color: widget.isSelected
                                        ? colorScheme.primary
                                        : colorScheme.onSurfaceVariant,
                                  ),
                                ),
                          ),
                        ),
                      ),
                      if (widget.showCheckbox ||
                          widget.isSelected ||
                          _hovered)
                        if (widget.onSelectedChanged != null)
                          Positioned(
                            top: 4,
                            left: 4,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: colorScheme.surface.withValues(
                                  alpha: 0.9,
                                ),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: SizedBox(
                                width: 24,
                                height: 24,
                                child: Checkbox(
                                  value: widget.isSelected,
                                  onChanged: (value) =>
                                      widget.onSelectedChanged!(value ?? false),
                                ),
                              ),
                            ),
                          ),
                      if (widget.sizeText != null)
                        Positioned(
                          right: 6,
                          bottom: 6,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colorScheme.surface.withValues(
                                alpha: 0.88,
                              ),
                              borderRadius: BorderRadius.circular(
                                AppSpacing.badgeRadius,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Text(
                                widget.sizeText!,
                                style: theme.textTheme.labelSmall,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  widget.title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (widget.subtitle != null)
                  Text(
                    widget.subtitle!,
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    if (widget.contextMenuItemsBuilder != null) {
      content = AppContextMenuRegion(
        itemsBuilder: widget.contextMenuItemsBuilder!,
        child: content,
      );
    }

    return content;
  }
}
