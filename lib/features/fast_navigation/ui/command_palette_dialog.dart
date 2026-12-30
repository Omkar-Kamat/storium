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
  SearchFilters _manualFilters = SearchFilters.empty;
  SearchFilters _appliedFilters = SearchFilters.empty;
  ParsedSearchQuery? _parsedQuery;
  List<SearchDriveOption> _availableDrives = const <SearchDriveOption>[];
  bool _parseNaturalLanguage = true;
  bool _showFiltersPanel = false;
  bool _hasMore = false;
  int _nextOffset = 0;
  bool _isLoadingMore = false;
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
      filters: _manualFilters.isEmpty ? null : _manualFilters,
      parseNaturalLanguage: _parseNaturalLanguage,
    );
    if (!mounted || generation != _searchGeneration) {
      return;
    }
    setState(() {
      _items = results.items;
      _parsedQuery = results.parsedQuery;
      _appliedFilters = results.appliedFilters;
      _hasMore = results.hasMore;
      _nextOffset = results.nextOffset;
      _availableDrives = results.availableDrives;
      _isLoading = false;
      _isLoadingMore = false;
      _selectedIndex =
          _items.isEmpty ? 0 : _selectedIndex.clamp(0, _items.length - 1);
    });
  }

  Future<void> _loadMore() async {
    if (_isLoadingMore || !_hasMore) {
      return;
    }
    final generation = _searchGeneration;
    setState(() {
      _isLoadingMore = true;
    });
    final results = await widget.service.search(
      _queryController.text,
      includeLabs: widget.includeLabs,
      includeHibernation: widget.includeHibernation,
      categoryFilter: _categoryFilter,
      filters: _manualFilters.isEmpty ? null : _manualFilters,
      parseNaturalLanguage: _parseNaturalLanguage,
      offset: _nextOffset,
    );
    if (!mounted || generation != _searchGeneration) {
      return;
    }
    setState(() {
      _items = <FastNavigationItem>[..._items, ...results.items];
      _hasMore = results.hasMore;
      _nextOffset = results.nextOffset;
      _isLoadingMore = false;
    });
  }

  void _removeInterpretedField(SearchFilterField field) {
    // Convert remaining interpreted filters to manual filters, disable NL
    // re-parsing for this query, or clear the specific field.
    final current = _appliedFilters;
    final updated = switch (field) {
      SearchFilterField.type => current.copyWith(clearFileCategory: true),
      SearchFilterField.extension =>
        current.copyWith(clearExtensionFilter: true),
      SearchFilterField.size =>
        current.copyWith(clearMinSize: true, clearMaxSize: true),
      SearchFilterField.date =>
        current.copyWith(clearMinModifiedAt: true, clearMaxModifiedAt: true),
      SearchFilterField.location =>
        current.copyWith(clearLocationPrefix: true, clearLocationLabel: true),
      SearchFilterField.drive => current.copyWith(
          clearVolumeId: true,
          clearDriveLabel: true,
          clearOnlineOnly: true,
        ),
    };
    setState(() {
      _parseNaturalLanguage = false;
      _manualFilters = updated;
      _selectedIndex = 0;
    });
    unawaited(_runSearch());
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
                    _parseNaturalLanguage = true;
                    unawaited(_runSearch());
                  },
                  onSubmitted: (_) => _activateSelected(),
                  decoration: InputDecoration(
                    hintText:
                        'Search files, folders, projects, apps, commands, or ask e.g. "videos larger than 1 GB"…',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: _showFiltersPanel
                              ? 'Hide structured filters'
                              : 'Show structured filters',
                          onPressed: () {
                            setState(() {
                              _showFiltersPanel = !_showFiltersPanel;
                            });
                          },
                          icon: Icon(
                            Icons.tune,
                            size: 18,
                            color: _appliedFilters.isNotEmpty || _showFiltersPanel
                                ? colorScheme.primary
                                : null,
                          ),
                        ),
                        if (_queryController.text.isNotEmpty)
                          IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _queryController.clear();
                              _selectedIndex = 0;
                              _parseNaturalLanguage = true;
                              _manualFilters = SearchFilters.empty;
                              unawaited(_runSearch());
                            },
                            icon: const Icon(Icons.close, size: 18),
                          ),
                      ],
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
              if (_showFiltersPanel)
                _StructuredFilterBar(
                  filters: _manualFilters,
                  availableDrives: _availableDrives,
                  onChanged: (updated) {
                    setState(() {
                      _manualFilters = updated;
                      _selectedIndex = 0;
                    });
                    unawaited(_runSearch());
                  },
                  onClear: () {
                    setState(() {
                      _manualFilters = SearchFilters.empty;
                      _parseNaturalLanguage = false;
                      _selectedIndex = 0;
                    });
                    unawaited(_runSearch());
                  },
                ),
              if ((_parsedQuery?.chips.isNotEmpty ?? false) ||
                  (_parsedQuery?.hasUnsupportedParts ?? false))
                _InterpretedFiltersBanner(
                  parsedQuery: _parsedQuery!,
                  onRemoveChip: _removeInterpretedField,
                ),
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
                                'No matching actions, screens, projects, apps, or files.',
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
                            itemCount: _items.length + (_hasMore ? 1 : 0),
                            itemBuilder: (context, index) {
                              if (index == _items.length) {
                                return Center(
                                  child: TextButton.icon(
                                    onPressed: _isLoadingMore ? null : _loadMore,
                                    icon: _isLoadingMore
                                        ? const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(Icons.expand_more, size: 18),
                                    label: Text(
                                      _isLoadingMore
                                          ? 'Loading more…'
                                          : 'Load more results',
                                    ),
                                  ),
                                );
                              }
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
              if (item.isOfflineDrive) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    item.driveLabel != null
                        ? 'Offline · ${item.driveLabel}'
                        : 'Offline drive',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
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
      FastNavigationIcon.project => Icons.code_outlined,
      FastNavigationIcon.app => Icons.apps_outlined,
      FastNavigationIcon.offlineDrive => Icons.usb_off_outlined,
    };
  }
}

