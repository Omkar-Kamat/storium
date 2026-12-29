import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/auth/admin_session_models.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/ui/post_update_cleanup_card.dart';
import 'package:storage_keeper/features/updates/ui/restart_needed_banner.dart';
import 'package:storage_keeper/features/updates/ui/source_status_banner.dart';
import 'package:storage_keeper/features/updates/ui/update_history_dialog.dart';
import 'package:storage_keeper/features/updates/ui/update_install_progress_card.dart';
import 'package:storage_keeper/features/updates/ui/update_list_tile.dart';
import 'package:storage_keeper/features/updates/ui/update_summary_strip.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';

/// Updates screen for checking, installing, and cleaning up System (APT),
/// Snap, and Flatpak updates.
class UpdatesPage extends StatefulWidget {
  /// Creates the [UpdatesPage].
  const UpdatesPage({
    this.controller,
    this.isMaintainMode = false,
    this.showDeveloperToolchains = false,
    super.key,
  });

  /// Optional controller managing update checks and filters.
  final UpdatesController? controller;

  /// Whether to render the simplified V2 Maintain experience (one unified
  /// list for System, Snap, and Flatpak without developer toolchains or
  /// admin cleanup clutter).
  final bool isMaintainMode;

  /// Whether developer toolchain updates (`UpdateSource.developer`) are shown.
  ///
  /// Defaults to `false` so developer toolchain updates stay in Labs.
  final bool showDeveloperToolchains;

  @override
  State<UpdatesPage> createState() => _UpdatesPageState();
}

