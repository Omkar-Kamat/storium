import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_models.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_service.dart';

/// Opens the keyboard-friendly command palette and universal search dialog.
Future<FastNavigationItem?> showCommandPaletteDialog({
  required BuildContext context,
  required FastNavigationService service,
  required bool includeLabs,
  required bool includeHibernation,
}) {
  return showDialog<FastNavigationItem>(
    context: context,
    builder: (dialogContext) => CommandPaletteDialog(
      service: service,
      includeLabs: includeLabs,
      includeHibernation: includeHibernation,
    ),
  );
}

/// Modal command palette and universal search box (`Ctrl+K`).
///
/// Searches local actions, screens, settings, recommendations, folders, and
/// files from one keyboard-friendly box.
class CommandPaletteDialog extends StatefulWidget {
  /// Creates a [CommandPaletteDialog].
  const CommandPaletteDialog({
    required this.service,
    this.includeLabs = false,
    this.includeHibernation = false,
    super.key,
  });

  /// Local search and command service.
  final FastNavigationService service;

  /// Whether Labs is enabled.
  final bool includeLabs;

  /// Whether Project Hibernation is enabled.
  final bool includeHibernation;

  @override
  State<CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<CommandPaletteDialog> {
  final TextEditingController _queryController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode(debugLabel: 'command_palette_search');
  final ScrollController _scrollController = ScrollController();

  static const double _rowExtent = 58.0;

  double _scaledRowExtent(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0);
    return _rowExtent * textScale;
  }

