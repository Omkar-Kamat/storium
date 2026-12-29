import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/dashboard/ui/home_controller.dart';

/// V2 Home screen presenting a calm overview and the ranked Attention Feed.
class HomePage extends StatefulWidget {
  /// Creates a [HomePage].
  const HomePage({
    this.controller,
    this.onOpenRecommendation,
    super.key,
  });

  /// Optional controller managing Home summary metrics and Attention Feed.
  final HomeController? controller;

  /// Callback invoked when the user chooses `Review` on a recommendation card.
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

  Future<void> _handleRemindLater(RecommendationItem item) async {
    await _controller.remindLater(item);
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
      message: 'Ignored "${item.title}".',
    );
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
      return ByteFormatter.format(item.sizeBytes);
    }
    if (item.itemCount > 0) {
      return item.itemCount == 1 ? '1 item' : '${item.itemCount} items';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final items = _controller.feedItems;
        final subtitle = items.isEmpty && !_controller.isInitialLoading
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
              'Gathering local storage, recovery, and update status.',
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
            'Your storage, files, and updates are in good shape. Check back later or explore Storage and Organise anytime.',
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
            description: items[i].explanation,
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