class _UpdatesPageState extends State<UpdatesPage> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    if (controller != null) {
      unawaited(controller.initialize());
    }
  }

  @override
  void didUpdateWidget(covariant UpdatesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller &&
        widget.controller != null) {
      unawaited(widget.controller!.initialize());
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller == null) {
      return _buildUnconfigured(context);
    }

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final snapshot = controller.snapshot;
        final maintain = widget.isMaintainMode;
        final hideDevToolchains = maintain || !widget.showDeveloperToolchains;
        final visibleAll = hideDevToolchains
            ? controller.maintainUpdates
            : (snapshot?.updates ?? const <PendingUpdate>[]);
        final filtered = hideDevToolchains
            ? controller.filteredMaintainUpdates
            : controller.filteredUpdates;
        final busy = controller.isInstalling || controller.isRunningCleanup;
        final showProgressCard = busy ||
            controller.lastInstallResult != null ||
            controller.lastCleanupResult != null;

        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xl,
                AppSpacing.xl,
                AppSpacing.xl,
                AppSpacing.md,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _HeaderRow(
                      isMaintainMode: maintain,
                      lastCheckedAt: controller.lastCheckedAt,
                      isChecking: controller.isChecking,
                      isBackgroundChecking: controller.isBackgroundChecking,
                      isBusy: busy,
                      pendingCount: visibleAll.length,
                      selectedCount: controller.selectedUpdates.length,
                      historyCount: controller.history.length,
                      onCheckNow: () => unawaited(controller.checkNow()),
                      onInstallSelected: () =>
                          unawaited(controller.installSelected()),
                      onInstallAll: () => unawaited(
                        maintain
                            ? controller.installAllMaintainUpdates()
                            : controller.installAll(),
                      ),
                      onOpenCleanup: maintain
                          ? null
                          : () => unawaited(controller.scanPostUpdateCleanup()),
                      onOpenHistory: () => _showHistoryDialog(
                        context,
                        controller.history,
                        isMaintainMode: maintain,
                      ),
                    ),
                    if (controller.isChecking) ...[
                      const SizedBox(height: AppSpacing.md),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: const LinearProgressIndicator(minHeight: 6),
                      ),
                    ],
                    if (controller.adminSessionStatus != null &&
                        (controller.adminSessionStatus!.state ==
                                AdminSessionState.active ||
                            controller.adminSessionStatus!.state ==
                                AdminSessionState.expired ||
                            controller.adminSessionStatus!.state ==
                                AdminSessionState.revoked)) ...[
                      const SizedBox(height: AppSpacing.md),
                      _AdminSessionBanner(
                        status: controller.adminSessionStatus!,
                        onLockNow: () =>
                            unawaited(controller.lockAdminSession()),
                      ),
                    ],
                    if (controller.showRestartBanner) ...[
                      const SizedBox(height: AppSpacing.md),
                      RestartNeededBanner(
                        onRestartLater: controller.dismissRestartBanner,
                        onRestartNow: () =>
                            unawaited(controller.requestRestart()),
                      ),
                    ],
                    if (controller.errorMessage != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      AppCard(
                        child: Row(
                          children: [
                            Icon(Icons.error_outline, color: colorScheme.error),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                controller.errorMessage!,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (showProgressCard) ...[
                      const SizedBox(height: AppSpacing.md),
                      UpdateInstallProgressCard(
                        isRunning: busy,
                        progress: controller.installProgress,
                        logs: controller.liveLogs,
                        installResult: controller.lastInstallResult,
                        cleanupResult: controller.lastCleanupResult,
                        canRetry: controller.canRetryInstall,
                        onRetry: () =>
                            unawaited(controller.retryLastInstall()),
                      ),
                    ],
                    if (controller.showCleanupPanel) ...[
                      const SizedBox(height: AppSpacing.md),
                      PostUpdateCleanupCard(
                        options: controller.cleanupOptions,
                        selectedIds: controller.selectedCleanupIds,
                        isScanning: controller.isScanningCleanup,
                        isRunning: controller.isRunningCleanup,
                        onToggleOption: controller.toggleCleanupOption,
                        onRunCleanup: () =>
                            unawaited(controller.runSelectedCleanup()),
                        onDismiss: controller.dismissCleanupPanel,
                      ),
                    ],
                    const SizedBox(height: AppSpacing.lg),
                    UpdateSummaryStrip(
                      snapshot: snapshot,
                      includeDeveloper: !maintain,
                    ),
                    if (snapshot != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      SourceStatusBanner(
                        snapshot: snapshot,
                        includeDeveloper: !maintain,
                      ),
                    ],
                    if (maintain) ...[
                      const SizedBox(height: AppSpacing.md),
                      const _HonestRevertNotice(),
                    ],
                    const SizedBox(height: AppSpacing.md),
                    _FilterBar(
                      controller: controller,
                      searchController: _searchController,
                      isMaintainMode: maintain,
                      showDeveloperToolchains:
                          widget.showDeveloperToolchains && !maintain,
                    ),
                    if (filtered.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.sm),
                      _SelectionBar(
                        selectedCount: controller.selectedUpdates.length,
                        filteredCount: filtered.length,
                        enabled: !busy,
                        onSelectAll: controller.selectAllFiltered,
                        onClearSelection: controller.clearSelection,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xl,
                0,
                AppSpacing.xl,
                AppSpacing.xl,
              ),
              sliver: _buildBodySliver(
                context,
                controller,
                snapshot,
                visibleAll,
                filtered,
                busy,
                maintain,
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showHistoryDialog(
    BuildContext context,
    List<UpdateHistoryEntry> entries, {
    bool isMaintainMode = false,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => UpdateHistoryDialog(
        entries: entries,
        title: isMaintainMode ? 'Update history' : 'Update & Cleanup History',
      ),
    );
  }

  Widget _buildBodySliver(
    BuildContext context,
    UpdatesController controller,
    UpdateCheckSnapshot? snapshot,
    List<PendingUpdate> visibleAll,
    List<PendingUpdate> filtered,
    bool busy,
    bool maintain,
  ) {
    if (snapshot == null && controller.isChecking) {
      return const SliverToBoxAdapter(
        child: AppCard(
          child: EmptyState(
            icon: Icons.sync,
            title: 'Checking for updates…',
            description:
                'Inspecting System (APT), Snap, and Flatpak package managers.',
          ),
        ),
      );
    }

    if (snapshot == null && controller.errorMessage != null) {
      return SliverToBoxAdapter(
        child: AppCard(
          child: EmptyState.error(
            title: 'Could not check for updates',
            description: controller.errorMessage!,
            onAction: () => unawaited(controller.checkNow()),
          ),
        ),
      );
    }

    if (snapshot == null) {
      return SliverToBoxAdapter(
        child: AppCard(
          child: EmptyState(
            icon: Icons.system_update_alt_outlined,
            title: 'No update check run yet',
            description:
                'Check for pending System, Snap, and Flatpak updates.',
            actionLabel: 'Check for updates',
            onAction: () => unawaited(controller.checkNow()),
          ),
        ),
      );
    }

    if (visibleAll.isEmpty) {
      return SliverToBoxAdapter(
        child: AppCard(
          child: EmptyState(
            icon: Icons.verified_outlined,
            title: 'Everything is up to date',
            description: maintain
                ? 'No pending updates were found across System (APT), Snap, and Flatpak.'
                : 'No pending updates were found across your available package managers.',
            actionLabel: 'Check again',
            onAction: () => unawaited(controller.checkNow()),
          ),
        ),
      );
    }

    if (filtered.isEmpty) {
      return SliverToBoxAdapter(
        child: AppCard(
          child: EmptyState(
            icon: Icons.filter_list_off_outlined,
            title: 'No updates match your filters',
            description:
                'Try clearing the search query or filters to see all ${visibleAll.length} pending updates.',
            actionLabel: 'Clear filters',
            onAction: () {
              _searchController.clear();
              controller.clearFilters();
            },
          ),
        ),
      );
    }

    return SliverList.separated(
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (context, index) {
        final update = filtered[index];
        return UpdateListTile(
          update: update,
          isSelected: controller.selectedIds.contains(update.id),
          enabled: !busy,
          onToggleSelected: () => controller.toggleSelection(update.id),
        );
      },
    );
  }

  Widget _buildUnconfigured(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Updates', style: theme.textTheme.headlineMedium),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Inspect pending Ubuntu system, Snap, and Flatpak updates.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.lg),
          const AppCard(
            child: EmptyState(
              icon: Icons.system_update_alt_outlined,
              title: 'Update service not wired',
              description:
                  'Available system and application updates will be listed here.',
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({
    required this.isMaintainMode,
    required this.lastCheckedAt,
    required this.isChecking,
    required this.isBackgroundChecking,
    required this.isBusy,
    required this.pendingCount,
    required this.selectedCount,
    required this.historyCount,
    required this.onCheckNow,
    required this.onInstallSelected,
    required this.onInstallAll,
    required this.onOpenCleanup,
    required this.onOpenHistory,
  });

  final bool isMaintainMode;
  final DateTime? lastCheckedAt;
  final bool isChecking;
  final bool isBackgroundChecking;
  final bool isBusy;
  final int pendingCount;
  final int selectedCount;
  final int historyCount;
  final VoidCallback onCheckNow;
  final VoidCallback onInstallSelected;
  final VoidCallback onInstallAll;
  final VoidCallback? onOpenCleanup;
  final VoidCallback onOpenHistory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final checkedLabel = _formatLastChecked(lastCheckedAt);

    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.sm,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 280, maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isMaintainMode ? 'Maintain' : 'Updates',
                style: theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                isMaintainMode
                    ? 'System packages, Snap, and Flatpak · Last checked: $checkedLabel'
                    : 'System, Snap, Flatpak & developer toolchains · Last checked: $checkedLabel',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (onOpenCleanup != null)
              OutlinedButton.icon(
                onPressed: isBusy ? null : onOpenCleanup,
                icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                label: const Text('System Cleanup'),
              ),
            OutlinedButton.icon(
              onPressed: onOpenHistory,
              icon: const Icon(Icons.history, size: 18),
              label: Text(
                historyCount > 0 ? 'History ($historyCount)' : 'History',
              ),
            ),
            OutlinedButton.icon(
              onPressed: isChecking || isBusy ? null : onCheckNow,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(
                isChecking
                    ? (isBackgroundChecking ? 'Refreshing…' : 'Checking…')
                    : (isMaintainMode
                        ? 'Check for updates'
                        : 'Check for Updates'),
              ),
            ),
            if (selectedCount > 0)
              FilledButton.tonalIcon(
                onPressed: isBusy ? null : onInstallSelected,
                icon: const Icon(Icons.download_done_outlined, size: 18),
                label: Text(
                  isMaintainMode
                      ? 'Update selected ($selectedCount)'
                      : 'Install Selected ($selectedCount)',
                ),
              ),
            PrimaryButton(
              label: isMaintainMode ? 'Update all' : 'Install All',
              icon: Icons.system_update_alt_outlined,
              isLoading: isBusy,
              onPressed: pendingCount == 0 || isBusy ? null : onInstallAll,
            ),
          ],
        ),
      ],
    );
  }

  static String _formatLastChecked(DateTime? timestamp) {
    if (timestamp == null) {
      return 'Never';
    }
    final local = timestamp.toLocal();
    final diff = DateTime.now().difference(local);
    if (diff.inSeconds < 60) {
      return 'Just now';
    }
    if (diff.inMinutes < 60) {
      return '${diff.inMinutes}m ago';
    }
    if (diff.inHours < 24) {
      return '${diff.inHours}h ago';
    }
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '${local.year}-$month-$day $hour:$minute';
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.controller,
    required this.searchController,
    required this.isMaintainMode,
    required this.showDeveloperToolchains,
  });

  final UpdatesController controller;
  final TextEditingController searchController;
  final bool isMaintainMode;
  final bool showDeveloperToolchains;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ChoiceChip(
          label: const Text('All'),
          selected: controller.sourceFilter == null,
          onSelected: (_) => controller.setSourceFilter(null),
        ),
        ChoiceChip(
          label: const Text('System'),
          selected: controller.sourceFilter == UpdateSource.system,
          onSelected: (_) => controller.setSourceFilter(UpdateSource.system),
        ),
        ChoiceChip(
          label: const Text('Snap'),
          selected: controller.sourceFilter == UpdateSource.snap,
          onSelected: (_) => controller.setSourceFilter(UpdateSource.snap),
        ),
        ChoiceChip(
          label: const Text('Flatpak'),
          selected: controller.sourceFilter == UpdateSource.flatpak,
          onSelected: (_) => controller.setSourceFilter(UpdateSource.flatpak),
        ),
        if (showDeveloperToolchains)
          ChoiceChip(
            label: const Text('Dev Toolchains'),
            selected: controller.sourceFilter == UpdateSource.developer,
            onSelected: (_) =>
                controller.setSourceFilter(UpdateSource.developer),
          ),
        FilterChip(
          label: Text(isMaintainMode ? 'Security updates' : 'Security only'),
          selected: controller.securityOnly,
          onSelected: controller.setSecurityOnly,
        ),
        FilterChip(
          label: Text(isMaintainMode ? 'Restart needed' : 'Restart required'),
          selected: controller.restartOnly,
          onSelected: controller.setRestartOnly,
        ),
        SizedBox(
          width: 240,
          child: TextField(
            controller: searchController,
            onChanged: controller.setSearchQuery,
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search packages…',
              prefixIcon: const Icon(Icons.search, size: 18),
              suffixIcon: controller.searchQuery.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.clear, size: 16),
                      onPressed: () {
                        searchController.clear();
                        controller.setSearchQuery('');
                      },
                    ),
              border: const OutlineInputBorder(),
            ),
          ),
        ),
      ],
    );
  }
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.selectedCount,
    required this.filteredCount,
    required this.enabled,
    required this.onSelectAll,
    required this.onClearSelection,
  });

  final int selectedCount;
  final int filteredCount;
  final bool enabled;
  final VoidCallback onSelectAll;
  final VoidCallback onClearSelection;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      children: [
        Text(
          selectedCount > 0
              ? '$selectedCount of $filteredCount selected'
              : '$filteredCount update(s) shown',
          style: theme.textTheme.labelMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        TextButton(
          onPressed: enabled ? onSelectAll : null,
          child: const Text('Select All'),
        ),
        if (selectedCount > 0)
          TextButton(
            onPressed: enabled ? onClearSelection : null,
            child: const Text('Clear'),
          ),
      ],
    );
  }
}

