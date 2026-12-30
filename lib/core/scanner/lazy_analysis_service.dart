import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../database/app_database.dart';
import '../database/models/unified_index_models.dart';
import '../database/repositories/unified_index_repository.dart';
import 'enumeration_models.dart';
import 'index_scan_coordinator.dart';
import 'posix_lstat.dart';
import 'scan_resource_profile.dart';

/// Kinds of expensive analysis that must remain lazy until requested (SCN-17).
enum LazyAnalysisKind {
  /// Fast 64-bit FNV-1a partial fingerprint (head/mid/tail).
  partialHash,

  /// Exact SHA-256 content digest.
  sha256,

  /// Perceptual image fingerprint (e.g. dHash).
  perceptualHash,

  /// Media dimensions and/or duration.
  mediaMetadata,

  /// On-demand thumbnail bytes.
  thumbnail,
}

/// Priority of a lazy analysis request (SCN-21).
enum AnalysisPriority {
  /// Requested for items currently visible to the user (runs immediately).
  userVisible,

  /// Pre-warming or idle background analysis (yields to user-visible work).
  background,
}

/// Result of a lazy analysis request (SCN-17, SCN-18).
class LazyAnalysisResult {
  /// Creates a [LazyAnalysisResult].
  const LazyAnalysisResult({
    required this.entryId,
    required this.path,
    required this.analysis,
    required this.fromCache,
    required this.revalidated,
    this.thumbnailBytes,
  });

  /// Indexed entry ID.
  final int entryId;

  /// File path analyzed.
  final String path;

  /// Persisted analysis record (either reused after revalidation or newly
  /// computed).
  final IndexEntryAnalysis analysis;

  /// True when all requested fields were satisfied from the cached
  /// `index_entry_analysis` row after revalidating file identity and change
  /// metadata.
  final bool fromCache;

  /// True when the on-disk file identity and change metadata were revalidated.
  final bool revalidated;

  /// Optional on-demand thumbnail bytes (never stored in SQLite).
  final Uint8List? thumbnailBytes;
}

/// Thrown when a file is modified or replaced on disk while its fingerprint is
/// being computed (SCN-18).
class ConcurrentFileModificationException implements Exception {
  /// Creates a [ConcurrentFileModificationException].
  const ConcurrentFileModificationException(this.path);

  /// Path of the file that changed mid-read.
  final String path;

  @override
  String toString() =>
      'File changed on disk while computing fingerprint: $path';
}

/// Media dimensions/duration and perceptual hash extracted lazily for an entry.
class LazyMediaMetadata {
  /// Creates a [LazyMediaMetadata].
  const LazyMediaMetadata({
    this.perceptualHash,
    this.width,
    this.height,
    this.durationMs,
  });

  /// Perceptual image hash string, if computed.
  final String? perceptualHash;

  /// Media width in pixels, if applicable.
  final int? width;

  /// Media height in pixels, if applicable.
  final int? height;

  /// Media duration in milliseconds, if applicable.
  final int? durationMs;
}

/// Optional pluggable delegate for media-specific lazy analysis (perceptual
/// hashing, dimensions/duration, and thumbnails).
abstract interface class LazyMediaAnalysisDelegate {
  /// Computes perceptual hash and/or media metadata for [entry].
  Future<LazyMediaMetadata?> analyzeMedia(
    IndexEntry entry, {
    required bool needPerceptualHash,
    required bool needMediaMetadata,
  });

  /// Generates thumbnail bytes on demand for [entry].
  Future<Uint8List?> generateThumbnail(IndexEntry entry);
}

/// Lazily computes and caches fingerprints, media metadata, and thumbnails
/// while revalidating file identity and change metadata before reuse
/// (SCN-17, SCN-18, SCN-21, SCN-24).
abstract interface class LazyAnalysisService {
  /// Returns true if [cached] is still valid for [entry] against the current
  /// on-disk file identity and change metadata.
  bool isCachedAnalysisValid(
    IndexEntry entry,
    IndexEntryAnalysis cached,
    PosixStatResult currentStat,
  );

