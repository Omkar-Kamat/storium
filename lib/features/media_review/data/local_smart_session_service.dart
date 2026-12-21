import 'dart:io';
import 'dart:isolate';

import '../../cleanup/data/perceptual_hash.dart';
import '../domain/folder_target_models.dart';
import '../domain/media_models.dart';
import '../domain/smart_session_models.dart';
import '../domain/smart_session_service.dart';

/// Pure-Dart, isolate-backed implementation of [SmartSessionService].
class LocalSmartSessionService implements SmartSessionService {
  /// Creates a [LocalSmartSessionService].
  LocalSmartSessionService({
    this.blurThreshold = 35.0,
    this.similarityThreshold = 92,
    this.secondsPerCard = 6,
  });

  /// Laplacian variance threshold below which a photo is flagged as blurry.
  final double blurThreshold;

  /// Combined perceptual similarity threshold (`0..100`) for near-duplicates.
  final int similarityThreshold;

  /// Estimated review time per card in seconds.
  final int secondsPerCard;

  final Map<String, _CachedImageAnalysis> _analysisCache =
      <String, _CachedImageAnalysis>{};

  @override
  Future<List<SmartSessionSummary>> buildSessionSummaries(
    List<MediaItem> allItems, {
    bool includeDeepAnalysis = true,
    DateTime? now,
  }) async {
    final referenceNow = (now ?? DateTime.now()).toLocal();

    final screenshots = _selectScreenshots(allItems);
    final largestVideos = _selectLargestVideos(allItems);
    final thisMonthsMedia = _selectThisMonthsMedia(allItems, referenceNow);

    var blurry = const <MediaItem>[];
    var duplicates = const <MediaItem>[];

    if (includeDeepAnalysis) {
      await _ensureImageAnalysis(allItems);
      blurry = _selectBlurryPhotos(allItems).items;
      duplicates = await _selectDuplicates(allItems).then((d) => d.items);
    }

    final quick20 = _selectQuick20(
      allItems: allItems,
      screenshots: screenshots,
      blurry: blurry,
      duplicates: duplicates,
      largestVideos: largestVideos,
      thisMonthsMedia: thisMonthsMedia,
    );

    return <SmartSessionSummary>[
      _summarize(SmartSessionKind.quick20, quick20),
      _summarize(SmartSessionKind.screenshots, screenshots),
      _summarize(
        SmartSessionKind.blurryPhotos,
        blurry,
        isAnalyzing: !includeDeepAnalysis,
      ),
      _summarize(
        SmartSessionKind.duplicates,
        duplicates,
        isAnalyzing: !includeDeepAnalysis,
      ),
      _summarize(SmartSessionKind.largestVideos, largestVideos),
      _summarize(SmartSessionKind.thisMonthsMedia, thisMonthsMedia),
    ];
  }

  @override
  Future<SmartSessionDeck> buildSessionDeck(
    SmartSessionKind kind,
    List<MediaItem> allItems, {
    DateTime? now,
  }) async {
    final referenceNow = (now ?? DateTime.now()).toLocal();

    switch (kind) {
      case SmartSessionKind.screenshots:
        final items = _selectScreenshots(allItems);
        return SmartSessionDeck(
          kind: kind,
          items: items,
          itemHints: {
            for (final item in items) item.path: 'Screenshot',
          },
        );

      case SmartSessionKind.blurryPhotos:
        await _ensureImageAnalysis(allItems);
        return _selectBlurryPhotos(allItems);

      case SmartSessionKind.duplicates:
        await _ensureImageAnalysis(allItems);
        return _selectDuplicates(allItems);

      case SmartSessionKind.largestVideos:
        final items = _selectLargestVideos(allItems);
        return SmartSessionDeck(
          kind: kind,
          items: items,
          itemHints: {
            for (final item in items)
              item.path: item.durationLabel != null
                  ? 'Video · ${item.durationLabel}'
                  : 'Large video',
          },
        );

      case SmartSessionKind.thisMonthsMedia:
        final items = _selectThisMonthsMedia(allItems, referenceNow);
        return SmartSessionDeck(
          kind: kind,
          items: items,
          itemHints: {
            for (final item in items) item.path: 'This month',
          },
        );

      case SmartSessionKind.quick20:
        await _ensureImageAnalysis(allItems);
        final screenshots = _selectScreenshots(allItems);
        final blurry = _selectBlurryPhotos(allItems).items;
        final duplicates = (await _selectDuplicates(allItems)).items;
        final largestVideos = _selectLargestVideos(allItems);
        final thisMonths = _selectThisMonthsMedia(allItems, referenceNow);
        final items = _selectQuick20(
          allItems: allItems,
          screenshots: screenshots,
          blurry: blurry,
          duplicates: duplicates,
          largestVideos: largestVideos,
          thisMonthsMedia: thisMonths,
        );
        return SmartSessionDeck(
          kind: kind,
          items: items,
          itemHints: {
            for (final item in items) item.path: 'Quick 20',
          },
        );
    }
  }

