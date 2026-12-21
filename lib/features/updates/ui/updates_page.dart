import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/ui/source_status_banner.dart';
import 'package:storage_keeper/features/updates/ui/update_list_tile.dart';
import 'package:storage_keeper/features/updates/ui/update_summary_strip.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';

/// Read-only Updates screen listing pending System (APT), Snap, and Flatpak updates.
class UpdatesPage extends StatefulWidget {
  /// Creates the [UpdatesPage].
  const UpdatesPage({
    this.controller,
    super.key,
  });

  /// Optional controller managing update checks and filters.
  final UpdatesController? controller;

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
        final filtered = controller.filteredUpdates;

        return Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _HeaderRow(
                lastCheckedAt: controller.lastCheckedAt,
                isChecking: controller.isChecking,
                isBackgroundChecking: controller.isBackgroundChecking,
                onCheckNow: () => unawaited(controller.checkNow()),
              ),
              if (controller.isChecking) ...[
                const SizedBox(height: AppSpacing.md),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: const LinearProgressIndicator(minHeight: 6),
                ),
              ],
              if (controller.errorMessage != null) ...[
                const SizedBox(height: AppSpacing.md),
                AppCard(
                  padding: const EdgeInsets.all(AppSpacing.md),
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
              const SizedBox(height: AppSpacing.lg),
              UpdateSummaryStrip(snapshot: snapshot),
              if (snapshot != null) ...[
                const SizedBox(height: AppSpacing.md),
                SourceStatusBanner(snapshot: snapshot),
              ],
              const SizedBox(height: AppSpacing.md),
              _FilterBar(
                controller: controller,
                searchController: _searchController,
              ),
              const SizedBox(height: AppSpacing.md),
              Expanded(
                child: _buildBody(context, controller, snapshot, filtered),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    UpdatesController controller,
    UpdateCheckSnapshot? snapshot,
    List<PendingUpdate> filtered,
  ) {
    if (snapshot == null && controller.isChecking) {
      return const AppCard(
        child: EmptyState(
          icon: Icons.sync,
          title: 'Checking for updates…',
          description:
              'Inspecting System (APT), Snap, and Flatpak package managers in read-only mode.',
        ),
      );
    }

    if (snapshot == null) {
      return AppCard(
        child: EmptyState(
          icon: Icons.system_update_alt_outlined,
          title: 'No update check run yet',
          description:
              'Check for pending System, Snap, and Flatpak updates without installing anything.',
          actionLabel: 'Check for Updates',
          onAction: () => unawaited(controller.checkNow()),
        ),
      );
    }

    if (snapshot.updates.isEmpty) {
      return AppCard(
        child: EmptyState(
          icon: Icons.verified_outlined,
          title: 'Everything is up to date',
          description:
              'No pending updates were found across your available package managers.',
          actionLabel: 'Check Again',
          onAction: () => unawaited(controller.checkNow()),
        ),
      );
    }

    if (filtered.isEmpty) {
      return AppCard(
        child: EmptyState(
          icon: Icons.filter_list_off_outlined,
          title: 'No updates match your filters',
          description:
              'Try clearing the search query or source/security filters to see all ${snapshot.totalCount} pending updates.',
          actionLabel: 'Clear Filters',
          onAction: () {
            _searchController.clear();
            controller.clearFilters();
          },
        ),
      );
    }

    return ListView.separated(
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (context, index) => UpdateListTile(update: filtered[index]),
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
    required this.lastCheckedAt,
    required this.isChecking,
    required this.isBackgroundChecking,
    required this.onCheckNow,
  });

  final DateTime? lastCheckedAt;
  final bool isChecking;
  final bool isBackgroundChecking;
  final VoidCallback onCheckNow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final checkedLabel = _formatLastChecked(lastCheckedAt);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Updates', style: theme.textTheme.headlineMedium),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Read-only overview of pending System, Snap, and Flatpak updates · Last checked: $checkedLabel',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        PrimaryButton(
          label: isChecking
              ? (isBackgroundChecking ? 'Refreshing…' : 'Checking…')
              : 'Check for Updates',
          icon: Icons.refresh,
          isLoading: isChecking,
          onPressed: onCheckNow,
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
  });

  final UpdatesController controller;
  final TextEditingController searchController;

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
        FilterChip(
          label: const Text('Security only'),
          selected: controller.securityOnly,
          onSelected: controller.setSecurityOnly,
        ),
        FilterChip(
          label: const Text('Restart required'),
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
