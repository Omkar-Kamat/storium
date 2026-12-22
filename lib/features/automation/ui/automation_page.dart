import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../domain/sorting_rule_models.dart';
import 'automation_controller.dart';
import 'rule_form_dialog.dart';
import 'scheduled_automation_section.dart';

enum _AutomationTab { scheduled, rules }

/// Automation screen for creating, toggling, previewing, and applying simple
/// sorting rules.
class AutomationPage extends StatefulWidget {
  /// Creates the [AutomationPage].
  const AutomationPage({
    this.controller,
    this.showDeveloperTasks = false,
    super.key,
  });

  /// Optional controller managing sorting rules and previews.
  final AutomationController? controller;

  /// Whether optional developer automation tasks are shown (Labs only).
  final bool showDeveloperTasks;

  @override
  State<AutomationPage> createState() => _AutomationPageState();
}

class _AutomationPageState extends State<AutomationPage> {
  final TextEditingController _folderController = TextEditingController();
  late _AutomationTab _selectedTab;

  @override
  void initState() {
    super.initState();
    final ctrl = widget.controller;
    _selectedTab = ctrl?.automationService != null
        ? _AutomationTab.scheduled
        : _AutomationTab.rules;
    if (ctrl != null && !ctrl.isInitialized) {
      ctrl.initialize();
    }
  }

  @override
  void dispose() {
    _folderController.dispose();
    super.dispose();
  }

  Future<void> _openRuleForm(
    BuildContext context,
    AutomationController ctrl, {
    SortingRule? existing,
  }) async {
    final result = await showDialog<SortingRule>(
      context: context,
      builder: (dialogContext) => RuleFormDialog(
        initialRule: existing,
        onPickFolder: () => ctrl.pickFolder(),
      ),
    );
    if (result != null) {
      await ctrl.saveRule(result);
    }
  }

  Future<void> _pickPreviewFolder(AutomationController ctrl) async {
    final picked = await ctrl.pickFolder();
    if (picked != null && picked.isNotEmpty) {
      _folderController.text = picked;
      await ctrl.previewMatches(picked);
    }
  }

