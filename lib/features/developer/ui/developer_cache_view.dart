import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_controller.dart';

/// View for reclaiming space from regenerable project folders, global caches,
/// old SDK versions, and optional Docker resources.
class DeveloperCacheView extends StatelessWidget {
  /// Creates a [DeveloperCacheView].
  const DeveloperCacheView({
    required this.controller,
    required this.repositories,
    super.key,
  });

  /// Cache cleaner controller.
  final DeveloperCacheController controller;

  /// Discovered repositories from the Repositories tab.
  final List<GitRepoInfo> repositories;

  static const List<int> _retentionOptions = <int>[3, 7, 14, 30];
  static const List<int> _staleDayOptions = <int>[30, 60, 90, 180];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;

        return ListView(
          children: [
            _SummaryAndRetentionBar(
              controller: controller,
              retentionOptions: _retentionOptions,
              onRescan: () => controller.scanAll(repositories),
            ),
            const SizedBox(height: AppSpacing.md),
            _StaleProjectsCard(
              controller: controller,
              staleDayOptions: _staleDayOptions,
              onDryRun: () => _showStalePlanDialog(context, dryRunOnly: true),
              onCleanStale: () =>
                  _showStalePlanDialog(context, dryRunOnly: false),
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
              _CleanResultBanner(
                result: controller.lastCleanResult!,
                onUndo: controller.lastCleanResult!.trashedEntries.isNotEmpty &&
                        !controller.isCleaning
                    ? () => controller.undoLastTrash(repositories)
                    : null,
                onDismiss: controller.clearLastResult,
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            _ProjectArtifactsSection(
              controller: controller,
              onCleanSelected: () => _confirmAndCleanProjects(context),
            ),
            const SizedBox(height: AppSpacing.md),
            _GlobalCachesSection(
              controller: controller,
              onCleanSelected: () => _confirmAndCleanGlobalCaches(context),
            ),
            const SizedBox(height: AppSpacing.md),
            _DockerSection(
              controller: controller,
              onCleanSelected: () => _confirmAndCleanDocker(context),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showStalePlanDialog(
    BuildContext context, {
    required bool dryRunOnly,
  }) async {
    var includeDirty = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final plan = controller.buildStaleDryRun(
            repositories,
            includeDirtyWithConfirmation: includeDirty,
          );
          return AlertDialog(
            title: Text(
              dryRunOnly
                  ? 'Dry Run: Projects untouched in ${plan.daysThreshold} days'
                  : 'Clean projects untouched in ${plan.daysThreshold} days',
            ),
            content: SizedBox(
              width: 540,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${plan.staleRepoCount} repositories untouched for '
                      '${plan.daysThreshold}+ days. '
                      '${plan.eligibleItems.length} folders '
                      '(${ByteFormatter.format(plan.totalBytes)}) ready for '
                      'Safe Trash (${controller.devRetentionDays}-day retention).',
                    ),
                    if (plan.skippedDirtyItems.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.sm),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: includeDirty,
                        onChanged: (value) => setDialogState(
                          () => includeDirty = value ?? false,
                        ),
                        title: Text(
                          'Include ${plan.skippedDirtyItems.length} folders in '
                          'dirty Git repositories '
                          '(${ByteFormatter.format(plan.skippedDirtyBytes)})',
                        ),
                        subtitle: const Text(
                          'Explicit confirmation required because these repos '
                          'have uncommitted changes.',
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.md),
                    if (plan.eligibleItems.isEmpty)
                      const Text('No eligible regenerable folders found.')
                    else
                      for (final item in plan.eligibleItems.take(12))
                        Padding(
                          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${item.repoName}/${item.dirName} '
                                  '(${item.rebuildCommand})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Text(ByteFormatter.format(item.sizeBytes)),
                            ],
                          ),
                        ),
                    if (plan.eligibleItems.length > 12)
                      Text(
                        '...and ${plan.eligibleItems.length - 12} more folders.',
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(dryRunOnly ? 'Close' : 'Cancel'),
              ),
              if (!dryRunOnly && plan.eligibleItems.isNotEmpty)
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: Text(
                    'Move ${plan.eligibleItems.length} to Safe Trash',
                  ),
                ),
            ],
          );
        },
      ),
    );

    if (confirmed == true) {
      await controller.cleanStaleProjects(
        repositories,
        includeDirtyWithConfirmation: includeDirty,
      );
    }
  }

  Future<void> _confirmAndCleanProjects(BuildContext context) async {
    final dirtyItems = controller.selectedDirtyArtifacts;
    var confirmedDirty = false;
    if (dirtyItems.isNotEmpty) {
      final allowDirty = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Confirm dirty Git repositories'),
          content: Text(
            '${dirtyItems.length} selected folder(s) belong to repositories '
            'with uncommitted or untracked changes:\n\n'
            '${dirtyItems.map((e) => '• ${e.repoName}/${e.dirName}').join('\n')}\n\n'
            'Source files and .git are never touched, and items go to Safe '
            'Trash (${controller.devRetentionDays}-day retention). Proceed?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Confirm & Move to Safe Trash'),
            ),
          ],
        ),
      );
      if (allowDirty != true) {
        return;
      }
      confirmedDirty = true;
    }

    await controller.cleanSelectedProjectArtifacts(
      confirmedDirtyRepos: confirmedDirty,
    );
  }

  Future<void> _confirmAndCleanGlobalCaches(BuildContext context) async {
    final count = controller.selectedGlobalIds.length;
    final bytes = ByteFormatter.format(controller.selectedGlobalBytes);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Move global caches to Safe Trash?'),
        content: Text(
          'Move $count selected global cache(s) ($bytes) to Safe Trash with '
          '${controller.devRetentionDays}-day retention? They can be restored '
          'from Safe Trash or regenerated by your package manager.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Move to Safe Trash'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.cleanSelectedGlobalCaches();
    }
  }

  Future<void> _confirmAndCleanDocker(BuildContext context) async {
    final selected = controller.dockerSummary.items
        .where((item) => controller.selectedDockerIds.contains(item.id))
        .toList(growable: false);
    if (selected.isEmpty) {
      return;
    }
    final previews = selected
        .map((item) => '• ${item.dockerCommandPreview ?? item.name}')
        .join('\n');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm Docker cleanup commands'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Docker removes resources directly via its own CLI (not Safe '
                  'Trash). The following commands will run:',
                ),
                const SizedBox(height: AppSpacing.sm),
                SelectableText(
                  previews,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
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
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('Run ${selected.length} Docker Command(s)'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.cleanSelectedDockerItems();
    }
  }
}

