import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/app_context_menu.dart';

/// A compact desktop file row supporting selection, metadata, and context menus.
class FileRow extends StatefulWidget {
  /// Creates a [FileRow].
  const FileRow({
    required this.title,
    this.subtitle,
    this.sizeText,
    this.icon = Icons.insert_drive_file_outlined,
    this.leading,
    this.trailing,
    this.isSelected = false,
    this.showCheckbox = false,
    this.onSelectedChanged,
    this.onTap,
    this.contextMenuItemsBuilder,
    super.key,
  });

  /// Primary file or folder name.
  final String title;

  /// Optional secondary line (e.g., folder path or modified date).
  final String? subtitle;

  /// Optional right-aligned size text (e.g., `'42.1 MB'`).
  final String? sizeText;

  /// Fallback icon displayed when [leading] is omitted.
  final IconData icon;

  /// Optional custom leading widget (e.g., thumbnail).
  final Widget? leading;

  /// Optional trailing widget (e.g., quick action button).
  final Widget? trailing;

  /// Whether this row is currently selected.
  final bool isSelected;

  /// Whether to render a leading selection checkbox.
  final bool showCheckbox;

  /// Callback invoked when the checkbox or selection state toggles.
  final ValueChanged<bool>? onSelectedChanged;

  /// Callback invoked when the row is clicked.
  final VoidCallback? onTap;

  /// Optional builder for right-click context menu items.
  final List<AppContextMenuItem> Function()? contextMenuItemsBuilder;

  @override
  State<FileRow> createState() => _FileRowState();
}

class _FileRowState extends State<FileRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final backgroundColor = widget.isSelected
        ? colorScheme.primaryContainer.withValues(alpha: 0.45)
        : _hovered
            ? colorScheme.secondaryContainer.withValues(alpha: 0.65)
            : Colors.transparent;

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
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : AppSpacing.animDuration,
          curve: AppSpacing.animCurve,
          constraints: const BoxConstraints(
            minHeight: AppSpacing.listRowHeight,
          ),
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.compact,
            vertical: AppSpacing.xs + 2,
          ),
          child: Row(
            children: [
              if (widget.showCheckbox) ...[
                Checkbox(
                  value: widget.isSelected,
                  onChanged: widget.onSelectedChanged == null
                      ? null
                      : (v) => widget.onSelectedChanged!(v ?? false),
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
              widget.leading ??
                  Icon(
                    widget.icon,
                    size: 18,
                    color: widget.isSelected
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
              const SizedBox(width: AppSpacing.compact),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.title,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: widget.isSelected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (widget.subtitle != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        widget.subtitle!,
                        style: theme.textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.sizeText != null) ...[
                const SizedBox(width: AppSpacing.md),
                Text(
                  widget.sizeText!,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
              if (widget.trailing != null) ...[
                const SizedBox(width: AppSpacing.sm),
                widget.trailing!,
              ],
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
