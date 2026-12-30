import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/preview/domain/quick_look_models.dart';
import '../../../core/preview/ui/quick_look_dialog.dart';
import '../../../core/services/safe_trash_models.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import 'recovery_controller.dart';

/// Unified V2 Recovery view: three-number space accounting, active items in
/// Linux Trash + index, batch restore with safe rename, searchable history,
/// configurable retention, and explicit-approval permanent clearing.
class RecoveryView extends StatefulWidget {
  /// Creates a [RecoveryView].
  const RecoveryView({
    required this.controller,
    super.key,
  });

  /// Controller backing the Recovery view.
  final RecoveryController controller;

  @override
  State<RecoveryView> createState() => _RecoveryViewState();
}

class _RecoveryViewState extends State<RecoveryView> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _searchController.text = widget.controller.searchQuery;
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 120), () {
      if (mounted) {
        unawaited(widget.controller.setSearchQuery(value));
      }
    });
  }

  Future<void> _confirmPurgeSelected(RecoveryController controller) async {
    final selected = controller.selectedItems;
    if (selected.isEmpty) {
      return;
    }
    final sizeLabel = ByteFormatter.format(controller.selectedBytes);
    final confirmed = await showAppConfirmDialog(
      context: context,
      title: 'Permanently clear ${selected.length} item(s)?',
      message:
          'Delete ${selected.length} selected item(s) ($sizeLabel) permanently from Recovery?',
      detailNote:
          'This cannot be undone. $sizeLabel will be freed on disk.',
      confirmLabel: 'Delete permanently',
      isDestructive: true,
    );
    if (!confirmed || !mounted) {
      return;
    }
    await controller.purgeSelectedConfirmed();
  }

  Future<void> _confirmEmptyRecovery(RecoveryController controller) async {
    final summary = controller.spaceSummary;
    if (summary.activeItemCount == 0) {
      return;
    }
    final sizeLabel = ByteFormatter.format(summary.heldInRecoveryBytes);
    final confirmed = await showAppConfirmDialog(
      context: context,
      title: 'Empty Recovery permanently?',
      message:
          'Permanently delete all ${summary.activeItemCount} item(s) ($sizeLabel) in Recovery?',
      detailNote:
          'This cannot be undone. $sizeLabel will be freed on disk.',
      confirmLabel: 'Empty Recovery',
      isDestructive: true,
    );
    if (!confirmed || !mounted) {
      return;
    }
    await controller.emptyRecoveryConfirmed();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final summary = controller.spaceSummary;

        return Focus(
          onKeyEvent: (node, event) => _handleKeyEvent(event, controller),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            StatRow(
              items: <StatRowItem>[
                StatRowItem(
                  label: 'Could be recovered',
                  value: ByteFormatter.format(summary.potentialSavingsBytes),
                  subtitle: 'Eligible items in Storage',
                  icon: Icons.savings_outlined,
                ),
                StatRowItem(
                  label: 'Held in Recovery',
                  value: ByteFormatter.format(summary.heldInRecoveryBytes),
                  subtitle:
                      '${summary.activeItemCount} ${summary.activeItemCount == 1 ? 'item' : 'items'} (still on disk)',
                  icon: Icons.restore_from_trash_outlined,
                ),
                StatRowItem(
                  label: 'Actually freed',
                  value: ByteFormatter.format(summary.actuallyRecoveredBytes),
                  subtitle: 'Permanently cleared on disk',
                  icon: Icons.cleaning_services_outlined,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            _buildToolbar(context, controller),
            if (controller.statusMessage != null) ...[
              const SizedBox(height: AppSpacing.sm),
              _BannerMessage(
                message: controller.statusMessage!,
                isError: false,
                onDismiss: controller.clearMessages,
              ),
            ],
            if (controller.errorMessage != null) ...[
              const SizedBox(height: AppSpacing.sm),
              _BannerMessage(
                message: controller.errorMessage!,
                isError: true,
                onDismiss: controller.clearMessages,
              ),
            ],
            if (!controller.showHistory &&
                controller.activeItems.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              _buildBatchActionBar(context, controller),
            ],
            const SizedBox(height: AppSpacing.sm),
            Expanded(
              child: controller.isLoading &&
                      controller.activeItems.isEmpty &&
                      controller.historyItems.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : controller.showHistory
                      ? _buildHistoryList(context, controller)
                      : _buildActiveList(context, controller),
            ),
          ],
          ),
        );
      },
    );
  }

  Widget _buildToolbar(BuildContext context, RecoveryController controller) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SegmentedButton<bool>(
          segments: const <ButtonSegment<bool>>[
            ButtonSegment<bool>(
              value: false,
              icon: Icon(Icons.restore_from_trash_outlined, size: 16),
              label: Text('In Recovery'),
            ),
            ButtonSegment<bool>(
              value: true,
              icon: Icon(Icons.history, size: 16),
              label: Text('History'),
            ),
          ],
          selected: <bool>{controller.showHistory},
          onSelectionChanged: (selection) {
            if (selection.isNotEmpty) {
              controller.setShowHistory(selection.first);
            }
          },
        ),
        SizedBox(
          width: 260,
          child: TextField(
            controller: _searchController,
            onChanged: _onSearchChanged,
            decoration: InputDecoration(
              hintText: 'Search original path or action...',
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 16),
                      tooltip: 'Clear search',
                      onPressed: () {
                        _searchController.clear();
                        unawaited(controller.setSearchQuery(''));
                      },
                    ),
            ),
          ),
        ),
        const Chip(
          avatar: Icon(Icons.shield_outlined, size: 16),
          label: Text('Nothing purges Recovery automatically'),
          visualDensity: VisualDensity.compact,
        ),
        if (!controller.showHistory && controller.spaceSummary.activeItemCount > 0)
          OutlinedButton.icon(
            onPressed: controller.isMutating
                ? null
                : () => _confirmEmptyRecovery(controller),
            icon: const Icon(Icons.delete_forever_outlined, size: 16),
            label: const Text('Empty Recovery'),
          ),
      ],
    );
  }

  Widget _buildBatchActionBar(
    BuildContext context,
    RecoveryController controller,
  ) {
    final selectedCount = controller.selectedIds.length;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            selectedCount == 0
                ? '${controller.activeItems.length} item(s) in Recovery'
                : '$selectedCount selected (${ByteFormatter.format(controller.selectedBytes)})',
            style: theme.textTheme.labelLarge,
          ),
          TextButton(
            onPressed: controller.selectAll,
            child: const Text('Select all'),
          ),
          if (selectedCount > 0) ...[
            TextButton(
              onPressed: controller.clearSelection,
              child: const Text('Clear'),
            ),
            FilledButton.icon(
              onPressed: controller.isMutating
                  ? null
                  : () => unawaited(controller.restoreSelected()),
              icon: const Icon(Icons.restore, size: 16),
              label: Text('Restore selected ($selectedCount)'),
            ),
            OutlinedButton.icon(
              onPressed: controller.isMutating
                  ? null
                  : () => _confirmPurgeSelected(controller),
              icon: const Icon(Icons.delete_forever_outlined, size: 16),
              label: Text('Delete permanently ($selectedCount)'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActiveList(BuildContext context, RecoveryController controller) {
    final items = controller.activeItems;
    if (items.isEmpty) {
      return EmptyState(
        icon: Icons.restore_from_trash_outlined,
        title: controller.searchQuery.trim().isEmpty
            ? 'Recovery is empty'
            : 'No matching items in Recovery',
        description: controller.searchQuery.trim().isEmpty
            ? 'Items you move to Recovery stay here safely until you restore or permanently clear them.'
            : 'Try clearing your search query.',
      );
    }

    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListView.separated(
        itemCount: items.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final item = items[index];
          final isSelected =
              item.id != null && controller.selectedIds.contains(item.id);
          return _RecoveryEntryRow(
            entry: item,
            isSelected: isSelected,
            isMutating: controller.isMutating,
            onToggleSelect: item.id == null
                ? null
                : () => controller.toggleSelection(item.id!),
            onRestore: () => unawaited(controller.restoreItem(item)),
            onQuickLook: () {
              final selected = controller.selectedItems;
              final list = selected.isNotEmpty ? selected : items;
              final idx = list
                  .indexWhere((e) => e.holdingPath == item.holdingPath)
                  .clamp(0, list.isEmpty ? 0 : list.length - 1);
              unawaited(_openQuickLook(items: list, initialIndex: idx));
            },
          );
        },
      ),
    );
  }

  KeyEventResult _handleKeyEvent(
    KeyEvent event,
    RecoveryController controller,
  ) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.space) {
      return KeyEventResult.ignored;
    }
    final primaryWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (primaryWidget is EditableText) {
      return KeyEventResult.ignored;
    }
    final target = controller.selectedItems.isNotEmpty
        ? controller.selectedItems
        : controller.activeItems;
    if (target.isEmpty) {
      return KeyEventResult.ignored;
    }
    unawaited(_openQuickLook(items: target, initialIndex: 0));
    return KeyEventResult.handled;
  }

  Future<void> _openQuickLook({
    required List<TrashIndexEntry> items,
    required int initialIndex,
  }) async {
    if (items.isEmpty || !mounted) {
      return;
    }
    await showQuickLookDialog(
      context: context,
      items: items
          .map(
            (entry) => QuickLookItem(
              path: entry.holdingPath,
              displayName: _RecoveryEntryRow._baseName(entry.originalPath),
              sizeBytes: entry.sizeBytes,
              modifiedAt: entry.deletedAt,
              categoryLabel: 'Recovery',
              extraMetadata: <String, String>{
                'Original path': entry.originalPath,
              },
            ),
          )
          .toList(growable: false),
      initialIndex: initialIndex,
    );
  }

  Widget _buildHistoryList(
    BuildContext context,
    RecoveryController controller,
  ) {
    final items = controller.historyItems;
    if (items.isEmpty) {
      return EmptyState(
        icon: Icons.history,
        title: 'No Recovery history found',
        description: controller.searchQuery.trim().isEmpty
            ? 'Actions such as moving items to Recovery, restoring, and permanently clearing appear here.'
            : 'No history entries match "${controller.searchQuery}".',
      );
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final nowLocal = DateTime.now();
    final todayStart = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
    final yesterdayStart = todayStart.subtract(const Duration(days: 1));
    final weekStart = todayStart.subtract(const Duration(days: 7));

    final rows = <Object>[];
    String? currentGroup;
    for (final item in items) {
      final local = item.timestamp.toLocal();
      final day = DateTime(local.year, local.month, local.day);
      final group = !day.isBefore(todayStart)
          ? 'Today'
          : !day.isBefore(yesterdayStart)
              ? 'Yesterday'
              : !day.isBefore(weekStart)
                  ? 'This week'
                  : 'Earlier';
      if (group != currentGroup) {
        currentGroup = group;
        rows.add(group);
      }
      rows.add(item);
    }

    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListView.separated(
        itemCount: rows.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final row = rows[index];
          if (row is String) {
            return Container(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.xs,
              ),
              child: Text(
                row,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            );
          }
          final item = row as RecoveryHistoryItem;
          return ListTile(
            dense: true,
            leading: Icon(_iconForAction(item.actionType), size: 20),
            title: Text(
              '${item.displayAction} · ${_baseName(item.originalPath)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${item.originalPath} · ${ByteFormatter.format(item.sizeBytes)} · ${_formatTimestamp(item.timestamp)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: item.isRestorable && item.trashEntry != null
                ? TextButton.icon(
                    onPressed: controller.isMutating
                        ? null
                        : () => unawaited(
                              controller.restoreItem(item.trashEntry!),
                            ),
                    icon: const Icon(Icons.restore, size: 16),
                    label: const Text('Restore'),
                  )
                : Text(
                    item.status,
                    style: theme.textTheme.bodySmall,
                  ),
          );
        },
      ),
    );
  }

  static IconData _iconForAction(String actionType) {
    return switch (actionType) {
      'trash' => Icons.restore_from_trash_outlined,
      'restore' => Icons.restore,
      'purge' || 'automation_purge-expired-trash' => Icons.delete_forever_outlined,
      'migrate_recovery' => Icons.drive_file_move_outlined,
      _ => Icons.history,
    };
  }

  static String _baseName(String path) {
    final idx = path.lastIndexOf('/');
    return idx < 0 ? path : path.substring(idx + 1);
  }

  static String _formatTimestamp(DateTime dt) {
    final local = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }
}

