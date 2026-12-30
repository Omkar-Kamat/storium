import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_models.dart';

/// Deterministic local rule-based parser for plain-language search queries
/// (`SRC-05`, `SRC-06`).
///
/// Extracts explicit structured filters (type, extension, size, date, location,
/// drive) and flags unsupported natural-language qualifiers instead of guessing
/// or performing document-content / embedding search.
class NaturalLanguageSearchParser {
  /// Creates a [NaturalLanguageSearchParser].
  const NaturalLanguageSearchParser({
    this.homeDirectoryPath,
    this.clock,
  });

  /// User's home directory path used to resolve `Downloads`, `Documents`, etc.
  final String? homeDirectoryPath;

  /// Optional clock override for deterministic unit testing.
  final DateTime Function()? clock;

  static final RegExp _largerSizeRegex = RegExp(
    r'\b(?:(?:larger|bigger|greater|more|heavier)\s+than|(?:over|above))\s+(\d+(?:\.\d+)?)\s*(tib|tb|gib|gb|mib|mb|kib|kb|b)\b|(?:>=|>)\s*(\d+(?:\.\d+)?)\s*(tib|tb|gib|gb|mib|mb|kib|kb|b)\b',
    caseSensitive: false,
  );

  static final RegExp _smallerSizeRegex = RegExp(
    r'\b(?:(?:smaller|less|under|below|lighter)\s+(?:than\s+)?)(\d+(?:\.\d+)?)\s*(tib|tb|gib|gb|mib|mb|kib|kb|b)\b|(?:<=|<)\s*(\d+(?:\.\d+)?)\s*(tib|tb|gib|gb|mib|mb|kib|kb|b)\b',
    caseSensitive: false,
  );

  static final RegExp _relativePastDateRegex = RegExp(
    r'\b(?:(?:modified|created|updated|saved)\s+)?(?:last|past)\s+(\d+)\s+(days?|weeks?|months?|years?)\b',
    caseSensitive: false,
  );

  static final RegExp _olderThanDateRegex = RegExp(
    r'\bolder\s+than\s+(\d+)\s+(days?|weeks?|months?|years?)\b',
    caseSensitive: false,
  );

  static final RegExp _locationRegex = RegExp(
    r'\bin\s+(downloads|documents|pictures|photos|videos|movies|music|desktop)\b',
    caseSensitive: false,
  );

  static final RegExp _downloadedRegex = RegExp(
    r'\bdownloaded\b',
    caseSensitive: false,
  );

  static final RegExp _offlineDriveRegex = RegExp(
    r'\b(?:on\s+)?offline(?:\s+drives?)?\b',
    caseSensitive: false,
  );

  static final RegExp _onlineDriveRegex = RegExp(
    r'\bon\s+online(?:\s+drives?)?\b',
    caseSensitive: false,
  );

  static final RegExp _unsupportedQualifierRegex = RegExp(
    r'\b(?:containing|contains|about|mentioning|sent\s+by|taken\s+in|taken\s+at|similar\s+to|with\s+text|inside\s+file|what\s+is|where\s+is|who\s+sent)\b',
    caseSensitive: false,
  );

  static final RegExp _typeTokenRegex = RegExp(
    r'\b(videos?|movies?|photos?|images?|pictures?|pics?|audio|music|songs?|tracks?|documents?|docs?|pdfs?|archives?|zips?|folders?|directories|projects?|repos?|repositories|apps?|applications?)\b',
    caseSensitive: false,
  );

