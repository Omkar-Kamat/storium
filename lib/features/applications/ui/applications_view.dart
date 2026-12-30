import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/auth/admin_session_models.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/applications/domain/application_models.dart';
import 'package:storage_keeper/features/applications/ui/application_removal_plan_dialog.dart';
import 'package:storage_keeper/features/applications/ui/applications_controller.dart';

/// Applications inventory and safe removal view in Maintain (`APP-01`–`APP-10`).
class ApplicationsView extends StatefulWidget {
  /// Creates an [ApplicationsView].
  const ApplicationsView({
    required this.controller,
    super.key,
  });

  /// Controller managing application inventory, previews, and batch removals.
  final ApplicationsController controller;

  @override
  State<ApplicationsView> createState() => _ApplicationsViewState();
}

class _ApplicationsViewState extends State<ApplicationsView> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.initialize());
  }

  @override
  void didUpdateWidget(covariant ApplicationsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      unawaited(widget.controller.initialize());
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _startRemovalFlow(List<InstalledApplication> apps) async {
    if (apps.isEmpty) {
      return;
    }
    final plan = await widget.controller.prepareRemovalPlan(apps);
    if (!mounted) {
      return;
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (_) => ApplicationRemovalPlanDialog(plan: plan),
    );
    if (approved == true && mounted) {
      await widget.controller.executeRemovalPlan(apps);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final snapshot = controller.snapshot;
        final filtered = controller.filteredApps;
        final selected = controller.selectedApps;
        final busy = controller.isPreparingPlan || controller.isRemoving;

        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xl,
                AppSpacing.md,
                AppSpacing.xl,
                AppSpacing.md,
              ),
              sliver: SliverToBoxAdapter(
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
                                'Installed applications',
                                style: theme.textTheme.titleLarge,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Inventory APT, Snap, Flatpak, and indexed AppImages with safe native removal.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        OutlinedButton.icon(
                          onPressed: controller.isLoading || busy
                              ? null
                              : () => unawaited(controller.refresh()),
                          icon: const Icon(Icons.refresh, size: 18),
                          label: const Text('Refresh'),
                        ),
                        if (selected.isNotEmpty) ...[
                          const SizedBox(width: AppSpacing.sm),
                          FilledButton.icon(
                            onPressed: busy
                                ? null
                                : () => unawaited(_startRemovalFlow(selected)),
                            icon: const Icon(Icons.delete_outline, size: 18),
                            label: Text('Remove selected (${selected.length})'),
                          ),
                        ],
                      ],
                    ),
                    if (controller.isLoading || controller.isPreparingPlan) ...[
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
                      _AdminSessionStatusCard(
                        status: controller.adminSessionStatus!,
                        onLockNow: () =>
                            unawaited(controller.lockAdminSession()),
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
                    if (controller.isRemoving || controller.lastResult != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      _RemovalProgressOrResultCard(controller: controller),
                    ],
                    if (snapshot != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      _SummaryRow(
                        visibleApps: filtered,
                        multiFormatCount: snapshot.multiFormatGroups.length,
                      ),
                      if (snapshot.sourceStatuses.any((s) => !s.available)) ...[
                        const SizedBox(height: AppSpacing.sm),
                        _UnavailableSourcesBanner(
                          statuses: snapshot.sourceStatuses
                              .where((s) => !s.available)
                              .toList(growable: false),
                        ),
                      ],
                    ],
                    const SizedBox(height: AppSpacing.md),
                    _FilterBar(
                      searchController: _searchController,
                      controller: controller,
                    ),
                  ],
                ),
              ),
            ),
            if (snapshot == null && controller.isLoading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (filtered.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.apps_outlined,
                  title: 'No matching applications',
                  description:
                      'Try clearing your search or source filters, or enable "Show system packages".',
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.xl,
                  0,
                  AppSpacing.xl,
                  AppSpacing.xl,
                ),
                sliver: SliverList.separated(
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: AppSpacing.sm),
                  itemBuilder: (context, index) {
                    final app = filtered[index];
                    return _ApplicationListTile(
                      app: app,
                      selected: controller.selectedIds.contains(app.id),
                      busy: busy,
                      onToggleSelected: () =>
                          controller.toggleSelected(app.id),
                      onRemove: () => unawaited(_startRemovalFlow([app])),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

class _AdminSessionStatusCard extends StatelessWidget {
  const _AdminSessionStatusCard({
    required this.status,
    required this.onLockNow,
  });

  final AdminSessionStatus status;
  final VoidCallback onLockNow;

  @override
  Widget build(BuildContext context) {
    final isActive = status.state == AdminSessionState.active;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final expiresAt = status.expiresAt;
    final mins = expiresAt
        ?.difference(DateTime.now().toUtc())
        .inMinutes
        .clamp(0, 120);

    return AppCard(
      child: Row(
        children: [
          Icon(
            isActive
                ? Icons.verified_user_outlined
                : Icons.lock_clock_outlined,
            color: isActive ? colorScheme.primary : colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              isActive
                  ? mins != null
                      ? 'Admin session active (~$mins min remaining)'
                      : 'Admin session active'
                  : status.message ?? 'Administrator session ended.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          if (isActive)
            TextButton.icon(
              onPressed: onLockNow,
              icon: const Icon(Icons.lock_outline, size: 16),
              label: const Text('Lock now'),
            ),
        ],
      ),
    );
  }
}

class _RemovalProgressOrResultCard extends StatelessWidget {
  const _RemovalProgressOrResultCard({required this.controller});

  final ApplicationsController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final result = controller.lastResult;

    if (controller.isRemoving) {
      final total = controller.totalCount == 0 ? 1 : controller.totalCount;
      final progress = controller.completedCount / total;
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              controller.currentRemovingApp != null
                  ? 'Removing ${controller.currentRemovingApp!.name} (${controller.completedCount + 1}/${controller.totalCount})...'
                  : 'Preparing removal...',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.sm),
            LinearProgressIndicator(value: progress),
            if (controller.liveLogs.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                controller.liveLogs.last,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      );
    }

    if (result == null) {
      return const SizedBox.shrink();
    }

    final hasFailures = result.failedCount > 0 || result.cancelled;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                hasFailures
                    ? Icons.warning_amber_rounded
                    : Icons.check_circle_outline,
                color: hasFailures ? colorScheme.error : colorScheme.primary,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  result.summaryMessage,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              IconButton(
                tooltip: 'Dismiss',
                onPressed: controller.dismissLastResult,
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
          for (final outcome in result.outcomes.where((o) => !o.succeeded)) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              '${outcome.app.name}: ${outcome.message}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.error,
              ),
            ),
            if (outcome.recoveryGuidance != null)
              Text(
                'Recovery: ${outcome.recoveryGuidance}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.visibleApps,
    required this.multiFormatCount,
  });

  final List<InstalledApplication> visibleApps;
  final int multiFormatCount;

  @override
  Widget build(BuildContext context) {
    final totalBytes = visibleApps.fold<int>(
      0,
      (sum, app) => sum + (app.attributableBytes ?? 0),
    );

    return Row(
      children: [
        Expanded(
          child: StatTile(
            label: 'Visible applications',
            value: '${visibleApps.length}',
            icon: Icons.apps_outlined,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: StatTile(
            label: 'Attributable storage',
            value: ByteFormatter.format(totalBytes),
            icon: Icons.storage_outlined,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: StatTile(
            label: 'Multiple formats',
            value: '$multiFormatCount',
            icon: Icons.layers_outlined,
          ),
        ),
      ],
    );
  }
}

class _UnavailableSourcesBanner extends StatelessWidget {
  const _UnavailableSourcesBanner({required this.statuses});

  final List<AppSourceStatus> statuses;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = statuses
        .map((s) => '${s.source.label}: ${s.errorMessage ?? 'Unavailable'}')
        .join(' · ');
    return Text(
      summary,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.searchController,
    required this.controller,
  });

  final TextEditingController searchController;
  final ApplicationsController controller;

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
            controller: searchController,
            onChanged: controller.setSearchQuery,
            decoration: const InputDecoration(
              hintText: 'Search apps or packages…',
              prefixIcon: Icon(Icons.search, size: 18),
              isDense: true,
              border: OutlineInputBorder(),
            ),
          ),
        ),
        ChoiceChip(
          label: const Text('All sources'),
          selected: controller.sourceFilter == null,
          onSelected: (_) => controller.setSourceFilter(null),
        ),
        for (final source in AppPackageSource.values)
          ChoiceChip(
            label: Text(source.label),
            selected: controller.sourceFilter == source,
            onSelected: (_) => controller.setSourceFilter(
              controller.sourceFilter == source ? null : source,
            ),
          ),
        FilterChip(
          label: const Text('Multiple formats'),
          selected: controller.multiFormatOnly,
          onSelected: controller.setMultiFormatOnly,
        ),
        FilterChip(
          label: const Text('Show system packages'),
          selected: controller.showSystemPackages,
          onSelected: controller.setShowSystemPackages,
        ),
      ],
    );
  }
}