  List<FastNavigationItem> _items = const <FastNavigationItem>[];
  FastNavigationCategory? _categoryFilter;
  int _selectedIndex = 0;
  bool _isLoading = true;
  bool _didActivate = false;
  int _searchGeneration = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_runSearch());
  }

  @override
  void dispose() {
    _queryController.dispose();
    _searchFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final generation = ++_searchGeneration;
    final results = await widget.service.search(
      _queryController.text,
      includeLabs: widget.includeLabs,
      includeHibernation: widget.includeHibernation,
      categoryFilter: _categoryFilter,
    );
    if (!mounted || generation != _searchGeneration) {
      return;
    }
    setState(() {
      _items = results.items;
      _isLoading = false;
      _selectedIndex = _items.isEmpty ? 0 : _selectedIndex.clamp(0, _items.length - 1);
    });
  }

  void _moveSelection(int delta) {
    if (_items.isEmpty) {
      return;
    }
    final next = (_selectedIndex + delta).clamp(0, _items.length - 1);
    if (next == _selectedIndex) {
      return;
    }
    setState(() {
      _selectedIndex = next;
    });
    _ensureSelectedVisible();
  }

  void _jumpSelection(int index) {
    if (_items.isEmpty) {
      return;
    }
    final clamped = index.clamp(0, _items.length - 1);
    setState(() {
      _selectedIndex = clamped;
    });
    _ensureSelectedVisible();
  }

  void _ensureSelectedVisible() {
    if (!_scrollController.hasClients) {
      return;
    }
    final extent = _scaledRowExtent(context);
    final targetTop = _selectedIndex * extent;
    final targetBottom = targetTop + extent;
    final viewportHeight = _scrollController.position.viewportDimension;
    final currentOffset = _scrollController.offset;

    if (targetTop < currentOffset) {
      _scrollController.jumpTo(targetTop);
    } else if (targetBottom > currentOffset + viewportHeight) {
      _scrollController.jumpTo(targetBottom - viewportHeight);
    }
  }

  void _activateSelected() {
    if (_didActivate || _items.isEmpty) {
      return;
    }
    _didActivate = true;
    final item = _items[_selectedIndex.clamp(0, _items.length - 1)];
    Navigator.of(context).pop(item);
  }

  void _activateFavouriteShortcut(int number) {
    if (_didActivate) {
      return;
    }
    for (final item in _items) {
      if (item.category == FastNavigationCategory.favourite &&
          item.shortcutNumber == number) {
        _didActivate = true;
        Navigator.of(context).pop(item);
        return;
      }
    }
  }

  static const List<LogicalKeyboardKey> _digitKeys = <LogicalKeyboardKey>[
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xl,
        vertical: AppSpacing.xl,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 560),
        child: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                _moveSelection(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                _moveSelection(-1),
            const SingleActivator(LogicalKeyboardKey.home): () =>
                _jumpSelection(0),
            const SingleActivator(LogicalKeyboardKey.end): () =>
                _jumpSelection(_items.length - 1),
            const SingleActivator(LogicalKeyboardKey.enter): _activateSelected,
            const SingleActivator(LogicalKeyboardKey.numpadEnter):
                _activateSelected,
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).pop(),
            for (var i = 0; i < _digitKeys.length; i++) ...<ShortcutActivator, VoidCallback>{
              SingleActivator(_digitKeys[i], alt: true): () =>
                  _activateFavouriteShortcut(i + 1),
              SingleActivator(_digitKeys[i], control: true): () =>
                  _activateFavouriteShortcut(i + 1),
            },
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.md,
                  AppSpacing.sm,
                ),
                child: Semantics(
                  textField: true,
                  label: 'Command palette and universal search',
                  child: TextField(
                    controller: _queryController,
                    focusNode: _searchFocusNode,
                    autofocus: true,
                  textInputAction: TextInputAction.go,
                  onChanged: (_) {
                    _selectedIndex = 0;
                    unawaited(_runSearch());
                  },
                  onSubmitted: (_) => _activateSelected(),
                  decoration: InputDecoration(
                    hintText:
                        'Type a command, screen, setting, recommendation, folder, or file…',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _queryController.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _queryController.clear();
                              _selectedIndex = 0;
                              unawaited(_runSearch());
                            },
                            icon: const Icon(Icons.close, size: 18),
                          ),
                    border: InputBorder.none,
                  ),
                ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  0,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _FilterChipButton(
                        label: 'All',
                        selected: _categoryFilter == null,
                        onSelected: () {
                          setState(() {
                            _categoryFilter = null;
                            _selectedIndex = 0;
                          });
                          unawaited(_runSearch());
                        },
                      ),
                      for (final cat in FastNavigationCategory.values) ...[
                        const SizedBox(width: AppSpacing.xs),
                        _FilterChipButton(
                          label: cat.label,
                          selected: _categoryFilter == cat,
                          onSelected: () {
                            setState(() {
                              _categoryFilter =
                                  _categoryFilter == cat ? null : cat;
                              _selectedIndex = 0;
                            });
                            unawaited(_runSearch());
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: _isLoading
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(AppSpacing.xl),
                          child: CircularProgressIndicator(),
                        ),
                      )
                    : _items.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(AppSpacing.xl),
                            child: Center(
                              child: Text(
                                'No matching actions, screens, settings, recommendations, or files.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: _scrollController,
                            shrinkWrap: true,
                            itemExtent: _scaledRowExtent(context),
                            itemCount: _items.length,
                            itemBuilder: (context, index) {
                              final item = _items[index];
                              final selected = index == _selectedIndex;
                              return _CommandPaletteRow(
                                item: item,
                                selected: selected,
                                onHover: () {
                                  if (_selectedIndex != index) {
                                    setState(() => _selectedIndex = index);
                                  }
                                },
                                onTap: () => Navigator.of(context).pop(item),
                              );
                            },
                          ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        '↑↓ Navigate · Enter Open · Esc Close',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Icon(
                      Icons.lock_outline,
                      size: 14,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Text(
                      'Local only',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onSelected(),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _CommandPaletteRow extends StatelessWidget {
  const _CommandPaletteRow({
    required this.item,
    required this.selected,
    required this.onHover,
    required this.onTap,
  });

  final FastNavigationItem item;
  final bool selected;
  final VoidCallback onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Semantics(
      selected: selected,
      button: true,
      label: '${item.title}, ${item.category.label}. ${item.subtitle}',
      child: MouseRegion(
        onEnter: (_) => onHover(),
        child: InkWell(
          onTap: onTap,
        child: Container(
          color: selected
              ? colorScheme.primaryContainer.withValues(alpha: 0.45)
              : Colors.transparent,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.xs,
          ),
          child: Row(
            children: [
              Icon(
                _resolveIcon(item.icon),
                size: 20,
                color: selected
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      item.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              if (item.shortcutNumber != null) ...[
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${item.shortcutNumber}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  item.shortcutHint ?? item.category.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }

  IconData _resolveIcon(FastNavigationIcon icon) {
    return switch (icon) {
      FastNavigationIcon.clean => Icons.cleaning_services_outlined,
      FastNavigationIcon.review => Icons.swipe_outlined,
      FastNavigationIcon.updates => Icons.system_update_alt_outlined,
      FastNavigationIcon.storage => Icons.storage_outlined,
      FastNavigationIcon.home => Icons.home_outlined,
      FastNavigationIcon.organise => Icons.folder_copy_outlined,
      FastNavigationIcon.activity => Icons.history_outlined,
      FastNavigationIcon.settings => Icons.settings_outlined,
      FastNavigationIcon.recommendation => Icons.lightbulb_outline,
      FastNavigationIcon.folder => Icons.folder_outlined,
      FastNavigationIcon.file => Icons.insert_drive_file_outlined,
      FastNavigationIcon.recovery => Icons.restore_from_trash_outlined,
      FastNavigationIcon.timeline => Icons.timeline_outlined,
      FastNavigationIcon.autoCare => Icons.auto_awesome_outlined,
      FastNavigationIcon.labs => Icons.science_outlined,
      FastNavigationIcon.favourite => Icons.star_outline_rounded,
    };
  }
}