  @override
  FolderSuggestion? suggestFolderForItem(
    MediaItem item,
    List<FolderTarget> targets,
  ) {
    if (targets.isEmpty) {
      return null;
    }

    final localDate = item.dateTaken.toLocal();
    final yearStr = localDate.year.toString().padLeft(4, '0');
    final monthStr = localDate.month.toString().padLeft(2, '0');
    final isScreenshot = isScreenshotItem(item);

    final keywords = _keywordsForItem(item, isScreenshot: isScreenshot);
    FolderTarget? bestTarget;
    var bestScore = -1;

    for (final target in targets) {
      final haystack = '${target.name} ${target.path}'.toLowerCase();
      var score = 0;
      for (var i = 0; i < keywords.length; i++) {
        if (haystack.contains(keywords[i])) {
          score += (keywords.length - i) * 10;
        }
      }
      if (haystack.contains(yearStr)) {
        score += 5;
      }
      if (target.isPinned) {
        score += 2;
      }
      if (score > bestScore) {
        bestScore = score;
        bestTarget = target;
      }
    }

    final chosen = bestTarget ?? targets.first;
    final effectiveMode = chosen.dateSubfolderMode == DateSubfolderMode.none
        ? DateSubfolderMode.yearMonth
        : chosen.dateSubfolderMode;
    final subfolderLabel = switch (effectiveMode) {
      DateSubfolderMode.none => chosen.name,
      DateSubfolderMode.year => yearStr,
      DateSubfolderMode.yearMonth => '$yearStr/$yearStr-$monthStr',
    };

    final typeLabel = isScreenshot ? 'Screenshot' : item.type.singularLabel;
    final monthName = _monthAbbrev(localDate.month);

    return FolderSuggestion(
      target: chosen,
      suggestedSubfolderLabel: subfolderLabel,
      reason: '$typeLabel · $monthName $yearStr',
      recommendedDateMode: effectiveMode,
    );
  }

  /// Returns `true` if [item] appears to be a screenshot by name or folder.
  static bool isScreenshotItem(MediaItem item) {
    if (item.type != MediaType.photo) {
      return false;
    }
    final lowerName = item.name.toLowerCase();
    final lowerFolder = item.folder.toLowerCase();
    return lowerName.contains('screenshot') ||
        lowerName.contains('screen_shot') ||
        lowerName.contains('screen-shot') ||
        lowerName.contains('screencap') ||
        lowerFolder.contains('/screenshots') ||
        lowerFolder.endsWith('screenshots');
  }

  SmartSessionSummary _summarize(
    SmartSessionKind kind,
    List<MediaItem> items, {
    bool isAnalyzing = false,
  }) {
    final totalBytes = items.fold<int>(0, (sum, item) => sum + item.sizeBytes);
    final rawSeconds = items.length * secondsPerCard;
    final estimatedSeconds = kind == SmartSessionKind.quick20
        ? rawSeconds.clamp(0, 120)
        : rawSeconds;

    return SmartSessionSummary(
      kind: kind,
      itemCount: items.length,
      totalBytes: totalBytes,
      estimatedDuration: Duration(seconds: estimatedSeconds),
      isAnalyzing: isAnalyzing,
    );
  }

  List<MediaItem> _selectScreenshots(List<MediaItem> allItems) {
    final matches = allItems.where(isScreenshotItem).toList(growable: false);
    matches.sort((a, b) => b.dateTaken.compareTo(a.dateTaken));
    return matches;
  }

  List<MediaItem> _selectLargestVideos(List<MediaItem> allItems) {
    final videos = allItems
        .where((item) => item.type == MediaType.video)
        .toList(growable: false);
    videos.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
    return videos;
  }

  List<MediaItem> _selectThisMonthsMedia(
    List<MediaItem> allItems,
    DateTime referenceNow,
  ) {
    final matches = allItems.where((item) {
      final local = item.dateTaken.toLocal();
      return local.year == referenceNow.year &&
          local.month == referenceNow.month;
    }).toList(growable: false);
    matches.sort((a, b) => b.dateTaken.compareTo(a.dateTaken));
    return matches;
  }

