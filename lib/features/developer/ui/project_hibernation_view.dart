import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_controller.dart';

/// Project Hibernation view that lists development projects with type, size,
/// last activity, recoverable space, Git status awareness warnings, and
/// post-hibernation restoration commands.
class ProjectHibernationView extends StatelessWidget {
  /// Creates a [ProjectHibernationView].
  const ProjectHibernationView({
    required this.controller,
    required this.repositories,
    this.onRescan,
    this.onManageFolders,
    this.showHeaderNotice = true,
    super.key,
  });

  /// Controller managing project hibernation and restoration state.
  final DeveloperCacheController controller;

  /// Discovered repositories in the user's chosen development folders.
  final List<GitRepoInfo> repositories;

  /// Optional callback to refresh both repository and artifact scans.
  final Future<void> Function()? onRescan;

  /// Optional callback to open development folder settings.
  final VoidCallback? onManageFolders;

  /// Whether to show the top plain-language hibernation notice card.
  final bool showHeaderNotice;

  static const List<int> _retentionOptions = <int>[3, 7, 14, 30];
  static const List<int> _inactiveDayOptions = <int>[30, 60, 90, 180];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final summaries = controller.filteredProjectSummaries;
        final inactive = controller.inactiveProjects;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showHeaderNotice) ...[
              const _HibernationNoticeBanner(),
              const SizedBox(height: AppSpacing.md),
            ],
            _HibernationSummaryBar(
              controller: controller,
              inactiveCount: inactive.length,
              retentionOptions: _retentionOptions,
              inactiveDayOptions: _inactiveDayOptions,
              onRescan: onRescan ?? () => controller.scanAll(repositories),
              onHibernateInactive: inactive.isEmpty || controller.isCleaning
                  ? null
                  : () => _confirmHibernateInactive(context, inactive),
              onManageFolders: onManageFolders,
            ),
            const SizedBox(height: AppSpacing.sm),
            _StateFilterBar(
              selectedState: controller.stateFilter,
              onSelected: controller.setStateFilter,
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
            if (controller.lastCleanResult != null) ...[
              const SizedBox(height: AppSpacing.md),
              _HibernationResultBanner(
                result: controller.lastCleanResult!,
                onUndo: controller.lastCleanResult!.trashedEntries.isNotEmpty &&
                        !controller.isCleaning
                    ? () => controller.undoLastTrash(repositories)
                    : null,
                onDismiss: controller.clearLastResult,
              ),
            ],
            if (controller.lastWakeResult != null) ...[
              const SizedBox(height: AppSpacing.md),
              _WakeResultBanner(
                result: controller.lastWakeResult!,
                onDismiss: controller.clearWakeResult,
              ),
            ],
            if (controller.lastRestorationResult != null) ...[
              const SizedBox(height: AppSpacing.md),
              _RestorationResultBanner(
                result: controller.lastRestorationResult!,
                onDismiss: controller.clearRestorationResult,
              ),
            ],
            if (controller.hibernatedRecords.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              _RestorationCommandsCard(
                records: controller.hibernatedRecords,
                isRestoring: controller.isRestoring,
                restoringCommandKey: controller.restoringCommandKey,
                onWakeProject: (record) => _confirmWakeProject(context, record),
                onRunCommand: (record, cmd) =>
                    _confirmAndRunRestore(context, record, cmd),
                onDismissRecord: (record) => controller.dismissHibernatedRecord(
                  record.repoPath,
                  repositories,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            _ProjectsListCard(
              summaries: summaries,
              staleDaysThreshold: controller.staleDaysThreshold,
              isBusy: controller.isScanning || controller.isCleaning,
              onHibernateProject: (project) =>
                  _confirmHibernateProject(context, project),
              onWakeProject: (record) => _confirmWakeProject(context, record),
            ),
          ],
        );
      },
    );
  }

  Future<void> _confirmHibernateProject(
    BuildContext context,
    HibernationProjectSummary project,
  ) async {
    if (project.artifacts.isEmpty) {
      return;
    }
    var confirmedUncommitted = !project.hasUncommittedChanges;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final theme = Theme.of(context);
          final colorScheme = theme.colorScheme;
          return AlertDialog(
            title: Text(
              project.hasUncommittedChanges
                  ? 'Uncommitted changes in ${project.repo.name}'
                  : 'Hibernate ${project.repo.name}?',
            ),
            content: SizedBox(
              width: 540,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (project.hasUncommittedChanges) ...[
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        decoration: BoxDecoration(
                          color: colorScheme.errorContainer
                              .withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              color: colorScheme.error,
                              size: 20,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                'Hibernation is blocked by default because this '
                                'project has uncommitted changes '
                                '(${project.gitStatusWarnings.join(', ')}).',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: confirmedUncommitted,
                        onChanged: (value) => setDialogState(
                          () => confirmedUncommitted = value ?? false,
                        ),
                        title: const Text(
                          'I confirm I want to hibernate this project despite '
                          'uncommitted changes',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                    ],
                    Text(
                      'Verified regenerable folders to move to Recovery '
                      '(${ByteFormatter.format(project.recoverableBytes)}):',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    for (final artifact in project.artifacts)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '• ${artifact.dirName} '
                          '(${ByteFormatter.format(artifact.sizeBytes)})',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'Always preserved: source code, Git history (.git), '
                      'configuration, manifests, lock files, and user-created files.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Note: Restoring may need network access, compatible tools, '
                      'and available packages. Project Hibernation is not a backup.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: confirmedUncommitted
                    ? () => Navigator.of(dialogContext).pop(true)
                    : null,
                child: const Text('Hibernate project'),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed == true) {
      final plan = await controller.prepareHibernationPlan(
        <HibernationProjectSummary>[project],
        confirmedUncommitted: confirmedUncommitted,
      );
      if (!plan.hasBlockingIssues) {
        await controller.executeHibernationPlan(
          plan,
          repositories,
          confirmedUncommitted: confirmedUncommitted,
        );
      }
    }
  }

  Future<void> _confirmHibernateInactive(
    BuildContext context,
    List<HibernationProjectSummary> inactiveProjects,
  ) async {
    final cleanProjects = inactiveProjects
        .where((p) => !p.hasUncommittedChanges)
        .toList(growable: false);
    final dirtyProjects = inactiveProjects
        .where((p) => p.hasUncommittedChanges)
        .toList(growable: false);
    var includeDirty = false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final theme = Theme.of(context);
          final selectedProjects = includeDirty ? inactiveProjects : cleanProjects;
          final totalBytes = selectedProjects.fold<int>(
            0,
            (sum, p) => sum + p.recoverableBytes,
          );

          return AlertDialog(
            title: Text(
              'Hibernate projects inactive for '
              '${controller.staleDaysThreshold}+ days',
            ),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${cleanProjects.length} clean inactive '
                      '${cleanProjects.length == 1 ? 'project' : 'projects'} '
                      'ready to hibernate '
                      '(${ByteFormatter.format(cleanProjects.fold<int>(0, (s, p) => s + p.recoverableBytes))}).',
                    ),
                    if (dirtyProjects.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.sm),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: includeDirty,
                        onChanged: (value) => setDialogState(
                          () => includeDirty = value ?? false,
                        ),
                        title: Text(
                          'Also hibernate ${dirtyProjects.length} inactive '
                          '${dirtyProjects.length == 1 ? 'project' : 'projects'} '
                          'with uncommitted changes',
                        ),
                        subtitle: const Text(
                          'Blocked by default until you explicitly confirm.',
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'Only verified regenerable folders will be moved to '
                      'Recovery (${controller.devRetentionDays}-day retention). '
                      'Source code, Git history, configuration, manifests, lock '
                      'files, and user-created files are always preserved.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Restoring may need network access, compatible tools, and '
                      'available packages. Project Hibernation is not a backup.',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (selectedProjects.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'Total recoverable: ${ByteFormatter.format(totalBytes)}',
                        style: theme.textTheme.labelMedium,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: selectedProjects.isEmpty
                    ? null
                    : () => Navigator.of(dialogContext).pop(true),
                child: const Text('Hibernate inactive'),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed == true) {
      final targets = inactiveProjects
          .where((p) => !p.hasUncommittedChanges || includeDirty)
          .toList(growable: false);
      final plan = await controller.prepareHibernationPlan(
        targets,
        confirmedUncommitted: includeDirty,
      );
      if (!plan.hasBlockingIssues) {
        await controller.executeHibernationPlan(
          plan,
          repositories,
          confirmedUncommitted: includeDirty,
        );
      }
    }
  }

  Future<void> _confirmWakeProject(
    BuildContext context,
    HibernatedProjectRecord record,
  ) async {
    final plan = await controller.buildWakeProjectPlan(record);
    if (!context.mounted) {
      return;
    }

    final selectedIds = <String>{
      for (final step in plan.steps)
        if (step.command.isSupported &&
            step.status != RestorationStepStatus.succeeded)
          step.command.id,
    };
    if (selectedIds.isEmpty) {
      for (final cmd in plan.supportedCommands) {
        selectedIds.add(cmd.id);
      }
    }

    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final theme = Theme.of(context);
          final colorScheme = theme.colorScheme;
          return AlertDialog(
            title: Text('Wake ${record.repoName}?'),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${record.projectType.label} · ${record.state.label}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      record.repoPath,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (plan.warnings.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.sm),
                      for (final warning in plan.warnings)
                        Text(
                          '• $warning',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.error,
                          ),
                        ),
                    ],
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'Reviewed restoration commands:',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    for (final step in plan.steps)
                      if (step.command.isSupported)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: selectedIds.contains(step.command.id),
                          onChanged: (checked) => setDialogState(() {
                            if (checked ?? false) {
                              selectedIds.add(step.command.id);
                            } else {
                              selectedIds.remove(step.command.id);
                            }
                          }),
                          title: Text(
                            step.command.displayCommand,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '${step.command.description} (${step.status.label})',
                          ),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            'Manual: ${step.command.displayCommand}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                    const SizedBox(height: AppSpacing.sm),
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(WakeProjectPlan.wakeNotice),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop('cancel'),
                child: const Text('Cancel'),
              ),
              if (plan.canUndoFromRecovery)
                OutlinedButton(
                  onPressed: () => Navigator.of(dialogContext).pop('undo'),
                  child: const Text('Restore from Recovery'),
                ),
              FilledButton(
                onPressed: selectedIds.isEmpty
                    ? null
                    : () => Navigator.of(dialogContext).pop('approve'),
                child: const Text('Approve & wake project'),
              ),
            ],
          );
        },
      ),
    );

    if (action == 'approve') {
      await controller.executeWakeProject(
        plan,
        repositories,
        approved: true,
        selectedCommandIds: selectedIds,
      );
    } else if (action == 'undo') {
      await controller.undoHibernation(record, repositories);
    }
  }

  Future<void> _confirmAndRunRestore(
    BuildContext context,
    HibernatedProjectRecord record,
    RestorationCommand command,
  ) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Run ${command.displayCommand}?'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Project: ${record.repoName}'),
              const SizedBox(height: AppSpacing.xs),
              Text('Folder: ${record.repoPath}'),
              const SizedBox(height: AppSpacing.sm),
              Text(command.description),
              const SizedBox(height: AppSpacing.sm),
              const Text(
                'Restoring may need network access, compatible tools installed '
                'on this computer, and available packages. Project Hibernation '
                'is not a backup.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Approve & run'),
          ),
        ],
      ),
    );

    if (approved == true) {
      await controller.runRestorationCommand(record.repoPath, command);
    }
  }
}

