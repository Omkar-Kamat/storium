import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../core/database/models/inbox_item_entry.dart';
import '../../../core/database/models/reviewed_marker_entry.dart';
import '../../../core/database/models/unified_index_models.dart';
import '../../../core/database/repositories/inbox_items_repository.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/database/repositories/reviewed_markers_repository.dart';
import '../../../core/database/repositories/unified_index_repository.dart';
import '../../../core/scanner/enumeration_models.dart';
import '../../../core/scanner/index_scan_coordinator.dart';
import '../../../core/scanner/parallel_directory_enumerator.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../../dashboard/data/protected_location_filter.dart';
import '../../media_review/data/media_thumbnail_generator.dart';
import '../../media_review/domain/media_models.dart';
import '../domain/file_inbox_models.dart';
import '../domain/file_inbox_service.dart';
import '../domain/inbox_sidecar_grouper.dart';

/// Pure-Dart [FileInboxService] backed by SQLite (`inbox_items` and
/// `reviewed_markers`), [SettingsService], [SafeTrashService], and
/// background-isolate folder scanning.
class LocalFileInboxService implements FileInboxService {
  /// Creates a [LocalFileInboxService].
  LocalFileInboxService({
    required this._inboxItemsRepository,
    required this._reviewedMarkersRepository,
    required this._settingsService,
    required this._safeTrashService,
    this._protectedLocationsRepository,
    this.unifiedIndexRepository,
    this.indexScanCoordinator,
    MediaThumbnailGenerator? thumbnailGenerator,
    this._defaultHomeDirectory,
  }) : _thumbnailGenerator =
            thumbnailGenerator ?? MediaThumbnailGenerator();

  static const String _keyWatchedFolders = 'file_inbox_watched_folders';
  static const String _legacyMediaFoldersKey = 'media_included_folders';
  static const int _maxDirectPhotoFallbackBytes = 5 * 1024 * 1024;

  final InboxItemsRepository _inboxItemsRepository;
  final ReviewedMarkersRepository _reviewedMarkersRepository;
  final SettingsService _settingsService;
  final SafeTrashService _safeTrashService;
  final ProtectedLocationsRepository? _protectedLocationsRepository;

  /// Shared V3 unified index repository.
  final UnifiedIndexRepository? unifiedIndexRepository;

  /// Optional V3 scan coordinator used to populate unindexed watched folders.
  final IndexScanCoordinator? indexScanCoordinator;
  final MediaThumbnailGenerator _thumbnailGenerator;
  final String? _defaultHomeDirectory;

  @override
  Future<List<String>> getWatchedFolders() async {
    final raw = await _settingsService.getString(_keyWatchedFolders);
    if (raw != null) {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<String>()
            .map((p) => p.trim())
            .where((p) => p.isNotEmpty)
            .toSet()
            .toList(growable: false);
      }
    }

    // Migrate from V1 media_included_folders if present.
    final legacyRaw = await _settingsService.getString(_legacyMediaFoldersKey);
    if (legacyRaw != null) {
      final decoded = jsonDecode(legacyRaw);
      if (decoded is List) {
        final legacyFolders = decoded
            .whereType<String>()
            .map((p) => p.trim())
            .where((p) => p.isNotEmpty)
            .toSet()
            .toList(growable: false);
        if (legacyFolders.isNotEmpty) {
          return legacyFolders;
        }
      }
    }