  SmartSessionDeck _selectBlurryPhotos(List<MediaItem> allItems) {
    final scored = <(MediaItem, double)>[];
    for (final item in allItems) {
      if (item.type != MediaType.photo) {
        continue;
      }
      final cached = _analysisCache[item.path];
      final score = cached?.sharpnessScore;
      if (score != null && score <= blurThreshold) {
        scored.add((item, score));
      }
    }
    scored.sort((a, b) => a.$2.compareTo(b.$2));
    return SmartSessionDeck(
      kind: SmartSessionKind.blurryPhotos,
      items: <MediaItem>[for (final entry in scored) entry.$1],
      itemHints: <String, String>{
        for (final entry in scored)
          entry.$1.path: 'Blurry (sharpness ${entry.$2.toStringAsFixed(0)})',
      },
    );
  }

  Future<SmartSessionDeck> _selectDuplicates(List<MediaItem> allItems) async {
    final ordered = <MediaItem>[];
    final hints = <String, String>{};
    final seenPaths = <String>{};

    // Stage 1: Exact byte-size + content-verified duplicates.
    final bySize = <int, List<MediaItem>>{};
    for (final item in allItems) {
      if (item.sizeBytes > 0) {
        bySize.putIfAbsent(item.sizeBytes, () => <MediaItem>[]).add(item);
      }
    }

    final exactCandidates = bySize.values
        .where((group) => group.length >= 2)
        .toList(growable: false);
    if (exactCandidates.isNotEmpty) {
      final exactGroups = await Isolate.run(
        () => _verifyExactDuplicatePaths(
          exactCandidates
              .map((g) => g.map((e) => e.path).toList(growable: false))
              .toList(growable: false),
        ),
      );
      final byPath = <String, MediaItem>{
        for (final item in allItems) item.path: item,
      };
      for (final pathGroup in exactGroups) {
        final items = pathGroup
            .map((p) => byPath[p])
            .whereType<MediaItem>()
            .toList(growable: false);
        if (items.length < 2) {
          continue;
        }
        // Put newest/copy candidates first, keeping original last for context.
        items.sort((a, b) => b.dateTaken.compareTo(a.dateTaken));
        for (var i = 0; i < items.length; i++) {
          final item = items[i];
          if (seenPaths.add(item.path)) {
            ordered.add(item);
            hints[item.path] = i == items.length - 1
                ? 'Exact duplicate (oldest copy)'
                : 'Exact duplicate';
          }
        }
      }
    }

    // Stage 2: Near-duplicate photos using PerceptualHasher.
    final photos = allItems
        .where((item) => item.type == MediaType.photo)
        .toList(growable: false);
    final visited = <int>{};
    for (var i = 0; i < photos.length; i++) {
      if (visited.contains(i)) {
        continue;
      }
      final base = photos[i];
      final baseHash = _analysisCache[base.path]?.hash;
      if (baseHash == null) {
        continue;
      }

      final cluster = <(MediaItem, int)>[];
      for (var j = i + 1; j < photos.length; j++) {
        if (visited.contains(j)) {
          continue;
        }
        final other = photos[j];
        final otherHash = _analysisCache[other.path]?.hash;
        if (otherHash == null) {
          continue;
        }
        final sim = PerceptualHasher.combinedSimilarity(
          dHashA: baseHash.dHash,
          dHashVA: baseHash.dHashVertical,
          colorA: baseHash.colorSignature,
          dHashB: otherHash.dHash,
          dHashVB: otherHash.dHashVertical,
          colorB: otherHash.colorSignature,
        );
        if (sim >= similarityThreshold) {
          visited.add(j);
          cluster.add((other, sim));
        }
      }

      if (cluster.isNotEmpty) {
        visited.add(i);
        cluster.insert(0, (base, 100));
        // Surface lower-resolution / smaller files first.
        cluster.sort((a, b) => a.$1.sizeBytes.compareTo(b.$1.sizeBytes));
        for (final entry in cluster) {
          if (seenPaths.add(entry.$1.path)) {
            ordered.add(entry.$1);
            hints[entry.$1.path] = entry.$2 == 100
                ? 'Near-duplicate group'
                : '~${entry.$2}% similar';
          }
        }
      }
    }

    return SmartSessionDeck(
      kind: SmartSessionKind.duplicates,
      items: ordered,
      itemHints: hints,
    );
  }

