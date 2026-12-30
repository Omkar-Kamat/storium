import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../domain/external_drive_models.dart';

/// Dialog for editing per-drive scanning preferences and folder exclusions
/// (`DRV-02`).
class DriveSettingsDialog extends StatefulWidget {
  /// Creates a [DriveSettingsDialog].
  const DriveSettingsDialog({
    required this.profile,
    super.key,
  });

  /// Drive profile whose scan settings are being edited.
  final DriveProfile profile;

  /// Opens the dialog and returns updated [DriveScanPreferences], or `null` if
  /// cancelled.
  static Future<DriveScanPreferences?> show(
    BuildContext context, {
    required DriveProfile profile,
  }) {
    return showDialog<DriveScanPreferences>(
      context: context,
      builder: (_) => DriveSettingsDialog(profile: profile),
    );
  }

  @override
  State<DriveSettingsDialog> createState() => _DriveSettingsDialogState();
}

class _DriveSettingsDialogState extends State<DriveSettingsDialog> {
  late bool _autoScanOnConnect;
  late bool _includeHidden;
  late String _resourceProfile;
  late TextEditingController _maxDepthController;
  late TextEditingController _excludeInputController;
  late List<String> _excludedPaths;

  @override
  void initState() {
    super.initState();
    final prefs = widget.profile.scanPreferences;
    _autoScanOnConnect = prefs.autoScanOnConnect;
    _includeHidden = prefs.includeHidden;
    _resourceProfile = prefs.resourceProfile;
    _maxDepthController = TextEditingController(
      text: prefs.maxDepth?.toString() ?? '',
    );
    _excludeInputController = TextEditingController();
    _excludedPaths = List<String>.from(prefs.excludedPaths);
  }

  @override
  void dispose() {
    _maxDepthController.dispose();
    _excludeInputController.dispose();
    super.dispose();
  }

  void _addExclusion() {
    final raw = _excludeInputController.text.trim();
    if (raw.isEmpty) {
      return;
    }
    final normalized = raw.startsWith('/') ? raw.substring(1) : raw;
    if (normalized.isNotEmpty && !_excludedPaths.contains(normalized)) {
      setState(() {
        _excludedPaths.add(normalized);
        _excludeInputController.clear();
      });
    }
  }

  void _save() {
    final depthText = _maxDepthController.text.trim();
    final parsedDepth = depthText.isEmpty ? null : int.tryParse(depthText);
    Navigator.of(context).pop(
      DriveScanPreferences(
        autoScanOnConnect: _autoScanOnConnect,
        includeHidden: _includeHidden,
        maxDepth: parsedDepth != null && parsedDepth > 0 ? parsedDepth : null,
        excludedPaths: List<String>.unmodifiable(_excludedPaths),
        resourceProfile: _resourceProfile,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final caps = widget.profile.capabilities;
    return AlertDialog(
      title: Text('Drive scan settings · ${widget.profile.displayName}'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Filesystem: ${caps.filesystemType.toUpperCase()}'
                '${caps.summaryNotes.isEmpty ? '' : ' · ${caps.summaryNotes.join(' · ')}'}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: _autoScanOnConnect,
                onChanged: (v) => setState(() => _autoScanOnConnect = v),
                title: const Text('Reconcile index on reconnect'),
                subtitle: const Text(
                  'Restore cached metadata and scan for changes when this drive connects.',
                ),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: _includeHidden,
                onChanged: (v) => setState(() => _includeHidden = v),
                title: const Text('Include hidden files and folders'),
                subtitle: const Text(
                  'Include entries whose names start with a dot.',
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: <Widget>[
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _resourceProfile,
                      decoration: const InputDecoration(
                        labelText: 'Scan speed profile',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const <DropdownMenuItem<String>>[
                        DropdownMenuItem(
                          value: 'background',
                          child: Text('Quiet (low impact)'),
                        ),
                        DropdownMenuItem(
                          value: 'balanced',
                          child: Text('Balanced'),
                        ),
                        DropdownMenuItem(
                          value: 'fast',
                          child: Text('Fast'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _resourceProfile = value);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  SizedBox(
                    width: 140,
                    child: TextField(
                      controller: _maxDepthController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Max depth',
                        hintText: 'Unlimited',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Excluded folders on this drive',
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _excludeInputController,
                      onSubmitted: (_) => _addExclusion(),
                      decoration: const InputDecoration(
                        hintText: 'e.g. Backups/Temp or .Spotlight-V100',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  FilledButton.tonal(
                    onPressed: _addExclusion,
                    child: const Text('Add'),
                  ),
                ],
              ),
              if (_excludedPaths.isNotEmpty) ...<Widget>[
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: _excludedPaths
                      .map(
                        (path) => InputChip(
                          label: Text(path),
                          onDeleted: () {
                            setState(() => _excludedPaths.remove(path));
                          },
                        ),
                      )
                      .toList(growable: false),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: const Text('Save settings'),
        ),
      ],
    );
  }
}
