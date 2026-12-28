import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/scanner/enumeration_models.dart';
import 'package:storage_keeper/core/scanner/index_scan_coordinator.dart';
import 'package:storage_keeper/core/scanner/lazy_analysis_service.dart';
import 'package:storage_keeper/core/scanner/parallel_directory_enumerator.dart';
import 'package:storage_keeper/core/services/protected_location_checker.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

import '../domain/cleanup_models.dart';
import '../domain/duplicate_models.dart';
import '../domain/duplicate_service.dart';
import 'perceptual_hash.dart';

/// Pure-Dart, isolate-backed implementation of [DuplicateService].
class LocalDuplicateService implements DuplicateService {
  /// Creates a [LocalDuplicateService].
  LocalDuplicateService({
    required this.safeTrashService,
    this.settingsService,
    this.protectedLocationsRepository,
    this.unifiedIndexRepository,
    this.indexScanCoordinator,
    this.lazyAnalysisService,
  });

  /// Safe Trash service used for recoverable duplicate removal and undo.
  final SafeTrashService safeTrashService;

  /// Optional settings service used to resolve the configured scan root.
  final SettingsService? settingsService;

  /// Optional repository of user-protected locations.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Shared V3 unified index repository.
  final UnifiedIndexRepository? unifiedIndexRepository;

  /// Optional V3 scan coordinator used to populate the shared index if empty.
  final IndexScanCoordinator? indexScanCoordinator;

  /// Optional V3 lazy analysis service for revalidated fingerprint reuse (CON-02).
  final LazyAnalysisService? lazyAnalysisService;

  static const Set<String> _imageExtensions = <String>{
    '.png',
    '.jpg',
    '.jpeg',
    '.webp',
    '.bmp',
    '.gif',
    '.heic',
    '.tif',
    '.tiff',
  };