class _HibernationNoticeBanner extends StatelessWidget {
  const _HibernationNoticeBanner();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.bedtime_outlined, color: colorScheme.primary, size: 20),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              'Project Hibernation removes only verified regenerable dependency '
              'and build folders to Recovery. Source code, Git history, '
              'configuration, manifests, lock files, and user-created files are '
              'always preserved. Restoring may need network access, compatible '
              'tools, and available packages — hibernation is not a backup.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _HibernationSummaryBar extends StatelessWidget {
  const _HibernationSummaryBar({
    required this.controller,
    required this.inactiveCount,
    required this.retentionOptions,
    required this.inactiveDayOptions,
    required this.onRescan,
    required this.onHibernateInactive,
    this.onManageFolders,
  });

  final DeveloperCacheController controller;
  final int inactiveCount;
  final List<int> retentionOptions;
  final List<int> inactiveDayOptions;
  final Future<void> Function() onRescan;
  final VoidCallback? onHibernateInactive;
  final VoidCallback? onManageFolders;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      title: 'Project Hibernation',
      subtitle:
          '${controller.projectSummaries.length} projects · '
          'Total ${ByteFormatter.format(controller.totalProjectSizeBytes)} · '
          'Recoverable ${ByteFormatter.format(controller.totalProjectBytes)}',
      trailing: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (onManageFolders != null)
            OutlinedButton.icon(
              onPressed: onManageFolders,
              icon: const Icon(Icons.folder_open_outlined, size: 16),
              label: const Text('Folders'),
            ),
          OutlinedButton.icon(
            onPressed: controller.isScanning || controller.isCleaning
                ? null
                : onRescan,
            icon: controller.isScanning
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh, size: 16),
            label: Text(controller.isScanning ? 'Scanning…' : 'Rescan'),
          ),
          FilledButton.icon(
            onPressed: onHibernateInactive,
            icon: const Icon(Icons.bedtime_outlined, size: 16),
            label: Text(
              'Hibernate inactive ($inactiveCount)',
            ),
          ),
        ],
      ),
      child: Wrap(
        spacing: AppSpacing.lg,
        runSpacing: AppSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Inactive for at least '),
              DropdownButton<int>(
                value: inactiveDayOptions.contains(controller.staleDaysThreshold)
                    ? controller.staleDaysThreshold
                    : 90,
                onChanged: controller.isCleaning
                    ? null
                    : (value) {
                        if (value != null) {
                          controller.setStaleDaysThreshold(value);
                        }
                      },
                items: [
                  for (final days in inactiveDayOptions)
                    DropdownMenuItem<int>(
                      value: days,
                      child: Text('$days days'),
                    ),
                ],
              ),
              Text(
                ' (${ByteFormatter.format(controller.inactiveRecoverableBytes)} recoverable)',
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Recovery retention: '),
              DropdownButton<int>(
                value: retentionOptions.contains(controller.devRetentionDays)
                    ? controller.devRetentionDays
                    : 7,
                onChanged: controller.isCleaning
                    ? null
                    : (value) {
                        if (value != null) {
                          controller.setDevRetentionDays(value);
                        }
                      },
                items: [
                  for (final days in retentionOptions)
                    DropdownMenuItem<int>(
                      value: days,
                      child: Text('$days days'),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ProjectsListCard extends StatelessWidget {
  const _ProjectsListCard({
    required this.summaries,
    required this.staleDaysThreshold,
    required this.isBusy,
    required this.onHibernateProject,
    required this.onWakeProject,
  });

  final List<HibernationProjectSummary> summaries;
  final int staleDaysThreshold;
  final bool isBusy;
  final ValueChanged<HibernationProjectSummary> onHibernateProject;
  final ValueChanged<HibernatedProjectRecord> onWakeProject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (summaries.isEmpty) {
      return const AppCard(
        title: 'Projects',
        child: EmptyState(
          icon: Icons.folder_copy_outlined,
          title: 'No projects scanned yet',
          description:
              'Choose development folders and click Rescan to inspect project '
              'types, sizes, last activity, and recoverable build/dependency space.',
        ),
      );
    }

    return AppCard(
      title: 'Development Projects (${summaries.length})',
      subtitle:
          'Ecosystem, total size, last activity, state, recoverable folders, and Git status.',
      child: Column(
        children: [
          for (var i = 0; i < summaries.length; i++) ...[
            if (i > 0) const Divider(height: AppSpacing.lg),
            _ProjectRow(
              project: summaries[i],
              isInactive: summaries[i].isInactive(days: staleDaysThreshold),
              isBusy: isBusy,
              theme: theme,
              colorScheme: colorScheme,
              onHibernate: () => onHibernateProject(summaries[i]),
              onWake: summaries[i].hibernatedRecord == null
                  ? null
                  : () => onWakeProject(summaries[i].hibernatedRecord!),
            ),
          ],
        ],
      ),
    );
  }
}

class _ProjectRow extends StatelessWidget {
  const _ProjectRow({
    required this.project,
    required this.isInactive,
    required this.isBusy,
    required this.theme,
    required this.colorScheme,
    required this.onHibernate,
    this.onWake,
  });

  final HibernationProjectSummary project;
  final bool isInactive;
  final bool isBusy;
  final ThemeData theme;
  final ColorScheme colorScheme;
  final VoidCallback onHibernate;
  final VoidCallback? onWake;

  @override
  Widget build(BuildContext context) {
    final lastActivityText = _formatDate(project.lastActivity);
    final recoverableText = ByteFormatter.format(project.recoverableBytes);
    final totalSizeText = ByteFormatter.format(project.totalSizeBytes);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    project.repo.name,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  _InfoChip(
                    label: project.repo.projectType.label,
                    background: colorScheme.secondaryContainer,
                    foreground: colorScheme.onSecondaryContainer,
                  ),
                  if (isInactive)
                    _InfoChip(
                      label: 'Inactive',
                      background: colorScheme.tertiaryContainer,
                      foreground: colorScheme.onTertiaryContainer,
                    ),
                  _InfoChip(
                    label: project.state.label,
                    background: switch (project.state) {
                      ProjectHibernationState.active =>
                        colorScheme.surfaceContainerHighest,
                      ProjectHibernationState.hibernated =>
                        colorScheme.primaryContainer,
                      ProjectHibernationState.partiallyRestored =>
                        colorScheme.tertiaryContainer,
                    },
                    foreground: switch (project.state) {
                      ProjectHibernationState.active =>
                        colorScheme.onSurfaceVariant,
                      ProjectHibernationState.hibernated =>
                        colorScheme.onPrimaryContainer,
                      ProjectHibernationState.partiallyRestored =>
                        colorScheme.onTertiaryContainer,
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                project.repo.path,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: AppSpacing.md,
                runSpacing: 4,
                children: [
                  Text(
                    'Size: $totalSizeText',
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    'Last activity: $lastActivityText',
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    'Recoverable: $recoverableText',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: project.recoverableBytes > 0
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              if (project.artifacts.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Regenerable: ${project.artifacts.map((a) => '${a.dirName} (${ByteFormatter.format(a.sizeBytes)})').join(' · ')}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (project.gitStatusWarnings.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: 4,
                  children: [
                    for (final warning in project.gitStatusWarnings)
                      _InfoChip(
                        icon: Icons.warning_amber_rounded,
                        label: warning,
                        background: project.hasUncommittedChanges
                            ? colorScheme.errorContainer
                            : colorScheme.surfaceContainerHighest,
                        foreground: project.hasUncommittedChanges
                            ? colorScheme.onErrorContainer
                            : colorScheme.onSurface,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        if (project.state != ProjectHibernationState.active && onWake != null)
          FilledButton.tonalIcon(
            onPressed: isBusy ? null : onWake,
            icon: const Icon(Icons.wb_sunny_outlined, size: 16),
            label: const Text('Wake Project'),
          )
        else
          FilledButton.tonalIcon(
            onPressed:
                isBusy || project.artifacts.isEmpty ? null : onHibernate,
            icon: Icon(
              project.hasUncommittedChanges
                  ? Icons.lock_outline
                  : Icons.bedtime_outlined,
              size: 16,
            ),
            label: Text(
              project.artifacts.isEmpty ? 'Clean' : 'Hibernate',
            ),
          ),
      ],
    );
  }

  static String _formatDate(DateTime? date) {
    if (date == null) {
      return 'Unknown';
    }
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({
    required this.label,
    required this.background,
    required this.foreground,
    this.icon,
  });

  final String label;
  final Color background;
  final Color foreground;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: foreground),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }
}

class _StateFilterBar extends StatelessWidget {
  const _StateFilterBar({
    required this.selectedState,
    required this.onSelected,
  });

  final ProjectHibernationState? selectedState;
  final ValueChanged<ProjectHibernationState?> onSelected;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        FilterChip(
          label: const Text('All'),
          selected: selectedState == null,
          onSelected: (_) => onSelected(null),
        ),
        for (final state in ProjectHibernationState.values)
          FilterChip(
            label: Text(state.label),
            selected: selectedState == state,
            onSelected: (_) => onSelected(state),
          ),
      ],
    );
  }
}

class _RestorationCommandsCard extends StatelessWidget {
  const _RestorationCommandsCard({
    required this.records,
    required this.isRestoring,
    required this.restoringCommandKey,
    required this.onWakeProject,
    required this.onRunCommand,
    required this.onDismissRecord,
  });

  final List<HibernatedProjectRecord> records;
  final bool isRestoring;
  final String? restoringCommandKey;
  final ValueChanged<HibernatedProjectRecord> onWakeProject;
  final void Function(HibernatedProjectRecord, RestorationCommand) onRunCommand;
  final ValueChanged<HibernatedProjectRecord> onDismissRecord;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AppCard(
      title: 'Restoration Manifests',
      subtitle:
          'Waking may need network access, installed tools, and available '
          'packages. Project Hibernation is not a backup.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < records.length; i++) ...[
            if (i > 0) const Divider(height: AppSpacing.lg),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${records[i].repoName} · ${records[i].state.label} · '
                    '${ByteFormatter.format(records[i].freedBytes)} moved to Recovery',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: isRestoring
                      ? null
                      : () => onWakeProject(records[i]),
                  icon: const Icon(Icons.wb_sunny_outlined, size: 16),
                  label: const Text('Wake Project'),
                ),
                const SizedBox(width: AppSpacing.xs),
                IconButton(
                  tooltip: 'Dismiss restoration card',
                  onPressed: () => onDismissRecord(records[i]),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            for (final cmd in records[i].restorationCommands) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cmd.displayCommand,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            cmd.description,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    if (cmd.isSupported)
                      FilledButton.tonalIcon(
                        onPressed: isRestoring
                            ? null
                            : () => onRunCommand(records[i], cmd),
                        icon: restoringCommandKey ==
                                '${records[i].repoPath}::${cmd.id}'
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.play_arrow, size: 16),
                        label: const Text('Run'),
                      )
                    else
                      Text(
                        'Manual step',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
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

class _HibernationResultBanner extends StatelessWidget {
  const _HibernationResultBanner({
    required this.result,
    required this.onUndo,
    required this.onDismiss,
  });

  final DeveloperCleanResult result;
  final VoidCallback? onUndo;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final hasFailures = result.failures.isNotEmpty;
    return AppCard(
      title: 'Hibernated ${result.cleanedCount} '
          '${result.cleanedCount == 1 ? 'folder' : 'folders'} '
          '(${ByteFormatter.format(result.freedBytes)})',
      subtitle: result.retentionDaysUsed != null
          ? 'Moved to Recovery (${result.retentionDaysUsed}-day retention). '
              'Disk space is freed once purged from Recovery.'
          : 'Completed.',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onUndo != null)
            TextButton.icon(
              onPressed: onUndo,
              icon: const Icon(Icons.undo, size: 16),
              label: const Text('Undo'),
            ),
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
      child: hasFailures
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final failure in result.failures)
                  Text('• ${failure.label}: ${failure.reason}'),
              ],
            )
          : const Text(
              'Source code, Git history, configuration, manifests, lock files, '
              'and user-created files were preserved.',
            ),
    );
  }
}

class _WakeResultBanner extends StatelessWidget {
  const _WakeResultBanner({
    required this.result,
    required this.onDismiss,
  });

  final WakeProjectResult result;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final title = result.failedCount == 0
        ? 'Wake Project completed for ${result.manifest.repoName} '
            '(${result.updatedState.label})'
        : 'Wake Project finished with ${result.failedCount} failed '
            '${result.failedCount == 1 ? 'step' : 'steps'} '
            '(${result.updatedState.label})';
    return AppCard(
      title: title,
      subtitle: result.manifest.repoPath,
      trailing: IconButton(
        onPressed: onDismiss,
        icon: const Icon(Icons.close, size: 18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final cmdResult in result.commandResults)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '• ${cmdResult.command.displayCommand}: '
                '${cmdResult.succeeded ? 'Succeeded' : (cmdResult.missingTool ? 'Tool not found' : 'Failed (exit ${cmdResult.exitCode})')}',
              ),
            ),
        ],
      ),
    );
  }
}

class _RestorationResultBanner extends StatelessWidget {
  const _RestorationResultBanner({
    required this.result,
    required this.onDismiss,
  });

  final RestorationRunResult result;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final statusLabel = result.succeeded
        ? 'Restoration succeeded: ${result.command.displayCommand}'
        : result.missingTool
            ? 'Tool not found for ${result.command.displayCommand}'
            : 'Restoration failed (exit ${result.exitCode}): '
                '${result.command.displayCommand}';
    final details = result.stderr.trim().isNotEmpty
        ? result.stderr.trim()
        : result.stdout.trim();

    return AppCard(
      title: statusLabel,
      subtitle: result.projectPath,
      trailing: IconButton(
        onPressed: onDismiss,
        icon: const Icon(Icons.close, size: 18),
      ),
      child: details.isEmpty
          ? const Text('Command finished with no output.')
          : SelectableText(
              details,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                  ),
            ),
    );
  }
}