class _SummaryAndRetentionBar extends StatelessWidget {
  const _SummaryAndRetentionBar({
    required this.controller,
    required this.retentionOptions,
    required this.onRescan,
  });

  final DeveloperCacheController controller;
  final List<int> retentionOptions;
  final VoidCallback onRescan;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      title: 'Reclaimable Developer Space',
      subtitle:
          'Per-project: ${ByteFormatter.format(controller.totalProjectBytes)} • '
          'Global caches: ${ByteFormatter.format(controller.totalGlobalBytes)}'
          '${controller.includeDocker ? ' • Docker: ${ByteFormatter.format(controller.dockerSummary.totalBytes)}' : ''}',
      trailing: Wrap(
        spacing: AppSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text('Dev Trash retention:'),
          DropdownButton<int>(
            value: retentionOptions.contains(controller.devRetentionDays)
                ? controller.devRetentionDays
                : 7,
            items: [
              for (final days in retentionOptions)
                DropdownMenuItem(value: days, child: Text('$days days')),
            ],
            onChanged: controller.isCleaning
                ? null
                : (value) {
                    if (value != null) {
                      controller.setDevRetentionDays(value);
                    }
                  },
          ),
          OutlinedButton.icon(
            onPressed: controller.isScanning ? null : onRescan,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(controller.isScanning ? 'Scanning...' : 'Scan Caches'),
          ),
        ],
      ),
      child: const Text(
        'Source files, .git folders, and untracked files are never touched. '
        'All local removals go through Safe Trash.',
      ),
    );
  }
}

