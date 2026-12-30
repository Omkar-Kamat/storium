import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../data/rename_rule_engine.dart';
import '../domain/bulk_rename_models.dart';
import '../domain/bulk_rename_service.dart';
import 'bulk_rename_controller.dart';

/// Opens the Bulk Rename workflow dialog for [paths] (`REN-01` to `REN-08`).
///
/// Returns the [BulkRenameExecutionResult] if a batch was applied (or `null`
/// if cancelled).
Future<BulkRenameExecutionResult?> showBulkRenameDialog({
  required BuildContext context,
  required BulkRenameService service,
  required List<String> paths,
}) {
  return showDialog<BulkRenameExecutionResult>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) {
      return BulkRenameDialog(
        service: service,
        paths: paths,
      );
    },
  );
}

/// Modal desktop workspace for configuring and previewing bulk renames.
class BulkRenameDialog extends StatefulWidget {
  /// Creates a [BulkRenameDialog].
  const BulkRenameDialog({
    required this.service,
    required this.paths,
    super.key,
  });

  /// Service backing metadata loading, preview, apply, and undo.
  final BulkRenameService service;

  /// Selected file/folder paths to rename.
  final List<String> paths;

  @override
  State<BulkRenameDialog> createState() => _BulkRenameDialogState();
}

class _BulkRenameDialogState extends State<BulkRenameDialog> {
  late final BulkRenameController _controller;
  final TextEditingController _templateController = TextEditingController();
  final TextEditingController _findController = TextEditingController();
  final TextEditingController _replaceController = TextEditingController();
  final TextEditingController _prefixController = TextEditingController();
  final TextEditingController _suffixController = TextEditingController();
  final TextEditingController _seqStartController = TextEditingController(
    text: '1',
  );
  final TextEditingController _seqStepController = TextEditingController(
    text: '1',
  );
  final TextEditingController _seqPaddingController = TextEditingController(
    text: '3',
  );

  @override
  void initState() {
    super.initState();
    _controller = BulkRenameController(
      service: widget.service,
      paths: widget.paths,
    );
    unawaited(_controller.load());
  }

