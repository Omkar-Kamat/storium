import '../../media_review/domain/smart_session_models.dart';
import 'file_inbox_models.dart';

/// Category of relationship for a [ReviewGroup].
enum ReviewGroupKind {
  /// Exact duplicate or identical-size candidate group.
  duplicates('Exact & size matches'),

  /// Visually similar or same-stem photo group.
  similarPhotos('Similar & related photos'),

  /// Same-folder, same-day burst or batch of media/files.
  folderDate('Same folder & day'),

  /// Item with attached sidecar or paired files.
  sidecar('With sidecar files'),

  /// Standalone item with no related peers.
  single('Single item');

  const ReviewGroupKind(this.label);

  /// Human-friendly group kind label.
  final String label;
}

/// Logical group of related or similar [FileInboxItem]s for grouped review.
class ReviewGroup {
  /// Creates a [ReviewGroup].
  const ReviewGroup({
    required this.id,
    required this.title,
    required this.reason,
    required this.kind,
    required this.items,
  });

  /// Stable identifier for this group.
  final String id;

  /// Short display title for the group header.
  final String title;

  /// Plain-language explanation of why these items were grouped.
  final String reason;

  /// Relationship category.
  final ReviewGroupKind kind;

  /// Ordered items belonging to this group.
  final List<FileInboxItem> items;

  /// Combined size in bytes of all items in this group.
  int get totalBytes =>
      items.fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// Whether this group has multiple related items.
  bool get isMultiItem => items.length > 1;
}

/// Pure-Dart grouper that clusters related and similar [FileInboxItem]s.
class ReviewItemGrouper {
  const ReviewItemGrouper._();