class _StaleProjectsCard extends StatelessWidget {
  const _StaleProjectsCard({
    required this.controller,
    required this.staleDayOptions,
    required this.onDryRun,
    required this.onCleanStale,
  });

  final DeveloperCacheController controller;
  final List<int> staleDayOptions;
  final VoidCallback onDryRun;
  final VoidCallback onCleanStale;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      title: 'Clean projects not touched in N days',
      subtitle:
          'Targets only regenerable build/dependency folders in stale, clean Git repositories.',
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text('Not touched in:'),
          DropdownButton<int>(
            value: staleDayOptions.contains(controller.staleDaysThreshold)
                ? controller.staleDaysThreshold
                : 90,
            items: [
              for (final days in staleDayOptions)
                DropdownMenuItem(value: days, child: Text('$days days')),
            ],
            onChanged: (value) {
              if (value != null) {
                controller.setStaleDaysThreshold(value);
              }
            },
          ),
          OutlinedButton.icon(
            onPressed: controller.projectArtifacts.isEmpty ? null : onDryRun,
            icon: const Icon(Icons.preview_outlined, size: 18),
            label: const Text('Dry Run'),
          ),
          FilledButton.icon(
            onPressed:
                controller.projectArtifacts.isEmpty || controller.isCleaning
                    ? null
                    : onCleanStale,
            icon: const Icon(Icons.cleaning_services_outlined, size: 18),
            label: const Text('Clean Stale Projects'),
          ),
        ],
      ),
    );
  }
}

class _CleanResultBanner extends StatelessWidget {
  const _CleanResultBanner({
    required this.result,
    required this.onUndo,
    required this.onDismiss,
  });

  final DeveloperCleanResult result;
  final VoidCallback? onUndo;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final retentionNote = result.retentionDaysUsed != null
        ? ' (${result.retentionDaysUsed}-day Safe Trash retention)'
        : '';
    return AppCard(
      title: 'Cleanup complete',
      subtitle:
          'Cleaned ${result.cleanedCount} item(s), freed '
          '${ByteFormatter.format(result.freedBytes)}$retentionNote'
          '${result.failures.isNotEmpty ? ' • ${result.failures.length} skipped/failed' : ''}',
      trailing: Wrap(
        spacing: AppSpacing.sm,
        children: [
          if (onUndo != null)
            OutlinedButton.icon(
              onPressed: onUndo,
              icon: const Icon(Icons.undo, size: 18),
              label: const Text('Undo'),
            ),
          TextButton(onPressed: onDismiss, child: const Text('Dismiss')),
        ],
      ),
      child: result.failures.isEmpty
          ? const SizedBox.shrink()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final failure in result.failures.take(4))
                  Text('${failure.label}: ${failure.reason}'),
              ],
            ),
    );
  }
}

class _ProjectArtifactsSection extends StatelessWidget {
  const _ProjectArtifactsSection({
    required this.controller,
    required this.onCleanSelected,
  });

  final DeveloperCacheController controller;
  final VoidCallback onCleanSelected;

  @override
  Widget build(BuildContext context) {
    final artifacts = controller.projectArtifacts;
    return AppCard(
      title: 'Per-Project Build & Dependency Folders (${artifacts.length})',
      subtitle:
          'Dirty repositories require explicit confirmation before cleaning.',
      trailing: Wrap(
        spacing: AppSpacing.sm,
        children: [
          TextButton(
            onPressed: artifacts.isEmpty
                ? null
                : controller.selectAllCleanProjectArtifacts,
            child: const Text('Select Clean'),
          ),
          FilledButton(
            onPressed:
                controller.selectedProjectIds.isEmpty || controller.isCleaning
                    ? null
                    : onCleanSelected,
            child: Text(
              'Move Selected (${ByteFormatter.format(controller.selectedProjectBytes)})',
            ),
          ),
        ],
      ),
      child: artifacts.isEmpty
          ? const Text('No regenerable project folders found.')
          : Column(
              children: [
                for (final item in artifacts)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: controller.selectedProjectIds.contains(item.id),
                    onChanged: (_) => controller.toggleProjectArtifact(item.id),
                    title: Text(
                      '${item.repoName} / ${item.dirName} '
                      '(${ByteFormatter.format(item.sizeBytes)})',
                    ),
                    subtitle: Text(
                      '${item.isSafeByDefault ? 'Git clean' : 'Git dirty (requires confirmation)'} • '
                      'Last activity: ${_formatDate(item.lastActivity)} • '
                      'Rebuild: ${item.rebuildCommand}',
                    ),
                  ),
              ],
            ),
    );
  }
}