  /// Retrieves cached analysis (if valid for all requested [kinds]) or lazily
  /// computes and persists the missing [kinds] for [entry].
  Future<LazyAnalysisResult> analyzeEntry(
    IndexEntry entry, {
    Set<LazyAnalysisKind> kinds = const <LazyAnalysisKind>{
      LazyAnalysisKind.partialHash,
    },
    AnalysisPriority priority = AnalysisPriority.userVisible,
    bool forceRecompute = false,
  });

  /// Analyzes a batch of [entries] respecting [priority] and the active
  /// [ScanPerformanceProfile].
  Future<List<LazyAnalysisResult>> analyzeBatch(
    List<IndexEntry> entries, {
    Set<LazyAnalysisKind> kinds = const <LazyAnalysisKind>{
      LazyAnalysisKind.partialHash,
    },
    AnalysisPriority priority = AnalysisPriority.background,
    ScanPerformanceProfile profile = ScanPerformanceProfile.balanced,
  });
}

/// Default pure-Dart implementation of [LazyAnalysisService].
class DefaultLazyAnalysisService implements LazyAnalysisService {
  /// Creates a [DefaultLazyAnalysisService].
  DefaultLazyAnalysisService({
    required AppDatabase database,
    UnifiedIndexRepository? indexRepository,
    IndexScanCoordinator? coordinator,
    LazyMediaAnalysisDelegate? mediaDelegate,
    PosixLstat? lstat,
  }) : _indexRepository =
           indexRepository ?? SqliteUnifiedIndexRepository(database),
       _coordinator = coordinator, // ignore: prefer_initializing_formals
       _mediaDelegate = mediaDelegate, // ignore: prefer_initializing_formals
       _lstat = lstat ?? PosixLstat();

  final UnifiedIndexRepository _indexRepository;
  final IndexScanCoordinator? _coordinator;
  final LazyMediaAnalysisDelegate? _mediaDelegate;
  final PosixLstat _lstat;

  int _activeUserAnalyses = 0;
  final Queue<Completer<void>> _backgroundWaiters = Queue<Completer<void>>();

  @override
  bool isCachedAnalysisValid(
    IndexEntry entry,
    IndexEntryAnalysis cached,
    PosixStatResult currentStat,
  ) {
    if (currentStat.kind != EnumeratedEntryKind.file) {
      return false;
    }
    if (cached.validatedSizeBytes != currentStat.logicalSizeBytes) {
      return false;
    }
    if (cached.validatedMtime != currentStat.modifiedAtMs) {
      return false;
    }
    if (cached.validatedInode != null &&
        cached.validatedInode != currentStat.inode) {
      return false;
    }
    if (entry.deviceId != null && entry.deviceId != currentStat.deviceId) {
      return false;
    }
    if (entry.changedAt != null &&
        currentStat.changedAtMs != 0 &&
        entry.changedAt != currentStat.changedAtMs) {
      return false;
    }
    return true;
  }

