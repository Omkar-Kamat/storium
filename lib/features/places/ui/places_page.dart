import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/database/models/protected_location_entry.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/widgets.dart';
import 'places_controller.dart';

/// Friendly screen for managing Favourite Folders (filing targets & `Ctrl+K`
/// shortcuts) and Protected Locations (never-touch folders & default guards).
class PlacesPage extends StatefulWidget {
  /// Creates a [PlacesPage].
  const PlacesPage({
    required this.controller,
    this.showBackButton = true,
    super.key,
  });

  /// Controller backing Favourite Folders and Protected Locations.
  final PlacesController controller;

  /// Whether to show a back/close header when opened as a sub-screen.
  final bool showBackButton;

  @override
  State<PlacesPage> createState() => _PlacesPageState();
}

class _PlacesPageState extends State<PlacesPage> {
  @override
  void initState() {
    super.initState();
    widget.controller.initialize();
  }

  Future<void> _showNewFavouriteDialog(BuildContext context) async {
    final result = await showDialog<_NewFavouriteResult>(
      context: context,
      builder: (_) => _NewFavouriteFolderDialog(
        onPickParent: widget.controller.service.pickFolder,
      ),
    );
    if (result == null || !mounted) {
      return;
    }
    await widget.controller.createAndAddFavouriteFolder(
      parentPath: result.parentPath,
      folderName: result.folderName,
    );
  }