class _GlobalCachesSection extends StatelessWidget {
  const _GlobalCachesSection({
    required this.controller,
    required this.onCleanSelected,
  });

  final DeveloperCacheController controller;
  final VoidCallback onCleanSelected;

  @override
  Widget build(BuildContext context) {
    final items = controller.globalCaches;
    return AppCard(
      title: 'Global Package, Toolchain & Old SDK Caches (${items.length})',
      subtitle:
          'Package manager caches, language toolchain caches, and older SDK versions.',
      trailing: FilledButton(
        onPressed:
            controller.selectedGlobalIds.isEmpty || controller.isCleaning
                ? null
                : onCleanSelected,
        child: Text(
          'Move Selected (${ByteFormatter.format(controller.selectedGlobalBytes)})',
        ),
      ),
      child: items.isEmpty
          ? const Text('No global developer caches detected.')
          : Column(
              children: [
                for (final item in items)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: controller.selectedGlobalIds.contains(item.id),
                    onChanged: (_) => controller.toggleGlobalCache(item.id),
                    title: Text(
                      '${item.name} (${ByteFormatter.format(item.sizeBytes)})',
                    ),
                    subtitle: Text(
                      '${item.categoryLabel} • '
                      'Last activity: ${_formatDate(item.lastActivity)} • '
                      'Rebuild: ${item.rebuildCommand}',
                    ),
                  ),
              ],
            ),
    );
  }
}

class _DockerSection extends StatelessWidget {
  const _DockerSection({
    required this.controller,
    required this.onCleanSelected,
  });

  final DeveloperCacheController controller;
  final VoidCallback onCleanSelected;

  @override
  Widget build(BuildContext context) {
    final summary = controller.dockerSummary;
    return AppCard(
      title: 'Docker Containers, Images & Volumes (Optional)',
      subtitle: 'Uses Docker\'s own CLI commands with an explicit preview.',
      trailing: Switch(
        value: controller.includeDocker,
        onChanged: controller.isInspectingDocker
            ? null
            : (value) => controller.setIncludeDocker(enabled: value),
      ),
      child: !controller.includeDocker
          ? const Text('Enable to inspect stopped containers, images, and unused volumes.')
          : controller.isInspectingDocker
              ? const LinearProgressIndicator()
              : !summary.isInstalled || !summary.isDaemonRunning
                  ? Text(summary.errorMessage ?? 'Docker unavailable.')
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (summary.items.isEmpty)
                          const Text('No unused Docker resources found.')
                        else ...[
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton(
                              onPressed: controller.selectedDockerIds.isEmpty ||
                                      controller.isCleaning
                                  ? null
                                  : onCleanSelected,
                              child: Text(
                                'Run Docker Clean (${ByteFormatter.format(controller.selectedDockerBytes)})',
                              ),
                            ),
                          ),
                          for (final item in summary.items)
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              value:
                                  controller.selectedDockerIds.contains(item.id),
                              onChanged: (_) =>
                                  controller.toggleDockerItem(item.id),
                              title: Text(
                                '${item.name} (${ByteFormatter.format(item.sizeBytes)})',
                              ),
                              subtitle: Text(
                                'Command: ${item.dockerCommandPreview} • '
                                'Restore: ${item.rebuildCommand}',
                              ),
                            ),
                        ],
                      ],
                    ),
    );
  }
}

String _formatDate(DateTime? date) {
  if (date == null) {
    return 'Unknown';
  }
  final local = date.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}