  List<MediaItem> _selectQuick20({
    required List<MediaItem> allItems,
    required List<MediaItem> screenshots,
    required List<MediaItem> blurry,
    required List<MediaItem> duplicates,
    required List<MediaItem> largestVideos,
    required List<MediaItem> thisMonthsMedia,
  }) {
    const maxItems = 20;
    final picked = <MediaItem>[];
    final seen = <String>{};

    void takeUpTo(List<MediaItem> source, int limit) {
      var taken = 0;
      for (final item in source) {
        if (picked.length >= maxItems || taken >= limit) {
          break;
        }
        if (seen.add(item.path)) {
          picked.add(item);
          taken++;
        }
      }
    }

    takeUpTo(largestVideos, 5);
    takeUpTo(blurry, 5);
    takeUpTo(duplicates, 5);
    takeUpTo(screenshots, 5);
    takeUpTo(thisMonthsMedia, maxItems);
    if (picked.length < maxItems) {
      final remaining = List<MediaItem>.from(allItems)
        ..sort((a, b) => b.dateTaken.compareTo(a.dateTaken));
      takeUpTo(remaining, maxItems);
    }

    return picked;
  }

  Future<void> _ensureImageAnalysis(List<MediaItem> allItems) async {
    final pending = <MediaItem>[];
    for (final item in allItems) {
      if (item.type != MediaType.photo) {
        continue;
      }
      final cached = _analysisCache[item.path];
      final mtime = item.modifiedAt.millisecondsSinceEpoch;
      if (cached == null ||
          cached.sizeBytes != item.sizeBytes ||
          cached.modifiedAtMs != mtime) {
        pending.add(item);
      }
    }

    if (pending.isEmpty) {
      return;
    }

    final paths = pending.map((e) => e.path).toList(growable: false);
    final results = await Isolate.run(() => _analyzePhotosInIsolate(paths));

    for (var i = 0; i < pending.length; i++) {
      final item = pending[i];
      final res = results[i];
      _analysisCache[item.path] = _CachedImageAnalysis(
        sizeBytes: item.sizeBytes,
        modifiedAtMs: item.modifiedAt.millisecondsSinceEpoch,
        sharpnessScore: res.sharpnessScore,
        hash: res.hash,
      );
    }
  }

  static List<String> _keywordsForItem(
    MediaItem item, {
    required bool isScreenshot,
  }) {
    if (isScreenshot) {
      return const <String>[
        'screenshot',
        'capture',
        'screen',
        'photo',
        'picture',
      ];
    }
    return switch (item.type) {
      MediaType.photo => const <String>[
        'photo',
        'picture',
        'camera',
        'image',
        'memor',
        'archive',
      ],
      MediaType.video => const <String>[
        'video',
        'clip',
        'movie',
        'record',
        'archive',
      ],
      MediaType.audio => const <String>[
        'audio',
        'music',
        'voice',
        'podcast',
        'sound',
      ],
    };
  }

  static String _monthAbbrev(int month) {
    const names = <String>[
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return names[(month - 1).clamp(0, 11)];
  }
}

class _CachedImageAnalysis {
  const _CachedImageAnalysis({
    required this.sizeBytes,
    required this.modifiedAtMs,
    required this.sharpnessScore,
    required this.hash,
  });

  final int sizeBytes;
  final int modifiedAtMs;
  final double? sharpnessScore;
  final DecodedImageHash? hash;
}

class _IsolatePhotoAnalysis {
  const _IsolatePhotoAnalysis({
    required this.sharpnessScore,
    required this.hash,
  });

  final double? sharpnessScore;
  final DecodedImageHash? hash;
}

Future<List<_IsolatePhotoAnalysis>> _analyzePhotosInIsolate(
  List<String> paths,
) async {
  final results = <_IsolatePhotoAnalysis>[];
  for (final path in paths) {
    final hash = await PerceptualHasher.hashFile(path);
    final sharpness = await PerceptualHasher.computeSharpnessScore(path);
    results.add(
      _IsolatePhotoAnalysis(
        sharpnessScore: sharpness,
        hash: hash,
      ),
    );
  }
  return results;
}

Future<List<List<String>>> _verifyExactDuplicatePaths(
  List<List<String>> sizeGroups,
) async {
  final verifiedGroups = <List<String>>[];
  for (final group in sizeGroups) {
    final buckets = <String, List<String>>{};
    for (final path in group) {
      final file = File(path);
      if (!await file.exists()) {
        continue;
      }
      final bytes = await file.readAsBytes();
      var fnv = 0xcbf29ce484222325;
      for (final b in bytes) {
        fnv ^= b;
        fnv = (fnv * 0x100000001b3) & 0x7FFFFFFFFFFFFFFF;
      }
      final key = '${bytes.length}_$fnv';
      buckets.putIfAbsent(key, () => <String>[]).add(path);
    }
    for (final bucket in buckets.values) {
      if (bucket.length >= 2) {
        verifiedGroups.add(bucket);
      }
    }
  }
  return verifiedGroups;
}
