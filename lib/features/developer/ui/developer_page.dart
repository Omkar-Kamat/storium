import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_models.dart';
import 'package:storage_keeper/features/developer/ui/dependency_manager_controller.dart';
import 'package:storage_keeper/features/developer/ui/dependency_manager_view.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_view.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/developer/ui/repo_card.dart';
import 'package:storage_keeper/features/developer/ui/repo_maintenance_dialog.dart';

/// Active tab inside [DeveloperPage].
enum _DeveloperTab { repositories, cacheCleaner, dependencies }

/// Developer screen that inspects local Git repositories and reclaims space
/// from regenerable build/dependency folders and global caches.
class DeveloperPage extends StatefulWidget {
  /// Creates a [DeveloperPage].
  const DeveloperPage({
    this.controller,
    this.cacheController,
    this.dependencyController,
    super.key,
  });

  /// Controller managing scan folders, filters, and repository state.
  final DeveloperController? controller;

  /// Optional controller for the Cache & Build Cleaner tab.
  final DeveloperCacheController? cacheController;

  /// Optional controller for the Dependencies tab.
  final DependencyManagerController? dependencyController;

  @override
  State<DeveloperPage> createState() => _DeveloperPageState();
}

class _DeveloperPageState extends State<DeveloperPage> {
  final TextEditingController _searchController = TextEditingController();
  _DeveloperTab _activeTab = _DeveloperTab.repositories;

  @override
  void initState() {
    super.initState();
    widget.controller?.initialize();
    widget.cacheController?.initialize();
  }

