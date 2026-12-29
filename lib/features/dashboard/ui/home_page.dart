import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/dashboard/domain/home_models.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/dashboard/ui/home_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/home_drives_strip.dart';
import 'package:storage_keeper/features/dashboard/ui/quick_care_dialog.dart';

/// V3 Home screen presenting connected drives, meaningful changes since the last
/// visit, a ranked and deduplicated Attention Feed, and a reviewable Quick Care
/// plan (`HOM-01` to `HOM-08`, `UI-09`).
class HomePage extends StatefulWidget {
  /// Creates a [HomePage].
  const HomePage({
    this.controller,
    this.onOpenRecommendation,
    super.key,
  });

  /// Optional controller managing Home summary metrics and Attention Feed.
  final HomeController? controller;

  /// Callback invoked when the user chooses `Review` on a recommendation card
  /// or a Quick Care follow-up step.
  final void Function(RecommendationAction action)? onOpenRecommendation;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late HomeController _controller;
  late bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? HomeController();
    unawaited(_controller.initialize());
  }

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (_ownsController) {
        _controller.dispose();
      }
      _ownsController = widget.controller == null;
      _controller = widget.controller ?? HomeController();
      unawaited(_controller.initialize());
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  Future<void> _handleReview(RecommendationItem item) async {
    await _controller.reviewItem(item);
    if (!mounted) {
      return;
    }
    widget.onOpenRecommendation?.call(item.action);
  }

  Future<void> _handleRemindLater(
    RecommendationItem item, {
    Duration duration = const Duration(hours: 24),
  }) async {
    await _controller.remindLater(item, duration: duration);
    if (!mounted) {
      return;
    }
    showAppToast(
      context: context,
      message: 'We will remind you later about "${item.title}".',
    );
  }

  Future<void> _handleIgnore(RecommendationItem item) async {
    await _controller.ignoreItem(item);
    if (!mounted) {
      return;
    }
    showAppToast(
      context: context,
      message: 'Dismissed "${item.title}".',
    );
  }

  Future<void> _handleOpenQuickCare() async {
    final plan = await _controller.buildQuickCarePlan();
    if (!mounted || plan == null) {
      return;
    }
    final outcome = await showQuickCareDialog(
      context: context,
      initialPlan: plan,
      onToggleStep: _controller.toggleQuickCareStep,
    );
    if (!mounted || outcome == null) {
      return;
    }
    if (outcome.followUpAction != null) {
      widget.onOpenRecommendation?.call(outcome.followUpAction!);
      return;
    }
    if (outcome.plan != null) {
      final result = await _controller.executeQuickCarePlan(
        outcome.plan!,
        userApproved: true,
      );
      if (!mounted || result == null) {
        return;
      }
      if (result.errorMessage != null) {
        showAppToast(
          context: context,
          message: result.errorMessage!,
        );
      } else {
        showAppToast(
          context: context,
          message: result.reconciliationNote,
        );
      }
    }
  }

  IconData _iconForSource(RecommendationSource source) {
    return switch (source) {
      RecommendationSource.cleanup => Icons.cleaning_services_outlined,
      RecommendationSource.duplicates => Icons.copy_all_outlined,
      RecommendationSource.downloads => Icons.inbox_outlined,
      RecommendationSource.updates => Icons.system_update_alt_outlined,
      RecommendationSource.projects => Icons.folder_zip_outlined,
    };
  }

  String? _impactLabelFor(RecommendationItem item) {
    if (item.sizeBytes > 0) {
      return '${ByteFormatter.format(item.sizeBytes)} · ${item.confidence.label}';
    }
    if (item.itemCount > 0) {
      final countText =
          item.itemCount == 1 ? '1 item' : '${item.itemCount} items';
      return '$countText · ${item.confidence.label}';
    }
    return item.confidence.label;
  }

  String _descriptionFor(RecommendationItem item) {
    if (item.reasons.isEmpty) {
      return item.explanation;
    }
    return '${item.explanation} (${item.reasons.first})';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final items = _controller.feedItems;
        final subtitle = _controller.isAllClear
            ? 'All clear — nothing needs your attention right now.'
            : items.isEmpty && !_controller.isInitialLoading
                ? 'Everything looks tidy right now.'
                : 'Here is what needs your attention today.';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeader(theme, colorScheme, subtitle),
                    const SizedBox(height: AppSpacing.lg),
                    StatRow(
                      items: <StatRowItem>[
                        StatRowItem(
                          label: 'Available storage',
                          value: _controller.availableStorageValue,
                          subtitle: _controller.availableStorageSubtitle,
                          icon: Icons.storage_outlined,
                        ),
                        StatRowItem(
                          label: 'Could be recovered',
                          value: _controller.potentialSavingsValue,
                          subtitle: _controller.potentialSavingsSubtitle,
                          icon: Icons.savings_outlined,
                        ),
                        StatRowItem(
                          label: 'Held in Recovery',
                          value: _controller.heldInRecoveryValue,
                          subtitle: _controller.heldInRecoverySubtitle,
                          icon: Icons.restore_from_trash_outlined,
                        ),
                        StatRowItem(
                          label: 'Actually freed',
                          value: _controller.actuallyRecoveredValue,
                          subtitle: _controller.actuallyRecoveredSubtitle,
                          icon: Icons.cleaning_services_outlined,
                        ),
                        StatRowItem(
                          label: 'Updates',
                          value: _controller.updateStatusValue,
                          subtitle: _controller.updateStatusSubtitle,
                          icon: Icons.system_update_alt_outlined,
                        ),
                      ],
                    ),
                    if (_controller.connectedDrives.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.md),
                      HomeDrivesStrip(drives: _controller.connectedDrives),
                    ],
                    if (_controller.changeSummary.hasMeaningfulChanges) ...[
                      const SizedBox(height: AppSpacing.md),
                      _buildChangesCard(
                        theme,
                        colorScheme,
                        _controller.changeSummary,
                      ),
                    ],
                    if (_controller.lastQuickCareResult != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      _buildQuickCareResultBanner(
                        theme,
                        colorScheme,
                        _controller.lastQuickCareResult!,
                      ),
                    ],
                    const SizedBox(height: AppSpacing.xl),
                    _buildFeedHeader(theme, colorScheme, items.length),
                    const SizedBox(height: AppSpacing.compact),
                    _buildFeedBody(items),
                  ],
                ),
              ),
            ),
            _buildQuietFooter(theme, colorScheme),
          ],
        );
      },
    );
  }

  Widget _buildHeader(
    ThemeData theme,
    ColorScheme colorScheme,
    String subtitle,
  ) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _controller.greeting,
                style: theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                subtitle,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (_controller.canOpenQuickCare) ...[
          const SizedBox(width: AppSpacing.md),
          FilledButton.icon(
            onPressed: _controller.isBuildingQuickCare ||
                    _controller.isExecutingQuickCare
                ? null
                : () => unawaited(_handleOpenQuickCare()),
            icon: const Icon(Icons.auto_fix_high_outlined, size: 18),
            label: Text(
              _controller.isBuildingQuickCare
                  ? 'Preparing Quick Care…'
                  : _controller.isExecutingQuickCare
                      ? 'Running Quick Care…'
                      : 'Quick Care',
            ),
          ),
        ],
        const SizedBox(width: AppSpacing.md),
        // Fixed-size slot keeps the header steady while refreshing in background.
        SizedBox(
          width: 32,
          height: 32,
          child: Center(
            child: _controller.isRefreshingInBackground
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colorScheme.primary,
                    ),
                  )
                : IconButton(
                    tooltip: 'Refresh suggestions',
                    iconSize: 18,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    onPressed: () => unawaited(
                      _controller.refreshInBackground(),
                    ),
                    icon: Icon(
                      Icons.refresh_outlined,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildChangesCard(
    ThemeData theme,
    ColorScheme colorScheme,
    HomeChangeSummary summary,
  ) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.history_outlined,
                size: 16,
                color: colorScheme.primary,
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                summary.headline,
                style: theme.textTheme.titleSmall,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          for (final detail in summary.details)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '• $detail',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildQuickCareResultBanner(
    ThemeData theme,
    ColorScheme colorScheme,
    QuickCareExecutionResult result,
  ) {
    final isError = result.errorMessage != null;
    return AppCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.check_circle_outline,
            size: 18,
            color: isError ? colorScheme.error : colorScheme.primary,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isError ? 'Quick Care finished with an issue' : 'Quick Care complete',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 2),
                Text(
                  result.errorMessage ?? result.reconciliationNote,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                if (!isError)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Text(
                      'Held in Recovery: ${ByteFormatter.format(result.heldInRecoveryBytes)} · '
                      'Actually freed: ${ByteFormatter.format(result.actuallyReclaimedBytes)}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colorScheme.primary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Dismiss summary',
            icon: const Icon(Icons.close, size: 16),
            onPressed: _controller.clearLastQuickCareResult,
          ),
        ],
      ),
    );
  }

  Widget _buildFeedHeader(
    ThemeData theme,
    ColorScheme colorScheme,
    int visibleCount,
  ) {
    return Row(
      children: [
        Text(
          'Attention Feed',
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(width: AppSpacing.sm),
        if (visibleCount > 0)
          Text(
            visibleCount == 1 ? '1 item' : '$visibleCount items',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  Widget _buildFeedBody(List<RecommendationItem> items) {
    if (_controller.isInitialLoading && items.isEmpty) {
      return const AppCard(
        child: EmptyState.loading(
          title: 'Checking your storage…',
          description:
              'Gathering connected drives, recovery, and update status.',
        ),
      );
    }

    if (_controller.errorMessage != null && items.isEmpty) {
      return EmptyState.error(
        title: 'Could not refresh suggestions',
        description: _controller.errorMessage!,
        onAction: () => unawaited(_controller.refreshInBackground()),
      );
    }

    if (!_controller.hasConnectedSources && items.isEmpty) {
      return const EmptyState.disconnected(
        title: 'Storage services disconnected',
        description:
            'Connect storage scanning or update services to see live recommendations here.',
      );
    }

    if (items.isEmpty) {
      return const EmptyState(
        icon: Icons.check_circle_outline,
        title: 'Nothing needs your attention',
        description:
            'Your drives, files, and updates are in good shape. Check back later or explore Storage and Organise anytime.',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: AppSpacing.compact),
          RecommendationCard(
            key: ValueKey<String>(items[i].key),
            icon: _iconForSource(items[i].source),
            title: items[i].title,
            description: _descriptionFor(items[i]),
            impactLabel: _impactLabelFor(items[i]),
            actionLabel: items[i].action.label,
            onAction: () => unawaited(_handleReview(items[i])),
            onSnooze: () => unawaited(_handleRemindLater(items[i])),
            onIgnore: () => unawaited(_handleIgnore(items[i])),
          ),
        ],
      ],
    );
  }

  Widget _buildQuietFooter(ThemeData theme, ColorScheme colorScheme) {
    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.compact,
      ),
      child: Row(
        children: [
          Icon(
            Icons.verified_user_outlined,
            size: 15,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              _controller.footerMessage,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