  @override
  void dispose() {
    _templateController.dispose();
    _findController.dispose();
    _replaceController.dispose();
    _prefixController.dispose();
    _suffixController.dispose();
    _seqStartController.dispose();
    _seqStepController.dispose();
    _seqPaddingController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _insertToken(String token) {
    final text = _templateController.text;
    final selection = _templateController.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    final updated = text.replaceRange(start, end, token);
    _templateController.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
    unawaited(
      _controller.updateConfig(
        _controller.config.copyWith(template: updated),
      ),
    );
  }

  void _handleReset() {
    _templateController.clear();
    _findController.clear();
    _replaceController.clear();
    _prefixController.clear();
    _suffixController.clear();
    _seqStartController.text = '1';
    _seqStepController.text = '1';
    _seqPaddingController.text = '3';
    unawaited(_controller.resetRules());
  }

  Future<void> _handleApply() async {
    final result = await _controller.apply();
    if (!mounted) {
      return;
    }
    if (result.succeeded && !result.supportsUndo) {
      Navigator.of(context).pop(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: 1040,
          maxHeight: 720,
          minWidth: 760,
          minHeight: 520,
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final preview = _controller.preview;
              final lastResult = _controller.lastResult;
              final completed = lastResult != null && lastResult.succeeded;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(theme, colorScheme, preview),
                  const SizedBox(height: AppSpacing.md),
                  if (_controller.errorMessage != null)
                    _BannerMessage(
                      icon: Icons.error_outline,
                      color: colorScheme.errorContainer,
                      foregroundColor: colorScheme.onErrorContainer,
                      message: _controller.errorMessage!,
                    ),
                  if (completed)
                    _CompletionBanner(
                      renamedCount: lastResult.renamedCount,
                      wasUndone: _controller.wasUndone,
                      canUndo: _controller.canUndo,
                      isUndoing: _controller.isUndoing,
                      onUndo: () => unawaited(_controller.undoLastBatch()),
                    ),
                  Expanded(
                    child: _controller.isLoading
                        ? const Center(child: CircularProgressIndicator())
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                width: 360,
                                child: _buildRulesPane(theme, colorScheme),
                              ),
                              const SizedBox(width: AppSpacing.md),
                              const VerticalDivider(width: 1),
                              const SizedBox(width: AppSpacing.md),
                              Expanded(
                                child: _buildPreviewPane(
                                  theme,
                                  colorScheme,
                                  preview,
                                ),
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  _buildFooter(preview, completed, lastResult),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    ThemeData theme,
    ColorScheme colorScheme,
    BulkRenamePreview preview,
  ) {
    return Row(
      children: [
        Icon(Icons.drive_file_rename_outline, color: colorScheme.primary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Bulk Rename', style: theme.textTheme.titleLarge),
              Text(
                '${_controller.items.length} selected · '
                '${preview.changedCount} will change',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: _controller.isApplying
              ? null
              : () => Navigator.of(context).pop(_controller.lastResult),
          icon: const Icon(Icons.close),
        ),
      ],
    );
  }

  Widget _buildRulesPane(ThemeData theme, ColorScheme colorScheme) {
    final config = _controller.config;
    return SingleChildScrollView(
      padding: const EdgeInsets.only(right: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Name template', style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          TextField(
            controller: _templateController,
            decoration: const InputDecoration(
              hintText: 'Optional, e.g. {date}_{stem}_{seq}',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: (value) => unawaited(
              _controller.updateConfig(config.copyWith(template: value)),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final entry in RenameRuleEngine.supportedTokens)
                ActionChip(
                  label: Text(entry.token),
                  tooltip: entry.label,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _insertToken(entry.token),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Text('Find & replace', style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _findController,
                  decoration: const InputDecoration(
                    labelText: 'Find',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) => unawaited(
                    _controller.updateConfig(config.copyWith(findText: value)),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: TextField(
                  controller: _replaceController,
                  decoration: const InputDecoration(
                    labelText: 'Replace',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) => unawaited(
                    _controller.updateConfig(
                      config.copyWith(replaceText: value),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            children: [
              FilterChip(
                label: const Text('Match case'),
                selected: config.caseSensitiveFind,
                onSelected: (v) => unawaited(
                  _controller.updateConfig(
                    config.copyWith(caseSensitiveFind: v),
                  ),
                ),
              ),
              FilterChip(
                label: const Text('Regex'),
                selected: config.useRegex,
                onSelected: (v) => unawaited(
                  _controller.updateConfig(config.copyWith(useRegex: v)),
                ),
              ),
              FilterChip(
                label: const Text('Include ext'),
                selected: config.applyToExtension,
                onSelected: (v) => unawaited(
                  _controller.updateConfig(
                    config.copyWith(applyToExtension: v),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Text('Prefix, suffix & case', style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _prefixController,
                  decoration: const InputDecoration(
                    labelText: 'Prefix',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) => unawaited(
                    _controller.updateConfig(config.copyWith(prefix: value)),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: TextField(
                  controller: _suffixController,
                  decoration: const InputDecoration(
                    labelText: 'Suffix',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) => unawaited(
                    _controller.updateConfig(config.copyWith(suffix: value)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          DropdownButtonFormField<RenameCaseMode>(
            initialValue: config.caseMode,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Case conversion',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            items: [
              for (final mode in RenameCaseMode.values)
                DropdownMenuItem(value: mode, child: Text(mode.label)),
            ],
            onChanged: (mode) {
              if (mode != null) {
                unawaited(
                  _controller.updateConfig(config.copyWith(caseMode: mode)),
                );
              }
            },
          ),
          const SizedBox(height: AppSpacing.md),
          Text('Sequence numbering', style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          DropdownButtonFormField<RenameSequencePosition>(
            initialValue: config.sequencePosition,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Position',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            items: [
              for (final pos in RenameSequencePosition.values)
                DropdownMenuItem(value: pos, child: Text(pos.label)),
            ],
            onChanged: (pos) {
              if (pos != null) {
                unawaited(
                  _controller.updateConfig(
                    config.copyWith(sequencePosition: pos),
                  ),
                );
              }
            },
          ),
          if (config.sequencePosition != RenameSequencePosition.none) ...[
            const SizedBox(height: AppSpacing.xs),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _seqStartController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Start',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) {
                      final parsed = int.tryParse(v);
                      if (parsed != null) {
                        unawaited(
                          _controller.updateConfig(
                            config.copyWith(sequenceStart: parsed),
                          ),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: TextField(
                    controller: _seqStepController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Step',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) {
                      final parsed = int.tryParse(v);
                      if (parsed != null) {
                        unawaited(
                          _controller.updateConfig(
                            config.copyWith(sequenceStep: parsed),
                          ),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: TextField(
                    controller: _seqPaddingController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Digits',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) {
                      final parsed = int.tryParse(v);
                      if (parsed != null && parsed >= 1 && parsed <= 12) {
                        unawaited(
                          _controller.updateConfig(
                            config.copyWith(sequencePadding: parsed),
                          ),
                        );
                      }
                    },
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Text('Date naming', style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<RenameDatePosition>(
                  initialValue: config.datePosition,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Position',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final pos in RenameDatePosition.values)
                      DropdownMenuItem(value: pos, child: Text(pos.label)),
                  ],
                  onChanged: (pos) {
                    if (pos != null) {
                      unawaited(
                        _controller.updateConfig(
                          config.copyWith(datePosition: pos),
                        ),
                      );
                    }
                  },
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: DropdownButtonFormField<RenameDateFormat>(
                  initialValue: config.dateFormat,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Format',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final fmt in RenameDateFormat.values)
                      DropdownMenuItem(value: fmt, child: Text(fmt.label)),
                  ],
                  onChanged: (fmt) {
                    if (fmt != null) {
                      unawaited(
                        _controller.updateConfig(
                          config.copyWith(dateFormat: fmt),
                        ),
                      );
                    }
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewPane(
    ThemeData theme,
    ColorScheme colorScheme,
    BulkRenamePreview preview,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Live preview', style: theme.textTheme.titleSmall),
            if (preview.blockingCount > 0)
              _StatusChip(
                label: '${preview.blockingCount} conflict(s)',
                color: colorScheme.errorContainer,
                foregroundColor: colorScheme.onErrorContainer,
              ),
            if (preview.warningCount > 0)
              _StatusChip(
                label: '${preview.warningCount} case warning(s)',
                color: colorScheme.tertiaryContainer,
                foregroundColor: colorScheme.onTertiaryContainer,
              ),
            if (preview.cycleCount > 0)
              _StatusChip(
                label: '${preview.cycleCount} cyclic/chained',
                color: colorScheme.secondaryContainer,
                foregroundColor: colorScheme.onSecondaryContainer,
              ),
          ],
        ),
        if (preview.regexError != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            preview.regexError!,
            style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.error),
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        Expanded(
          child: preview.items.isEmpty
              ? Center(
                  child: Text(
                    'No files selected.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: preview.items.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final item = preview.items[index];
                    return _PreviewRow(item: item);
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildFooter(
    BulkRenamePreview preview,
    bool completed,
    BulkRenameExecutionResult? lastResult,
  ) {
    return Row(
      children: [
        TextButton(
          onPressed: _controller.isApplying ? null : _handleReset,
          child: const Text('Reset rules'),
        ),
        const Spacer(),
        TextButton(
          onPressed: _controller.isApplying
              ? null
              : () => Navigator.of(context).pop(lastResult),
          child: Text(completed ? 'Done' : 'Cancel'),
        ),
        const SizedBox(width: AppSpacing.sm),
        FilledButton.icon(
          onPressed: (_controller.isApplying || !preview.canApply)
              ? null
              : _handleApply,
          icon: _controller.isApplying
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.check, size: 18),
          label: Text('Rename ${preview.changedCount} files'),
        ),
      ],
    );
  }
}

class _PreviewRow extends StatelessWidget {
  const _PreviewRow({required this.item});

  final BulkRenamePreviewItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final Color nameColor;
    if (item.isBlocking) {
      nameColor = colorScheme.error;
    } else if (item.isWarningOnly) {
      nameColor = colorScheme.tertiary;
    } else if (item.isChanged) {
      nameColor = colorScheme.primary;
    } else {
      nameColor = colorScheme.onSurfaceVariant;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              item.originalName,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Icon(
              Icons.arrow_forward,
              size: 14,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.proposedName,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: nameColor,
                    fontWeight: item.isChanged ? FontWeight.w600 : null,
                  ),
                ),
                if (item.issueMessage != null)
                  Text(
                    item.issueMessage!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: item.isBlocking
                          ? colorScheme.error
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (item.isCycleMember)
            Tooltip(
              message: 'Cycle/chain resolved safely with temporary staging',
              child: Icon(
                Icons.sync,
                size: 16,
                color: colorScheme.secondary,
              ),
            ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.label,
    required this.color,
    required this.foregroundColor,
  });

  final String label;
  final Color color;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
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

class _BannerMessage extends StatelessWidget {
  const _BannerMessage({
    required this.icon,
    required this.color,
    required this.foregroundColor,
    required this.message,
  });

  final IconData icon;
  final Color color;
  final Color foregroundColor;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: foregroundColor),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: foregroundColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CompletionBanner extends StatelessWidget {
  const _CompletionBanner({
    required this.renamedCount,
    required this.wasUndone,
    required this.canUndo,
    required this.isUndoing,
    required this.onUndo,
  });

  final int renamedCount;
  final bool wasUndone;
  final bool canUndo;
  final bool isUndoing;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final message = wasUndone
        ? 'Rename batch undone. Original filenames restored.'
        : 'Renamed $renamedCount file(s).';
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      ),
      child: Row(
        children: [
          Icon(
            wasUndone ? Icons.undo : Icons.check_circle_outline,
            size: 18,
            color: colorScheme.onPrimaryContainer,
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          if (canUndo)
            TextButton.icon(
              onPressed: isUndoing ? null : onUndo,
              icon: const Icon(Icons.undo, size: 16),
              label: const Text('Undo batch'),
            ),
        ],
      ),
    );
  }
}
