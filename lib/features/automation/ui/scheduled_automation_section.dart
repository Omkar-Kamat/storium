import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../domain/automation_models.dart';
import 'automation_controller.dart';

/// Displays scheduled background tasks, dry-run preview, and the never-touch
/// folder list inside [AutomationPage].
class ScheduledAutomationSection extends StatelessWidget {
  /// Creates a [ScheduledAutomationSection].
  const ScheduledAutomationSection({
    required this.controller,
    this.showDeveloperTasks = false,
    super.key,
  });

  /// Controller managing automation jobs, previews, and protected folders.
  final AutomationController controller;

  /// Whether optional developer automation tasks are shown (Labs only).
  final bool showDeveloperTasks;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final config = controller.automationConfig;

    if (controller.isLoadingConfig && config == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.xl),
          child: CircularProgressIndicator(),
        ),
      );
    }

    if (config == null) {
      return const AppCard(
        child: EmptyState(
          icon: Icons.schedule_outlined,
          title: 'Scheduled automation not configured',
          description:
              'Connect AutomationService to enable user-level background schedules.',
        ),
      );
    }

    final standardJobs = config.jobs
        .where((j) => !j.task.isDeveloperTask)
        .toList(growable: false);
    final developerJobs = showDeveloperTasks
        ? config.jobs
            .where((j) => j.task.isDeveloperTask)
            .toList(growable: false)
        : const <AutomationJobConfig>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppCard(
          child: Row(
            children: [
              Icon(Icons.verified_user_outlined, color: colorScheme.primary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  showDeveloperTasks
                      ? 'Strict safety rule: personal photos, videos, audio, and '
                          'documents are never deleted automatically. Developer '
                          'automation may fetch and report, but never pulls into a '
                          'dirty tree, never updates dependencies, and never deletes '
                          'anything from a repository without your review.'
                      : 'Strict safety rule: personal photos, videos, audio, and '
                          'documents are never deleted automatically.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
        if (!config.schedulerAvailable) ...[
          const SizedBox(height: AppSpacing.sm),
          AppCard(
            child: Row(
              children: [
                Icon(Icons.info_outline, color: colorScheme.secondary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Systemd user timers are unavailable in this session. '
                    'Your preferences are saved and can still be tested with '
                    'Dry-Run Preview or headless CLI mode.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        Text('Background Tasks', style: theme.textTheme.titleMedium),
        const SizedBox(height: AppSpacing.sm),
        for (final job in standardJobs) ...[
          _JobCard(
            job: job,
            isBusy: controller.isSyncingJob,
            onToggle: (value) =>
                controller.toggleScheduledJob(job.task, value),
            onScheduleChanged: (schedule) =>
                controller.updateJobSchedule(job.task, schedule),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (developerJobs.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Developer Tasks (Optional)',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Read-only repository fetching, dependency checks, and stale build '
            'suggestions. Nothing is pulled, updated, or deleted automatically.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final job in developerJobs) ...[
            _JobCard(
              job: job,
              isBusy: controller.isSyncingJob,
              onToggle: (value) =>
                  controller.toggleScheduledJob(job.task, value),
              onScheduleChanged: (schedule) =>
                  controller.updateJobSchedule(job.task, schedule),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
        const SizedBox(height: AppSpacing.lg),
        _DryRunPreviewCard(controller: controller),
        const SizedBox(height: AppSpacing.lg),
        _NeverTouchFoldersCard(
          folders: config.neverTouchFolders,
          onAdd: controller.pickAndAddNeverTouchFolder,
          onRemove: controller.removeNeverTouchFolder,
        ),
      ],
    );
  }
}

class _JobCard extends StatelessWidget {
  const _JobCard({
    required this.job,
    required this.isBusy,
    required this.onToggle,
    required this.onScheduleChanged,
  });

  final AutomationJobConfig job;
  final bool isBusy;
  final ValueChanged<bool> onToggle;
  final ValueChanged<AutomationSchedule> onScheduleChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Switch(
                value: job.isEnabled,
                onChanged: isBusy ? null : onToggle,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(job.task.title, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text(
                      job.task.description,
                      style: theme.textTheme.bodySmall,
                    ),
                    if (job.lastRunSummary != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Last run: ${job.lastRunSummary}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              DropdownButton<AutomationSchedule>(
                value: job.schedule,
                onChanged: isBusy
                    ? null
                    : (value) {
                        if (value != null) {
                          onScheduleChanged(value);
                        }
                      },
                items: AutomationSchedule.values
                    .map(
                      (schedule) => DropdownMenuItem<AutomationSchedule>(
                        value: schedule,
                        child: Text(schedule.label),
                      ),
                    )
                    .toList(growable: false),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DryRunPreviewCard extends StatelessWidget {
  const _DryRunPreviewCard({required this.controller});

  final AutomationController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = controller.dryRunPreview;

    return AppCard(
      title: 'Dry-Run Preview',
      subtitle:
          'Simulate what scheduled tasks would do right now without deleting '
          'or modifying any files.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PrimaryButton(
            label: controller.isRunningDryRun
                ? 'Running Preview...'
                : 'Preview only (no changes)',
            icon: Icons.play_circle_outline,
            onPressed:
                controller.isRunningDryRun ? null : controller.runDryRunPreview,
          ),
          if (preview != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              'Estimated to move to Recovery: '
              '${ByteFormatter.format(preview.totalEstimatedBytesReclaimed)} '
              '· Personal files auto-deleted: 0',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final result in preview.taskResults) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      result.success
                          ? Icons.check_circle_outline
                          : Icons.warning_amber_outlined,
                      size: 18,
                      color: result.success
                          ? theme.colorScheme.primary
                          : theme.colorScheme.error,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        '${result.task.title}: ${result.summary}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _NeverTouchFoldersCard extends StatelessWidget {
  const _NeverTouchFoldersCard({
    required this.folders,
    required this.onAdd,
    required this.onRemove,
  });

  final List<String> folders;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      title: 'Never Touch Folders',
      subtitle:
          'Folders listed here are strictly skipped by automated cleanup and '
          'media indexing.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OutlinedButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.create_new_folder_outlined),
            label: const Text('Add Never-Touch Folder'),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (folders.isEmpty)
            Text(
              'No folders added yet.',
              style: theme.textTheme.bodySmall,
            )
          else
            for (final folder in folders) ...[
              Row(
                children: [
                  const Icon(Icons.folder_off_outlined, size: 18),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(folder, style: theme.textTheme.bodyMedium),
                  ),
                  IconButton(
                    tooltip: 'Remove folder',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => onRemove(folder),
                  ),
                ],
              ),
            ],
        ],
      ),
    );
  }
}