  @override
  void didUpdateWidget(covariant DeveloperPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      widget.controller?.initialize();
    }
    if (oldWidget.cacheController != widget.cacheController) {
      widget.cacheController?.initialize();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _showEnterPathDialog(DeveloperController controller) async {
    final pathController = TextEditingController();
    final submitted = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add folder path'),
        content: TextField(
          controller: pathController,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Folder path',
            hintText: '/home/user/StorageKeeperSandbox/Developer',
          ),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(pathController.text),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    pathController.dispose();
    if (submitted != null && submitted.trim().isNotEmpty) {
      await controller.addFolderPath(submitted);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller == null) {
      return const Center(
        child: EmptyState(
          icon: Icons.code_outlined,
          title: 'Developer service unavailable',
          description:
              'Repository scanning is not configured in this environment.',
        ),
      );
    }

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final repos = controller.filteredRepositories;
        final allRepos = controller.allRepositories;

        return Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Developer', style: theme.textTheme.headlineMedium),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'Inspect local Git repositories, fetch remotes, and run safe branch and cache housekeeping.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  if (controller.hasMaintenanceService) ...[
                    OutlinedButton.icon(
                      onPressed: (controller.isScanning ||
                              controller.isFetchingAll ||
                              allRepos.isEmpty)
                          ? null
                          : controller.fetchAllRepositories,
                      icon: const Icon(Icons.sync, size: 18),
                      label: Text(
                        controller.isFetchingAll ? 'Fetching...' : 'Fetch All',
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                  ],
                  OutlinedButton.icon(
                    onPressed: controller.isScanning
                        ? null
                        : controller.addFolderFromPicker,
                    icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                    label: const Text('Add Folder'),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  IconButton(
                    tooltip: 'Enter folder path manually',
                    onPressed: controller.isScanning
                        ? null
                        : () => _showEnterPathDialog(controller),
                    icon: const Icon(Icons.edit_location_alt_outlined),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  PrimaryButton(
                    label: controller.isScanning ? 'Scanning...' : 'Scan Now',
                    icon: Icons.refresh,
                    isLoading: controller.isScanning,
                    onPressed: controller.scanFolders.isEmpty
                        ? null
                        : controller.scan,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              if (widget.cacheController != null ||
                  widget.dependencyController != null) ...[
                SegmentedButton<_DeveloperTab>(
                  segments: [
                    const ButtonSegment<_DeveloperTab>(
                      value: _DeveloperTab.repositories,
                      icon: Icon(Icons.source_outlined),
                      label: Text('Repositories'),
                    ),
                    if (widget.cacheController != null)
                      const ButtonSegment<_DeveloperTab>(
                        value: _DeveloperTab.cacheCleaner,
                        icon: Icon(Icons.cleaning_services_outlined),
                        label: Text('Cache & Build Cleaner'),
                      ),
                    if (widget.dependencyController != null)
                      const ButtonSegment<_DeveloperTab>(
                        value: _DeveloperTab.dependencies,
                        icon: Icon(Icons.inventory_2_outlined),
                        label: Text('Dependencies'),
                      ),
                  ],
                  selected: <_DeveloperTab>{_activeTab},
                  onSelectionChanged: (selection) {
                    final next = selection.first;
                    setState(() => _activeTab = next);
                    final cache = widget.cacheController;
                    if (next == _DeveloperTab.cacheCleaner &&
                        cache != null &&
                        cache.projectArtifacts.isEmpty &&
                        cache.globalCaches.isEmpty &&
                        !cache.isScanning) {
                      cache.scanAll(allRepos);
                    }
                    final deps = widget.dependencyController;
                    if (next == _DeveloperTab.dependencies &&
                        deps != null &&
                        deps.reports.isEmpty &&
                        allRepos.isNotEmpty &&
                        !deps.isScanning) {
                      deps.scanProjects(allRepos);
                    }
                  },
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              if (_activeTab == _DeveloperTab.cacheCleaner &&
                  widget.cacheController != null)
                Expanded(
                  child: DeveloperCacheView(
                    controller: widget.cacheController!,
                    repositories: allRepos,
                  ),
                )
              else if (_activeTab == _DeveloperTab.dependencies &&
                  widget.dependencyController != null)
                Expanded(
                  child: DependencyManagerView(
                    controller: widget.dependencyController!,
                    repositories: allRepos,
                  ),
                )
              else ...[
                _ScanFoldersBar(controller: controller),
                if (controller.errorMessage != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    controller.errorMessage!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                    ),
                  ),
                ],
                if (controller.isScanning && controller.progress != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  _ScanProgressBanner(progress: controller.progress!),
                ],
                if (controller.isFetchingAll &&
                    controller.fetchProgress != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  _FetchProgressBanner(progress: controller.fetchProgress!),
                ],
                if (controller.lastFetchResult != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  _FetchResultBanner(
                    result: controller.lastFetchResult!,
                    onDismiss: controller.dismissFetchResult,
                  ),
                ],
                if (controller.maintenanceMessage != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _MaintenanceMessageBanner(
                    message: controller.maintenanceMessage!,
                    canUndoBranch: controller.lastDeletedBranch != null,
                    onUndo: controller.undoLastBranchDelete,
                    onDismiss: controller.dismissMaintenanceMessage,
                  ),
                ],
                const SizedBox(height: AppSpacing.md),
                _SummaryStrip(controller: controller),
                const SizedBox(height: AppSpacing.md),
                _FilterToolbar(
                  controller: controller,
                  searchController: _searchController,
                ),
                const SizedBox(height: AppSpacing.md),
                Expanded(
                  child: _buildBody(
                    controller: controller,
                    allRepos: allRepos,
                    filteredRepos: repos,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildBody({
    required DeveloperController controller,
    required List<GitRepoInfo> allRepos,
    required List<GitRepoInfo> filteredRepos,
  }) {
    if (controller.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (controller.scanFolders.isEmpty) {
      return Center(
        child: EmptyState(
          icon: Icons.folder_open_outlined,
          title: 'Choose folders to scan',
          description:
              'Add one or more code folders to discover Git repositories, branches, uncommitted work, and regenerable build sizes.',
          actionLabel: 'Add Folder',
          onAction: controller.addFolderFromPicker,
        ),
      );
    }
    if (allRepos.isEmpty && !controller.isScanning) {
      return Center(
        child: EmptyState(
          icon: Icons.source_outlined,
          title: 'No Git repositories found',
          description:
              'No .git repositories were discovered inside the selected folders.',
          actionLabel: 'Scan Again',
          onAction: controller.scan,
        ),
      );
    }
    if (filteredRepos.isEmpty && !controller.isScanning) {
      return Center(
        child: EmptyState(
          icon: Icons.filter_alt_off_outlined,
          title: 'No matching repositories',
          description:
              'Try clearing your search query or active filters.',
          actionLabel: 'Clear Filters',
          onAction: () {
            _searchController.clear();
            controller.clearFilters();
          },
        ),
      );
    }

    final fetchErrors = <String, String>{
      for (final item
          in controller.lastFetchResult?.failures ?? const <GitFetchRepoResult>[])
        if (item.errorMessage != null) item.repoPath: item.errorMessage!,
    };

    return ListView.separated(
      itemCount: filteredRepos.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (context, index) {
        final repo = filteredRepos[index];
        return RepoCard(
          repo: repo,
          fetchError: fetchErrors[repo.path],
          pullEligibility: controller.hasMaintenanceService
              ? controller.evaluatePullEligibility(repo)
              : null,
          onPullFastForward: controller.hasMaintenanceService
              ? () => controller.pullFastForward(repo)
              : null,
          onMaintain: controller.hasMaintenanceService
              ? () => showDialog<void>(
                    context: context,
                    builder: (_) => RepoMaintenanceDialog(
                      controller: controller,
                      repo: repo,
                    ),
                  )
              : null,
        );
      },
    );
  }
}

class _ScanFoldersBar extends StatelessWidget {
  const _ScanFoldersBar({required this.controller});

  final DeveloperController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (controller.scanFolders.isEmpty) {
      return Text(
        'No scan folders configured yet.',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }

    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('Folders:', style: theme.textTheme.labelMedium),
        for (final folder in controller.scanFolders)
          InputChip(
            label: Text(folder),
            onDeleted: controller.isScanning
                ? null
                : () => controller.removeFolder(folder),
          ),
      ],
    );
  }
}

class _ScanProgressBanner extends StatelessWidget {
  const _ScanProgressBanner({required this.progress});

  final DeveloperScanProgress progress;

  @override
  Widget build(BuildContext context) {
    final ratio = progress.totalFolders > 0
        ? progress.scannedFolders / progress.totalFolders
        : 0.0;
    return AppProgressBar(
      value: ratio.clamp(0.0, 1.0),
      label:
          'Scanning (${progress.reposFound} repos found)${progress.currentPath != null ? ' · ${progress.currentPath}' : ''}',
      valueText: '${progress.scannedFolders}/${progress.totalFolders}',
    );
  }
}

class _SummaryStrip extends StatelessWidget {
  const _SummaryStrip({required this.controller});

  final DeveloperController controller;

  @override
  Widget build(BuildContext context) {
    final filtered = controller.filteredRepositories;
    final total = controller.allRepositories;

    return Row(
      children: [
        Expanded(
          child: StatTile(
            label: 'Repositories',
            value: filtered.length == total.length
                ? '${total.length}'
                : '${filtered.length} / ${total.length}',
            subtitle: '${controller.dirtyRepoCount} with uncommitted work',
            icon: Icons.folder_copy_outlined,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: StatTile(
            label: 'Total Size',
            value: ByteFormatter.format(controller.filteredTotalBytes),
            subtitle: 'Across listed repositories',
            icon: Icons.storage_outlined,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: StatTile(
            label: 'Regenerable Build Output',
            value: ByteFormatter.format(controller.filteredRegenerableBytes),
            subtitle: '${controller.staleRepoCount} untouched 90+ days',
            icon: Icons.layers_clear_outlined,
          ),
        ),
      ],
    );
  }
}

class _FilterToolbar extends StatelessWidget {
  const _FilterToolbar({
    required this.controller,
    required this.searchController,
  });

  final DeveloperController controller;
  final TextEditingController searchController;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: searchController,
                onChanged: controller.setSearchQuery,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search, size: 18),
                  hintText: 'Search by name, path, branch, remote, or type...',
                  isDense: true,
                  suffixIcon: controller.searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            searchController.clear();
                            controller.setSearchQuery('');
                          },
                        )
                      : null,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            DropdownButton<ProjectType?>(
              value: controller.selectedProjectType,
              hint: const Text('All types'),
              onChanged: controller.setProjectTypeFilter,
              items: <DropdownMenuItem<ProjectType?>>[
                const DropdownMenuItem<ProjectType?>(
                  child: Text('All types'),
                ),
                for (final type in ProjectType.values)
                  DropdownMenuItem<ProjectType?>(
                    value: type,
                    child: Text(type.label),
                  ),
              ],
            ),
            const SizedBox(width: AppSpacing.md),
            DropdownButton<RepoSortField>(
              value: controller.sortField,
              onChanged: (value) {
                if (value != null) {
                  controller.setSortField(value);
                }
              },
              items: <DropdownMenuItem<RepoSortField>>[
                for (final field in RepoSortField.values)
                  DropdownMenuItem<RepoSortField>(
                    value: field,
                    child: Text('Sort: ${field.label}'),
                  ),
              ],
            ),
            const SizedBox(width: AppSpacing.xs),
            IconButton(
              tooltip: controller.sortAscending ? 'Ascending' : 'Descending',
              onPressed: controller.toggleSortDirection,
              icon: Icon(
                controller.sortAscending
                    ? Icons.arrow_upward
                    : Icons.arrow_downward,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            for (final filter in RepoQuickFilter.values)
              FilterChip(
                label: Text(filter.label),
                selected: controller.activeFilters.contains(filter),
                onSelected: (_) => controller.toggleQuickFilter(filter),
              ),
          ],
        ),
      ],
    );
  }
}

class _FetchProgressBanner extends StatelessWidget {
  const _FetchProgressBanner({required this.progress});

  final GitFetchProgress progress;

  @override
  Widget build(BuildContext context) {
    final ratio = progress.totalCount > 0
        ? progress.completedCount / progress.totalCount
        : 0.0;
    return AppProgressBar(
      value: ratio.clamp(0.0, 1.0),
      label: progress.currentRepoName.isNotEmpty
          ? 'Fetching ${progress.currentRepoName}...'
          : 'Finishing fetch...',
      valueText: '${progress.completedCount}/${progress.totalCount}',
    );
  }
}

class _FetchResultBanner extends StatelessWidget {
  const _FetchResultBanner({
    required this.result,
    required this.onDismiss,
  });

  final GitFetchAllResult result;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasFailures = result.failedCount > 0;

    return Card(
      margin: EdgeInsets.zero,
      color: hasFailures
          ? colorScheme.errorContainer
          : colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  hasFailures
                      ? Icons.warning_amber_rounded
                      : Icons.check_circle_outline,
                  size: 18,
                  color: hasFailures
                      ? colorScheme.onErrorContainer
                      : colorScheme.onSecondaryContainer,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Fetch complete: ${result.succeededCount} succeeded, ${result.failedCount} failed.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: hasFailures
                          ? colorScheme.onErrorContainer
                          : colorScheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss',
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: onDismiss,
                ),
              ],
            ),
            if (hasFailures)
              for (final failure in result.failures)
                Padding(
                  padding: const EdgeInsets.only(top: 2, left: 26),
                  child: Text(
                    '${failure.repoName}: ${failure.errorMessage ?? 'Unknown error'}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _MaintenanceMessageBanner extends StatelessWidget {
  const _MaintenanceMessageBanner({
    required this.message,
    required this.canUndoBranch,
    required this.onUndo,
    required this.onDismiss,
  });

  final String message;
  final bool canUndoBranch;
  final VoidCallback onUndo;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      color: colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(message, style: theme.textTheme.bodySmall),
            ),
            if (canUndoBranch)
              TextButton.icon(
                onPressed: onUndo,
                icon: const Icon(Icons.undo, size: 16),
                label: const Text('Undo'),
              ),
            IconButton(
              tooltip: 'Dismiss',
              icon: const Icon(Icons.close, size: 16),
              onPressed: onDismiss,
            ),
          ],
        ),
      ),
    );
  }
}