class _ApplicationListTile extends StatelessWidget {
  const _ApplicationListTile({
    required this.app,
    required this.selected,
    required this.busy,
    required this.onToggleSelected,
    required this.onRemove,
  });

  final InstalledApplication app;
  final bool selected;
  final bool busy;
  final VoidCallback onToggleSelected;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final sizeLabel = app.attributableBytes != null
        ? ByteFormatter.format(app.attributableBytes!)
        : 'Size unknown';

    return AppCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            value: selected,
            onChanged: busy ? null : (_) => onToggleSelected(),
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(app.name, style: theme.textTheme.titleSmall),
                    _BadgeChip(
                      label: app.sourceDetail,
                      backgroundColor: colorScheme.primaryContainer,
                      foregroundColor: colorScheme.onPrimaryContainer,
                    ),
                    if (app.hasMultipleFormats)
                      _BadgeChip(
                        label:
                            'Also in ${app.duplicateFormats.map((f) => f.label).join(', ')}',
                        backgroundColor: colorScheme.tertiaryContainer,
                        foregroundColor: colorScheme.onTertiaryContainer,
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  'Version ${app.version} · $sizeLabel',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                if (app.description.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    app.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (app.storageNote.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    app.storageNote,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          OutlinedButton(
            onPressed: busy || !app.canRemove ? null : onRemove,
            child: Text(
              app.source == AppPackageSource.appimage
                  ? 'Move to Recovery'
                  : 'Remove',
            ),
          ),
        ],
      ),
    );
  }
}

class _BadgeChip extends StatelessWidget {
  const _BadgeChip({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final String label;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: foregroundColor,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}
