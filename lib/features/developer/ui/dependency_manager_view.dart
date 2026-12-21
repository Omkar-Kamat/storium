import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/developer/domain/dependency_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/ui/dependency_manager_controller.dart';
import 'package:storage_keeper/features/developer/ui/dependency_update_result_dialog.dart';

/// View for inspecting outdated packages, security advisories, licenses,
/// cross-project shared packages, and safe branch-based updates.
class DependencyManagerView extends StatelessWidget {
  /// Creates a [DependencyManagerView].
  const DependencyManagerView({
    required this.controller,
    required this.repositories,
    super.key,
  });

  /// Controller managing dependency inspection and safe updates.
  final DependencyManagerController controller;

  /// Discovered repositories from the Repositories tab.
  final List<GitRepoInfo> repositories;

  Future<void> _handleUpdate(
    BuildContext context,
    GitRepoInfo repo,
    ProjectDependency dep,
  ) async {
    final result = await controller.updateDependency(
      repo: repo,
      dependency: dep,
      targetVersion: dep.latestVersion,
    );
    if (!context.mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => ListenableBuilder(
        listenable: controller,
        builder: (_, _) => DependencyUpdateResultDialog(
          result: controller.lastUpdateResult ?? result,
          isReverting: controller.isUpdating,
          onRevert: () async {
            await controller.revertUpdate(
              repo: repo,
              result: controller.lastUpdateResult ?? result,
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _HeaderControls(
              controller: controller,
              repositories: repositories,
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
            if (controller.isScanning) ...[
              const SizedBox(height: AppSpacing.md),
              _ScanProgressCard(controller: controller),
            ],
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: ListView(
                children: [
                  _SummaryRow(controller: controller),
                  const SizedBox(height: AppSpacing.md),
                  _FilterBar(controller: controller),
                  const SizedBox(height: AppSpacing.md),
                  if (controller.reports.isEmpty)
                    EmptyState(
                      icon: Icons.inventory_2_outlined,
                      title: repositories.isEmpty
                          ? 'No repositories discovered yet'
                          : 'Ready to inspect dependencies',
                      description: repositories.isEmpty
                          ? 'Scan a developer folder in the Repositories tab first.'
                          : 'Click "Scan Dependencies" to check outdated packages, security advisories, and licenses.',
                    )
                  else if (controller.activeSubView ==
                      DependencySubView.byProject)
                    _ProjectsDependencyList(
                      controller: controller,
                      onUpdate: (repo, dep) =>
                          _handleUpdate(context, repo, dep),
                    )
                  else
                    _CrossProjectList(controller: controller),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _HeaderControls extends StatelessWidget {
  const _HeaderControls({
    required this.controller,
    required this.repositories,
  });

  final DependencyManagerController controller;
  final List<GitRepoInfo> repositories;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        SegmentedButton<DependencySubView>(
          segments: const [
            ButtonSegment<DependencySubView>(
              value: DependencySubView.byProject,
              icon: Icon(Icons.folder_outlined),
              label: Text('By Project'),
            ),
            ButtonSegment<DependencySubView>(
              value: DependencySubView.crossProject,
              icon: Icon(Icons.hub_outlined),
              label: Text('Cross-Project'),
            ),
          ],
          selected: <DependencySubView>{controller.activeSubView},
          onSelectionChanged: (selection) =>
              controller.setSubView(selection.first),
        ),
        PrimaryButton(
          label: controller.isScanning
              ? 'Scanning...'
              : 'Scan Dependencies',
          icon: Icons.manage_search,
          isLoading: controller.isScanning,
          onPressed: repositories.isEmpty || controller.isScanning
              ? null
              : () => controller.scanProjects(repositories),
        ),
      ],
    );
  }
}

class _ScanProgressCard extends StatelessWidget {
  const _ScanProgressCard({required this.controller});

  final DependencyManagerController controller;

  @override
  Widget build(BuildContext context) {
    final total = controller.scanTotal;
    final completed = controller.scanCompleted;
    final progress = total > 0 ? completed / total : null;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            controller.currentScanningRepo.isEmpty
                ? 'Inspecting project dependencies...'
                : 'Inspecting ${controller.currentScanningRepo} ($completed/$total)',
          ),
          const SizedBox(height: AppSpacing.sm),
          if (progress != null)
            AppProgressBar(value: progress)
          else
            const LinearProgressIndicator(),
        ],
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.controller});

  final DependencyManagerController controller;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.md,
      children: [
        SizedBox(
          width: 190,
          child: StatTile(
            label: 'Projects',
            value: '${controller.reports.length}',
            icon: Icons.folder_copy_outlined,
          ),
        ),
        SizedBox(
          width: 190,
          child: StatTile(
            label: 'Outdated',
            value: '${controller.totalOutdatedCount}',
            icon: Icons.system_update_alt_outlined,
          ),
        ),
        SizedBox(
          width: 190,
          child: StatTile(
            label: 'Advisories',
            value: '${controller.totalAdvisoryCount}',
            icon: Icons.security_outlined,
          ),
        ),
        SizedBox(
          width: 220,
          child: StatTile(
            label: 'Shared Cache',
            value: ByteFormatter.format(controller.totalSharedCacheBytes),
            icon: Icons.storage_outlined,
          ),
        ),
      ],
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.controller});

  final DependencyManagerController controller;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 260,
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Filter package, project, or license...',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: controller.setSearchQuery,
          ),
        ),
        if (controller.activeSubView == DependencySubView.byProject) ...[
          FilterChip(
            label: const Text('Outdated only'),
            selected: controller.onlyOutdated,
            onSelected: controller.setOnlyOutdated,
          ),
          FilterChip(
            label: const Text('Has advisories'),
            selected: controller.onlyWithAdvisories,
            onSelected: controller.setOnlyWithAdvisories,
          ),
          for (final sev in const [
            UpdateSeverity.patch,
            UpdateSeverity.minor,
            UpdateSeverity.major,
          ])
            ChoiceChip(
              label: Text(sev.label),
              selected: controller.severityFilter == sev,
              onSelected: (selected) =>
                  controller.setSeverityFilter(selected ? sev : null),
            ),
        ],
      ],
    );
  }
}

