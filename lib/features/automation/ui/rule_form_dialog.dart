import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../domain/sorting_rule_models.dart';

/// Friendly modal form for creating or editing a simple [SortingRule].
class RuleFormDialog extends StatefulWidget {
  /// Creates a [RuleFormDialog].
  const RuleFormDialog({
    required this.onPickFolder,
    this.initialRule,
    this.initialPattern,
    super.key,
  });

  /// Existing rule to edit, or `null` when creating a new rule.
  final SortingRule? initialRule;

  /// Optional pre-filled pattern (for example from a Downloads file).
  final String? initialPattern;

  /// Callback to open a native folder picker.
  final Future<String?> Function() onPickFolder;

  @override
  State<RuleFormDialog> createState() => _RuleFormDialogState();
}

class _RuleFormDialogState extends State<RuleFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _patternController;
  late final TextEditingController _destinationController;
  late RuleConditionField _conditionField;
  late RuleActionType _actionType;

  @override
  void initState() {
    super.initState();
    final existing = widget.initialRule;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _patternController = TextEditingController(
      text: existing?.pattern ?? widget.initialPattern ?? '',
    );
    _destinationController = TextEditingController(
      text: existing?.destination ?? '',
    );
    _conditionField = existing?.conditionField ?? RuleConditionField.nameContains;
    _actionType = existing?.actionType ?? RuleActionType.moveToFolder;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _patternController.dispose();
    _destinationController.dispose();
    super.dispose();
  }

  void _applyTemplate({
    required String name,
    required RuleConditionField field,
    required String pattern,
    required RuleActionType action,
    required String destination,
  }) {
    setState(() {
      _nameController.text = name;
      _conditionField = field;
      _patternController.text = pattern;
      _actionType = action;
      _destinationController.text = destination;
    });
  }

  Future<void> _browseFolder() async {
    final picked = await widget.onPickFolder();
    if (picked != null && picked.isNotEmpty && mounted) {
      setState(() {
        _destinationController.text = picked;
      });
    }
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final now = DateTime.now().toUtc();
    final existing = widget.initialRule;
    final rule = SortingRule(
      id: existing?.id,
      name: _nameController.text.trim(),
      conditionField: _conditionField,
      pattern: _patternController.text.trim(),
      actionType: _actionType,
      destination: _actionType == RuleActionType.moveToFolder
          ? _destinationController.text.trim()
          : null,
      isEnabled: existing?.isEnabled ?? true,
      priority: existing?.priority ?? 0,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    );
    Navigator.of(context).pop(rule);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isEditing = widget.initialRule != null;

    return AlertDialog(
      title: Text(isEditing ? 'Edit Sorting Rule' : 'New Sorting Rule'),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isEditing) ...[
                  Text(
                    'Quick examples',
                    style: theme.textTheme.labelMedium,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      ActionChip(
                        label: const Text('Receipts → Finance'),
                        onPressed: () => _applyTemplate(
                          name: 'Receipts go to Finance',
                          field: RuleConditionField.nameContains,
                          pattern: 'receipt, invoice, tax',
                          action: RuleActionType.moveToFolder,
                          destination: 'Finance',
                        ),
                      ),
                      ActionChip(
                        label: const Text('Installers → Installers'),
                        onPressed: () => _applyTemplate(
                          name: 'Installers go to Installers',
                          field: RuleConditionField.extensionIs,
                          pattern: 'deb, appimage, iso',
                          action: RuleActionType.moveToFolder,
                          destination: 'Installers',
                        ),
                      ),
                      ActionChip(
                        label: const Text('Old temp files → Safe Trash'),
                        onPressed: () => _applyTemplate(
                          name: 'Old temp files to Safe Trash',
                          field: RuleConditionField.extensionIs,
                          pattern: 'tmp, part',
                          action: RuleActionType.stageToTrash,
                          destination: '',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                TextFormField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Rule name',
                    hintText: 'e.g. Receipts go to Finance',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Please enter a friendly rule name.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<RuleConditionField>(
                  initialValue: _conditionField,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'When a file...',
                    border: OutlineInputBorder(),
                  ),
                  items: RuleConditionField.values
                      .map(
                        (f) => DropdownMenuItem<RuleConditionField>(
                          value: f,
                          child: Text(f.label),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _conditionField = value);
                    }
                  },
                ),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  controller: _patternController,
                  decoration: InputDecoration(
                    labelText: _patternLabel(_conditionField),
                    hintText: _patternHint(_conditionField),
                    border: const OutlineInputBorder(),
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Please enter a match value.';
                    }
                    if (_conditionField == RuleConditionField.olderThanDays &&
                        int.tryParse(value.trim()) == null) {
                      return 'Enter a whole number of days (e.g. 90).';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<RuleActionType>(
                  initialValue: _actionType,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Then...',
                    border: OutlineInputBorder(),
                  ),
                  items: RuleActionType.values
                      .map(
                        (a) => DropdownMenuItem<RuleActionType>(
                          value: a,
                          child: Text(a.label),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _actionType = value);
                    }
                  },
                ),
                if (_actionType == RuleActionType.moveToFolder) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _destinationController,
                          decoration: const InputDecoration(
                            labelText: 'Destination folder',
                            hintText: 'e.g. Finance or /home/user/Documents/Finance',
                            border: OutlineInputBorder(),
                          ),
                          validator: (value) {
                            if (_actionType == RuleActionType.moveToFolder &&
                                (value == null || value.trim().isEmpty)) {
                              return 'Choose or type a destination folder.';
                            }
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: OutlinedButton.icon(
                          onPressed: _browseFolder,
                          icon: const Icon(Icons.folder_open_outlined, size: 18),
                          label: const Text('Browse'),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Personal files are never deleted automatically. Rules only suggest or apply moves after your confirmation.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(isEditing ? 'Save Changes' : 'Create Rule'),
        ),
      ],
    );
  }

  String _patternLabel(RuleConditionField field) {
    return switch (field) {
      RuleConditionField.nameContains => 'Keywords (comma-separated)',
      RuleConditionField.extensionIs => 'Extensions (comma-separated)',
      RuleConditionField.fileCategory => 'File type (receipt, document, audio, image, archive)',
      RuleConditionField.olderThanDays => 'Minimum age in days',
    };
  }

  String _patternHint(RuleConditionField field) {
    return switch (field) {
      RuleConditionField.nameContains => 'receipt, invoice, tax',
      RuleConditionField.extensionIs => 'pdf, csv',
      RuleConditionField.fileCategory => 'receipt',
      RuleConditionField.olderThanDays => '90',
    };
  }
}