  @override
  Future<LazyAnalysisResult> analyzeEntry(
    IndexEntry entry, {
    Set<LazyAnalysisKind> kinds = const <LazyAnalysisKind>{
      LazyAnalysisKind.partialHash,
    },
    AnalysisPriority priority = AnalysisPriority.userVisible,
    bool forceRecompute = false,
  }) async {
    final entryId = entry.id;
    if (entryId == null) {
      throw ArgumentError.value(entry, 'entry', 'IndexEntry.id must not be null.');
    }

    if (priority == AnalysisPriority.userVisible) {
      _activeUserAnalyses++;
      final coordinator = _coordinator;
      if (coordinator != null) {
        await coordinator.beginUserVisibleWork();
      }
    } else {
      await _waitForUserPriorityClear();
    }

    try {
      final beforeStat = _statFile(entry.path);
      if (beforeStat == null || beforeStat.kind != EnumeratedEntryKind.file) {
        throw FileSystemException(
          'Entry is not an accessible regular file',
          entry.path,
        );
      }

      final cached = await _indexRepository.getAnalysis(entryId);
      final cacheValid =
          !forceRecompute &&
          cached != null &&
          isCachedAnalysisValid(entry, cached, beforeStat);

      final needPartial =
          kinds.contains(LazyAnalysisKind.partialHash) &&
          (!cacheValid || cached.partialHash == null);
      final needSha256 =
          kinds.contains(LazyAnalysisKind.sha256) &&
          (!cacheValid || cached.sha256 == null);
      final needPerceptual =
          kinds.contains(LazyAnalysisKind.perceptualHash) &&
          (!cacheValid || cached.perceptualHash == null);
      final needMediaMeta =
          kinds.contains(LazyAnalysisKind.mediaMetadata) &&
          (!cacheValid ||
              (cached.mediaWidth == null &&
                  cached.mediaHeight == null &&
                  cached.mediaDurationMs == null));
      final needThumbnail = kinds.contains(LazyAnalysisKind.thumbnail);

      if (cacheValid &&
          !needPartial &&
          !needSha256 &&
          !needPerceptual &&
          !needMediaMeta &&
          !needThumbnail) {
        return LazyAnalysisResult(
          entryId: entryId,
          path: entry.path,
          analysis: cached,
          fromCache: true,
          revalidated: true,
        );
      }

      var partialHash = cacheValid ? cached.partialHash : null;
      var sha256 = cacheValid ? cached.sha256 : null;
      var perceptualHash = cacheValid ? cached.perceptualHash : null;
      var mediaWidth = cacheValid ? cached.mediaWidth : null;
      var mediaHeight = cacheValid ? cached.mediaHeight : null;
      var mediaDurationMs = cacheValid ? cached.mediaDurationMs : null;
      Uint8List? thumbnailBytes;

      if (needPartial) {
        partialHash = computePartialHashSync(
          entry.path,
          beforeStat.logicalSizeBytes,
        );
      }
      if (needSha256) {
        sha256 = computeSha256Sync(entry.path);
      }

      if (needPartial || needSha256) {
        final afterStat = _statFile(entry.path);
        if (afterStat == null || !_statsMatch(beforeStat, afterStat)) {
          throw ConcurrentFileModificationException(entry.path);
        }
      }

      if ((needPerceptual || needMediaMeta) && _mediaDelegate != null) {
        final media = await _mediaDelegate.analyzeMedia(
          entry,
          needPerceptualHash: needPerceptual,
          needMediaMetadata: needMediaMeta,
        );
        if (media != null) {
          perceptualHash ??= media.perceptualHash;
          mediaWidth ??= media.width;
          mediaHeight ??= media.height;
          mediaDurationMs ??= media.durationMs;
        }
      }

      if (needThumbnail && _mediaDelegate != null) {
        thumbnailBytes = await _mediaDelegate.generateThumbnail(entry);
      }

      final updated = IndexEntryAnalysis(
        entryId: entryId,
        partialHash: partialHash,
        sha256: sha256,
        perceptualHash: perceptualHash,
        mediaWidth: mediaWidth,
        mediaHeight: mediaHeight,
        mediaDurationMs: mediaDurationMs,
        validatedMtime: beforeStat.modifiedAtMs,
        validatedSizeBytes: beforeStat.logicalSizeBytes,
        validatedInode: beforeStat.inode,
        analyzedAt: DateTime.now().millisecondsSinceEpoch,
      );

      final persistedMetadataChanged =
          needPartial || needSha256 || needPerceptual || needMediaMeta || !cacheValid;
      if (persistedMetadataChanged) {
        await _indexRepository.upsertAnalysis(updated);
      }

      return LazyAnalysisResult(
        entryId: entryId,
        path: entry.path,
        analysis: updated,
        fromCache: !persistedMetadataChanged && !needThumbnail,
        revalidated: true,
        thumbnailBytes: thumbnailBytes,
      );
    } finally {
      if (priority == AnalysisPriority.userVisible) {
        _activeUserAnalyses--;
        final coordinator = _coordinator;
        if (coordinator != null) {
          await coordinator.endUserVisibleWork();
        }
        if (_activeUserAnalyses == 0) {
          while (_backgroundWaiters.isNotEmpty) {
            final waiter = _backgroundWaiters.removeFirst();
            if (!waiter.isCompleted) {
              waiter.complete();
            }
          }
        }
      }
    }
  }