class _ProjectsDependencyList extends StatelessWidget {
  const _ProjectsDependencyList({
    required this.controller,
    required this.onUpdate,
  });

  final DependencyManagerController controller;
  final void Function(GitRepoInfo repo, ProjectDependency dep) onUpdate;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: controller.reports.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.md),
      itemBuilder: (context, index) {
        final report = controller.reports[index];
        final deps = controller.filteredDependencies(report);
        return _ProjectDependencyCard(
          report: report,
          dependencies: deps,
          isUpdating: controller.isUpdating,
          onUpdate: (dep) => onUpdate(report.repo, dep),
        );
      },
    );
  }
}

class _ProjectDependencyCard extends StatelessWidget {
  const _ProjectDependencyCard({
    required this.report,
    required this.dependencies,
    required this.isUpdating,
    required this.onUpdate,
  });

  final ProjectDependencyReport report;
  final List<ProjectDependency> dependencies;
  final bool isUpdating;
  final void Function(ProjectDependency dep) onUpdate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(report.repo.name, style: theme.textTheme.titleMedium),
              Chip(label: Text(report.repo.projectType.label)),
              if (report.files.manifestFile != null)
                Chip(label: Text(report.files.manifestFile!)),
              if (report.files.lockFile != null)
                Chip(label: Text(report.files.lockFile!)),
              if (report.outdatedToolStatus == ToolExecutionStatus.missingTool)
                Chip(
                  backgroundColor: colorScheme.errorContainer,
                  label: Text(
                    '${report.files.packageManagerLabel} not installed',
                    style: TextStyle(color: colorScheme.onErrorContainer),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (dependencies.isEmpty)
            Text(
              'No matching dependencies.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            )
          else
            for (final dep in dependencies) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            dep.name,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Current: ${dep.currentVersion ?? '-'}  •  '
                            'Wanted: ${dep.wantedVersion ?? '-'}  •  '
                            'Latest: ${dep.latestVersion ?? '-'}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (dep.advisories.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: AppSpacing.xs,
                              children: [
                                for (final adv in dep.advisories)
                                  Chip(
                                    backgroundColor:
                                        colorScheme.errorContainer,
                                    label: Text(
                                      '${adv.severity.label}: ${adv.id} — ${adv.title}',
                                      style: TextStyle(
                                        color: colorScheme.onErrorContainer,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (dep.license != null) ...[
                      Chip(label: Text(dep.license!)),
                      const SizedBox(width: AppSpacing.sm),
                    ],
                    _SeverityBadge(severity: dep.updateSeverity),
                    const SizedBox(width: AppSpacing.sm),
                    if (dep.isOutdated)
                      OutlinedButton.icon(
                        onPressed: isUpdating ? null : () => onUpdate(dep),
                        icon: const Icon(Icons.upgrade, size: 16),
                        label: const Text('Update'),
                      ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }
}

class _SeverityBadge extends StatelessWidget {
  const _SeverityBadge({required this.severity});

  final UpdateSeverity severity;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final Color bg;
    final Color fg;
    switch (severity) {
      case UpdateSeverity.major:
        bg = colorScheme.errorContainer;
        fg = colorScheme.onErrorContainer;
      case UpdateSeverity.minor:
        bg = colorScheme.tertiaryContainer;
        fg = colorScheme.onTertiaryContainer;
      case UpdateSeverity.patch:
        bg = colorScheme.primaryContainer;
        fg = colorScheme.onPrimaryContainer;
      case UpdateSeverity.none:
      case UpdateSeverity.unknown:
        bg = colorScheme.surfaceContainerHighest;
        fg = colorScheme.onSurfaceVariant;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        severity.label,
        style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _CrossProjectList extends StatelessWidget {
  const _CrossProjectList({required this.controller});

  final DependencyManagerController controller;

  @override
  Widget build(BuildContext context) {
    final usages = controller.filteredCrossProjectUsages;
    if (usages.isEmpty) {
      return const EmptyState(
        icon: Icons.hub_outlined,
        title: 'No shared packages found',
        description:
            'Packages used across two or more projects will appear here with version comparisons and shared cache space.',
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: usages.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (context, index) {
        final usage = usages[index];
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        return AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${usage.packageName} (${usage.ecosystem.label})',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  if (usage.hasVersionMismatch)
                    Chip(
                      backgroundColor: colorScheme.tertiaryContainer,
                      label: Text(
                        '${usage.distinctVersions.length} versions',
                        style: TextStyle(
                          color: colorScheme.onTertiaryContainer,
                        ),
                      ),
                    ),
                  const SizedBox(width: AppSpacing.sm),
                  Chip(label: Text('${usage.projectCount} projects')),
                  const SizedBox(width: AppSpacing.sm),
                  Chip(
                    label: Text(
                      'Cache: ${ByteFormatter.format(usage.sharedCacheBytes)}',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final entry in usage.versionsByProject.entries)
                    Chip(label: Text('${entry.key}: ${entry.value}')),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
