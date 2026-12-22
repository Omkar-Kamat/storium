import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/models/filing_preference_entry.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_models.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_service.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import 'settings_controller.dart';

/// Settings card to view, edit, and delete learned filing preferences.
class LearnedPreferencesCard extends StatelessWidget {
  /// Creates a [LearnedPreferencesCard].
  const LearnedPreferencesCard({
    required this.controller,
    super.key,
  });

  /// Settings controller managing learned filing preferences.
  final SettingsController controller;

  Future<void> _editPreference(
    BuildContext context,
    FilingPreferenceEntry entry,
  ) async {
    final updated = await showDialog<FilingPreferenceEntry>(
      context: context,
      builder: (dialogContext) => _EditLearnedPreferenceDialog(
        entry: entry,
        onPickFolder: (initialPath) =>
            controller.pickLearnedPreferenceFolder(initialPath: initialPath),
      ),
    );
    if (updated != null) {
      await controller.updateLearnedPreference(updated);
    }
  }

  Future<void> _deletePreference(
    BuildContext context,
    FilingPreferenceEntry entry,
  ) async {
    final id = entry.id;
    if (id == null) {
      return;
    }
    await controller.deleteLearnedPreference(id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final preferences = controller.learnedPreferences;

    return AppCard(
      title: 'Learned Filing Preferences',
      subtitle:
          'Destinations remembered from your filing choices in Swipe Review. '
          'Suggestions always ask for your confirmation.',
      child: preferences.isEmpty
          ? const EmptyState(
              icon: Icons.auto_awesome_outlined,
              title: 'No learned preferences yet',
              description:
                  'When you repeatedly file similar items to the same folder in Swipe Review, '
                  'Storage Keeper will offer to remember that destination.',
            )
          : Column(
              children: [
                for (var i = 0; i < preferences.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _PreferenceRow(
                    entry: preferences[i],
                    theme: theme,
                    colorScheme: colorScheme,
                    onEdit: () => _editPreference(context, preferences[i]),
                    onDelete: () => _deletePreference(context, preferences[i]),
                  ),
                ],
              ],
            ),
    );
  }
}

class _PreferenceRow extends StatelessWidget {
  const _PreferenceRow({
    required this.entry,
    required this.theme,
    required this.colorScheme,
    required this.onEdit,
    required this.onDelete,
  });

  final FilingPreferenceEntry entry;
  final ThemeData theme;
  final ColorScheme colorScheme;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final patternType = FilingPatternType.fromStorageValue(entry.patternType);
    final displayPattern =
        LocalLearnedFilingPreferencesService.formatPatternDisplay(
      entry.patternType,
      entry.pattern,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.drive_file_move_outlined,
            size: 20,
            color: colorScheme.primary,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      displayPattern,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        patternType.label,
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  'Suggest: ${entry.destinationPath}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  'Pattern: "${entry.pattern}" · Used ${entry.usageCount} '
                  '${entry.usageCount == 1 ? 'time' : 'times'}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Edit preference',
            icon: const Icon(Icons.edit_outlined, size: 18),
            onPressed: onEdit,
          ),
          IconButton(
            tooltip: 'Delete preference',
            icon: Icon(
              Icons.delete_outline,
              size: 18,
              color: colorScheme.error,
            ),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

class _EditLearnedPreferenceDialog extends StatefulWidget {
  const _EditLearnedPreferenceDialog({
    required this.entry,
    required this.onPickFolder,
  });

  final FilingPreferenceEntry entry;
  final Future<String?> Function(String? initialPath) onPickFolder;

  @override
  State<_EditLearnedPreferenceDialog> createState() =>
      _EditLearnedPreferenceDialogState();
}

class _EditLearnedPreferenceDialogState
    extends State<_EditLearnedPreferenceDialog> {
  late FilingPatternType _patternType;
  late final TextEditingController _patternController;
  late final TextEditingController _destinationController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _patternType =
        FilingPatternType.fromStorageValue(widget.entry.patternType);
    _patternController = TextEditingController(text: widget.entry.pattern);
    _destinationController =
        TextEditingController(text: widget.entry.destinationPath);
  }

  @override
  void dispose() {
    _patternController.dispose();
    _destinationController.dispose();
    super.dispose();
  }

  Future<void> _browseFolder() async {
    final picked = await widget.onPickFolder(_destinationController.text.trim());
    if (picked != null && picked.isNotEmpty && mounted) {
      setState(() {
        _destinationController.text = picked;
      });
    }
  }

  void _submit() {
    final pattern = _patternController.text.trim();
    final destination = _destinationController.text.trim();
    if (pattern.isEmpty || destination.isEmpty) {
      setState(() {
        _errorText = 'Both pattern and destination folder are required.';
      });
      return;
    }
    Navigator.of(context).pop(
      widget.entry.copyWith(
        patternType: _patternType.storageValue,
        pattern: pattern,
        destinationPath: destination,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit Learned Preference'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<FilingPatternType>(
              initialValue: _patternType,
              decoration: const InputDecoration(
                labelText: 'Match type',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final type in FilingPatternType.values)
                  DropdownMenuItem<FilingPatternType>(
                    value: type,
                    child: Text(type.label),
                  ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => _patternType = value);
                }
              },
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _patternController,
              decoration: const InputDecoration(
                labelText: 'Pattern',
                hintText: 'e.g. screenshot, .pdf, Downloads, photo',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _destinationController,
                    decoration: const InputDecoration(
                      labelText: 'Destination folder',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                OutlinedButton(
                  onPressed: _browseFolder,
                  child: const Text('Browse'),
                ),
              ],
            ),
            if (_errorText != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _errorText!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