  @override
  Future<List<LazyAnalysisResult>> analyzeBatch(
    List<IndexEntry> entries, {
    Set<LazyAnalysisKind> kinds = const <LazyAnalysisKind>{
      LazyAnalysisKind.partialHash,
    },
    AnalysisPriority priority = AnalysisPriority.background,
    ScanPerformanceProfile profile = ScanPerformanceProfile.balanced,
  }) async {
    final config = ScanResourceProfileConfig.forProfile(profile);
    final results = <LazyAnalysisResult>[];
    for (final entry in entries) {
      if (priority == AnalysisPriority.background) {
        await _waitForUserPriorityClear();
      }
      results.add(
        await analyzeEntry(entry, kinds: kinds, priority: priority),
      );
      if (priority == AnalysisPriority.background &&
          config.analysisItemDelay > Duration.zero) {
        await Future<void>.delayed(config.analysisItemDelay);
      }
    }
    return results;
  }

  Future<void> _waitForUserPriorityClear() async {
    while (_activeUserAnalyses > 0 ||
        (_coordinator != null && _coordinator.hasActiveUserWork)) {
      final waiter = Completer<void>();
      _backgroundWaiters.addLast(waiter);
      if (_coordinator != null && _coordinator.hasActiveUserWork) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        if (!waiter.isCompleted) {
          waiter.complete();
        }
      } else {
        await waiter.future;
      }
    }
  }

  PosixStatResult? _statFile(String path) {
    final posix = _lstat.lstat(path);
    if (posix != null) {
      return posix;
    }
    try {
      final stat = FileStat.statSync(path);
      if (stat.type == FileSystemEntityType.notFound) {
        return null;
      }
      final kind = switch (stat.type) {
        FileSystemEntityType.file => EnumeratedEntryKind.file,
        FileSystemEntityType.directory => EnumeratedEntryKind.directory,
        FileSystemEntityType.link => EnumeratedEntryKind.symlink,
        _ => EnumeratedEntryKind.other,
      };
      return PosixStatResult(
        kind: kind,
        deviceId: 0,
        inode: 0,
        linkCount: 1,
        permissions: stat.mode & 0x0FFF,
        logicalSizeBytes: stat.size,
        allocatedSizeBytes: stat.size,
        modifiedAtMs: stat.modified.millisecondsSinceEpoch,
        changedAtMs: stat.changed.millisecondsSinceEpoch,
      );
    } on FileSystemException {
      return null;
    }
  }

  static bool _statsMatch(PosixStatResult a, PosixStatResult b) {
    return a.deviceId == b.deviceId &&
        a.inode == b.inode &&
        a.logicalSizeBytes == b.logicalSizeBytes &&
        a.modifiedAtMs == b.modifiedAtMs &&
        a.changedAtMs == b.changedAtMs;
  }

  /// Computes a fast 64-bit FNV-1a partial fingerprint over head/mid/tail
  /// slices (up to 8 KiB each).
  static String computePartialHashSync(String path, int sizeBytes) {
    const sliceSize = 8192;
    final buffer = Uint8List(sliceSize);
    final raf = File(path).openSync();
    try {
      var hash = 0xcbf29ce484222325;
      void mixSlice(int offset, int length) {
        if (length <= 0) {
          return;
        }
        raf.setPositionSync(offset);
        final read = raf.readIntoSync(buffer, 0, length);
        for (var i = 0; i < read; i++) {
          hash ^= buffer[i];
          hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
        }
      }

      if (sizeBytes <= sliceSize * 3) {
        var offset = 0;
        while (offset < sizeBytes) {
          final toRead = math.min(sliceSize, sizeBytes - offset);
          mixSlice(offset, toRead);
          offset += toRead;
        }
      } else {
        mixSlice(0, sliceSize);
        mixSlice((sizeBytes - sliceSize) ~/ 2, sliceSize);
        mixSlice(sizeBytes - sliceSize, sliceSize);
      }

      return hash.toRadixString(16).padLeft(16, '0');
    } finally {
      raf.closeSync();
    }
  }

  /// Computes the lowercase hex SHA-256 digest for [path] in pure Dart.
  static String computeSha256Sync(String path) {
    final hasher = _PureSha256();
    final buffer = Uint8List(65536);
    final raf = File(path).openSync();
    try {
      while (true) {
        final read = raf.readIntoSync(buffer);
        if (read <= 0) {
          break;
        }
        hasher.add(buffer, 0, read);
      }
      return hasher.finishHex();
    } finally {
      raf.closeSync();
    }
  }
}