  Future<void> _confirmAndApply(
    BuildContext context,
    AutomationController ctrl,
    List<RuleMatchCandidate> candidates,
  ) async {
    final trashCount = candidates
        .where((c) => c.rule.actionType == RuleActionType.stageToTrash)
        .length;
    final moveCount = candidates.length - trashCount;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Apply Confirmed Rule Matches?'),
        content: Text(
          'This will process ${candidates.length} file(s)'
          '${moveCount > 0 ? ' ($moveCount moved to destination folders' : ''}'
          '${moveCount > 0 && trashCount > 0 ? ', ' : ''}'
          '${trashCount > 0 ? '${moveCount == 0 ? ' (' : ''}$trashCount moved to Safe Trash' : ''}'
          '${(moveCount > 0 || trashCount > 0) ? ')' : ''}. '
          'Every action is logged and can be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ctrl.applyConfirmedMatches(candidates);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    if (ctrl == null) {
      return _buildFallbackUnconfigured(context);
    }

    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;

        return SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Automation', style: theme.textTheme.headlineMedium),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          _selectedTab == _AutomationTab.scheduled
                              ? 'Schedule safe background cleanup, expired trash purging, and update checks.'
                              : 'Create simple sorting rules such as "Receipts go to Finance" and preview matches before applying.',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  if (_selectedTab == _AutomationTab.rules) ...[
                    const SizedBox(width: AppSpacing.md),
                    PrimaryButton(
                      label: 'New Rule',
                      icon: Icons.add,
                      onPressed: () => _openRuleForm(context, ctrl),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              SegmentedButton<_AutomationTab>(
                segments: const <ButtonSegment<_AutomationTab>>[
                  ButtonSegment<_AutomationTab>(
                    value: _AutomationTab.scheduled,
                    icon: Icon(Icons.schedule_outlined),
                    label: Text('Scheduled Tasks'),
                  ),
                  ButtonSegment<_AutomationTab>(
                    value: _AutomationTab.rules,
                    icon: Icon(Icons.rule_outlined),
                    label: Text('Sorting Rules'),
                  ),
                ],
                selected: <_AutomationTab>{_selectedTab},
                onSelectionChanged: (selection) {
                  setState(() {
                    _selectedTab = selection.first;
                  });
                },
              ),
              if (ctrl.errorMessage != null) ...[
                const SizedBox(height: AppSpacing.md),
                AppCard(
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, color: colorScheme.error),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          ctrl.errorMessage!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (ctrl.statusMessage != null) ...[
                const SizedBox(height: AppSpacing.md),
                AppCard(
                  child: Row(
                    children: [
                      Icon(Icons.check_circle_outline, color: colorScheme.primary),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(child: Text(ctrl.statusMessage!)),
                      if (ctrl.lastApplyResult != null)
                        TextButton.icon(
                          onPressed: ctrl.undoLastApply,
                          icon: const Icon(Icons.undo, size: 18),
                          label: const Text('Undo'),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              if (_selectedTab == _AutomationTab.scheduled)
                ScheduledAutomationSection(
                  controller: ctrl,
                  showDeveloperTasks: widget.showDeveloperTasks,
                )
              else if (ctrl.isLoading)
                const Center(child: CircularProgressIndicator())
              else if (ctrl.rules.isEmpty)
                AppCard(
                  child: EmptyState(
                    icon: Icons.auto_awesome_outlined,
                    title: 'No automation rules active',
                    description:
                        'Personal files are never removed automatically. Create a friendly rule to suggest or file matching items.',
                    actionLabel: 'Create First Rule',
                    onAction: () => _openRuleForm(context, ctrl),
                  ),
                )
              else ...[
                Text('Saved Rules (${ctrl.rules.length})',
                    style: theme.textTheme.titleMedium),
                const SizedBox(height: AppSpacing.sm),
                for (final rule in ctrl.rules) ...[
                  AppCard(
                    child: Row(
                      children: [
                        Switch(
                          value: rule.isEnabled,
                          onChanged: (value) => ctrl.toggleRule(rule, value),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(rule.name, style: theme.textTheme.titleSmall),
                              const SizedBox(height: 2),
                              Text(
                                rule.summary,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Edit rule',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () =>
                              _openRuleForm(context, ctrl, existing: rule),
                        ),
                        IconButton(
                          tooltip: 'Delete rule',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => ctrl.deleteRule(rule),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                const SizedBox(height: AppSpacing.lg),
                AppCard(
                  title: 'Test & Apply Rules on a Folder',
                  subtitle:
                      'Preview which files match your enabled rules before anything is moved.',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _folderController,
                              decoration: const InputDecoration(
                                labelText: 'Folder path to check',
                                hintText: '/home/user/Downloads',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          OutlinedButton.icon(
                            onPressed: () => _pickPreviewFolder(ctrl),
                            icon: const Icon(Icons.folder_open_outlined, size: 18),
                            label: const Text('Browse'),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          FilledButton.icon(
                            onPressed: ctrl.isPreviewing
                                ? null
                                : () {
                                    final path = _folderController.text.trim();
                                    if (path.isNotEmpty) {
                                      ctrl.previewMatches(path);
                                    }
                                  },
                            icon: const Icon(Icons.search, size: 18),
                            label: Text(
                              ctrl.isPreviewing ? 'Scanning...' : 'Preview Matches',
                            ),
                          ),
                        ],
                      ),
                      if (ctrl.previewCandidates.isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.md),
                        Row(
                          children: [
                            Text(
                              '${ctrl.previewCandidates.length} matching file(s)',
                              style: theme.textTheme.titleSmall,
                            ),
                            const Spacer(),
                            FilledButton.icon(
                              onPressed: ctrl.isApplying
                                  ? null
                                  : () => _confirmAndApply(
                                        context,
                                        ctrl,
                                        ctrl.previewCandidates,
                                      ),
                              icon: const Icon(Icons.check, size: 18),
                              label: const Text('Apply All Matches'),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        for (final candidate in ctrl.previewCandidates)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              candidate.rule.actionType ==
                                      RuleActionType.stageToTrash
                                  ? Icons.delete_outline
                                  : Icons.drive_file_move_outlined,
                            ),
                            title: Text(candidate.name),
                            subtitle: Text(
                              '${ByteFormatter.format(candidate.sizeBytes)} · '
                              'Rule: ${candidate.rule.name}'
                              '${candidate.resolvedDestination != null ? ' → ${candidate.resolvedDestination}' : ''}',
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildFallbackUnconfigured(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Automation', style: theme.textTheme.headlineMedium),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Configure safe, scheduled background scans and cache-cleanup rules.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.lg),
          const AppCard(
            child: EmptyState(
              icon: Icons.auto_awesome_outlined,
              title: 'No automation rules active',
              description:
                  'Personal files are never removed automatically. Rules will only stage safe items for review.',
              actionLabel: 'Create Rule Coming Soon',
            ),
          ),
        ],
      ),
    );
  }
}
