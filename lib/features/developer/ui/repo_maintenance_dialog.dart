import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_models.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';

/// Modal dialog presenting safe Git housekeeping actions for a single
/// repository: fast-forward pull, merged/stale branch deletion with action-log
/// undo, old stash inspection, unpushed-work warnings, and large-history
/// cleanup suggestions.
class RepoMaintenanceDialog extends StatefulWidget {
  /// Creates a [RepoMaintenanceDialog].
  const RepoMaintenanceDialog({
    required this.controller,
    required this.repo,
    super.key,
  });

  /// Controller managing repository maintenance state.
  final DeveloperController controller;

  /// Repository being inspected and maintained.
  final GitRepoInfo repo;

  @override
  State<RepoMaintenanceDialog> createState() => _RepoMaintenanceDialogState();
}

class _RepoMaintenanceDialogState extends State<RepoMaintenanceDialog> {
  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() {
      if (mounted) {
        widget.controller.inspectRepository(widget.repo);
      }
    });
  }

  Future<void> _confirmAndDeleteBranch(
    GitBranchInfo branch,
    RepoMaintenanceDetails details,
  ) async {
    final hasUnpushed =
        details.hasUnpushedOrDirtyWork || branch.unpushedCommits > 0;
    final needsForce = !branch.isMerged;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete branch "${branch.name}"?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Tip commit ${branch.shortCommitId} will be recorded in the action log so you can recreate this branch with Undo.',
            ),
            if (needsForce) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                'This branch is not merged into ${details.defaultBranch ?? 'the default branch'} and requires force deletion (-D).',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (hasUnpushed) ...[
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Warning: Unpushed or uncommitted work detected in this repository. Verify before deleting.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(needsForce ? 'Force Delete Branch' : 'Delete Branch'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await widget.controller.deleteBranch(
        repo: widget.repo,
        branch: branch,
        force: needsForce,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 680),
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) {
            final details = widget.controller.selectedRepoDetails;
            final isInspecting = widget.controller.isInspectingRepo;
            final eligibility = widget.controller.evaluatePullEligibility(
              widget.repo,
            );
            final deletedBranch = widget.controller.lastDeletedBranch;
            final showUndoBanner = deletedBranch != null &&
                deletedBranch.repoPath == widget.repo.path;

            return Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Maintain ${widget.repo.name}',
                              style: theme.textTheme.titleLarge,
                            ),
                            Text(
                              widget.repo.path,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: isInspecting
                            ? null
                            : () =>
                                widget.controller.inspectRepository(widget.repo),
                        icon: const Icon(Icons.refresh),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  if (widget.repo.unpushedCommits > 0 ||
                      widget.repo.hasUncommittedChanges) ...[
                    _WarningBanner(
                      message:
                          'Unpushed work warning: ${widget.repo.unpushedCommits} unpushed commit(s) and ${widget.repo.uncommittedCount} uncommitted change(s). Review carefully before any risky action.',
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  if (showUndoBanner) ...[
                    _UndoBranchBanner(
                      branch: deletedBranch,
                      onUndo: () => widget.controller.undoLastBranchDelete(
                        repoToRefresh: widget.repo,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  Expanded(
                    child: isInspecting && details == null
                        ? const Center(child: CircularProgressIndicator())
                        : details == null
                            ? const Center(
                                child: Text(
                                  'Unable to inspect repository details.',
                                ),
                              )
                            : ListView(
                                children: [
                                  _PullSection(
                                    repo: widget.repo,
                                    eligibility: eligibility,
                                    onPull: () => widget.controller
                                        .pullFastForward(widget.repo),
                                  ),
                                  const SizedBox(height: AppSpacing.md),
                                  _BranchesSection(
                                    details: details,
                                    onDelete: (branch) =>
                                        _confirmAndDeleteBranch(branch, details),
                                  ),
                                  const SizedBox(height: AppSpacing.md),
                                  _StashesSection(details: details),
                                  const SizedBox(height: AppSpacing.md),
                                  _HistorySection(report: details.historyReport),
                                ],
                              ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _WarningBanner extends StatelessWidget {
  const _WarningBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            Icons.warning_amber_rounded,
            size: 18,
            color: colorScheme.onErrorContainer,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onErrorContainer,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UndoBranchBanner extends StatelessWidget {
  const _UndoBranchBanner({
    required this.branch,
    required this.onUndo,
  });

  final BranchDeleteResult branch;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final shortSha = branch.commitId.length > 7
        ? branch.commitId.substring(0, 7)
        : branch.commitId;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Deleted "${branch.branchName}" ($shortSha). Recorded in action log.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSecondaryContainer,
                  ),
            ),
          ),
          TextButton.icon(
            onPressed: onUndo,
            icon: const Icon(Icons.undo, size: 16),
            label: const Text('Undo'),
          ),
        ],
      ),
    );
  }
}

class _PullSection extends StatelessWidget {
  const _PullSection({
    required this.repo,
    required this.eligibility,
    required this.onPull,
  });

  final GitRepoInfo repo;
  final GitPullEligibility eligibility;
  final VoidCallback onPull;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusText = switch (eligibility) {
      GitPullEligibility.eligible =>
        'Working tree is clean and ${repo.commitsBehind} commit(s) can be fast-forwarded.',
      GitPullEligibility.alreadyUpToDate =>
        'Working tree is clean and up to date with upstream.',
      GitPullEligibility.dirtyWorkingTree =>
        'Pull blocked: working tree has ${repo.uncommittedCount} uncommitted change(s).',
      GitPullEligibility.notFastForward =>
        'Pull blocked: branch has ${repo.unpushedCommits} unpushed commit(s) and is not a simple fast-forward.',
      GitPullEligibility.detachedHead =>
        'Pull blocked: HEAD is detached.',
      GitPullEligibility.noRemote =>
        'Pull unavailable: no remote configured.',
    };

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Fast-Forward Pull', style: theme.textTheme.titleSmall),
                  const SizedBox(height: AppSpacing.xs),
                  Text(statusText, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            FilledButton.icon(
              onPressed: eligibility == GitPullEligibility.eligible
                  ? onPull
                  : null,
              icon: const Icon(Icons.download_outlined, size: 18),
              label: const Text('Pull (FF-only)'),
            ),
          ],
        ),
      ),
    );
  }
}

