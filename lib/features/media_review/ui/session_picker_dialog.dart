import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/media_models.dart';
import '../domain/smart_session_models.dart';
import 'smart_sessions_controller.dart';

/// Opens the Smart Review Session picker dialog and returns the chosen
/// [SmartSessionKind], or `null` if dismissed.
Future<SmartSessionKind?> showSessionPickerDialog({
  required BuildContext context,
  required SmartSessionsController controller,
  required List<MediaItem> allItems,
}) {
  controller.loadSummaries(allItems);
  return showDialog<SmartSessionKind>(
    context: context,
    builder: (_) => SessionPickerDialog(controller: controller),
  );
}

/// Dialog listing ready-made review sessions with item counts, sizes, and
/// estimated completion times.
class SessionPickerDialog extends StatelessWidget {
  /// Creates a [SessionPickerDialog].
  const SessionPickerDialog({
    required this.controller,
    super.key,
  });

  /// Controller providing live session summaries.
  final SmartSessionsController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final summaries = controller.summaries;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Ready-Made Review Sessions',
                              style: theme.textTheme.headlineSmall,
                            ),
                            Text(
                              'Choose what to review first — nothing is '
                              'deleted or moved without your confirmation.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  if (controller.errorMessage != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      controller.errorMessage!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.lg),
                  Flexible(
                    child: summaries.isEmpty
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(AppSpacing.xl),
                              child: CircularProgressIndicator(),
                            ),
                          )
                        : GridView.builder(
                            shrinkWrap: true,
                            itemCount: summaries.length,
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              mainAxisSpacing: AppSpacing.md,
                              crossAxisSpacing: AppSpacing.md,
                              childAspectRatio: 2.15,
                            ),
                            itemBuilder: (context, index) {
                              final summary = summaries[index];
                              return _SessionCard(
                                summary: summary,
                                onTap: summary.itemCount > 0 &&
                                        !summary.isAnalyzing
                                    ? () => Navigator.of(context)
                                        .pop(summary.kind)
                                    : null,
                              );
                            },
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({
    required this.summary,
    required this.onTap,
  });

  final SmartSessionSummary summary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isEnabled = onTap != null;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Opacity(
            opacity: isEnabled || summary.isAnalyzing ? 1.0 : 0.52,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _iconForKind(summary.kind),
                      size: 20,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        summary.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (summary.isAnalyzing)
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      _TimeBadge(label: summary.estimatedTimeLabel),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Expanded(
                  child: Text(
                    summary.subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Row(
                  children: [
                    Text(
                      summary.isAnalyzing
                          ? 'Analyzing...'
                          : '${summary.itemCount} '
                              '${summary.itemCount == 1 ? 'item' : 'items'}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (!summary.isAnalyzing && summary.totalBytes > 0) ...[
                      Text(
                        ' · ${ByteFormatter.format(summary.totalBytes)}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  IconData _iconForKind(SmartSessionKind kind) {
    return switch (kind) {
      SmartSessionKind.quick20 => Icons.bolt_rounded,
      SmartSessionKind.screenshots => Icons.screenshot_monitor_rounded,
      SmartSessionKind.blurryPhotos => Icons.blur_on_rounded,
      SmartSessionKind.duplicates => Icons.filter_none_rounded,
      SmartSessionKind.largestVideos => Icons.movie_outlined,
      SmartSessionKind.thisMonthsMedia => Icons.calendar_today_rounded,
    };
  }
}

class _TimeBadge extends StatelessWidget {
  const _TimeBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}