  /// Parses [query] deterministically into structured [SearchFilters],
  /// [InterpretedFilterChip]s, remaining filename/path text, and an explicit
  /// unsupported-query flag when appropriate.
  ParsedSearchQuery parse(
    String query, {
    List<SearchDriveOption> availableDrives = const <SearchDriveOption>[],
  }) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const ParsedSearchQuery(
        originalQuery: '',
        remainingText: '',
        filters: SearchFilters.empty,
      );
    }

    var working = trimmed;
    final chips = <InterpretedFilterChip>[];
    final approxNotes = <String>[];

    int? minSizeBytes;
    int? maxSizeBytes;
    int? minModifiedAtMs;
    int? maxModifiedAtMs;
    String? fileCategory;
    String? extensionFilter;
    String? locationPrefix;
    String? locationLabel;
    int? volumeId;
    String? driveLabel;
    bool? onlineOnly;
    FastNavigationCategory? targetCategory;

    // 1. Parse size bounds.
    final largerMatch = _largerSizeRegex.firstMatch(working);
    if (largerMatch != null) {
      final numStr = largerMatch.group(1) ?? largerMatch.group(3);
      final unitStr = largerMatch.group(2) ?? largerMatch.group(4);
      if (numStr != null && unitStr != null) {
        minSizeBytes = _parseBytes(numStr, unitStr);
        chips.add(
          InterpretedFilterChip(
            field: SearchFilterField.size,
            label: 'Size: > ${ByteFormatter.format(minSizeBytes)}',
          ),
        );
        working = _removeMatch(working, largerMatch);
      }
    }

    final smallerMatch = _smallerSizeRegex.firstMatch(working);
    if (smallerMatch != null) {
      final numStr = smallerMatch.group(1) ?? smallerMatch.group(3);
      final unitStr = smallerMatch.group(2) ?? smallerMatch.group(4);
      if (numStr != null && unitStr != null) {
        maxSizeBytes = _parseBytes(numStr, unitStr);
        chips.add(
          InterpretedFilterChip(
            field: SearchFilterField.size,
            label: 'Size: < ${ByteFormatter.format(maxSizeBytes)}',
          ),
        );
        working = _removeMatch(working, smallerMatch);
      }
    }

    // 2. Parse date clauses.
    final now = (clock ?? DateTime.now)();
    final todayStart = DateTime(now.year, now.month, now.day);

    final pastNMatch = _relativePastDateRegex.firstMatch(working);
    if (pastNMatch != null) {
      final count = int.tryParse(pastNMatch.group(1) ?? '');
      final unit = (pastNMatch.group(2) ?? '').toLowerCase();
      if (count != null && count > 0) {
        final cutoff = _subtractPeriod(now, count, unit);
        minModifiedAtMs = cutoff.millisecondsSinceEpoch;
        chips.add(
          InterpretedFilterChip(
            field: SearchFilterField.date,
            label: 'Date: Last $count $unit',
          ),
        );
        working = _removeMatch(working, pastNMatch);
      }
    } else {
      final olderMatch = _olderThanDateRegex.firstMatch(working);
      if (olderMatch != null) {
        final count = int.tryParse(olderMatch.group(1) ?? '');
        final unit = (olderMatch.group(2) ?? '').toLowerCase();
        if (count != null && count > 0) {
          final cutoff = _subtractPeriod(now, count, unit);
          maxModifiedAtMs = cutoff.millisecondsSinceEpoch;
          chips.add(
            InterpretedFilterChip(
              field: SearchFilterField.date,
              label: 'Date: Older than $count $unit',
            ),
          );
          working = _removeMatch(working, olderMatch);
        }
      } else {
        final namedDate = _matchNamedDate(working, now, todayStart);
        if (namedDate != null) {
          minModifiedAtMs = namedDate.minMs;
          maxModifiedAtMs = namedDate.maxMs;
          chips.add(
            InterpretedFilterChip(
              field: SearchFilterField.date,
              label: 'Date: ${namedDate.label}',
            ),
          );
          working = _removeMatch(working, namedDate.match);
        }
      }
    }

    // 3. Parse location / "downloaded".
    final home = _resolveHome();
    final locMatch = _locationRegex.firstMatch(working);
    if (locMatch != null) {
      final folderToken = (locMatch.group(1) ?? '').toLowerCase();
      final mapped = _mapLocationToken(folderToken, home);
      if (mapped != null) {
        locationPrefix = mapped.path;
        locationLabel = mapped.label;
        chips.add(
          InterpretedFilterChip(
            field: SearchFilterField.location,
            label: 'Location: ${mapped.label}',
          ),
        );
        working = _removeMatch(working, locMatch);
      }
    } else {
      final dlMatch = _downloadedRegex.firstMatch(working);
      if (dlMatch != null && home.isNotEmpty) {
        locationPrefix = '$home/Downloads';
        locationLabel = 'Downloads';
        const note =
            'Approximated "downloaded" by Downloads folder and modified date';
        approxNotes.add(note);
        chips.add(
          const InterpretedFilterChip(
            field: SearchFilterField.location,
            label: 'Location: Downloads (approx.)',
            isApproximated: true,
          ),
        );
        working = _removeMatch(working, dlMatch);
      }
    }

    // 4. Parse drive / online-offline filters.
    final offlineMatch = _offlineDriveRegex.firstMatch(working);
    if (offlineMatch != null) {
      onlineOnly = false;
      driveLabel = 'Offline drives';
      chips.add(
        const InterpretedFilterChip(
          field: SearchFilterField.drive,
          label: 'Drive: Offline only',
        ),
      );
      working = _removeMatch(working, offlineMatch);
    } else {
      final onlineMatch = _onlineDriveRegex.firstMatch(working);
      if (onlineMatch != null) {
        onlineOnly = true;
        driveLabel = 'Online drives';
        chips.add(
          const InterpretedFilterChip(
            field: SearchFilterField.drive,
            label: 'Drive: Online only',
          ),
        );
        working = _removeMatch(working, onlineMatch);
      } else if (availableDrives.isNotEmpty) {
        for (final drive in availableDrives) {
          if (drive.label.trim().isEmpty) {
            continue;
          }
          final escapedLabel = RegExp.escape(drive.label.trim());
          final driveRegex = RegExp(
            '\\bon\\s+$escapedLabel\\b',
            caseSensitive: false,
          );
          final driveMatch = driveRegex.firstMatch(working);
          if (driveMatch != null) {
            volumeId = drive.volumeId;
            driveLabel = drive.label;
            chips.add(
              InterpretedFilterChip(
                field: SearchFilterField.drive,
                label: 'Drive: ${drive.label}',
              ),
            );
            working = _removeMatch(working, driveMatch);
            break;
          }
        }
      }
    }

    // 5. Parse file type / category / extension.
    final typeMatch = _typeTokenRegex.firstMatch(working);
    if (typeMatch != null) {
      final token = (typeMatch.group(1) ?? '').toLowerCase();
      final mapped = _mapTypeToken(token);
      if (mapped != null) {
        fileCategory = mapped.fileCategory;
        extensionFilter = mapped.extensionFilter;
        targetCategory = mapped.targetCategory;
        chips.add(
          InterpretedFilterChip(
            field: mapped.extensionFilter != null
                ? SearchFilterField.extension
                : SearchFilterField.type,
            label: 'Type: ${mapped.label}',
          ),
        );
        working = _removeMatch(working, typeMatch);
      }
    }

    // Strip harmless leading connector words only if we parsed at least one filter.
    var remaining = working.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (chips.isNotEmpty) {
      remaining = remaining
          .replaceFirst(
            RegExp(r'^(?:show\s+me|find|search(?:\s+for)?|all)\s+', caseSensitive: false),
            '',
          )
          .replaceAll(RegExp(r'^(?:and|or|the|files?|items?)\b\s*', caseSensitive: false), '')
          .trim();
    }

    // 6. Detect unsupported natural-language queries without guessing.
    var hasUnsupportedParts = false;
    String? unsupportedReason;
    if (_unsupportedQualifierRegex.hasMatch(trimmed)) {
      hasUnsupportedParts = true;
      unsupportedReason =
          'Document-content and semantic qualifiers are not supported. '
          'Matching filenames, paths, and interpreted filters only.';
    } else if (chips.isNotEmpty &&
        remaining.split(' ').where((w) => w.isNotEmpty).length >= 3) {
      // If filters were parsed and a multi-word phrase remains, warn honestly
      // that remaining words are matched as filename/path text.
      hasUnsupportedParts = true;
      unsupportedReason =
          'Unrecognized words ("$remaining") are matched by filename/path only.';
    }

    final filters = SearchFilters(
      minSizeBytes: minSizeBytes,
      maxSizeBytes: maxSizeBytes,
      minModifiedAtMs: minModifiedAtMs,
      maxModifiedAtMs: maxModifiedAtMs,
      fileCategory: fileCategory,
      extensionFilter: extensionFilter,
      locationPrefix: locationPrefix,
      locationLabel: locationLabel,
      volumeId: volumeId,
      driveLabel: driveLabel,
      onlineOnly: onlineOnly,
      approximationNotes: List<String>.unmodifiable(approxNotes),
    );

    return ParsedSearchQuery(
      originalQuery: query,
      remainingText: remaining,
      filters: filters,
      targetCategory: targetCategory,
      chips: List<InterpretedFilterChip>.unmodifiable(chips),
      hasUnsupportedParts: hasUnsupportedParts,
      unsupportedReason: unsupportedReason,
    );
  }

  String _resolveHome() {
    final explicit = homeDirectoryPath;
    if (explicit != null && explicit.trim().isNotEmpty) {
      final normalized = explicit.trim();
      return normalized.endsWith('/') && normalized.length > 1
          ? normalized.substring(0, normalized.length - 1)
          : normalized;
    }
    return '';
  }

  static String _removeMatch(String input, Match match) {
    return '${input.substring(0, match.start)} ${input.substring(match.end)}'
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static int _parseBytes(String numberText, String unitText) {
    final value = double.tryParse(numberText) ?? 0;
    final multiplier = switch (unitText.toLowerCase()) {
      'b' => 1,
      'kb' => 1000,
      'kib' => 1024,
      'mb' => 1000 * 1000,
      'mib' => 1024 * 1024,
      'gb' => 1000 * 1000 * 1000,
      'gib' => 1024 * 1024 * 1024,
      'tb' => 1000 * 1000 * 1000 * 1000,
      'tib' => 1024 * 1024 * 1024 * 1024,
      _ => 1,
    };
    return (value * multiplier).round();
  }

  static DateTime _subtractPeriod(DateTime from, int count, String unit) {
    if (unit.startsWith('day')) {
      return from.subtract(Duration(days: count));
    }
    if (unit.startsWith('week')) {
      return from.subtract(Duration(days: count * 7));
    }
    if (unit.startsWith('month')) {
      return DateTime(from.year, from.month - count, from.day);
    }
    return DateTime(from.year - count, from.month, from.day);
  }

  static _DateMatch? _matchNamedDate(
    String input,
    DateTime now,
    DateTime todayStart,
  ) {
    final patterns = <({RegExp regex, _DateRange Function() resolve})>[
      (
        regex: RegExp(r'\b(?:(?:modified|created)\s+)?today\b', caseSensitive: false),
        resolve: () => _DateRange(
          label: 'Today',
          minMs: todayStart.millisecondsSinceEpoch,
          maxMs: null,
        ),
      ),
      (
        regex: RegExp(r'\b(?:(?:modified|created)\s+)?yesterday\b', caseSensitive: false),
        resolve: () {
          final start = todayStart.subtract(const Duration(days: 1));
          return _DateRange(
            label: 'Yesterday',
            minMs: start.millisecondsSinceEpoch,
            maxMs: todayStart.millisecondsSinceEpoch - 1,
          );
        },
      ),
      (
        regex: RegExp(r'\b(?:(?:modified|created)\s+)?this\s+week\b', caseSensitive: false),
        resolve: () {
          final start = todayStart.subtract(Duration(days: now.weekday - 1));
          return _DateRange(
            label: 'This week',
            minMs: start.millisecondsSinceEpoch,
            maxMs: null,
          );
        },
      ),
      (
        regex: RegExp(r'\b(?:(?:modified|created)\s+)?last\s+week\b', caseSensitive: false),
        resolve: () {
          final thisWeekStart =
              todayStart.subtract(Duration(days: now.weekday - 1));
          final lastWeekStart = thisWeekStart.subtract(const Duration(days: 7));
          return _DateRange(
            label: 'Last week',
            minMs: lastWeekStart.millisecondsSinceEpoch,
            maxMs: thisWeekStart.millisecondsSinceEpoch - 1,
          );
        },
      ),
      (
        regex: RegExp(r'\b(?:(?:modified|created)\s+)?this\s+month\b', caseSensitive: false),
        resolve: () {
          final start = DateTime(now.year, now.month);
          return _DateRange(
            label: 'This month',
            minMs: start.millisecondsSinceEpoch,
            maxMs: null,
          );
        },
      ),
      (
        regex: RegExp(r'\b(?:(?:modified|created)\s+)?last\s+month\b', caseSensitive: false),
        resolve: () {
          final thisMonthStart = DateTime(now.year, now.month);
          final lastMonthStart = DateTime(now.year, now.month - 1);
          return _DateRange(
            label: 'Last month',
            minMs: lastMonthStart.millisecondsSinceEpoch,
            maxMs: thisMonthStart.millisecondsSinceEpoch - 1,
          );
        },
      ),
      (
        regex: RegExp(r'\b(?:(?:modified|created)\s+)?this\s+year\b', caseSensitive: false),
        resolve: () {
          final start = DateTime(now.year);
          return _DateRange(
            label: 'This year',
            minMs: start.millisecondsSinceEpoch,
            maxMs: null,
          );
        },
      ),
      (
        regex: RegExp(r'\b(?:(?:modified|created)\s+)?last\s+year\b', caseSensitive: false),
        resolve: () {
          final thisYearStart = DateTime(now.year);
          final lastYearStart = DateTime(now.year - 1);
          return _DateRange(
            label: 'Last year',
            minMs: lastYearStart.millisecondsSinceEpoch,
            maxMs: thisYearStart.millisecondsSinceEpoch - 1,
          );
        },
      ),
    ];

    for (final entry in patterns) {
      final match = entry.regex.firstMatch(input);
      if (match != null) {
        final range = entry.resolve();
        return _DateMatch(
          match: match,
          label: range.label,
          minMs: range.minMs,
          maxMs: range.maxMs,
        );
      }
    }
    return null;
  }

  static ({String path, String label})? _mapLocationToken(
    String token,
    String home,
  ) {
    if (home.isEmpty) {
      return null;
    }
    return switch (token) {
      'downloads' => (path: '$home/Downloads', label: 'Downloads'),
      'documents' => (path: '$home/Documents', label: 'Documents'),
      'pictures' || 'photos' => (path: '$home/Pictures', label: 'Pictures'),
      'videos' || 'movies' => (path: '$home/Videos', label: 'Videos'),
      'music' => (path: '$home/Music', label: 'Music'),
      'desktop' => (path: '$home/Desktop', label: 'Desktop'),
      _ => null,
    };
  }

  static ({
    String label,
    String? fileCategory,
    String? extensionFilter,
    FastNavigationCategory? targetCategory,
  })? _mapTypeToken(String token) {
    return switch (token) {
      'video' || 'videos' || 'movie' || 'movies' => (
          label: 'Video',
          fileCategory: 'video',
          extensionFilter: null,
          targetCategory: FastNavigationCategory.file,
        ),
      'photo' ||
      'photos' ||
      'image' ||
      'images' ||
      'picture' ||
      'pictures' ||
      'pic' ||
      'pics' =>
        (
          label: 'Image',
          fileCategory: 'image',
          extensionFilter: null,
          targetCategory: FastNavigationCategory.file,
        ),
      'audio' || 'music' || 'song' || 'songs' || 'track' || 'tracks' => (
          label: 'Audio',
          fileCategory: 'audio',
          extensionFilter: null,
          targetCategory: FastNavigationCategory.file,
        ),
      'document' || 'documents' || 'doc' || 'docs' => (
          label: 'Document',
          fileCategory: 'document',
          extensionFilter: null,
          targetCategory: FastNavigationCategory.file,
        ),
      'pdf' || 'pdfs' => (
          label: 'PDF',
          fileCategory: 'document',
          extensionFilter: '.pdf',
          targetCategory: FastNavigationCategory.file,
        ),
      'archive' || 'archives' || 'zip' || 'zips' => (
          label: 'Archive',
          fileCategory: 'archive',
          extensionFilter: null,
          targetCategory: FastNavigationCategory.file,
        ),
      'folder' || 'folders' || 'directory' || 'directories' => (
          label: 'Folder',
          fileCategory: null,
          extensionFilter: null,
          targetCategory: FastNavigationCategory.folder,
        ),
      'project' || 'projects' || 'repo' || 'repos' || 'repository' || 'repositories' => (
          label: 'Project',
          fileCategory: null,
          extensionFilter: null,
          targetCategory: FastNavigationCategory.project,
        ),
      'app' || 'apps' || 'application' || 'applications' => (
          label: 'App',
          fileCategory: null,
          extensionFilter: null,
          targetCategory: FastNavigationCategory.app,
        ),
      _ => null,
    };
  }
}

class _DateRange {
  const _DateRange({
    required this.label,
    required this.minMs,
    required this.maxMs,
  });

  final String label;
  final int? minMs;
  final int? maxMs;
}

class _DateMatch {
  const _DateMatch({
    required this.match,
    required this.label,
    required this.minMs,
    required this.maxMs,
  });

  final Match match;
  final String label;
  final int? minMs;
  final int? maxMs;
}
