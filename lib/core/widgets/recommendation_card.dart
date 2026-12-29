import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/app_context_menu.dart';

/// A compact desktop recommendation card surfacing an actionable suggestion.
class RecommendationCard extends StatefulWidget {
  /// Creates a [RecommendationCard].
  const RecommendationCard({
    required this.title,
    required this.description,
    required this.actionLabel,
    required this.onAction,
    this.icon = Icons.lightbulb_outline,
    this.impactLabel,
    this.secondaryLabel,
    this.onSecondaryAction,
    this.onSnooze,
    this.onIgnore,
    super.key,
  });

  /// Concise plain-language recommendation title.
  final String title;

  /// Short explanation of what will happen and why it helps.
  final String description;

  /// Primary action label (e.g., `'Review'`, `'Clean'`, `'Update'`).
  final String actionLabel;

  /// Callback invoked when the primary action is pressed.
  final VoidCallback? onAction;

  /// Leading icon representing the recommendation category.
  final IconData icon;

  /// Optional compact impact or size badge (e.g., `'1.4 GB'`, `'12 items'`).
  final String? impactLabel;

  /// Optional secondary action button label.
  final String? secondaryLabel;

  /// Optional callback for the secondary action button.
  final VoidCallback? onSecondaryAction;

  /// Optional callback to snooze the recommendation for later.
  final VoidCallback? onSnooze;

  /// Optional callback to ignore/dismiss the recommendation.
  final VoidCallback? onIgnore;

  @override
  State<RecommendationCard> createState() => _RecommendationCardState();
}

class _RecommendationCardState extends State<RecommendationCard> {
  bool _hovered = false;

  List<AppContextMenuItem> _buildMenuItems() {
    return <AppContextMenuItem>[
      if (widget.onAction != null)
        AppContextMenuItem(
          label: widget.actionLabel,
          icon: Icons.play_arrow_outlined,
          onSelected: widget.onAction!,
        ),
      if (widget.onSnooze != null)
        AppContextMenuItem(
          label: 'Remind me later',
          icon: Icons.schedule_outlined,
          onSelected: widget.onSnooze!,
        ),
      if (widget.onIgnore != null)
        AppContextMenuItem(
          label: 'Ignore this',
          icon: Icons.visibility_off_outlined,
          onSelected: widget.onIgnore!,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasOverflow = widget.onSnooze != null || widget.onIgnore != null;

    return AppContextMenuRegion(
      itemsBuilder: _buildMenuItems,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : AppSpacing.animDuration,
          curve: AppSpacing.animCurve,
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
            border: Border.all(
              color: _hovered
                  ? colorScheme.primary.withValues(alpha: 0.45)
                  : colorScheme.outlineVariant,
            ),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.compact,
          ),
          child: Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius:
                      BorderRadius.circular(AppSpacing.controlRadius),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: Icon(
                    widget.icon,
                    size: 18,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.compact),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            widget.title,
                            style: theme.textTheme.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (widget.impactLabel != null) ...[
                          const SizedBox(width: AppSpacing.sm),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: colorScheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(
                                AppSpacing.badgeRadius,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm,
                                vertical: 2,
                              ),
                              child: Text(
                                widget.impactLabel!,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colorScheme.onSecondaryContainer,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.description,
                      style: theme.textTheme.bodySmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              if (widget.secondaryLabel != null &&
                  widget.onSecondaryAction != null) ...[
                OutlinedButton(
                  onPressed: widget.onSecondaryAction,
                  child: Text(widget.secondaryLabel!),
                ),
                const SizedBox(width: AppSpacing.sm),
              ],
              FilledButton(
                onPressed: widget.onAction,
                child: Text(widget.actionLabel),
              ),
              if (hasOverflow) ...[
                const SizedBox(width: AppSpacing.xs),
                PopupMenuButton<String>(
                  tooltip: 'More options',
                  icon: Icon(
                    Icons.more_horiz,
                    size: 18,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  onSelected: (value) {
                    if (value == 'snooze') {
                      widget.onSnooze?.call();
                    } else if (value == 'ignore') {
                      widget.onIgnore?.call();
                    }
                  },
                  itemBuilder: (_) => <PopupMenuEntry<String>>[
                    if (widget.onSnooze != null)
                      const PopupMenuItem<String>(
                        value: 'snooze',
                        child: Text('Remind me later'),
                      ),
                    if (widget.onIgnore != null)
                      const PopupMenuItem<String>(
                        value: 'ignore',
                        child: Text('Ignore this'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