class _BranchesSection extends StatelessWidget {
  const _BranchesSection({
    required this.details,
    required this.onDelete,
  });

  final RepoMaintenanceDetails details;
  final void Function(GitBranchInfo branch) onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final deletable = details.deletableBranches;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Merged & Stale Local Branches (${deletable.length})',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Default (${details.defaultBranch ?? 'none'}) and protected branches are never offered for deletion.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (deletable.isEmpty)
              const Text('No merged or stale local branches to clean up.')
            else
              for (final branch in deletable)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(branch.name),
                  subtitle: Text(
                    '${branch.shortCommitId} · ${branch.isMerged ? 'Merged' : 'Unmerged'}'
                    '${branch.isStale ? ' · Stale (90+ days)' : ''}',
                  ),
                  trailing: OutlinedButton.icon(
                    onPressed: () => onDelete(branch),
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: const Text('Delete'),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _StashesSection extends StatelessWidget {
  const _StashesSection({required this.details});

  final RepoMaintenanceDetails details;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final stashes = details.stashes;
    final oldCount = details.oldStashes.length;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Stashes (${stashes.length}${oldCount > 0 ? ', $oldCount old' : ''})',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.sm),
            if (stashes.isEmpty)
              const Text('No stashes found.')
            else
              for (final stash in stashes)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${stash.refName}: ${stash.message}'),
                  subtitle: Text('${stash.ageDays} day(s) old'),
                  trailing: stash.isOld
                      ? Chip(
                          label: const Text('Old stash'),
                          backgroundColor: colorScheme.tertiaryContainer,
                        )
                      : null,
                ),
          ],
        ),
      ),
    );
  }
}

class _HistorySection extends StatelessWidget {
  const _HistorySection({required this.report});

  final GitHistoryReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('Repository History Size', style: theme.textTheme.titleSmall),
                const SizedBox(width: AppSpacing.sm),
                if (report.isUnusuallyLarge)
                  Chip(
                    label: const Text('Unusually large'),
                    backgroundColor: colorScheme.errorContainer,
                    labelStyle: TextStyle(color: colorScheme.onErrorContainer),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '.git folder: ${ByteFormatter.format(report.gitDirBytes)} · '
              'Packs: ${report.packCount} (${ByteFormatter.format(report.packBytes)}) · '
              'Loose objects: ${report.looseObjects}',
              style: theme.textTheme.bodySmall,
            ),
            if (report.suggestions.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Safe Clean-Up Suggestions (never rewrites history automatically):',
                style: theme.textTheme.labelMedium,
              ),
              const SizedBox(height: AppSpacing.xs),
              for (final suggestion in report.suggestions)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Container(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                suggestion.title,
                                style: theme.textTheme.labelLarge,
                              ),
                            ),
                            if (suggestion.rewritesHistory)
                              Text(
                                'Manual only',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colorScheme.error,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          suggestion.description,
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Row(
                          children: [
                            Expanded(
                              child: SelectableText(
                                suggestion.command,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Copy command',
                              icon: const Icon(Icons.copy, size: 16),
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: suggestion.command),
                                );
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