  @override
  Future<DuplicateScanResult> scanDuplicates({
    String? rootPath,
    int similarityPercent = 92,
  }) async {
    final resolvedRoot = await _resolveRootPath(rootPath);
    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
    );
    if (unifiedIndexRepository != null) {
      return _scanFromUnifiedIndex(
        rootPath: resolvedRoot,
        similarityPercent: similarityPercent,
        checker: checker,
      );
    }
    return _scanWithEnumerator(
      rootPath: resolvedRoot,
      similarityPercent: similarityPercent,
      checker: checker,
    );
  }

  @override
  List<DuplicateGroup> regroupSimilarPhotos({
    required List<PhotoFingerprint> photoFingerprints,
    required Set<String> excludedExactPaths,
    required int similarityPercent,
  }) {
    return _clusterSimilarPhotos(
      photoFingerprints: photoFingerprints,
      excludedExactPaths: excludedExactPaths,
      similarityPercent: similarityPercent,
    );
  }

  @override
  Future<Uint8List?> loadThumbnail(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        return null;
      }
      final stat = await file.stat();
      // Guard against huge raw files freezing memory when loading previews.
      if (stat.size <= 0 || stat.size > 25 * 1024 * 1024) {
        return null;
      }
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> showInFolder(String filePath) async {
    try {
      final parent = File(filePath).parent.path;
      final result = await Process.run('xdg-open', <String>['--', parent]);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<CleanupExecutionResult> moveToSafeTrash(List<String> paths) async {
    final movedEntries = <TrashIndexEntry>[];
    final failures = <CleanupFailure>[];
    var recoveredBytes = 0;
    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
    );

    for (final path in paths) {
      final protectedMatch = checker.check(
        path,
      );
      if (protectedMatch != null) {
        failures.add(
          CleanupFailure(path: path, reason: protectedMatch.reason),
        );
        continue;
      }
      try {
        final entry = await safeTrashService.moveToHolding(path);
        movedEntries.add(entry);
        recoveredBytes += entry.sizeBytes;
      } catch (error) {
        failures.add(CleanupFailure(path: path, reason: error.toString()));
      }
    }

    return CleanupExecutionResult(
      isDryRun: false,
      recoveredBytes: recoveredBytes,
      cleanedItemCount: movedEntries.length,
      movedEntries: movedEntries,
      failures: failures,
      completedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<CleanupUndoResult> undoSafeTrash(CleanupExecutionResult result) async {
    var restoredCount = 0;
    var restoredBytes = 0;
    final failures = <CleanupFailure>[];

    for (final entry in result.movedEntries.reversed) {
      try {
        final restoreResult = await safeTrashService.restore(entry);
        restoredCount++;
        restoredBytes += restoreResult.entry.sizeBytes;
      } catch (error) {
        failures.add(
          CleanupFailure(path: entry.originalPath, reason: error.toString()),
        );
      }
    }

    return CleanupUndoResult(
      restoredCount: restoredCount,
      restoredBytes: restoredBytes,
      failures: failures,
    );
  }

  Future<String> _resolveRootPath(String? explicitRoot) async {
    if (explicitRoot != null && explicitRoot.trim().isNotEmpty) {
      return explicitRoot.trim();
    }
    final configured = await settingsService?.getString('dashboard_last_root');
    if (configured != null && configured.trim().isNotEmpty) {
      return configured.trim();
    }
    return Platform.environment['HOME'] ?? Directory.current.path;
  }

  Future<DuplicateScanResult> _scanFromUnifiedIndex({
    required String rootPath,
    required int similarityPercent,
    required ProtectedLocationChecker checker,
  }) async {
    final stopwatch = Stopwatch()..start();
    final repo = unifiedIndexRepository!;
    var rootEntry = await repo.getByPath(rootPath);
    if (rootEntry == null && indexScanCoordinator != null) {
      await indexScanCoordinator!
          .openRoot(
            IndexScanCoordinatorRequest(
              rootPath: rootPath,
              protectedPaths: checker.userProtectedPaths,
            ),
          )
          .drain<void>();
      rootEntry = await repo.getByPath(rootPath);
    }

    if (rootEntry == null) {
      stopwatch.stop();
      return DuplicateScanResult(
        rootPath: rootPath,
        scannedFilesCount: 0,
        scannedPhotosCount: 0,
        exactGroups: const <DuplicateGroup>[],
        similarPhotoGroups: const <DuplicateGroup>[],
        photoFingerprints: const <PhotoFingerprint>[],
        excludedExactPaths: const <String>{},
        similarityPercent: similarityPercent,
        scanDuration: stopwatch.elapsed,
        scannedAt: DateTime.now().toUtc(),
      );
    }

    final candidates = <_RawFileEntry>[];
    final imageCandidates = <_RawFileEntry>[];
    final indexEntriesByPath = <String, IndexEntry>{};

    IndexKeysetCursor? cursor;
    while (true) {
      final page = await repo.queryEntriesKeyset(
        IndexEntryQuery(
          volumeId: rootEntry.volumeId,
          entryKind: IndexEntryKind.file,
          minLogicalSizeBytes: 1,
        ),
        after: cursor,
        limit: 2000,
      );
      if (page.items.isEmpty) {
        break;
      }
      for (final item in page.items) {
        if ((item.path != rootPath && !item.path.startsWith('$rootPath/')) ||
            _shouldSkipPath(item.path) ||
            checker.isProtected(item.path)) {
          continue;
        }
        final raw = _RawFileEntry(
          path: item.path,
          name: item.name,
          folderPath: _parentPathOf(item.path),
          sizeBytes: item.logicalSizeBytes,
          modifiedAt: DateTime.fromMillisecondsSinceEpoch(
            item.modifiedAt,
            isUtc: true,
          ),
          isImage: _isImageFile(item.path),
        );
        candidates.add(raw);
        indexEntriesByPath[item.path] = item;
        if (raw.isImage) {
          imageCandidates.add(raw);
        }
      }
      if (!page.hasMore || page.nextCursor == null) {
        break;
      }
      cursor = page.nextCursor;
    }

    final exactGroups = lazyAnalysisService != null
        ? await _findExactDuplicatesLazy(
            candidates: candidates,
            indexEntriesByPath: indexEntriesByPath,
            analysisService: lazyAnalysisService!,
          )
        : await Isolate.run(() => _findExactDuplicatesSync(candidates));

    final excludedExactPaths = <String>{};
    for (final group in exactGroups) {
      for (final item in group.items) {
        if (item.path != group.suggestedKeepPath) {
          excludedExactPaths.add(item.path);
        }
      }
    }

    final filteredImages = imageCandidates
        .where((img) => !excludedExactPaths.contains(img.path))
        .toList(growable: false);

    final photoFingerprints = await Isolate.run(() async {
      final fps = <PhotoFingerprint>[];
      for (final img in filteredImages) {
        final decoded = await PerceptualHasher.hashFile(img.path);
        if (decoded == null) {
          continue;
        }
        fps.add(
          PhotoFingerprint(
            path: img.path,
            name: img.name,
            folderPath: img.folderPath,
            sizeBytes: img.sizeBytes,
            modifiedAt: img.modifiedAt,
            width: decoded.width,
            height: decoded.height,
            dHash: decoded.dHash,
            dHashVertical: decoded.dHashVertical,
            colorSignature: decoded.colorSignature,
          ),
        );
      }
      return fps;
    });

    final similarGroups = _clusterSimilarPhotos(
      photoFingerprints: photoFingerprints,
      excludedExactPaths: excludedExactPaths,
      similarityPercent: similarityPercent,
    );

    stopwatch.stop();
    return DuplicateScanResult(
      rootPath: rootPath,
      scannedFilesCount: candidates.length,
      scannedPhotosCount: photoFingerprints.length,
      exactGroups: exactGroups,
      similarPhotoGroups: similarGroups,
      photoFingerprints: photoFingerprints,
      excludedExactPaths: excludedExactPaths,
      similarityPercent: similarityPercent,
      scanDuration: stopwatch.elapsed,
      scannedAt: DateTime.now().toUtc(),
    );
  }

  static Future<List<DuplicateGroup>> _findExactDuplicatesLazy({
    required List<_RawFileEntry> candidates,
    required Map<String, IndexEntry> indexEntriesByPath,
    required LazyAnalysisService analysisService,
  }) async {
    final bySize = <int, List<_RawFileEntry>>{};
    for (final file in candidates) {
      (bySize[file.sizeBytes] ??= <_RawFileEntry>[]).add(file);
    }

    final byPartial = <String, List<_RawFileEntry>>{};
    for (final entry in bySize.entries) {
      if (entry.value.length < 2) {
        continue;
      }
      for (final file in entry.value) {
        final indexEntry = indexEntriesByPath[file.path];
        if (indexEntry == null) {
          continue;
        }
        try {
          final res = await analysisService.analyzeEntry(
            indexEntry,
          );
          final partial = res.analysis.partialHash;
          if (partial == null) {
            continue;
          }
          final key = '${file.sizeBytes}:$partial';
          (byPartial[key] ??= <_RawFileEntry>[]).add(file);
        } catch (_) {
          // Skip files modified mid-read or unreadable.
        }
      }
    }

    final bySha = <String, List<_RawFileEntry>>{};
    for (final bucket in byPartial.values) {
      if (bucket.length < 2) {
        continue;
      }
      for (final file in bucket) {
        final indexEntry = indexEntriesByPath[file.path];
        if (indexEntry == null) {
          continue;
        }
        try {
          final res = await analysisService.analyzeEntry(
            indexEntry,
            kinds: const <LazyAnalysisKind>{LazyAnalysisKind.sha256},
          );
          final sha = res.analysis.sha256;
          if (sha == null) {
            continue;
          }
          final key = '${file.sizeBytes}:$sha';
          (bySha[key] ??= <_RawFileEntry>[]).add(file);
        } catch (_) {
          // Skip files modified mid-read or unreadable.
        }
      }
    }

    final groups = <DuplicateGroup>[];
    var groupCounter = 0;
    for (final cluster in bySha.values) {
      if (cluster.length < 2) {
        continue;
      }
      final scored = _rankCopies(
        cluster
            .map(
              (f) => DuplicateItem(
                path: f.path,
                name: f.name,
                folderPath: f.folderPath,
                sizeBytes: f.sizeBytes,
                modifiedAt: f.modifiedAt,
                isImage: f.isImage,
                isEditedHint: f.isImage && _isEditedPhotoPath(f.path),
              ),
            )
            .toList(),
      );
      groups.add(
        DuplicateGroup(
          id: 'exact_${++groupCounter}',
          kind: DuplicateKind.exact,
          items: scored,
          suggestedKeepPath: scored.first.path,
          similarityPercent: 100,
          keepExplanation: scored.first.keepReason,
        ),
      );
    }

    groups.sort(
      (a, b) => b.defaultReclaimableBytes.compareTo(a.defaultReclaimableBytes),
    );
    return groups;
  }

  static String _parentPathOf(String path) {
    final idx = path.lastIndexOf('/');
    if (idx <= 0) {
      return '/';
    }
    return path.substring(0, idx);
  }

  Future<DuplicateScanResult> _scanWithEnumerator({
    required String rootPath,
    required int similarityPercent,
    required ProtectedLocationChecker checker,
  }) async {
    final stopwatch = Stopwatch()..start();
    if (!Directory(rootPath).existsSync()) {
      stopwatch.stop();
      return DuplicateScanResult(
        rootPath: rootPath,
        scannedFilesCount: 0,
        scannedPhotosCount: 0,
        exactGroups: const <DuplicateGroup>[],
        similarPhotoGroups: const <DuplicateGroup>[],
        photoFingerprints: const <PhotoFingerprint>[],
        excludedExactPaths: const <String>{},
        similarityPercent: similarityPercent,
        scanDuration: stopwatch.elapsed,
        scannedAt: DateTime.now().toUtc(),
      );
    }

    final candidates = <_RawFileEntry>[];
    final imageCandidates = <_RawFileEntry>[];
    final session = const ParallelDirectoryEnumerator().enumerate(
      EnumerationRequest(
        rootPath: rootPath,
        protectedPaths: checker.userProtectedPaths,
      ),
    );
    await for (final batch in session.batches) {
      for (final entry in batch.entries) {
        if (entry.kind != EnumeratedEntryKind.file ||
            entry.logicalSizeBytes <= 0 ||
            _shouldSkipPath(entry.path) ||
            checker.isProtected(entry.path)) {
          continue;
        }
        final raw = _RawFileEntry(
          path: entry.path,
          name: entry.name,
          folderPath: _parentPathOf(entry.path),
          sizeBytes: entry.logicalSizeBytes,
          modifiedAt: DateTime.fromMillisecondsSinceEpoch(
            entry.modifiedAtMs,
            isUtc: true,
          ),
          isImage: _isImageFile(entry.path),
        );
        candidates.add(raw);
        if (raw.isImage) {
          imageCandidates.add(raw);
        }
      }
    }
    await session.result;

    final exactGroups = await Isolate.run(
      () => _findExactDuplicatesSync(candidates),
    );
    final excludedExactPaths = <String>{};
    for (final group in exactGroups) {
      for (final item in group.items) {
        if (item.path != group.suggestedKeepPath) {
          excludedExactPaths.add(item.path);
        }
      }
    }

    final filteredImages = imageCandidates
        .where((img) => !excludedExactPaths.contains(img.path))
        .toList(growable: false);
    final photoFingerprints = await Isolate.run(() async {
      final fps = <PhotoFingerprint>[];
      for (final img in filteredImages) {
        final decoded = await PerceptualHasher.hashFile(img.path);
        if (decoded == null) {
          continue;
        }
        fps.add(
          PhotoFingerprint(
            path: img.path,
            name: img.name,
            folderPath: img.folderPath,
            sizeBytes: img.sizeBytes,
            modifiedAt: img.modifiedAt,
            width: decoded.width,
            height: decoded.height,
            dHash: decoded.dHash,
            dHashVertical: decoded.dHashVertical,
            colorSignature: decoded.colorSignature,
          ),
        );
      }
      return fps;
    });

    final similarGroups = _clusterSimilarPhotos(
      photoFingerprints: photoFingerprints,
      excludedExactPaths: excludedExactPaths,
      similarityPercent: similarityPercent,
    );

    stopwatch.stop();
    return DuplicateScanResult(
      rootPath: rootPath,
      scannedFilesCount: candidates.length,
      scannedPhotosCount: photoFingerprints.length,
      exactGroups: exactGroups,
      similarPhotoGroups: similarGroups,
      photoFingerprints: photoFingerprints,
      excludedExactPaths: excludedExactPaths,
      similarityPercent: similarityPercent,
      scanDuration: stopwatch.elapsed,
      scannedAt: DateTime.now().toUtc(),
    );
  }

  /// Stage 1: 1) Group by size, 2) Fast partial fingerprint, 3) Full byte confirm.
  static List<DuplicateGroup> _findExactDuplicatesSync(
    List<_RawFileEntry> files,
  ) {
    final bySize = <int, List<_RawFileEntry>>{};
    for (final file in files) {
      (bySize[file.sizeBytes] ??= <_RawFileEntry>[]).add(file);
    }

    const sliceSize = 8192;
    final sliceBuffer = Uint8List(sliceSize);
    final byFingerprint = <String, List<_RawFileEntry>>{};
    for (final entry in bySize.entries) {
      if (entry.value.length < 2) {
        continue;
      }
      for (final file in entry.value) {
        final fp = _fastContentFingerprintSync(
          file.path,
          file.sizeBytes,
          sliceBuffer,
        );
        if (fp == null) {
          continue;
        }
        final key = '${file.sizeBytes}:$fp';
        (byFingerprint[key] ??= <_RawFileEntry>[]).add(file);
      }
    }

    final groups = <DuplicateGroup>[];
    var groupIndex = 0;
    final bufA = Uint8List(65536);
    final bufB = Uint8List(65536);

    for (final bucket in byFingerprint.values) {
      if (bucket.length < 2) {
        continue;
      }

      // Step 3: Confirm byte-for-byte equality within the fingerprint bucket.
      final confirmedClusters = <List<_RawFileEntry>>[];
      for (final candidate in bucket) {
        var matchedCluster = false;
        for (final cluster in confirmedClusters) {
          if (_filesAreByteIdenticalSync(
            cluster.first.path,
            candidate.path,
            bufA,
            bufB,
          )) {
            cluster.add(candidate);
            matchedCluster = true;
            break;
          }
        }
        if (!matchedCluster) {
          confirmedClusters.add(<_RawFileEntry>[candidate]);
        }
      }

      for (final cluster in confirmedClusters) {
        if (cluster.length < 2) {
          continue;
        }
        groupIndex++;
        final scored = _rankCopies(
          cluster
              .map(
                (f) => DuplicateItem(
                  path: f.path,
                  name: f.name,
                  folderPath: f.folderPath,
                  sizeBytes: f.sizeBytes,
                  modifiedAt: f.modifiedAt,
                  isImage: f.isImage,
                  isEditedHint: f.isImage && _isEditedPhotoPath(f.path),
                ),
              )
              .toList(),
        );
        groups.add(
          DuplicateGroup(
            id: 'exact_$groupIndex',
            kind: DuplicateKind.exact,
            items: scored,
            suggestedKeepPath: scored.first.path,
            similarityPercent: 100,
            keepExplanation: scored.first.keepReason,
          ),
        );
      }
    }

    groups.sort(
      (a, b) => b.defaultReclaimableBytes.compareTo(a.defaultReclaimableBytes),
    );
    return groups;
  }

  /// Fast 64-bit FNV-1a fingerprint over head (8KB), middle (8KB), and tail (8KB).
  static int? _fastContentFingerprintSync(
    String path,
    int sizeBytes,
    Uint8List buffer,
  ) {
    final sliceSize = buffer.length;
    RandomAccessFile? raf;
    try {
      final opened = File(path).openSync();
      raf = opened;
      var hash = 0xcbf29ce484222325;

      void mixSlice(int offset, int length) {
        opened.setPositionSync(offset);
        final read = opened.readIntoSync(buffer, 0, length);
        for (var i = 0; i < read; i++) {
          hash ^= buffer[i];
          hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
        }
      }

      if (sizeBytes <= sliceSize * 3) {
        if (sizeBytes <= sliceSize) {
          mixSlice(0, sizeBytes);
        } else {
          var offset = 0;
          while (offset < sizeBytes) {
            final toRead = (sizeBytes - offset) > sliceSize
                ? sliceSize
                : (sizeBytes - offset);
            mixSlice(offset, toRead);
            offset += toRead;
          }
        }
      } else {
        mixSlice(0, sliceSize);
        mixSlice((sizeBytes - sliceSize) ~/ 2, sliceSize);
        mixSlice(sizeBytes - sliceSize, sliceSize);
      }
      return hash;
    } catch (_) {
      return null;
    } finally {
      raf?.closeSync();
    }
  }

  /// Full chunked byte-for-byte confirmation to guarantee zero false positives.
  static bool _filesAreByteIdenticalSync(
    String pathA,
    String pathB,
    Uint8List bufA,
    Uint8List bufB,
  ) {
    RandomAccessFile? rafA;
    RandomAccessFile? rafB;
    try {
      rafA = File(pathA).openSync();
      rafB = File(pathB).openSync();
      final lenA = rafA.lengthSync();
      final lenB = rafB.lengthSync();
      if (lenA != lenB) {
        return false;
      }

      while (true) {
        final readA = rafA.readIntoSync(bufA);
        final readB = rafB.readIntoSync(bufB);
        if (readA != readB) {
          return false;
        }
        if (readA == 0) {
          return true;
        }
        for (var i = 0; i < readA; i++) {
          if (bufA[i] != bufB[i]) {
            return false;
          }
        }
      }
    } catch (_) {
      return false;
    } finally {
      rafA?.closeSync();
      rafB?.closeSync();
    }
  }

  static List<DuplicateGroup> _clusterSimilarPhotos({
    required List<PhotoFingerprint> photoFingerprints,
    required Set<String> excludedExactPaths,
    required int similarityPercent,
  }) {
    final activePhotos = photoFingerprints
        .where((p) => !excludedExactPaths.contains(p.path))
        .toList();
    if (activePhotos.length < 2) {
      return const <DuplicateGroup>[];
    }

    // Sort highest quality -> best location -> oldest date so anchors are
    // naturally the best copies.
    activePhotos.sort((a, b) {
      final px = b.pixelCount.compareTo(a.pixelCount);
      if (px != 0) return px;
      final sz = b.sizeBytes.compareTo(a.sizeBytes);
      if (sz != 0) return sz;
      final loc = _locationScore(b.path).compareTo(_locationScore(a.path));
      if (loc != 0) return loc;
      return a.modifiedAt.compareTo(b.modifiedAt);
    });

    final assigned = List<bool>.filled(activePhotos.length, false);
    final groups = <DuplicateGroup>[];
    var groupIndex = 0;

    for (var i = 0; i < activePhotos.length; i++) {
      if (assigned[i]) {
        continue;
      }
      final anchor = activePhotos[i];
      final members = <_SimilarMember>[
        _SimilarMember(photo: anchor, similarity: 100),
      ];

      for (var j = i + 1; j < activePhotos.length; j++) {
        if (assigned[j]) {
          continue;
        }
        final candidate = activePhotos[j];
        final similarity = PerceptualHasher.combinedSimilarity(
          dHashA: anchor.dHash,
          dHashVA: anchor.dHashVertical,
          colorA: anchor.colorSignature,
          dHashB: candidate.dHash,
          dHashVB: candidate.dHashVertical,
          colorB: candidate.colorSignature,
        );
        if (similarity >= similarityPercent) {
          assigned[j] = true;
          members.add(
            _SimilarMember(
              photo: candidate,
              similarity: similarity,
            ),
          );
        }
      }

      if (members.length < 2) {
        continue;
      }
      assigned[i] = true;
      groupIndex++;

      final ranked = _rankCopies(
        members
            .map(
              (m) => DuplicateItem(
                path: m.photo.path,
                name: m.photo.name,
                folderPath: m.photo.folderPath,
                sizeBytes: m.photo.sizeBytes,
                modifiedAt: m.photo.modifiedAt,
                isImage: true,
                width: m.photo.width,
                height: m.photo.height,
                similarityToAnchor: m.similarity,
                isEditedHint: _isEditedPhotoPath(m.photo.path),
              ),
            )
            .toList(),
        kind: DuplicateKind.similarPhoto,
      );

      final minSim = ranked
          .map((e) => e.similarityToAnchor)
          .reduce((a, b) => a < b ? a : b);

      groups.add(
        DuplicateGroup(
          id: 'similar_$groupIndex',
          kind: DuplicateKind.similarPhoto,
          items: ranked,
          suggestedKeepPath: ranked.first.path,
          similarityPercent: minSim,
          keepExplanation: ranked.first.keepReason,
        ),
      );
    }

    groups.sort(
      (a, b) => b.defaultReclaimableBytes.compareTo(a.defaultReclaimableBytes),
    );
    return groups;
  }

  /// Ranks copies by: 1) highest quality, 2) best location, 3) oldest date.
  ///
  /// Never penalizes edited photos relative to originals.
  static List<DuplicateItem> _rankCopies(
    List<DuplicateItem> items, {
    DuplicateKind kind = DuplicateKind.exact,
  }) {
    final sorted = List<DuplicateItem>.from(items);
    sorted.sort((a, b) {
      final px = b.pixelCount.compareTo(a.pixelCount);
      if (px != 0) return px;
      final sz = b.sizeBytes.compareTo(a.sizeBytes);
      if (sz != 0) return sz;
      final loc = _locationScore(b.path).compareTo(_locationScore(a.path));
      if (loc != 0) return loc;
      final date = a.modifiedAt.compareTo(b.modifiedAt);
      if (date != 0) return date;
      return a.path.compareTo(b.path);
    });

    final best = sorted.first;
    final hasEdited = sorted.any((item) => item.isEditedHint);
    final reasons = <String>[];
    if (best.pixelCount > 0 &&
        sorted.skip(1).any((other) => best.pixelCount > other.pixelCount)) {
      reasons.add('Highest quality (${best.resolutionLabel})');
    } else if (sorted.skip(1).any((other) => best.sizeBytes > other.sizeBytes)) {
      reasons.add('Largest file size');
    }
    final bestLoc = _locationScore(best.path);
    if (sorted.skip(1).any((other) => bestLoc > _locationScore(other.path))) {
      reasons.add('Stored in a better folder');
    }
    if (sorted.skip(1).any(
      (other) => best.modifiedAt.isBefore(other.modifiedAt),
    )) {
      reasons.add('Oldest date');
    }
    if (kind == DuplicateKind.similarPhoto && hasEdited) {
      reasons.add('Edited version present — compare both before deciding');
    }

    final keepReason = reasons.isEmpty
        ? (kind == DuplicateKind.exact
              ? 'Identical files — either copy is fine to keep'
              : 'Similar quality — compare side by side')
        : reasons.join(' • ');

    return <DuplicateItem>[
      DuplicateItem(
        path: best.path,
        name: best.name,
        folderPath: best.folderPath,
        sizeBytes: best.sizeBytes,
        modifiedAt: best.modifiedAt,
        isImage: best.isImage,
        width: best.width,
        height: best.height,
        similarityToAnchor: best.similarityToAnchor,
        keepReason: keepReason,
        isEditedHint: best.isEditedHint,
      ),
      ...sorted.skip(1),
    ];
  }

  static bool _isEditedPhotoPath(String path) {
    final lower = path.toLowerCase();
    final fileName = _baseName(lower);
    if (lower.contains('/edited/') ||
        lower.contains('/lightroom/') ||
        lower.contains('/darktable/') ||
        lower.contains('/gimp/')) {
      return true;
    }
    return RegExp(
      r'([_\-. ]edit(ed)?|crop(ped)?|filter(ed)?|retouch(ed)?|enhanced?)(\.[^.]+)?$',
    ).hasMatch(fileName);
  }

  static int _locationScore(String path) {
    final lower = path.toLowerCase();
    var score = 0;

    if (RegExp(r'/pictures/(19|20)\d{2}/').hasMatch(lower)) {
      score += 30;
    } else if (lower.contains('/pictures/') &&
        !lower.contains('/cameraroll/') &&
        !lower.contains('/screenshots/')) {
      score += 20;
    } else if (lower.contains('/documents/') ||
        lower.contains('/music/') ||
        lower.contains('/videos/')) {
      score += 18;
    } else if (lower.contains('/cameraroll/')) {
      score += 5;
    }

    if (lower.contains('/downloads/')) {
      score -= 15;
    }
    if (lower.contains('/screenshots/')) {
      score -= 10;
    }
    if (lower.contains('/tmp/') ||
        lower.contains('/temp/') ||
        lower.contains('/cache/')) {
      score -= 20;
    }

    final fileName = _baseName(lower);
    if (fileName.contains('copy') ||
        fileName.contains('resized') ||
        fileName.contains(' (1)') ||
        fileName.contains(' (2)') ||
        fileName.contains('_dup')) {
      score -= 12;
    }

    return score;
  }

  static bool _shouldSkipPath(String path) {
    return path.contains('/.local/share/storage_keeper/trash_holding') ||
        path.contains('/.local/share/Trash/') ||
        path.contains('/.git/') ||
        path.contains('/node_modules/');
  }

  static bool _isImageFile(String path) {
    final lower = path.toLowerCase();
    final dot = lower.lastIndexOf('.');
    if (dot < 0) return false;
    return _imageExtensions.contains(lower.substring(dot));
  }

  static String _baseName(String path) {
    final idx = path.lastIndexOf('/');
    return idx >= 0 ? path.substring(idx + 1) : path;
  }
}

class _RawFileEntry {
  const _RawFileEntry({
    required this.path,
    required this.name,
    required this.folderPath,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.isImage,
  });

  final String path;
  final String name;
  final String folderPath;
  final int sizeBytes;
  final DateTime modifiedAt;
  final bool isImage;
}

class _SimilarMember {
  const _SimilarMember({required this.photo, required this.similarity});

  final PhotoFingerprint photo;
  final int similarity;
}
