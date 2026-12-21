import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../domain/folder_target_models.dart';

/// Prompts the user how to resolve a filename collision at the destination.
Future<NameClashAction?> showNameClashDialog({
  required BuildContext context,
  required String sourcePath,
  required String destinationPath,
  bool isBulk = false,
}) {
  final fileName = _basename(sourcePath);
  final destFolder = _dirname(destinationPath);

  return showDialog<NameClashAction>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      return AlertDialog(
        title: const Text('File already exists'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '"$fileName" already exists in $destFolder.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Choose whether to keep both files by adding a number suffix, '
                'or skip moving this file.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(NameClashAction.skip),
            child: const Text('Skip'),
          ),
          if (isBulk)
            TextButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(NameClashAction.skipAll),
              child: const Text('Skip all'),
            ),
          if (isBulk)
            OutlinedButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(NameClashAction.renameAll),
              child: const Text('Keep all (rename)'),
            ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(NameClashAction.rename),
            child: const Text('Keep both (rename)'),
          ),
        ],
      );
    },
  );
}

String _basename(String path) {
  final index = path.lastIndexOf('/');
  if (index == -1 || index == path.length - 1) {
    return path;
  }
  return path.substring(index + 1);
}

String _dirname(String path) {
  final index = path.lastIndexOf('/');
  if (index <= 0) {
    return path;
  }
  return path.substring(0, index);
}