class _RecoveryEntryRow extends StatelessWidget {
  const _RecoveryEntryRow({
    required this.entry,
    required this.isSelected,
    required this.isMutating,
    required this.onToggleSelect,
    required this.onRestore,
    this.onQuickLook,
  });

  final TrashIndexEntry entry;
  final bool isSelected;
  final bool isMutating;
  final VoidCallback? onToggleSelect;
  final VoidCallback onRestore;
  final VoidCallback? onQuickLook;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = _baseName(entry.originalPath);
    final remainingDays = entry.expiresAt.difference(DateTime.now().toUtc()).inDays;
    final expiryText = remainingDays <= 0
        ? 'Eligible for scheduled clear'
        : 'Expires in $remainingDays d';

    return ListTile(
      dense: true,
      leading: Checkbox(
        value: isSelected,
        onChanged: onToggleSelect == null ? null : (_) => onToggleSelect!(),
      ),
      title: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        'Original: ${entry.originalPath} · $expiryText',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            ByteFormatter.format(entry.sizeBytes),
            style: theme.textTheme.labelMedium,
          ),
          if (onQuickLook != null) ...[
            const SizedBox(width: AppSpacing.xs),
            IconButton(
              tooltip: 'Quick Look (Space)',
              onPressed: onQuickLook,
              icon: const Icon(Icons.visibility_outlined, size: 18),
            ),
          ],
          const SizedBox(width: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: isMutating ? null : onRestore,
            icon: const Icon(Icons.restore, size: 16),
            label: const Text('Restore'),
          ),
        ],
      ),
      onTap: onToggleSelect,
    );
  }

  static String _baseName(String path) {
    final idx = path.lastIndexOf('/');
    return idx < 0 ? path : path.substring(idx + 1);
  }
}

class _BannerMessage extends StatelessWidget {
  const _BannerMessage({
    required this.message,
    required this.isError,
    required this.onDismiss,
  });

  final String message;
  final bool isError;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bg = isError
        ? colorScheme.errorContainer
        : colorScheme.primaryContainer.withValues(alpha: 0.45);
    final fg = isError
        ? colorScheme.onErrorContainer
        : colorScheme.onSurface;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.check_circle_outline,
            size: 18,
            color: fg,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: fg),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 16),
            onPressed: onDismiss,
            tooltip: 'Dismiss',
          ),
        ],
      ),
    );
  }
}