  /// Groups [items] into ordered [ReviewGroup]s based on similarity hints,
  /// exact-size candidates, filename stems, sidecars, and folder/date proximity.
  static List<ReviewGroup> groupItems(
    List<FileInboxItem> items, {
    Map<String, String> itemHints = const <String, String>{},
    SmartSessionKind? smartSessionKind,
  }) {
    if (items.isEmpty) {
      return const <ReviewGroup>[];
    }

    final assigned = <String>{};
    final groups = <ReviewGroup>[];

    // 1. Group items that share an explicit duplicate/similar hint or exact size + kind.
    final byDuplicateKey = <String, List<FileInboxItem>>{};
    for (final item in items) {
      final hint = itemHints[item.path];
      if (hint != null &&
          (hint.contains('Duplicate') || hint.contains('Similar'))) {
        final key = 'hint:$hint:${item.kind.storageValue}';
        byDuplicateKey.putIfAbsent(key, () => <FileInboxItem>[]).add(item);
        continue;
      }
      if (item.sizeBytes > 0 &&
          (item.kind == FileInboxKind.photo ||
              smartSessionKind == SmartSessionKind.duplicates)) {
        final key = 'size:${item.kind.storageValue}:${item.sizeBytes}';
        byDuplicateKey.putIfAbsent(key, () => <FileInboxItem>[]).add(item);
      }
    }

    var dupIndex = 1;
    for (final entry in byDuplicateKey.entries) {
      if (entry.value.length < 2) {
        continue;
      }
      final groupItems = entry.value
          .where((item) => assigned.add(item.path))
          .toList(growable: false);
      if (groupItems.length < 2) {
        for (final item in groupItems) {
          assigned.remove(item.path);
        }
        continue;
      }
      final isHintDup = entry.key.startsWith('hint:');
      groups.add(
        ReviewGroup(
          id: 'dup_$dupIndex',
          title: isHintDup
              ? 'Similar group $dupIndex'
              : 'Matching size group $dupIndex',
          reason:
              '${groupItems.length} ${groupItems.first.kind.label.toLowerCase()}s with matching size or visual signature',
          kind: isHintDup
              ? ReviewGroupKind.similarPhotos
              : ReviewGroupKind.duplicates,
          items: groupItems,
        ),
      );
      dupIndex++;
    }

    // 2. Group remaining items with matching filename stem (e.g. IMG_1001 & IMG_1001_edit).
    final byStem = <String, List<FileInboxItem>>{};
    for (final item in items) {
      if (assigned.contains(item.path)) {
        continue;
      }
      final stem = _normalizedStem(item.name);
      if (stem.length < 3) {
        continue;
      }
      final key = '${item.folder}|$stem';
      byStem.putIfAbsent(key, () => <FileInboxItem>[]).add(item);
    }

    var stemIndex = 1;
    for (final entry in byStem.entries) {
      if (entry.value.length < 2) {
        continue;
      }
      final groupItems = entry.value
          .where((item) => assigned.add(item.path))
          .toList(growable: false);
      if (groupItems.length < 2) {
        for (final item in groupItems) {
          assigned.remove(item.path);
        }
        continue;
      }
      groups.add(
        ReviewGroup(
          id: 'stem_$stemIndex',
          title: _normalizedStem(groupItems.first.name),
          reason:
              '${groupItems.length} related variants in ${groupItems.first.sourceFolderLabel}',
          kind: ReviewGroupKind.similarPhotos,
          items: groupItems,
        ),
      );
      stemIndex++;
    }

    // 3. Group remaining items by folder + date + kind (bursts / batches).
    final byFolderDate = <String, List<FileInboxItem>>{};
    for (final item in items) {
      if (assigned.contains(item.path)) {
        continue;
      }
      final localDate = item.modifiedAt.toLocal();
      final dayKey =
          '${localDate.year}-${localDate.month.toString().padLeft(2, '0')}-${localDate.day.toString().padLeft(2, '0')}';
      final key = '${item.folder}|$dayKey|${item.kind.storageValue}';
      byFolderDate.putIfAbsent(key, () => <FileInboxItem>[]).add(item);
    }

    var batchIndex = 1;
    for (final entry in byFolderDate.entries) {
      if (entry.value.length < 2) {
        continue;
      }
      final groupItems = entry.value
          .where((item) => assigned.add(item.path))
          .toList(growable: false);
      if (groupItems.length < 2) {
        for (final item in groupItems) {
          assigned.remove(item.path);
        }
        continue;
      }
      final first = groupItems.first;
      final localDate = first.modifiedAt.toLocal();
      final dateLabel =
          '${localDate.year}-${localDate.month.toString().padLeft(2, '0')}-${localDate.day.toString().padLeft(2, '0')}';
      groups.add(
        ReviewGroup(
          id: 'batch_$batchIndex',
          title: '${first.sourceFolderLabel} · $dateLabel',
          reason:
              '${groupItems.length} ${first.kind.label.toLowerCase()} files from the same folder and day',
          kind: ReviewGroupKind.folderDate,
          items: groupItems,
        ),
      );
      batchIndex++;
    }

    // 4. Preserve remaining standalone items in order.
    for (final item in items) {
      if (assigned.contains(item.path)) {
        continue;
      }
      groups.add(
        ReviewGroup(
          id: 'single_${item.path}',
          title: item.name,
          reason: item.associatedItems.isNotEmpty
              ? 'Includes ${item.associatedItems.length} paired sidecar file(s)'
              : item.sourceFolderLabel,
          kind: item.associatedItems.isNotEmpty
              ? ReviewGroupKind.sidecar
              : ReviewGroupKind.single,
          items: <FileInboxItem>[item],
        ),
      );
    }

    return groups;
  }

  static String _normalizedStem(String fileName) {
    final dot = fileName.lastIndexOf('.');
    var stem = dot > 0 ? fileName.substring(0, dot) : fileName;
    stem = stem.toLowerCase().trim();
    // Strip common copy/edit suffixes like " (1)", "_edit", "-copy", "_resized".
    stem = stem.replaceAll(RegExp(r'\s*\(\d+\)$'), '');
    stem = stem.replaceAll(
      RegExp(r'([_-](copy|edit|edited|resized|small|thumb|v\d+))+$'),
      '',
    );
    return stem.trim();
  }
}