class _InterpretedFiltersBanner extends StatelessWidget {
  const _InterpretedFiltersBanner({
    required this.parsedQuery,
    required this.onRemoveChip,
  });

  final ParsedSearchQuery parsedQuery;
  final ValueChanged<SearchFilterField> onRemoveChip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (parsedQuery.chips.isNotEmpty)
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Interpreted:',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                for (final chip in parsedQuery.chips)
                  InputChip(
                    label: Text(chip.label),
                    visualDensity: VisualDensity.compact,
                    onDeleted: () => onRemoveChip(chip.field),
                  ),
              ],
            ),
          if (parsedQuery.hasUnsupportedParts &&
              parsedQuery.unsupportedReason != null)
            Padding(
              padding: EdgeInsets.only(
                top: parsedQuery.chips.isNotEmpty ? AppSpacing.xs : 0,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    size: 14,
                    color: colorScheme.tertiary,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      parsedQuery.unsupportedReason!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colorScheme.tertiary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _StructuredFilterBar extends StatelessWidget {
  const _StructuredFilterBar({
    required this.filters,
    required this.availableDrives,
    required this.onChanged,
    required this.onClear,
  });

  final SearchFilters filters;
  final List<SearchDriveOption> availableDrives;
  final ValueChanged<SearchFilters> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final now = DateTime.now();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DropdownButton<String?>(
            value: filters.fileCategory,
            hint: const Text('Type'),
            isDense: true,
            underline: const SizedBox.shrink(),
            items: const <DropdownMenuItem<String?>>[
              DropdownMenuItem(child: Text('Any type')),
              DropdownMenuItem(value: 'video', child: Text('Video')),
              DropdownMenuItem(value: 'image', child: Text('Image')),
              DropdownMenuItem(value: 'audio', child: Text('Audio')),
              DropdownMenuItem(value: 'document', child: Text('Document')),
              DropdownMenuItem(value: 'archive', child: Text('Archive')),
              DropdownMenuItem(value: 'code', child: Text('Code')),
            ],
            onChanged: (value) {
              onChanged(
                filters.copyWith(
                  fileCategory: value,
                  clearFileCategory: value == null,
                ),
              );
            },
          ),
          DropdownButton<int?>(
            value: filters.minSizeBytes,
            hint: const Text('Size'),
            isDense: true,
            underline: const SizedBox.shrink(),
            items: const <DropdownMenuItem<int?>>[
              DropdownMenuItem(child: Text('Any size')),
              DropdownMenuItem(value: 10000000, child: Text('> 10 MB')),
              DropdownMenuItem(value: 100000000, child: Text('> 100 MB')),
              DropdownMenuItem(value: 1000000000, child: Text('> 1 GB')),
            ],
            onChanged: (value) {
              onChanged(
                filters.copyWith(
                  minSizeBytes: value,
                  clearMinSize: value == null,
                ),
              );
            },
          ),
          DropdownButton<String>(
            value: _datePresetValue(filters),
            isDense: true,
            underline: const SizedBox.shrink(),
            items: const <DropdownMenuItem<String>>[
              DropdownMenuItem(value: 'any', child: Text('Any date')),
              DropdownMenuItem(value: '7d', child: Text('Last 7 days')),
              DropdownMenuItem(value: '30d', child: Text('Last 30 days')),
              DropdownMenuItem(value: 'old90d', child: Text('Older than 90 days')),
            ],
            onChanged: (value) {
              if (value == null || value == 'any') {
                onChanged(
                  filters.copyWith(
                    clearMinModifiedAt: true,
                    clearMaxModifiedAt: true,
                  ),
                );
              } else if (value == '7d') {
                onChanged(
                  filters.copyWith(
                    minModifiedAtMs: now
                        .subtract(const Duration(days: 7))
                        .millisecondsSinceEpoch,
                    clearMaxModifiedAt: true,
                  ),
                );
              } else if (value == '30d') {
                onChanged(
                  filters.copyWith(
                    minModifiedAtMs: now
                        .subtract(const Duration(days: 30))
                        .millisecondsSinceEpoch,
                    clearMaxModifiedAt: true,
                  ),
                );
              } else if (value == 'old90d') {
                onChanged(
                  filters.copyWith(
                    clearMinModifiedAt: true,
                    maxModifiedAtMs: now
                        .subtract(const Duration(days: 90))
                        .millisecondsSinceEpoch,
                  ),
                );
              }
            },
          ),
          if (availableDrives.isNotEmpty)
            DropdownButton<int?>(
              value: filters.volumeId,
              hint: const Text('Drive'),
              isDense: true,
              underline: const SizedBox.shrink(),
              items: <DropdownMenuItem<int?>>[
                const DropdownMenuItem(child: Text('All drives')),
                for (final drive in availableDrives)
                  DropdownMenuItem(
                    value: drive.volumeId,
                    child: Text(
                      drive.isOnline ? drive.label : '${drive.label} (Offline)',
                    ),
                  ),
              ],
              onChanged: (value) {
                final matched = availableDrives
                    .where((d) => d.volumeId == value)
                    .firstOrNull;
                onChanged(
                  filters.copyWith(
                    volumeId: value,
                    clearVolumeId: value == null,
                    driveLabel: matched?.label,
                    clearDriveLabel: value == null,
                  ),
                );
              },
            ),
          if (filters.isNotEmpty)
            TextButton(
              onPressed: onClear,
              child: Text(
                'Clear filters',
                style: theme.textTheme.labelSmall,
              ),
            ),
        ],
      ),
    );
  }

  static String _datePresetValue(SearchFilters filters) {
    if (filters.maxModifiedAtMs != null && filters.minModifiedAtMs == null) {
      return 'old90d';
    }
    if (filters.minModifiedAtMs != null) {
      final days = DateTime.now()
          .difference(DateTime.fromMillisecondsSinceEpoch(filters.minModifiedAtMs!))
          .inDays;
      if (days <= 8) {
        return '7d';
      }
      if (days <= 32) {
        return '30d';
      }
    }
    return 'any';
  }
}
