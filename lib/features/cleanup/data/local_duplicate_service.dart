import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/favourite_folders_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/scanner/enumeration_models.dart';
import 'package:storage_keeper/core/scanner/index_scan_coordinator.dart';
import 'package:storage_keeper/core/scanner/lazy_analysis_service.dart';
import 'package:storage_keeper/core/scanner/parallel_directory_enumerator.dart';
import 'package:storage_keeper/core/scanner/posix_lstat.dart';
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
    this.favouriteFoldersRepository,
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

  /// Optional repository of user-preferred favourite folders (`DUP-06`).
  final FavouriteFoldersRepository? favouriteFoldersRepository;

  /// Shared V3 unified index repository.
  final UnifiedIndexRepository? unifiedIndexRepository;

  /// Optional V3 scan coordinator used to populate the shared index if empty.
  final IndexScanCoordinator? indexScanCoordinator;

  /// Optional V3 lazy analysis service for revalidated fingerprint reuse (CON-02).
  final LazyAnalysisService? lazyAnalysisService;

  final PosixLstat _lstat = PosixLstat();
  final Map<String, _ScannedCandidateRecord> _lastScanRecords =
      <String, _ScannedCandidateRecord>{};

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
    final preferredPrefixes = await _loadPreferredPrefixes();
    if (unifiedIndexRepository != null) {
      return _scanFromUnifiedIndex(
        rootPath: resolvedRoot,
        similarityPercent: similarityPercent,
        checker: checker,
        preferredPrefixes: preferredPrefixes,
      );
    }
    return _scanWithEnumerator(
      rootPath: resolvedRoot,
      similarityPercent: similarityPercent,
      checker: checker,
      preferredPrefixes: preferredPrefixes,
    );
  }

  Future<Set<String>> _loadPreferredPrefixes() async {
    final repo = favouriteFoldersRepository;
    if (repo == null) {
      return const <String>{};
    }
    try {
      final favourites = await repo.getAll();
      return favourites
          .map((f) => ProtectedLocationChecker.normalizePath(f.path))
          .where((p) => p.isNotEmpty)
          .toSet();
    } catch (_) {
      return const <String>{};
    }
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
    final removalSet = paths.toSet();

    for (final path in paths) {
      final protectedMatch = checker.check(path);
      if (protectedMatch != null) {
        failures.add(
          CleanupFailure(path: path, reason: protectedMatch.reason),
        );
        continue;
      }

      final revalidationError = _revalidateBeforeRemoval(
        path: path,
        removalSet: removalSet,
      );
      if (revalidationError != null) {
        failures.add(CleanupFailure(path: path, reason: revalidationError));
        continue;
      }

      try {
        final entry = await safeTrashService.moveToHolding(path);
        movedEntries.add(entry);
        recoveredBytes += entry.sizeBytes;
        _lastScanRecords.remove(path);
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

  String? _revalidateBeforeRemoval({
    required String path,
    required Set<String> removalSet,
  }) {
    final record = _lastScanRecords[path];
    if (record == null) {
      return null;
    }

    if (!_matchesRecordedIdentity(path, record)) {
      return 'File changed on disk since duplicate scan; rescan before removing.';
    }

    if (record.kind == DuplicateKind.exact) {
      if (record.sha256 != null) {
        final currentSha = DefaultLazyAnalysisService.computeSha256Sync(path);
        if (currentSha != record.sha256) {
          return 'File content changed since exact duplicate verification; rescan before removing.';
        }
      }

      final survivingPeers = record.exactGroupPeers
          .where((peer) => peer != path && !removalSet.contains(peer))
          .toList(growable: false);
      if (survivingPeers.isNotEmpty) {
        var hasIntactPeer = false;
        for (final peer in survivingPeers) {
          final peerRecord = _lastScanRecords[peer];
          if (peerRecord != null && _matchesRecordedIdentity(peer, peerRecord)) {
            if (peerRecord.sha256 != null) {
              final peerSha = DefaultLazyAnalysisService.computeSha256Sync(peer);
              if (peerSha == peerRecord.sha256) {
                hasIntactPeer = true;
                break;
              }
            } else if (_filesAreByteIdenticalSync(
              path,
              peer,
              Uint8List(65536),
              Uint8List(65536),
            )) {
              hasIntactPeer = true;
              break;
            }
          }
        }
        if (!hasIntactPeer) {
          return 'Kept copy changed or is no longer available; rescan before removing.';
        }
      }
    }

    return null;
  }

  bool _matchesRecordedIdentity(String path, _ScannedCandidateRecord record) {
    final stat = _lstat.lstat(path);
    if (stat != null) {
      if (stat.kind != EnumeratedEntryKind.file) {
        return false;
      }
      if (stat.logicalSizeBytes != record.sizeBytes ||
          stat.modifiedAtMs != record.modifiedAtMs) {
        return false;
      }
      if (record.inode != null &&
          record.inode != 0 &&
          stat.inode != 0 &&
          stat.inode != record.inode) {
        return false;
      }
      return true;
    }

    try {
      final fStat = FileStat.statSync(path);
      if (fStat.type != FileSystemEntityType.file) {
        return false;
      }
      return fStat.size == record.sizeBytes &&
          fStat.modified.millisecondsSinceEpoch == record.modifiedAtMs;
    } on FileSystemException {
      return false;
    }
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
    required Set<String> preferredPrefixes,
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
    final locationInfoByPath = <String, _CopyLocationInfo>{};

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
            _shouldSkipPath(item.path)) {
          continue;
        }
        final protection = _evaluateProtection(item.path, checker);
        if (protection.skip) {
          continue;
        }
        final isPreferred = _isPreferredLocationPath(
          item.path,
          preferredPrefixes,
        );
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
          isPreferredLocation: isPreferred,
          isProtectedCopy: protection.isProtectedCopy,
          protectionReason: protection.reason,
        );
        candidates.add(raw);
        indexEntriesByPath[item.path] = item;
        locationInfoByPath[item.path] = _CopyLocationInfo(
          isPreferredLocation: isPreferred,
          isProtectedCopy: protection.isProtectedCopy,
          protectionReason: protection.reason,
        );
        if (raw.isImage) {
          imageCandidates.add(raw);
        }
      }
      if (!page.hasMore || page.nextCursor == null) {
        break;
      }
      cursor = page.nextCursor;
    }

    final sha256ByPath = <String, String>{};
    final exactGroups = lazyAnalysisService != null
        ? await _findExactDuplicatesLazy(
            candidates: candidates,
            indexEntriesByPath: indexEntriesByPath,
            analysisService: lazyAnalysisService!,
            preferredPrefixes: preferredPrefixes,
            sha256ByPathOut: sha256ByPath,
          )
        : await Isolate.run(
            () => _findExactDuplicatesSync(
              candidates,
              preferredPrefixes: preferredPrefixes,
            ),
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

    final photoFingerprints = await _computePhotoFingerprints(
      filteredImages: filteredImages,
      indexEntriesByPath: indexEntriesByPath,
    );

    final similarGroups = _clusterSimilarPhotos(
      photoFingerprints: photoFingerprints,
      excludedExactPaths: excludedExactPaths,
      similarityPercent: similarityPercent,
      preferredPrefixes: preferredPrefixes,
      locationInfoByPath: locationInfoByPath,
    );

    _recordScanCandidates(
      exactGroups: exactGroups,
      similarGroups: similarGroups,
      sha256ByPath: sha256ByPath,
      indexEntriesByPath: indexEntriesByPath,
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

  Future<List<PhotoFingerprint>> _computePhotoFingerprints({
    required List<_RawFileEntry> filteredImages,
    required Map<String, IndexEntry> indexEntriesByPath,
  }) async {
    final fps = <PhotoFingerprint>[];
    final uncached = <_RawFileEntry>[];

    final analysisService = lazyAnalysisService;
    if (analysisService != null) {
      for (final img in filteredImages) {
        final indexEntry = indexEntriesByPath[img.path];
        if (indexEntry == null) {
          uncached.add(img);
          continue;
        }
        try {
          final res = await analysisService.analyzeEntry(
            indexEntry,
            kinds: const <LazyAnalysisKind>{
              LazyAnalysisKind.perceptualHash,
              LazyAnalysisKind.mediaMetadata,
            },
          );
          final encoded = res.analysis.perceptualHash;
          final width = res.analysis.mediaWidth ?? 0;
          final height = res.analysis.mediaHeight ?? 0;
          final decoded = encoded != null
              ? PerceptualHasher.tryDecodeFingerprint(
                  encoded,
                  width: width,
                  height: height,
                )
              : null;
          if (decoded != null && decoded.width > 0 && decoded.height > 0) {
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
                rotatedDHashes: decoded.rotatedDHashes,
                rotatedDHashVerticals: decoded.rotatedDHashVerticals,
              ),
            );
            continue;
          }
        } catch (_) {
          // Fall through to isolate decoding if file changed or is unreadable.
        }
        uncached.add(img);
      }
    } else {
      uncached.addAll(filteredImages);
    }

    if (uncached.isNotEmpty) {
      final decodedList = await Isolate.run(() async {
        final results = <PhotoFingerprint>[];
        for (final img in uncached) {
          final decoded = await PerceptualHasher.hashFile(img.path);
          if (decoded == null) {
            continue;
          }
          results.add(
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
              rotatedDHashes: decoded.rotatedDHashes,
              rotatedDHashVerticals: decoded.rotatedDHashVerticals,
            ),
          );
        }
        return results;
      });
      fps.addAll(decodedList);
    }

    return fps;
  }

  void _recordScanCandidates({
    required List<DuplicateGroup> exactGroups,
    required List<DuplicateGroup> similarGroups,
    required Map<String, String> sha256ByPath,
    required Map<String, IndexEntry> indexEntriesByPath,
  }) {
    _lastScanRecords.clear();
    for (final group in exactGroups) {
      final peers = group.items.map((item) => item.path).toSet();
      for (final item in group.items) {
        final stat = _lstat.lstat(item.path);
        _lastScanRecords[item.path] = _ScannedCandidateRecord(
          path: item.path,
          kind: DuplicateKind.exact,
          sizeBytes: stat?.logicalSizeBytes ?? item.sizeBytes,
          modifiedAtMs:
              stat?.modifiedAtMs ?? item.modifiedAt.millisecondsSinceEpoch,
          inode: stat?.inode ?? indexEntriesByPath[item.path]?.inode,
          sha256: sha256ByPath[item.path],
          exactGroupPeers: peers,
        );
      }
    }
    for (final group in similarGroups) {
      for (final item in group.items) {
        if (_lastScanRecords.containsKey(item.path)) {
          continue;
        }
        final stat = _lstat.lstat(item.path);
        _lastScanRecords[item.path] = _ScannedCandidateRecord(
          path: item.path,
          kind: DuplicateKind.similarPhoto,
          sizeBytes: stat?.logicalSizeBytes ?? item.sizeBytes,
          modifiedAtMs:
              stat?.modifiedAtMs ?? item.modifiedAt.millisecondsSinceEpoch,
          inode: stat?.inode ?? indexEntriesByPath[item.path]?.inode,
        );
      }
    }
  }

  static Future<List<DuplicateGroup>> _findExactDuplicatesLazy({
    required List<_RawFileEntry> candidates,
    required Map<String, IndexEntry> indexEntriesByPath,
    required LazyAnalysisService analysisService,
    Set<String> preferredPrefixes = const <String>{},
    Map<String, String>? sha256ByPathOut,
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
          sha256ByPathOut?[file.path] = sha;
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
      if (cluster.every((f) => f.isProtectedCopy)) {
        continue;
      }
      final ranked = _rankCopies(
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
                isPreferredLocation: f.isPreferredLocation,
                isProtectedCopy: f.isProtectedCopy,
                protectionReason: f.protectionReason,
              ),
            )
            .toList(),
        preferredPrefixes: preferredPrefixes,
      );
      groups.add(
        DuplicateGroup(
          id: 'exact_${++groupCounter}',
          kind: DuplicateKind.exact,
          items: ranked.items,
          suggestedKeepPath: ranked.items.first.path,
          similarityPercent: 100,
          keepExplanation: ranked.explanation,
          recommendationReasons: ranked.reasons,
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
    required Set<String> preferredPrefixes,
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
    final locationInfoByPath = <String, _CopyLocationInfo>{};
    final session = const ParallelDirectoryEnumerator().enumerate(
      EnumerationRequest(
        rootPath: rootPath,
      ),
    );
    await for (final batch in session.batches) {
      for (final entry in batch.entries) {
        if (entry.kind != EnumeratedEntryKind.file ||
            entry.logicalSizeBytes <= 0 ||
            _shouldSkipPath(entry.path)) {
          continue;
        }
        final protection = _evaluateProtection(entry.path, checker);
        if (protection.skip) {
          continue;
        }
        final isPreferred = _isPreferredLocationPath(
          entry.path,
          preferredPrefixes,
        );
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
          isPreferredLocation: isPreferred,
          isProtectedCopy: protection.isProtectedCopy,
          protectionReason: protection.reason,
        );
        candidates.add(raw);
        locationInfoByPath[entry.path] = _CopyLocationInfo(
          isPreferredLocation: isPreferred,
          isProtectedCopy: protection.isProtectedCopy,
          protectionReason: protection.reason,
        );
        if (raw.isImage) {
          imageCandidates.add(raw);
        }
      }
    }
    await session.result;

    final exactGroups = await Isolate.run(
      () => _findExactDuplicatesSync(
        candidates,
        preferredPrefixes: preferredPrefixes,
      ),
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
    final photoFingerprints = await _computePhotoFingerprints(
      filteredImages: filteredImages,
      indexEntriesByPath: const <String, IndexEntry>{},
    );

    final similarGroups = _clusterSimilarPhotos(
      photoFingerprints: photoFingerprints,
      excludedExactPaths: excludedExactPaths,
      similarityPercent: similarityPercent,
      preferredPrefixes: preferredPrefixes,
      locationInfoByPath: locationInfoByPath,
    );

    _recordScanCandidates(
      exactGroups: exactGroups,
      similarGroups: similarGroups,
      sha256ByPath: const <String, String>{},
      indexEntriesByPath: const <String, IndexEntry>{},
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
    List<_RawFileEntry> files, {
    Set<String> preferredPrefixes = const <String>{},
  }) {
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
        if (cluster.every((f) => f.isProtectedCopy)) {
          continue;
        }
        groupIndex++;
        final ranked = _rankCopies(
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
                  isPreferredLocation: f.isPreferredLocation,
                  isProtectedCopy: f.isProtectedCopy,
                  protectionReason: f.protectionReason,
                ),
              )
              .toList(),
          preferredPrefixes: preferredPrefixes,
        );
        groups.add(
          DuplicateGroup(
            id: 'exact_$groupIndex',
            kind: DuplicateKind.exact,
            items: ranked.items,
            suggestedKeepPath: ranked.items.first.path,
            similarityPercent: 100,
            keepExplanation: ranked.explanation,
            recommendationReasons: ranked.reasons,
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
    Set<String> preferredPrefixes = const <String>{},
    Map<String, _CopyLocationInfo> locationInfoByPath =
        const <String, _CopyLocationInfo>{},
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
          rotatedDHashesA: anchor.rotatedDHashes,
          rotatedDHashVerticalsA: anchor.rotatedDHashVerticals,
          minThresholdHint: similarityPercent,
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
      if (members.every(
        (m) => locationInfoByPath[m.photo.path]?.isProtectedCopy ?? false,
      )) {
        continue;
      }
      assigned[i] = true;
      groupIndex++;

      final ranked = _rankCopies(
        members
            .map(
              (m) {
                final info = locationInfoByPath[m.photo.path];
                return DuplicateItem(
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
                  isPreferredLocation: info?.isPreferredLocation ?? false,
                  isProtectedCopy: info?.isProtectedCopy ?? false,
                  protectionReason: info?.protectionReason ?? '',
                );
              },
            )
            .toList(),
        kind: DuplicateKind.similarPhoto,
        preferredPrefixes: preferredPrefixes,
      );

      final minSim = ranked.items
          .map((e) => e.similarityToAnchor)
          .reduce((a, b) => a < b ? a : b);

      groups.add(
        DuplicateGroup(
          id: 'similar_$groupIndex',
          kind: DuplicateKind.similarPhoto,
          items: ranked.items,
          suggestedKeepPath: ranked.items.first.path,
          similarityPercent: minSim,
          keepExplanation: ranked.explanation,
          recommendationReasons: ranked.reasons,
        ),
      );
    }

    groups.sort(
      (a, b) => b.defaultReclaimableBytes.compareTo(a.defaultReclaimableBytes),
    );
    return groups;
  }

  /// Ranks copies using protection, resolution, quality, metadata, and
  /// preferred location, explaining the recommendation in plain language (`DUP-06`, `DUP-07`).
  ///
  /// Never penalizes edited photos relative to originals.
  static _RankedCopiesResult _rankCopies(
    List<DuplicateItem> items, {
    DuplicateKind kind = DuplicateKind.exact,
    Set<String> preferredPrefixes = const <String>{},
  }) {
    final enriched = items
        .map(
          (item) => DuplicateItem(
            path: item.path,
            name: item.name,
            folderPath: item.folderPath,
            sizeBytes: item.sizeBytes,
            modifiedAt: item.modifiedAt,
            isImage: item.isImage,
            width: item.width,
            height: item.height,
            similarityToAnchor: item.similarityToAnchor,
            keepReason: item.keepReason,
            isEditedHint: item.isEditedHint,
            isPreferredLocation:
                item.isPreferredLocation ||
                _isPreferredLocationPath(item.path, preferredPrefixes),
            isProtectedCopy: item.isProtectedCopy,
            protectionReason: item.protectionReason,
            qualityLabel: item.qualityLabel.isNotEmpty
                ? item.qualityLabel
                : _qualityLabelFor(item),
            metadataSummary: item.metadataSummary.isNotEmpty
                ? item.metadataSummary
                : _metadataSummaryFor(item),
          ),
        )
        .toList();

    enriched.sort((a, b) {
      if (a.isProtectedCopy != b.isProtectedCopy) {
        return a.isProtectedCopy ? -1 : 1;
      }
      final px = b.pixelCount.compareTo(a.pixelCount);
      if (px != 0) return px;
      final qual = _qualityScore(b).compareTo(_qualityScore(a));
      if (qual != 0) return qual;
      final sz = b.sizeBytes.compareTo(a.sizeBytes);
      if (sz != 0) return sz;
      final loc = _locationScore(
        b.path,
        preferredPrefixes: preferredPrefixes,
      ).compareTo(
        _locationScore(
          a.path,
          preferredPrefixes: preferredPrefixes,
        ),
      );
      if (loc != 0) return loc;
      final meta = _metadataScore(b).compareTo(_metadataScore(a));
      if (meta != 0) return meta;
      final date = a.modifiedAt.compareTo(b.modifiedAt);
      if (date != 0) return date;
      return a.path.compareTo(b.path);
    });

    final best = enriched.first;
    final others = enriched.skip(1).toList(growable: false);
    final hasEdited = enriched.any((item) => item.isEditedHint);
    final reasons = <String>[];

    if (best.isProtectedCopy) {
      reasons.add(
        best.protectionReason.isNotEmpty
            ? 'Protected copy (${best.protectionReason})'
            : 'Protected backup or preferred copy',
      );
    }

    if (best.pixelCount > 0 &&
        others.any((other) => best.pixelCount > other.pixelCount)) {
      final lowerOther = others.firstWhere(
        (other) => best.pixelCount > other.pixelCount,
      );
      final otherRes = lowerOther.resolutionLabel;
      reasons.add(
        otherRes != null
            ? 'Higher resolution (${best.resolutionLabel} vs $otherRes)'
            : 'Higher resolution (${best.resolutionLabel})',
      );
    } else if (others.any(
      (other) =>
          _qualityScore(best) > _qualityScore(other) ||
          best.sizeBytes > other.sizeBytes,
    )) {
      reasons.add(
        best.qualityLabel.isNotEmpty
            ? 'Better detail and file quality (${best.qualityLabel})'
            : 'Larger file with more detail',
      );
    }

    final bestLoc = _locationScore(
      best.path,
      preferredPrefixes: preferredPrefixes,
    );
    if (best.isPreferredLocation ||
        others.any(
          (other) =>
              bestLoc >
              _locationScore(
                other.path,
                preferredPrefixes: preferredPrefixes,
              ),
        )) {
      reasons.add(
        best.isPreferredLocation
            ? 'In your preferred folder (${best.folderPath})'
            : 'Stored in a better-organised folder (${best.folderPath})',
      );
    }

    final bestMeta = _metadataScore(best);
    if (others.any((other) => bestMeta > _metadataScore(other))) {
      reasons.add('Cleaner original filename and metadata');
    } else if (others.any(
      (other) => best.modifiedAt.isBefore(other.modifiedAt),
    )) {
      reasons.add('Earlier date in file metadata (${_formatDate(best.modifiedAt)})');
    }

    if (hasEdited) {
      reasons.add(
        'Edited photo included — edits are not treated as worse, so compare both side by side',
      );
    }

    final explanation = reasons.isEmpty
        ? (kind == DuplicateKind.exact
              ? 'Identical files — either copy is fine to keep'
              : 'Similar quality — compare both copies side by side')
        : reasons.join(' • ');

    final updatedBest = DuplicateItem(
      path: best.path,
      name: best.name,
      folderPath: best.folderPath,
      sizeBytes: best.sizeBytes,
      modifiedAt: best.modifiedAt,
      isImage: best.isImage,
      width: best.width,
      height: best.height,
      similarityToAnchor: best.similarityToAnchor,
      keepReason: explanation,
      isEditedHint: best.isEditedHint,
      isPreferredLocation: best.isPreferredLocation,
      isProtectedCopy: best.isProtectedCopy,
      protectionReason: best.protectionReason,
      qualityLabel: best.qualityLabel,
      metadataSummary: best.metadataSummary,
    );

    return _RankedCopiesResult(
      items: <DuplicateItem>[updatedBest, ...others],
      explanation: explanation,
      reasons: List<String>.unmodifiable(reasons),
    );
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

  static _ProtectionEvaluation _evaluateProtection(
    String path,
    ProtectedLocationChecker checker,
  ) {
    final match = checker.check(path);
    if (match != null) {
      switch (match.category) {
        case ProtectedLocationCategory.backup:
          return const _ProtectionEvaluation(
            skip: false,
            isProtectedCopy: true,
            reason: 'Intentional backup location',
          );
        case ProtectedLocationCategory.userProtected:
          return const _ProtectionEvaluation(
            skip: false,
            isProtectedCopy: true,
            reason: 'User-protected location',
          );
        case ProtectedLocationCategory.syncFolder:
          return const _ProtectionEvaluation(
            skip: false,
            isProtectedCopy: true,
            reason: 'Synchronised folder',
          );
        case ProtectedLocationCategory.systemFolder:
        case ProtectedLocationCategory.hiddenConfig:
        case ProtectedLocationCategory.sourceCode:
          return const _ProtectionEvaluation(
            skip: true,
            isProtectedCopy: false,
            reason: '',
          );
      }
    }

    final lower = path.toLowerCase();
    if (lower.contains('/archive/') ||
        lower.contains('/archives/') ||
        lower.contains('/timeshift/')) {
      return const _ProtectionEvaluation(
        skip: false,
        isProtectedCopy: true,
        reason: 'Intentional archive or backup folder',
      );
    }

    return const _ProtectionEvaluation(
      skip: false,
      isProtectedCopy: false,
      reason: '',
    );
  }

  static bool _isPreferredLocationPath(
    String path,
    Set<String> preferredPrefixes,
  ) {
    final normalized = ProtectedLocationChecker.normalizePath(path);
    for (final prefix in preferredPrefixes) {
      if (normalized == prefix || normalized.startsWith('$prefix/')) {
        return true;
      }
    }
    final lower = normalized.toLowerCase();
    return RegExp(r'/pictures/(19|20)\d{2}/').hasMatch(lower);
  }

  static int _qualityScore(DuplicateItem item) {
    final lower = item.name.toLowerCase();
    var score = 0;
    if (lower.endsWith('.png') ||
        lower.endsWith('.tif') ||
        lower.endsWith('.tiff') ||
        lower.endsWith('.bmp')) {
      score += 30;
    } else if (lower.endsWith('.heic') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp')) {
      score += 15;
    }
    if (item.pixelCount > 0) {
      final bytesPerPixel = item.sizeBytes / item.pixelCount;
      if (bytesPerPixel >= 0.5) {
        score += 20;
      } else if (bytesPerPixel >= 0.15) {
        score += 10;
      } else {
        score -= 5;
      }
    }
    return score;
  }

  static String _qualityLabelFor(DuplicateItem item) {
    final lower = item.name.toLowerCase();
    if (!item.isImage) {
      final dot = lower.lastIndexOf('.');
      final ext = dot >= 0 ? lower.substring(dot + 1).toUpperCase() : 'FILE';
      return '$ext file';
    }
    if (lower.endsWith('.png') ||
        lower.endsWith('.tif') ||
        lower.endsWith('.tiff') ||
        lower.endsWith('.bmp')) {
      return 'Lossless image';
    }
    if (item.pixelCount > 0) {
      final bytesPerPixel = item.sizeBytes / item.pixelCount;
      if (bytesPerPixel >= 0.5) {
        return 'High-detail image';
      }
      if (bytesPerPixel >= 0.15) {
        return 'Standard quality';
      }
      return 'Compressed copy';
    }
    return 'Standard image';
  }

  static int _metadataScore(DuplicateItem item) {
    final lower = item.name.toLowerCase();
    var score = 0;
    if (RegExp(r'^(img|dsc|pxl|photo|20\d{2}|19\d{2})[_\-]').hasMatch(lower)) {
      score += 12;
    }
    if (lower.contains('copy') ||
        lower.contains('resized') ||
        lower.contains(' (1)') ||
        lower.contains(' (2)') ||
        lower.contains('_dup') ||
        lower.contains('thumb')) {
      score -= 15;
    }
    return score;
  }

  static String _metadataSummaryFor(DuplicateItem item) {
    final date = _formatDate(item.modifiedAt);
    final lower = item.name.toLowerCase();
    if (item.isEditedHint) {
      return 'Dated $date · Edited version';
    }
    if (lower.contains('copy') ||
        lower.contains('resized') ||
        lower.contains(' (1)') ||
        lower.contains(' (2)') ||
        lower.contains('_dup')) {
      return 'Dated $date · Copy or resized name';
    }
    return 'Dated $date · Original-style name';
  }

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static int _locationScore(
    String path, {
    Set<String> preferredPrefixes = const <String>{},
  }) {
    final lower = path.toLowerCase();
    var score = 0;

    if (preferredPrefixes.isNotEmpty) {
      final normalized = ProtectedLocationChecker.normalizePath(path);
      if (preferredPrefixes.any(
        (prefix) => normalized == prefix || normalized.startsWith('$prefix/'),
      )) {
        score += 40;
      }
    }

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
    return path.contains('/.local/share/storium/trash_holding') ||
        path.contains('/.local/share/storage_keeper/trash_holding') ||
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
    this.isPreferredLocation = false,
    this.isProtectedCopy = false,
    this.protectionReason = '',
  });

  final String path;
  final String name;
  final String folderPath;
  final int sizeBytes;
  final DateTime modifiedAt;
  final bool isImage;
  final bool isPreferredLocation;
  final bool isProtectedCopy;
  final String protectionReason;
}