class _HonestRevertNotice extends StatelessWidget {
  const _HonestRevertNotice();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm + 2,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 18,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              'Updates use Ubuntu\'s built-in package tools and standard '
              'password prompt. Rollback is not automatic: Snap keeps the '
              'previous version (snap revert <name>), while System (APT) and '
              'Flatpak updates cannot be reverted automatically.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminSessionBanner extends StatelessWidget {
  const _AdminSessionBanner({
    required this.status,
    required this.onLockNow,
  });

  final AdminSessionStatus status;
  final VoidCallback onLockNow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isActive = status.state == AdminSessionState.active;

    final title = switch (status.state) {
      AdminSessionState.active => 'Admin session active',
      AdminSessionState.expired => 'Admin session expired',
      AdminSessionState.revoked => 'Admin session locked',
      _ => 'Admin session',
    };

    final detail = switch (status.state) {
      AdminSessionState.active =>
        'Reusing your administrator approval for supported system maintenance (${status.inactivityTimeoutMinutes} min inactivity limit).',
      AdminSessionState.expired || AdminSessionState.revoked =>
        status.message ?? 'Unlock again when you run system maintenance.',
      _ => status.message ?? '',
    };

    return AppCard(
      child: Row(
        children: [
          Icon(
            isActive ? Icons.verified_user_outlined : Icons.lock_outline,
            color: isActive ? colorScheme.primary : colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall,
                ),
                if (detail.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (isActive) ...[
            const SizedBox(width: AppSpacing.sm),
            OutlinedButton.icon(
              onPressed: onLockNow,
              icon: const Icon(Icons.lock_outline, size: 16),
              label: const Text('Lock now'),
            ),
          ],
        ],
      ),
    );
  }
}
