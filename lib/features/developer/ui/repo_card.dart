import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_models.dart';

/// Card displaying Git status, metadata, size breakdown, and optional
/// maintenance actions for a repository.
class RepoCard extends StatelessWidget {
  /// Creates a [RepoCard].
  const RepoCard({
    required this.repo,
    this.now,
    this.onMaintain,
    this.onPullFastForward,
    this.pullEligibility,
    this.fetchError,
    super.key,
  });

  /// Repository snapshot to display.
  final GitRepoInfo repo;

  /// Optional reference timestamp for relative age formatting.
  final DateTime? now;

  /// Optional callback to open the repository maintenance dialog.
  final VoidCallback? onMaintain;

  /// Optional callback to run a clean fast-forward pull.
  final VoidCallback? onPullFastForward;

  /// Pre-evaluated fast-forward pull eligibility.
  final GitPullEligibility? pullEligibility;

  /// Optional per-repository fetch error from the latest batch fetch.
  final String? fetchError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final referenceNow = now ?? DateTime.now();
    final isStale = repo.isStale(now: referenceNow);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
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
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            repo.name,
                            style: theme.textTheme.titleMedium,
                          ),
                          _TagPill(
                            label: repo.projectType.label,
                            backgroundColor: colorScheme.primaryContainer,
                            foregroundColor: colorScheme.onPrimaryContainer,
                          ),
                          if (repo.isNested)
                            _TagPill(
                              label: 'Nested',
                              backgroundColor:
                                  colorScheme.surfaceContainerHighest,
                              foregroundColor: colorScheme.onSurfaceVariant,
                            ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        repo.path,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      ByteFormatter.format(repo.sizeBytes),
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      repo.regenerableBytes > 0
                          ? '${ByteFormatter.format(repo.regenerableBytes)} regenerable'
                          : '0 B regenerable',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: repo.regenerableBytes > 0
                            ? colorScheme.primary
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                _MetaBadge(
                  icon: Icons.account_tree_outlined,
                  label: repo.currentBranch,
                ),
                _MetaBadge(
                  icon: Icons.cloud_outlined,
                  label: repo.remoteUrl != null
                      ? '${repo.remoteName ?? 'remote'}: ${repo.remoteUrl}'
                      : 'No remote',
                ),
                _MetaBadge(
                  icon: Icons.schedule_outlined,
                  label: _formatLastCommit(repo.lastCommitDate, referenceNow),
                  highlightWarning: isStale,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                _StatusBadge(
                  label: repo.hasUncommittedChanges
                      ? '${repo.uncommittedCount} uncommitted'
                      : 'Clean working tree',
                  isWarning: repo.hasUncommittedChanges,
                ),
                if (repo.unpushedCommits > 0)
                  _StatusBadge(
                    label: '${repo.unpushedCommits} unpushed',
                    isWarning: true,
                  ),
                if (repo.commitsBehind > 0)
                  _StatusBadge(
                    label: '${repo.commitsBehind} behind remote',
                    isWarning: true,
                  ),
                if (repo.regenerableDirs.isNotEmpty)
                  _MetaBadge(
                    icon: Icons.folder_delete_outlined,
                    label: 'Build/deps: ${repo.regenerableDirs.join(', ')}',
                  ),
              ],
            ),
            if (fetchError != null && fetchError!.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Fetch error: $fetchError',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.error,
                ),
              ),
            ],
            if (onMaintain != null || onPullFastForward != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onPullFastForward != null && repo.commitsBehind > 0) ...[
                    OutlinedButton.icon(
                      onPressed: pullEligibility == GitPullEligibility.eligible
                          ? onPullFastForward
                          : null,
                      icon: const Icon(Icons.download_outlined, size: 16),
                      label: Text(
                        pullEligibility == GitPullEligibility.eligible
                            ? 'Pull (FF)'
                            : 'Pull blocked',
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                  ],
                  if (onMaintain != null)
                    OutlinedButton.icon(
                      onPressed: onMaintain,
                      icon: const Icon(Icons.build_outlined, size: 16),
                      label: const Text('Maintain'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _formatLastCommit(DateTime? date, DateTime now) {
    if (date == null) {
      return 'No commits yet';
    }
    final yyyy = date.year.toString().padLeft(4, '0');
    final mm = date.month.toString().padLeft(2, '0');
    final dd = date.day.toString().padLeft(2, '0');
    final days = now.difference(date).inDays;
    final age = days <= 0
        ? 'today'
        : days == 1
            ? '1d ago'
            : '${days}d ago';
    return 'Last commit $yyyy-$mm-$dd ($age)';
  }
}

class _TagPill extends StatelessWidget {
  const _TagPill({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final String label;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: 2,
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: foregroundColor,
                fontWeight: FontWeight.w600,
              ),
        ),
      ),
    );
  }
}

class _MetaBadge extends StatelessWidget {
  const _MetaBadge({
    required this.icon,
    required this.label,
    this.highlightWarning = false,
  });

  final IconData icon;
  final String label;
  final bool highlightWarning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textColor =
        highlightWarning ? colorScheme.error : colorScheme.onSurfaceVariant;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: textColor),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(color: textColor),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.label,
    required this.isWarning,
  });

  final String label;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bg = isWarning
        ? colorScheme.errorContainer.withValues(alpha: 0.65)
        : colorScheme.surfaceContainerHighest;
    final fg =
        isWarning ? colorScheme.onErrorContainer : colorScheme.onSurfaceVariant;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: 3,
        ),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: fg,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