    final home = _defaultHomeDirectory ?? Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      final downloads = Directory('$home/Downloads');
      if (downloads.existsSync()) {
        return <String>[downloads.path];
      }
    }
    return const <String>[];
  }

  @override
  Future<List<String>> setWatchedFolders(List<String> folders) async {
    final normalized = folders
        .map(_normalizeDirPath)
        .where((p) => p.isNotEmpty)
        .toSet()
        .toList(growable: false);
    await _settingsService.setString(
      _keyWatchedFolders,
      jsonEncode(normalized),
    );
    return normalized;
  }

  @override
  Future<FileInboxSnapshot> loadInbox() async {
    final watched = await getWatchedFolders();
    final allEntries = await _inboxItemsRepository.getItems();
    final pending = <FileInboxItem>[];
    var keptCount = 0;

    for (final entry in allEntries) {
      if (entry.reviewStatus == 'kept') {
        keptCount++;
        continue;
      }
      if (entry.reviewStatus != 'pending') {
        continue;
      }
      if (!_isWithinWatchedFolders(entry.path, watched)) {
        continue;
      }
      pending.add(_toInboxItem(entry, watched));
    }

    return FileInboxSnapshot(
      items: InboxSidecarGrouper.groupItems(pending),
      watchedFolders: watched,
      keptCount: keptCount,
      scannedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<FileInboxSnapshot> scanInbox() async {
    final watched = await getWatchedFolders();
    final protectedPaths = await _loadProtectedPaths();

    final scanned = watched.isEmpty
        ? const <_ScannedInboxFile>[]
        : (unifiedIndexRepository != null
              ? await _scanFoldersFromUnifiedIndex(
                  watchedFolders: watched,
                  protectedPaths: protectedPaths,
                )
              : await _scanFoldersWithEnumerator(
                  watchedFolders: watched,
                  protectedPaths: protectedPaths,
                ));

    final existingList = await _inboxItemsRepository.getItems();
    final existingByPath = <String, InboxItemEntry>{
      for (final entry in existingList) entry.path: entry,
    };
    final markers = await _reviewedMarkersRepository.getAll();
    final markersByPath = <String, ReviewedMarkerEntry>{
      for (final marker in markers) marker.path: marker,
    };

    final seenPaths = <String>{};
    final pendingItems = <FileInboxItem>[];
    var keptCount = 0;
    final now = DateTime.now().toUtc();

    for (final file in scanned) {
      seenPaths.add(file.path);
      final existing = existingByPath[file.path];
      final sourceLabel = _sourceLabelForPath(file.path, watched);

      if (existing != null && existing.reviewStatus == 'kept') {
        final fileChanged = existing.sizeBytes != file.sizeBytes ||
            existing.modifiedAt.millisecondsSinceEpoch !=
                file.modifiedAtMs;
        if (!fileChanged) {
          keptCount++;
          continue;
        }
        // File changed on disk: bring it back for review.
        await _reviewedMarkersRepository.remove(file.path);
        await _inboxItemsRepository.deleteByPath(file.path);
      } else if (existing == null) {
        final marker = markersByPath[file.path];
        if (marker != null &&
            marker.markerType == 'inbox' &&
            marker.decision == 'kept') {
          final modifiedAt = DateTime.fromMillisecondsSinceEpoch(
            file.modifiedAtMs,
            isUtc: true,
          );
          if (!modifiedAt.isAfter(marker.reviewedAt)) {
            await _inboxItemsRepository.upsert(
              InboxItemEntry(
                path: file.path,
                source: sourceLabel,
                name: file.name,
                mediaType: file.kind.storageValue,
                sizeBytes: file.sizeBytes,
                modifiedAt: modifiedAt,
                detectedAt: now,
                reviewStatus: 'kept',
                reviewedAt: marker.reviewedAt,
                reviewAction: 'keep_in_place',
              ),
            );
            keptCount++;
            continue;
          }
          await _reviewedMarkersRepository.remove(file.path);
        }
      }

      final modifiedAt = DateTime.fromMillisecondsSinceEpoch(
        file.modifiedAtMs,
        isUtc: true,
      );
      final detectedAt = existing?.detectedAt ?? now;
      await _inboxItemsRepository.upsert(
        InboxItemEntry(
          path: file.path,
          source: sourceLabel,
          name: file.name,
          mediaType: file.kind.storageValue,
          sizeBytes: file.sizeBytes,
          modifiedAt: modifiedAt,
          detectedAt: detectedAt,
        ),
      );
      if (existing != null && existing.reviewStatus != 'pending') {
        await _inboxItemsRepository.markPending(file.path);
      }

      final thumbPath = _existingThumbnailPath(
        path: file.path,
        kind: file.kind,
        sizeBytes: file.sizeBytes,
        modifiedAt: modifiedAt,
      );
      pendingItems.add(
        FileInboxItem(
          path: file.path,
          name: file.name,
          folder: file.folder,
          sourceFolderLabel: sourceLabel,
          kind: file.kind,
          sizeBytes: file.sizeBytes,
          modifiedAt: modifiedAt,
          detectedAt: detectedAt,
          thumbnailPath: thumbPath,
        ),
      );
    }

    // Remove entries that are no longer on disk or no longer in watched folders.
    for (final existing in existingList) {
      if (!seenPaths.contains(existing.path)) {
        await _inboxItemsRepository.deleteByPath(existing.path);
      }
    }

    return FileInboxSnapshot(
      items: InboxSidecarGrouper.groupItems(pendingItems),
      watchedFolders: watched,
      keptCount: keptCount,
      scannedAt: now,
    );
  }

  @override
  Future<FileInboxUndoToken> keepInPlace(FileInboxItem item) async {
    final now = DateTime.now().toUtc();
    for (final file in item.allGroupItems) {
      await _inboxItemsRepository.markReviewed(
        file.path,
        reviewStatus: 'kept',
        reviewAction: 'keep_in_place',
        reviewedAt: now,
      );
      await _reviewedMarkersRepository.upsert(
        ReviewedMarkerEntry(
          path: file.path,
          markerType: 'inbox',
          decision: 'kept',
          reviewedAt: now,
        ),
      );
    }
    return FileInboxUndoToken(kind: FileInboxUndoKind.keep, item: item);
  }

  @override
  Future<FileInboxUndoToken> moveToRecovery(FileInboxItem item) async {
    final checker = await ProtectedLocationChecker.load(
      _protectedLocationsRepository,
      settingsService: _settingsService,
    );
    checker.ensureAllowed(item.path, operation: ProtectedOperation.filing);
    final trashEntry = await _safeTrashService.moveToHolding(item.path);
    await _inboxItemsRepository.deleteByPath(item.path);
    await _reviewedMarkersRepository.remove(item.path);
    return FileInboxUndoToken(
      kind: FileInboxUndoKind.trash,
      item: item,
      trashEntry: trashEntry,
    );
  }

  @override
  Future<void> undoAction(FileInboxUndoToken token) async {
    switch (token.kind) {
      case FileInboxUndoKind.keep:
        for (final file in token.item.allGroupItems) {
          await _inboxItemsRepository.markPending(file.path);
          await _reviewedMarkersRepository.remove(file.path);
        }
      case FileInboxUndoKind.trash:
        final trashEntry = token.trashEntry;
        if (trashEntry != null) {
          await _safeTrashService.restore(trashEntry);
        }
        await _inboxItemsRepository.upsert(
          InboxItemEntry(
            path: token.item.path,
            source: token.item.sourceFolderLabel,
            name: token.item.name,
            mediaType: token.item.kind.storageValue,
            sizeBytes: token.item.sizeBytes,
            modifiedAt: token.item.modifiedAt,
            detectedAt: token.item.detectedAt,
          ),
        );
    }
  }

  @override
  Future<int> requestAnotherReview() async {
    final count = await _inboxItemsRepository.resetKeptToPending();
    final markers = await _reviewedMarkersRepository.getAll();
    for (final marker in markers) {
      if (marker.markerType == 'inbox' && marker.decision == 'kept') {
        await _reviewedMarkersRepository.remove(marker.path);
      }
    }
    return count;
  }

  @override
  Future<Uint8List?> loadPreviewBytes(FileInboxItem item) async {
    if (item.kind != FileInboxKind.photo &&
        item.kind != FileInboxKind.video &&
        item.kind != FileInboxKind.audio) {
      return null;
    }

    final existingThumb = item.thumbnailPath;
    if (existingThumb != null) {
      final thumbFile = File(existingThumb);
      if (thumbFile.existsSync()) {
        return thumbFile.readAsBytes();
      }
    }

    final mediaType = switch (item.kind) {
      FileInboxKind.photo => MediaType.photo,
      FileInboxKind.video => MediaType.video,
      FileInboxKind.audio => MediaType.audio,
      _ => MediaType.photo,
    };

    final mediaItem = MediaItem(
      path: item.path,
      name: item.name,
      folder: item.folder,
      type: mediaType,
      sizeBytes: item.sizeBytes,
      modifiedAt: item.modifiedAt,
      dateTaken: item.modifiedAt,
      indexedAt: item.detectedAt,
      thumbnailPath: item.thumbnailPath,
    );

    final generatedPath =
        await _thumbnailGenerator.getOrGenerateThumbnail(mediaItem);
    if (generatedPath != null) {
      final file = File(generatedPath);
      if (file.existsSync()) {
        return file.readAsBytes();
      }
    }

    // Pure-Dart fallback for photos if ffmpeg is unavailable in test/runtime.
    if (item.kind == FileInboxKind.photo &&
        item.sizeBytes > 0 &&
        item.sizeBytes <= _maxDirectPhotoFallbackBytes) {
      final sourceFile = File(item.path);
      if (sourceFile.existsSync()) {
        return sourceFile.readAsBytes();
      }
    }

    return null;
  }

  @override
  Future<void> openInFolder(String filePath) async {
    final parent = File(filePath).parent.path;
    await Process.start('xdg-open', <String>['--', parent]);
  }

  @override
  Future<String?> pickFolder({String? initialPath}) async {
    try {
      final args = <String>[
        '--file-selection',
        '--directory',
        '--title=Choose Folder for File Inbox',
        if (initialPath != null && initialPath.isNotEmpty)
          '--filename=${_normalizeDirPath(initialPath)}/',
      ];
      final result = await Process.run('zenity', args);
      if (result.exitCode != 0) {
        return null;
      }
      final selected = (result.stdout as String).trim();
      return selected.isEmpty ? null : _normalizeDirPath(selected);
    } catch (_) {
      return null;
    }
  }

  Future<List<_ScannedInboxFile>> _scanFoldersFromUnifiedIndex({
    required List<String> watchedFolders,
    required List<String> protectedPaths,
  }) async {
    final repo = unifiedIndexRepository!;
    final filter = ProtectedLocationFilter(protectedPaths);
    final seen = <String>{};
    final results = <_ScannedInboxFile>[];

    for (final rawRoot in watchedFolders) {
      final rootPath = _normalizeDirPath(rawRoot);
      if (rootPath.isEmpty || filter.isProtected(rootPath)) {
        continue;
      }
      var rootEntry = await repo.getByPath(rootPath);
      if (rootEntry == null && indexScanCoordinator != null) {
        await indexScanCoordinator!
            .openRoot(
              IndexScanCoordinatorRequest(
                rootPath: rootPath,
                protectedPaths: protectedPaths,
              ),
            )
            .drain<void>();
        rootEntry = await repo.getByPath(rootPath);
      }
      if (rootEntry == null) {
        continue;
      }

      IndexKeysetCursor? cursor;
      while (true) {
        final page = await repo.queryEntriesKeyset(
          IndexEntryQuery(
            volumeId: rootEntry.volumeId,
            entryKind: IndexEntryKind.file,
            sortBy: IndexSortField.nameAsc,
          ),
          after: cursor,
          limit: 1000,
        );
        if (page.items.isEmpty) {
          break;
        }
        for (final entry in page.items) {
          if (!entry.path.startsWith('$rootPath/') ||
              entry.isHidden ||
              entry.name.startsWith('.') ||
              _hasHiddenSegmentUnderRoot(entry.path, rootPath) ||
              filter.isProtected(entry.path)) {
            continue;
          }
          if (!seen.add(entry.path)) {
            continue;
          }
          final slash = entry.path.lastIndexOf('/');
          final folder = slash > 0 ? entry.path.substring(0, slash) : '/';
          results.add(
            _ScannedInboxFile(
              path: entry.path,
              name: entry.name,
              folder: folder,
              kind: FileInboxClassifier.classify(entry.name),
              sizeBytes: entry.logicalSizeBytes,
              modifiedAtMs: entry.modifiedAt,
            ),
          );
        }
        if (!page.hasMore || page.nextCursor == null) {
          break;
        }
        cursor = page.nextCursor;
      }
    }

    return results;
  }

  static bool _hasHiddenSegmentUnderRoot(String path, String rootPath) {
    final prefix = rootPath.endsWith('/') ? rootPath : '$rootPath/';
    if (!path.startsWith(prefix)) {
      return false;
    }
    final relative = path.substring(prefix.length);
    for (final segment in relative.split('/')) {
      if (segment.startsWith('.')) {
        return true;
      }
    }
    return false;
  }

  Future<List<_ScannedInboxFile>> _scanFoldersWithEnumerator({
    required List<String> watchedFolders,
    required List<String> protectedPaths,
  }) async {
    final filter = ProtectedLocationFilter(protectedPaths);
    final seen = <String>{};
    final results = <_ScannedInboxFile>[];
    const enumerator = ParallelDirectoryEnumerator();

    for (final rawRoot in watchedFolders) {
      final rootPath = _normalizeDirPath(rawRoot);
      if (rootPath.isEmpty ||
          !Directory(rootPath).existsSync() ||
          filter.isProtected(rootPath)) {
        continue;
      }
      final session = enumerator.enumerate(
        EnumerationRequest(
          rootPath: rootPath,
          protectedPaths: protectedPaths,
        ),
      );
      await for (final batch in session.batches) {
        for (final entry in batch.entries) {
          if (entry.kind != EnumeratedEntryKind.file ||
              entry.isHidden ||
              entry.name.startsWith('.') ||
              _hasHiddenSegmentUnderRoot(entry.path, rootPath) ||
              filter.isProtected(entry.path)) {
            continue;
          }
          if (!seen.add(entry.path)) {
            continue;
          }
          final slash = entry.path.lastIndexOf('/');
          final folder = slash > 0 ? entry.path.substring(0, slash) : '/';
          results.add(
            _ScannedInboxFile(
              path: entry.path,
              name: entry.name,
              folder: folder,
              kind: FileInboxClassifier.classify(entry.name),
              sizeBytes: entry.logicalSizeBytes,
              modifiedAtMs: entry.modifiedAtMs,
            ),
          );
        }
      }
      await session.result;
    }

    return results;
  }

  Future<List<String>> _loadProtectedPaths() async {
    final repo = _protectedLocationsRepository;
    if (repo == null) {
      return const <String>[];
    }
    final entries = await repo.getAll();
    return entries.map((e) => e.path).toList(growable: false);
  }

  String? _existingThumbnailPath({
    required String path,
    required FileInboxKind kind,
    required int sizeBytes,
    required DateTime modifiedAt,
  }) {
    if (kind != FileInboxKind.photo &&
        kind != FileInboxKind.video &&
        kind != FileInboxKind.audio) {
      return null;
    }
    final mediaType = switch (kind) {
      FileInboxKind.photo => MediaType.photo,
      FileInboxKind.video => MediaType.video,
      FileInboxKind.audio => MediaType.audio,
      _ => MediaType.photo,
    };
    final key = _thumbnailGenerator.cacheKeyFor(
      MediaItem(
        path: path,
        name: _fileName(path),
        folder: File(path).parent.path,
        type: mediaType,
        sizeBytes: sizeBytes,
        modifiedAt: modifiedAt,
        dateTaken: modifiedAt,
        indexedAt: modifiedAt,
      ),
    );
    final candidate =
        '${_thumbnailGenerator.resolveCacheRoot().path}/media_thumbs/$key.jpg';
    if (File(candidate).existsSync()) {
      return candidate;
    }
    return null;
  }

  FileInboxItem _toInboxItem(
    InboxItemEntry entry,
    List<String> watchedFolders,
  ) {
    final kind = FileInboxKind.fromStorageValue(entry.mediaType);
    return FileInboxItem(
      path: entry.path,
      name: entry.name,
      folder: File(entry.path).parent.path,
      sourceFolderLabel: _sourceLabelForPath(entry.path, watchedFolders),
      kind: kind,
      sizeBytes: entry.sizeBytes,
      modifiedAt: entry.modifiedAt,
      detectedAt: entry.detectedAt,
      thumbnailPath: _existingThumbnailPath(
        path: entry.path,
        kind: kind,
        sizeBytes: entry.sizeBytes,
        modifiedAt: entry.modifiedAt,
      ),
    );
  }

  static bool _isWithinWatchedFolders(String path, List<String> watched) {
    for (final root in watched) {
      final norm = _normalizeDirPath(root);
      if (path == norm || path.startsWith('$norm/')) {
        return true;
      }
    }
    return false;
  }

  static String _sourceLabelForPath(String filePath, List<String> watched) {
    final parent = File(filePath).parent.path;
    for (final root in watched) {
      final normRoot = _normalizeDirPath(root);
      if (parent == normRoot) {
        return _fileName(normRoot);
      }
      if (parent.startsWith('$normRoot/')) {
        final rootName = _fileName(normRoot);
        final relative = parent.substring(normRoot.length + 1);
        return '$rootName/$relative';
      }
    }
    return _fileName(parent);
  }

  static String _normalizeDirPath(String path) {
    final trimmed = path.trim();
    if (trimmed.length > 1 && trimmed.endsWith('/')) {
      return trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  static String _fileName(String path) {
    final idx = path.lastIndexOf('/');
    if (idx < 0 || idx == path.length - 1) {
      return path;
    }
    return path.substring(idx + 1);
  }
}

class _ScannedInboxFile {
  const _ScannedInboxFile({
    required this.path,
    required this.name,
    required this.folder,
    required this.kind,
    required this.sizeBytes,
    required this.modifiedAtMs,
  });

  final String path;
  final String name;
  final String folder;
  final FileInboxKind kind;
  final int sizeBytes;
  final int modifiedAtMs;
}