class _PureSha256 {
  _PureSha256() {
    _state = _initH();
  }

  static final Uint32List _k = _initK();
  late final Uint32List _state;
  final Uint8List _block = Uint8List(64);
  int _blockPos = 0;
  int _totalBytes = 0;

  static Uint32List _initH() {
    final primes = _firstPrimes(8);
    final h = Uint32List(8);
    for (var i = 0; i < 8; i++) {
      final root = math.sqrt(primes[i]);
      final frac = root - root.floorToDouble();
      h[i] = (frac * 4294967296.0).floor() & 0xFFFFFFFF;
    }
    return h;
  }

  static Uint32List _initK() {
    final primes = _firstPrimes(64);
    final k = Uint32List(64);
    for (var i = 0; i < 64; i++) {
      final cbrt = math.pow(primes[i], 1.0 / 3.0).toDouble();
      final frac = cbrt - cbrt.floorToDouble();
      k[i] = (frac * 4294967296.0).floor() & 0xFFFFFFFF;
    }
    return k;
  }

  static List<int> _firstPrimes(int count) {
    final primes = <int>[];
    var candidate = 2;
    while (primes.length < count) {
      var isPrime = true;
      for (final p in primes) {
        if (p * p > candidate) {
          break;
        }
        if (candidate % p == 0) {
          isPrime = false;
          break;
        }
      }
      if (isPrime) {
        primes.add(candidate);
      }
      candidate++;
    }
    return primes;
  }

  void add(Uint8List data, int offset, int length) {
    var i = offset;
    final end = offset + length;
    _totalBytes += length;
    while (i < end) {
      final copy = math.min(64 - _blockPos, end - i);
      _block.setRange(_blockPos, _blockPos + copy, data, i);
      _blockPos += copy;
      i += copy;
      if (_blockPos == 64) {
        _compress(_block);
        _blockPos = 0;
      }
    }
  }

  String finishHex() {
    final totalBits = _totalBytes * 8;
    _block[_blockPos++] = 0x80;
    if (_blockPos > 56) {
      _block.fillRange(_blockPos, 64, 0);
      _compress(_block);
      _blockPos = 0;
    }
    _block.fillRange(_blockPos, 56, 0);
    final bd = ByteData.sublistView(_block);
    bd.setUint32(56, (totalBits >> 32) & 0xFFFFFFFF);
    bd.setUint32(60, totalBits & 0xFFFFFFFF);
    _compress(_block);

    final out = StringBuffer();
    for (final word in _state) {
      out.write(word.toRadixString(16).padLeft(8, '0'));
    }
    return out.toString();
  }

  static int _rotr(int x, int n) =>
      ((x >>> n) | (x << (32 - n))) & 0xFFFFFFFF;

  void _compress(Uint8List chunk) {
    final w = Uint32List(64);
    final bd = ByteData.sublistView(chunk);
    for (var i = 0; i < 16; i++) {
      w[i] = bd.getUint32(i * 4);
    }
    for (var i = 16; i < 64; i++) {
      final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
    }

    var a = _state[0];
    var b = _state[1];
    var c = _state[2];
    var d = _state[3];
    var e = _state[4];
    var f = _state[5];
    var g = _state[6];
    var h = _state[7];

    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e) & g);
      final temp1 = (h + s1 + ch + _k[i] + w[i]) & 0xFFFFFFFF;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xFFFFFFFF;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xFFFFFFFF;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xFFFFFFFF;
    }

    _state[0] = (_state[0] + a) & 0xFFFFFFFF;
    _state[1] = (_state[1] + b) & 0xFFFFFFFF;
    _state[2] = (_state[2] + c) & 0xFFFFFFFF;
    _state[3] = (_state[3] + d) & 0xFFFFFFFF;
    _state[4] = (_state[4] + e) & 0xFFFFFFFF;
    _state[5] = (_state[5] + f) & 0xFFFFFFFF;
    _state[6] = (_state[6] + g) & 0xFFFFFFFF;
    _state[7] = (_state[7] + h) & 0xFFFFFFFF;
  }
}