class _CopyLocationInfo {
  const _CopyLocationInfo({
    required this.isPreferredLocation,
    required this.isProtectedCopy,
    required this.protectionReason,
  });

  final bool isPreferredLocation;
  final bool isProtectedCopy;
  final String protectionReason;
}

class _ProtectionEvaluation {
  const _ProtectionEvaluation({
    required this.skip,
    required this.isProtectedCopy,
    required this.reason,
  });

  final bool skip;
  final bool isProtectedCopy;
  final String reason;
}

class _RankedCopiesResult {
  const _RankedCopiesResult({
    required this.items,
    required this.explanation,
    required this.reasons,
  });

  final List<DuplicateItem> items;
  final String explanation;
  final List<String> reasons;
}

class _SimilarMember {
  const _SimilarMember({required this.photo, required this.similarity});

  final PhotoFingerprint photo;
  final int similarity;
}

class _ScannedCandidateRecord {
  const _ScannedCandidateRecord({
    required this.path,
    required this.kind,
    required this.sizeBytes,
    required this.modifiedAtMs,
    this.inode,
    this.sha256,
    this.exactGroupPeers = const <String>{},
  });

  final String path;
  final DuplicateKind kind;
  final int sizeBytes;
  final int modifiedAtMs;
  final int? inode;
  final String? sha256;
  final Set<String> exactGroupPeers;
}
