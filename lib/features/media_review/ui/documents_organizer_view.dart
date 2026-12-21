import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../domain/document_models.dart';
import 'documents_organizer_controller.dart';

/// Documents Organizer view: sort/filter by type and age, preview PDFs and
/// text files inline, and file or move to Safe Trash.
class DocumentsOrganizerView extends StatefulWidget {
  /// Creates a [DocumentsOrganizerView].
  const DocumentsOrganizerView({
    required this.controller,
    this.onPickDestinationFolder,
    super.key,
  });

  /// Controller managing documents scan, preview, and actions.
  final DocumentsOrganizerController controller;

  /// Optional callback to pick a destination folder when filing a document.
  final Future<String?> Function()? onPickDestinationFolder;

  @override
  State<DocumentsOrganizerView> createState() => _DocumentsOrganizerViewState();
}

class _DocumentsOrganizerViewState extends State<DocumentsOrganizerView> {
  @override
  void initState() {
    super.initState();
    if (!widget.controller.isInitialized) {
      widget.controller.initialize();
    }
  }

  Future<void> _confirmDelete(DocumentItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Move Document to Safe Trash?'),
        content: Text(
          'Move "${item.name}" to Safe Trash? You can restore it anytime within the retention window.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Move to Safe Trash'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.controller.moveToTrash(<DocumentItem>[item]);
    }
  }

  Future<void> _fileDocument(DocumentItem item) async {
    final picker = widget.onPickDestinationFolder;
    if (picker == null) {
      return;
    }
    final dest = await picker();
    if (dest != null && dest.isNotEmpty) {
      await widget.controller.moveToFolder(
        <DocumentItem>[item],
        destinationDir: dest,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final items = ctrl.filteredAndSortedItems;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DropdownButton<DocumentType?>(
                  value: ctrl.typeFilter,
                  hint: const Text('All types'),
                  items: [
                    const DropdownMenuItem<DocumentType?>(
                      child: Text('All types'),
                    ),
                    for (final type in DocumentType.values)
                      DropdownMenuItem<DocumentType?>(
                        value: type,
                        child: Text(type.label),
                      ),
                  ],
                  onChanged: ctrl.setTypeFilter,
                ),
                DropdownButton<DocumentAgeBucket?>(
                  value: ctrl.ageFilter,
                  hint: const Text('All ages'),
                  items: [
                    const DropdownMenuItem<DocumentAgeBucket?>(
                      child: Text('All ages'),
                    ),
                    for (final bucket in DocumentAgeBucket.values)
                      DropdownMenuItem<DocumentAgeBucket?>(
                        value: bucket,
                        child: Text(bucket.label),
                      ),
                  ],
                  onChanged: ctrl.setAgeFilter,
                ),
                for (final field in DocumentSortField.values)
                  ChoiceChip(
                    label: Text(
                      ctrl.sortField == field
                          ? '${field.label} ${ctrl.sortAscending ? '↑' : '↓'}'
                          : field.label,
                    ),
                    selected: ctrl.sortField == field,
                    onSelected: (_) => ctrl.setSortField(field),
                  ),
                OutlinedButton.icon(
                  onPressed: ctrl.isScanning ? null : ctrl.scan,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(ctrl.isScanning ? 'Scanning...' : 'Rescan'),
                ),
                if (ctrl.canUndo)
                  TextButton.icon(
                    onPressed: ctrl.undoLastAction,
                    icon: const Icon(Icons.undo, size: 18),
                    label: const Text('Undo'),
                  ),
              ],
            ),
            if (ctrl.errorMessage != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                ctrl.errorMessage!,
                style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ],
            if (ctrl.statusMessage != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                ctrl.statusMessage!,
                style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.primary),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: ctrl.isScanning
                  ? const Center(child: CircularProgressIndicator())
                  : items.isEmpty
                      ? const AppCard(
                          child: EmptyState(
                            icon: Icons.description_outlined,
                            title: 'No matching documents',
                            description:
                                'Adjust your type or age filters, or scan folders containing PDFs and text files.',
                          ),
                        )
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              flex: 3,
                              child: Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(AppSpacing.md),
                                  child: ListView.builder(
                                    itemCount: items.length,
                                    itemExtent: MediaQuery.textScalerOf(context)
                                        .scale(64)
                                        .clamp(64.0, 144.0),
                                    itemBuilder: (context, index) {
                                      final item = items[index];
                                      final selected =
                                          ctrl.selectedItem?.path == item.path;
                                      return ListTile(
                                        selected: selected,
                                        leading: Icon(
                                          item.type == DocumentType.pdf
                                              ? Icons.picture_as_pdf_outlined
                                              : Icons.description_outlined,
                                        ),
                                        title: Text(
                                          item.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        subtitle: Text(
                                          '${item.type.label} · ${item.ageBucket.label} · ${ByteFormatter.format(item.sizeBytes)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        onTap: () => ctrl.selectItem(item),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Expanded(
                              flex: 2,
                              child: _DocumentPreviewPane(
                                item: ctrl.selectedItem,
                                preview: ctrl.preview,
                                isLoading: ctrl.isLoadingPreview,
                                onFile: ctrl.selectedItem != null &&
                                        widget.onPickDestinationFolder != null
                                    ? () => _fileDocument(ctrl.selectedItem!)
                                    : null,
                                onDelete: ctrl.selectedItem != null
                                    ? () => _confirmDelete(ctrl.selectedItem!)
                                    : null,
                              ),
                            ),
                          ],
                        ),
            ),
          ],
        );
      },
    );
  }
}

class _DocumentPreviewPane extends StatelessWidget {
  const _DocumentPreviewPane({
    required this.item,
    required this.preview,
    required this.isLoading,
    this.onFile,
    this.onDelete,
  });

  final DocumentItem? item;
  final DocumentPreview? preview;
  final bool isLoading;
  final VoidCallback? onFile;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final current = item;
    if (current == null) {
      return const AppCard(
        child: EmptyState(
          icon: Icons.preview_outlined,
          title: 'Select a document',
          description: 'Click any PDF or text file to preview its contents.',
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              current.name,
              style: theme.textTheme.titleMedium,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '${current.type.label} · ${current.ageBucket.label} · ${ByteFormatter.format(current.sizeBytes)}',
              style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.primary),
            ),
            const SizedBox(height: AppSpacing.sm),
            Expanded(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : preview?.textContent != null
                        ? SingleChildScrollView(
                            child: SelectableText(
                              preview!.textContent!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontFamily: 'monospace',
                              ),
                            ),
                          )
                        : Center(
                            child: Text(
                              preview?.errorMessage ?? 'No preview available.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                if (onFile != null)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onFile,
                      icon: const Icon(Icons.drive_file_move_outlined, size: 18),
                      label: const Text('File'),
                    ),
                  ),
                if (onFile != null) const SizedBox(width: AppSpacing.sm),
                if (onDelete != null)
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onDelete,
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('Safe Trash'),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
