import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/dashboard/domain/home_models.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';

/// Outcome returned by [showQuickCareDialog].
class QuickCareDialogOutcome {
  /// Creates a [QuickCareDialogOutcome].
  const QuickCareDialogOutcome.confirmed(this.plan) : followUpAction = null;

  /// Creates a [QuickCareDialogOutcome] that navigates to a follow-up screen.
  const QuickCareDialogOutcome.openAction(this.followUpAction) : plan = null;

  /// Confirmed [QuickCarePlan] ready to execute.
  final QuickCarePlan? plan;

  /// Follow-up [RecommendationAction] chosen by the user.
  final RecommendationAction? followUpAction;
}

/// Presents a reviewable Quick Care plan requiring explicit user confirmation
/// before any file is moved to Recovery (`HOM-04`).
Future<QuickCareDialogOutcome?> showQuickCareDialog({
  required BuildContext context,
  required QuickCarePlan initialPlan,
  required QuickCarePlan? Function(
    QuickCarePlan plan, {
    required String stepId,
    required bool isSelected,
  }) onToggleStep,
}) {
  return showDialog<QuickCareDialogOutcome>(
    context: context,
    builder: (dialogContext) => _QuickCarePlanDialog(
      initialPlan: initialPlan,
      onToggleStep: onToggleStep,
    ),
  );
}

class _QuickCarePlanDialog extends StatefulWidget {
  const _QuickCarePlanDialog({
    required this.initialPlan,
    required this.onToggleStep,
  });

  final QuickCarePlan initialPlan;
  final QuickCarePlan? Function(
    QuickCarePlan plan, {
    required String stepId,
    required bool isSelected,
  }) onToggleStep;

  @override
  State<_QuickCarePlanDialog> createState() => _QuickCarePlanDialogState();
}

class _QuickCarePlanDialogState extends State<_QuickCarePlanDialog> {
  late QuickCarePlan _plan;

  @override
  void initState() {
    super.initState();
    _plan = widget.initialPlan;
  }

  void _toggle(QuickCareStep step, bool selected) {
    final updated = widget.onToggleStep(
      _plan,
      stepId: step.id,
      isSelected: selected,
    );
    if (updated != null) {
      setState(() => _plan = updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AlertDialog(
      title: const Text('Review Quick Care plan'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Quick Care combines safe cleanup steps from your Attention '
                'Feed. Nothing is moved until you confirm.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              if (_plan.isEmpty)
                const EmptyState(
                  icon: Icons.check_circle_outline,
                  title: 'Nothing to include in Quick Care',
                  description:
                      'All active items either require manual review or have '
                      'already been handled.',
                )
              else ...[
                for (var i = 0; i < _plan.steps.length; i++) ...[
                  if (i > 0) const SizedBox(height: AppSpacing.sm),
                  _buildStepTile(theme, colorScheme, _plan.steps[i]),
                ],
                const SizedBox(height: AppSpacing.md),
                _buildAccountingSummary(theme, colorScheme),
                if (_plan.warnings.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  for (final warning in _plan.warnings)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.xs),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 16,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Expanded(
                            child: Text(
                              warning,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        if (_plan.hasExecutableSteps)
          FilledButton.icon(
            onPressed: () => Navigator.of(context).pop(
              QuickCareDialogOutcome.confirmed(_plan),
            ),
            icon: const Icon(Icons.check_outlined, size: 18),
            label: const Text('Approve & Run Quick Care'),
          ),
      ],
    );
  }

  Widget _buildStepTile(
    ThemeData theme,
    ColorScheme colorScheme,
    QuickCareStep step,
  ) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.compact),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (step.canExecuteInQuickCare)
              Checkbox(
                value: step.isSelected,
                onChanged: (value) {
                  if (value != null) {
                    _toggle(step, value);
                  }
                },
              )
            else
              Padding(
                padding: const EdgeInsets.all(AppSpacing.sm),
                child: Icon(
                  Icons.open_in_new_outlined,
                  size: 18,
                  color: colorScheme.primary,
                ),
              ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    step.title,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    step.explanation,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    step.consequence,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
            if (!step.canExecuteInQuickCare && step.followUpAction != null)
              TextButton(
                onPressed: () => Navigator.of(context).pop(
                  QuickCareDialogOutcome.openAction(step.followUpAction!),
                ),
                child: Text(step.followUpAction!.label),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAccountingSummary(ThemeData theme, ColorScheme colorScheme) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.compact),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Honest space summary',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Moving to Recovery: '
              '${ByteFormatter.format(_plan.estimatedRecoveryBytes)} '
              '(stays on disk until you empty Recovery)',
              style: theme.textTheme.bodySmall,
            ),
            if (_plan.estimatedImmediateReclaimBytes > 0)
              Text(
                'Immediate reclaim candidate: '
                '${ByteFormatter.format(_plan.estimatedImmediateReclaimBytes)}',
                style: theme.textTheme.bodySmall,
              ),
            if (_plan.deduplicatedOverlapCount > 0)
              Text(
                '${_plan.deduplicatedOverlapCount} overlapping '
                '${_plan.deduplicatedOverlapCount == 1 ? 'path' : 'paths'} '
                'collapsed to avoid double counting.',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