  Future<void> _showRenameDialog(
    BuildContext context,
    FavouriteFolderEntry entry,
  ) async {
    final controller = TextEditingController(text: entry.label);
    try {
      final newLabel = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Rename favourite shortcut'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Display name',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (value) {
              if (value.trim().isNotEmpty) {
                Navigator.of(dialogContext).pop(value.trim());
              }
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final text = controller.text.trim();
                if (text.isNotEmpty) {
                  Navigator.of(dialogContext).pop(text);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (newLabel != null && mounted) {
        await widget.controller.renameFavouriteFolder(
          path: entry.path,
          label: newLabel,
        );
      }
    } finally {
      controller.dispose();
    }
  }

  Future<void> _showAddProtectedDialog(BuildContext context) async {
    final picked = await widget.controller.service.pickFolder();
    if (picked == null || picked.trim().isEmpty || !context.mounted) {
      return;
    }
    final reasonController = TextEditingController();
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Protect folder'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  picked,
                  style: Theme.of(dialogContext).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: reasonController,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                    hintText: 'e.g., Tax records, active work',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Protect'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        await widget.controller.addProtectedLocation(
          path: picked,
          reason: reasonController.text.trim().isEmpty
              ? null
              : reasonController.text.trim(),
        );
      }
    } finally {
      reasonController.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      body: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final ctrl = widget.controller;
          return SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (widget.showBackButton &&
                        Navigator.of(context).canPop()) ...[
                      IconButton(
                        tooltip: 'Back',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Places',
                            style: theme.textTheme.headlineMedium,
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            'Choose favourite folders for fast filing and protect folders Storium should never touch.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (ctrl.errorMessage != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  _FeedbackBanner(
                    message: ctrl.errorMessage!,
                    isError: true,
                    onDismiss: ctrl.clearMessages,
                  ),
                ] else if (ctrl.statusMessage != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  _FeedbackBanner(
                    message: ctrl.statusMessage!,
                    isError: false,
                    onDismiss: ctrl.clearMessages,
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                if (ctrl.isLoading)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(AppSpacing.xl),
                      child: CircularProgressIndicator(),
                    ),
                  )
                else ...[
                  _buildFavouritesCard(context, ctrl),
                  const SizedBox(height: AppSpacing.lg),
                  _buildProtectedCard(context, ctrl),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildFavouritesCard(BuildContext context, PlacesController ctrl) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final folders = ctrl.favouriteFolders;

    return AppCard(
      title: 'Favourite folders',
      subtitle:
          'Shown as filing targets in Organise and in the Ctrl+K palette with numbered shortcuts (1–9).',
      trailing: Wrap(
        spacing: AppSpacing.sm,
        children: [
          OutlinedButton.icon(
            onPressed: ctrl.isBusy ? null : () => _showNewFavouriteDialog(context),
            icon: const Icon(Icons.create_new_folder_outlined, size: 18),
            label: const Text('New folder'),
          ),
          FilledButton.icon(
            onPressed: ctrl.isBusy ? null : ctrl.pickAndAddFavouriteFolder,
            icon: const Icon(Icons.star_outline_rounded, size: 18),
            label: const Text('Add folder'),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (folders.isEmpty)
            const EmptyState(
              icon: Icons.folder_special_outlined,
              title: 'No favourite folders yet',
              description:
                  'Add folders you file into often to unlock 1–9 keyboard shortcuts in Organise and Alt+1–9 in the Ctrl+K palette.',
            )
          else
            Column(
              children: [
                for (var i = 0; i < folders.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _FavouriteFolderRow(
                    entry: folders[i],
                    shortcutNumber: i < 9 ? i + 1 : null,
                    canMoveUp: i > 0 && !ctrl.isBusy,
                    canMoveDown: i < folders.length - 1 && !ctrl.isBusy,
                    isBusy: ctrl.isBusy,
                    onMoveUp: () => ctrl.moveFavouriteFolder(
                      path: folders[i].path,
                      delta: -1,
                    ),
                    onMoveDown: () => ctrl.moveFavouriteFolder(
                      path: folders[i].path,
                      delta: 1,
                    ),
                    onRename: () => _showRenameDialog(context, folders[i]),
                    onRemove: () => ctrl.removeFavouriteFolder(folders[i].path),
                  ),
                ],
              ],
            ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Removing a favourite only removes the shortcut — your folder and files on disk stay untouched.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProtectedCard(BuildContext context, PlacesController ctrl) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final userProtected = ctrl.userProtectedLocations;

    return AppCard(
      title: 'Protected locations',
      subtitle:
          'Every cleanup, filing, and Auto Care feature respects these protections and will never move or remove files inside them.',
      trailing: FilledButton.tonalIcon(
        onPressed: ctrl.isBusy ? null : () => _showAddProtectedDialog(context),
        icon: const Icon(Icons.shield_outlined, size: 18),
        label: const Text('Protect folder'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Your protected folders',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (userProtected.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: Text(
                'No custom protected folders added yet. Click "Protect folder" to lock down personal archives, work folders, or backups.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            Column(
              children: [
                for (var i = 0; i < userProtected.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _ProtectedLocationRow(
                    entry: userProtected[i],
                    isBusy: ctrl.isBusy,
                    onRemove: () =>
                        ctrl.removeProtectedLocation(userProtected[i].path),
                  ),
                ],
              ],
            ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Sensible default protections (always active)',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Column(
            children: [
              for (var i = 0; i < ctrl.defaultProtections.length; i++) ...[
                if (i > 0) const SizedBox(height: AppSpacing.sm),
                _DefaultProtectionTile(group: ctrl.defaultProtections[i]),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _FavouriteFolderRow extends StatelessWidget {
  const _FavouriteFolderRow({
    required this.entry,
    required this.shortcutNumber,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.isBusy,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRename,
    required this.onRemove,
  });

  final FavouriteFolderEntry entry;
  final int? shortcutNumber;
  final bool canMoveUp;
  final bool canMoveDown;
  final bool isBusy;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onRename;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: shortcutNumber != null
                  ? colorScheme.primaryContainer
                  : colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              shortcutNumber != null ? '$shortcutNumber' : '•',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: shortcutNumber != null
                    ? colorScheme.onPrimaryContainer
                    : colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  entry.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Move up',
            onPressed: canMoveUp ? onMoveUp : null,
            icon: const Icon(Icons.arrow_upward_rounded, size: 18),
          ),
          IconButton(
            tooltip: 'Move down',
            onPressed: canMoveDown ? onMoveDown : null,
            icon: const Icon(Icons.arrow_downward_rounded, size: 18),
          ),
          IconButton(
            tooltip: 'Rename',
            onPressed: isBusy ? null : onRename,
            icon: const Icon(Icons.edit_outlined, size: 18),
          ),
          IconButton(
            tooltip: 'Remove favourite',
            onPressed: isBusy ? null : onRemove,
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }
}

class _ProtectedLocationRow extends StatelessWidget {
  const _ProtectedLocationRow({
    required this.entry,
    required this.isBusy,
    required this.onRemove,
  });

  final ProtectedLocationEntry entry;
  final bool isBusy;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        children: [
          Icon(
            Icons.verified_user_outlined,
            size: 20,
            color: colorScheme.primary,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  entry.reason != null && entry.reason!.isNotEmpty
                      ? '${entry.path} · ${entry.reason}'
                      : entry.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Remove protection',
            onPressed: isBusy ? null : onRemove,
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
          ),
        ],
      ),
    );
  }
}

class _DefaultProtectionTile extends StatelessWidget {
  const _DefaultProtectionTile({required this.group});

  final DefaultProtectionGroup group;

  IconData _iconFor(ProtectedLocationCategory category) {
    switch (category) {
      case ProtectedLocationCategory.systemFolder:
        return Icons.dns_outlined;
      case ProtectedLocationCategory.hiddenConfig:
        return Icons.vpn_key_outlined;
      case ProtectedLocationCategory.sourceCode:
        return Icons.code_rounded;
      case ProtectedLocationCategory.backup:
        return Icons.backup_outlined;
      case ProtectedLocationCategory.syncFolder:
        return Icons.sync_outlined;
      case ProtectedLocationCategory.userProtected:
        return Icons.shield_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            _iconFor(group.category),
            size: 20,
            color: colorScheme.primary,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      group.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'Default',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  group.description,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  group.examples.join(' · '),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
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

class _FeedbackBanner extends StatelessWidget {
  const _FeedbackBanner({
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
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: isError
            ? colorScheme.errorContainer
            : colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.check_circle_outline,
            size: 18,
            color: isError
                ? colorScheme.onErrorContainer
                : colorScheme.onPrimaryContainer,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: isError
                    ? colorScheme.onErrorContainer
                    : colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close, size: 16),
          ),
        ],
      ),
    );
  }
}

class _NewFavouriteResult {
  const _NewFavouriteResult({
    required this.parentPath,
    required this.folderName,
  });

  final String parentPath;
  final String folderName;
}

class _NewFavouriteFolderDialog extends StatefulWidget {
  const _NewFavouriteFolderDialog({required this.onPickParent});

  final Future<String?> Function({String? initialPath}) onPickParent;

  @override
  State<_NewFavouriteFolderDialog> createState() =>
      _NewFavouriteFolderDialogState();
}

class _NewFavouriteFolderDialogState extends State<_NewFavouriteFolderDialog> {
  final TextEditingController _nameController = TextEditingController();
  String? _parentPath;
  bool _picking = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _chooseParent() async {
    setState(() => _picking = true);
    try {
      final picked = await widget.onPickParent(initialPath: _parentPath);
      if (picked != null && picked.trim().isNotEmpty && mounted) {
        setState(() => _parentPath = picked.trim());
      }
    } finally {
      if (mounted) {
        setState(() => _picking = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final canCreate = _parentPath != null &&
        _parentPath!.isNotEmpty &&
        _nameController.text.trim().isNotEmpty;

    return AlertDialog(
      title: const Text('New favourite folder'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _parentPath ?? 'Choose parent folder…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                OutlinedButton(
                  onPressed: _picking ? null : _chooseParent,
                  child: const Text('Browse'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _nameController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'New folder name',
                hintText: 'e.g., Invoices, Receipts, Family',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (canCreate) {
                  Navigator.of(context).pop(
                    _NewFavouriteResult(
                      parentPath: _parentPath!,
                      folderName: _nameController.text.trim(),
                    ),
                  );
                }
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: !canCreate
              ? null
              : () => Navigator.of(context).pop(
                    _NewFavouriteResult(
                      parentPath: _parentPath!,
                      folderName: _nameController.text.trim(),
                    ),
                  ),
          child: const Text('Create'),
        ),
      ],
    );
  }
}
