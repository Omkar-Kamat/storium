import 'dart:convert';
import 'dart:io';

import '../database/models/filing_preference_entry.dart';
import '../database/repositories/filing_preferences_repository.dart';
import 'learned_filing_preferences_models.dart';
import 'settings_service.dart';

/// Pure-Dart service for recording local filing decisions, detecting clear
/// patterns, and suggesting destinations from remembered preferences.
abstract interface class LearnedFilingPreferencesService {
  /// Settings key storing recent local filing decision metadata (JSON list).
  static const String decisionHistoryKey = 'v2_filing_decision_history';

  /// Settings key storing dismissed one-time offer keys (JSON string list).
  static const String dismissedOffersKey = 'v2_filing_prompt_dismissed';

  /// Records one or more filing decisions locally and returns at most one
  /// [FilingPreferenceOffer] if a clear new pattern is detected.
  Future<FilingPreferenceOffer?> recordFilingDecisions(
    List<FilingItemMetadata> items, {
    required String destinationPath,
    String? destinationLabel,
  });

  /// Remembers [offer] in `filing_preferences` so it can be suggested later.
  Future<FilingPreferenceEntry> acceptOffer(FilingPreferenceOffer offer);

  /// Dismisses [offer] ("Not now") so it is not offered again.
  Future<void> dismissOffer(FilingPreferenceOffer offer);

  /// Returns the best remembered destination suggestion for [item], or `null`.
  Future<FilingDestinationSuggestion?> suggestDestination(
    FilingItemMetadata item,
  );

  /// Lists all remembered filing preferences.
  Future<List<FilingPreferenceEntry>> listPreferences();

  /// Updates an existing remembered preference.
  Future<FilingPreferenceEntry> updatePreference(
    FilingPreferenceEntry preference,
  );

  /// Deletes the remembered preference with [id].
  Future<void> deletePreference(int id);

  /// Opens a native folder picker for editing a preference destination.
  Future<String?> pickDestinationFolder({String? initialPath});
}

/// Default SQLite-backed implementation of [LearnedFilingPreferencesService].
class LocalLearnedFilingPreferencesService
    implements LearnedFilingPreferencesService {
  /// Creates a [LocalLearnedFilingPreferencesService].
  LocalLearnedFilingPreferencesService({
    required this.preferencesRepository,
    required this.settingsService,
    this.patternThreshold = defaultPatternThreshold,
    this.consistencyRatio = defaultConsistencyRatio,
    this.maxHistoryEntries = 500,
    this.folderPicker,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Default minimum number of consistent moves before offering to remember.
  static const int defaultPatternThreshold = 5;

  /// Minimum fraction of moves for a pattern that must share the destination.
  static const double defaultConsistencyRatio = 0.75;

  static const Set<String> _genericPrefixes = <String>{
    'img',
    'dsc',
    'vid',
    'mov',
    'doc',
    'file',
    'image',
    'photo',
    'video',
    'audio',
    'copy',
    'new',
    'untitled',
    'temp',
    'tmp',
    'download',
  };

  /// Repository persisting remembered preferences in `filing_preferences`.
  final FilingPreferencesRepository preferencesRepository;

  /// Local settings service storing decision history and dismissed offer keys.
  final SettingsService settingsService;

  /// Minimum consistent filing decisions required to offer a preference.
  final int patternThreshold;

  /// Minimum consistency ratio (`0.0`–`1.0`) required to offer a preference.
  final double consistencyRatio;

  /// Maximum number of recent filing decisions retained in local history.
  final int maxHistoryEntries;

  /// Optional native folder picker callback for editing preference destinations.
  final Future<String?> Function({String? initialPath})? folderPicker;
  final DateTime Function() _clock;

  @override
  Future<FilingPreferenceOffer?> recordFilingDecisions(
    List<FilingItemMetadata> items, {
    required String destinationPath,
    String? destinationLabel,
  }) async {
    if (items.isEmpty) {
      return null;
    }

    final normalizedDest = _normalizeDirPath(destinationPath);
    if (normalizedDest.isEmpty) {
      return null;
    }
    final resolvedDestLabel = (destinationLabel?.trim().isNotEmpty ?? false)
        ? destinationLabel!.trim()
        : _basename(normalizedDest);
    final now = _clock().toUtc();

    final history = await _loadHistory();
    final existingPrefs = await preferencesRepository.getAll();

    for (final item in items) {
      final metadata = _buildRecord(
        item,
        destinationPath: normalizedDest,
        destinationLabel: resolvedDestLabel,
        recordedAt: now,
      );
      history.add(metadata);

      // Reinforce any existing remembered preference that matches this move.
      for (final pref in existingPrefs) {
        if (_normalizeDirPath(pref.destinationPath) == normalizedDest &&
            _matchesPreference(item, metadata, pref)) {
          await preferencesRepository.recordUsage(
            FilingPreferenceEntry(
              pattern: pref.pattern,
              patternType: pref.patternType,
              destinationPath: pref.destinationPath,
              lastUsedAt: now,
              createdAt: pref.createdAt,
            ),
          );
        }
      }
    }

    if (history.length > maxHistoryEntries) {
      history.removeRange(0, history.length - maxHistoryEntries);
    }
    await _saveHistory(history);

    final refreshedPrefs = await preferencesRepository.getAll();
    final dismissed = await _loadDismissedOfferKeys();

    return _detectOffer(
      history: history,
      destinationPath: normalizedDest,
      destinationLabel: resolvedDestLabel,
      existingPrefs: refreshedPrefs,
      dismissedKeys: dismissed,
    );
  }

  @override
  Future<FilingPreferenceEntry> acceptOffer(FilingPreferenceOffer offer) {
    final now = _clock().toUtc();
    return preferencesRepository.recordUsage(
      FilingPreferenceEntry(
        pattern: offer.pattern,
        patternType: offer.patternType,
        destinationPath: offer.destinationPath,
        usageCount: offer.matchCount,
        lastUsedAt: now,
        createdAt: now,
      ),
    );
  }

  @override
  Future<void> dismissOffer(FilingPreferenceOffer offer) async {
    final dismissed = await _loadDismissedOfferKeys();
    if (dismissed.add(offer.offerKey)) {
      await _saveDismissedOfferKeys(dismissed);
    }
  }

  @override
  Future<FilingDestinationSuggestion?> suggestDestination(
    FilingItemMetadata item,
  ) async {
    final prefs = await preferencesRepository.getAll();
    final sourceFolder = _parentDir(item.filePath);
    final record = _buildRecord(
      item,
      destinationPath: '',
      destinationLabel: '',
      recordedAt: _clock().toUtc(),
    );

    FilingPreferenceEntry? best;
    var bestScore = -1;

    for (final pref in prefs) {
      final normalizedDest = _normalizeDirPath(pref.destinationPath);
      if (normalizedDest.isEmpty || normalizedDest == sourceFolder) {
        continue;
      }
      if (!_matchesPreference(item, record, pref)) {
        continue;
      }
      final specificity = _patternSpecificity(pref.patternType);
      if (best == null) {
        best = pref;
        bestScore = specificity;
        continue;
      }
      if (specificity > bestScore ||
          (specificity == bestScore &&
              (pref.usageCount > best.usageCount ||
                  (pref.usageCount == best.usageCount &&
                      pref.lastUsedAt.isAfter(best.lastUsedAt))))) {
        best = pref;
        bestScore = specificity;
      }
    }

    if (best != null) {
      final destLabel = _basename(_normalizeDirPath(best.destinationPath));
      final displayPattern = formatPatternDisplay(
        best.patternType,
        best.pattern,
      );
      return FilingDestinationSuggestion(
        preference: best,
        destinationPath: best.destinationPath,
        destinationLabel: destLabel,
        reasonLabel: 'Based on your preference for $displayPattern',
      );
    }

    return _suggestFromRecentHistory(
      item: item,
      record: record,
      sourceFolder: sourceFolder,
    );
  }

  Future<FilingDestinationSuggestion?> _suggestFromRecentHistory({
    required FilingItemMetadata item,
    required FilingDecisionRecord record,
    required String sourceFolder,
  }) async {
    final history = await _loadHistory();
    if (history.length < 2) {
      return null;
    }
    final dismissed = await _loadDismissedOfferKeys();
    final candidates = <_PatternCandidate>[];

    if (record.namePattern != null && record.namePattern!.isNotEmpty) {
      candidates.add(
        _PatternCandidate(
          patternType: FilingPatternType.keyword.storageValue,
          pattern: record.namePattern!,
          matcher: (h) => h.namePattern == record.namePattern,
        ),
      );
    }
    if (record.extension.isNotEmpty) {
      candidates.add(
        _PatternCandidate(
          patternType: FilingPatternType.extension.storageValue,
          pattern: record.extension,
          matcher: (h) => h.extension == record.extension,
        ),
      );
    }
    if (record.fileType.isNotEmpty && record.fileType != 'other') {
      candidates.add(
        _PatternCandidate(
          patternType: FilingPatternType.fileType.storageValue,
          pattern: record.fileType,
          matcher: (h) => h.fileType == record.fileType,
        ),
      );
    }

    for (final candidate in candidates) {
      final matching = history.where(candidate.matcher).toList(growable: false);
      if (matching.length < 2) {
        continue;
      }
      final countsByDest = <String, int>{};
      DateTime? latestAt;
      for (final h in matching) {
        final dest = _normalizeDirPath(h.destinationPath);
        if (dest.isEmpty || dest == sourceFolder) {
          continue;
        }
        countsByDest[dest] = (countsByDest[dest] ?? 0) + 1;
        if (latestAt == null || h.recordedAt.isAfter(latestAt)) {
          latestAt = h.recordedAt;
        }
      }
      if (countsByDest.isEmpty) {
        continue;
      }
      String? topDest;
      var topCount = 0;
      for (final entry in countsByDest.entries) {
        if (entry.value > topCount) {
          topDest = entry.key;
          topCount = entry.value;
        }
      }
      if (topDest == null || topCount < 2) {
        continue;
      }
      final ratio = topCount / matching.length;
      if (ratio < 0.70) {
        continue;
      }
      final offerKey =
          '${candidate.patternType}:${candidate.pattern}:$topDest';
      if (dismissed.contains(offerKey)) {
        continue;
      }
      final now = latestAt ?? _clock().toUtc();
      final displayPattern = formatPatternDisplay(
        candidate.patternType,
        candidate.pattern,
      );
      return FilingDestinationSuggestion(
        preference: FilingPreferenceEntry(
          pattern: candidate.pattern,
          patternType: candidate.patternType,
          destinationPath: topDest,
          usageCount: topCount,
          lastUsedAt: now,
          createdAt: now,
        ),
        destinationPath: topDest,
        destinationLabel: _basename(topDest),
        reasonLabel:
            'Learned from $topCount recent moves for $displayPattern',
      );
    }
    return null;
  }

  @override
  Future<List<FilingPreferenceEntry>> listPreferences() {
    return preferencesRepository.getAll();
  }

  @override
  Future<FilingPreferenceEntry> updatePreference(
    FilingPreferenceEntry preference,
  ) {
    final trimmedPattern = preference.pattern.trim();
    final normalizedDest = _normalizeDirPath(preference.destinationPath);
    if (trimmedPattern.isEmpty || normalizedDest.isEmpty) {
      throw ArgumentError('Pattern and destination folder cannot be empty.');
    }
    return preferencesRepository.update(
      preference.copyWith(
        pattern: trimmedPattern,
        destinationPath: normalizedDest,
        lastUsedAt: _clock().toUtc(),
      ),
    );
  }

  @override
  Future<void> deletePreference(int id) {
    return preferencesRepository.deleteById(id);
  }

  @override
  Future<String?> pickDestinationFolder({String? initialPath}) async {
    final picker = folderPicker;
    if (picker == null) {
      return null;
    }
    return picker(initialPath: initialPath);
  }

  /// Extracts a simple, deterministic name pattern from [fileName], or `null`.
  static String? extractNamePattern(String fileName) {
    final dotIndex = fileName.lastIndexOf('.');
    final stem = (dotIndex > 0 ? fileName.substring(0, dotIndex) : fileName)
        .toLowerCase()
        .trim();
    if (stem.isEmpty) {
      return null;
    }

    const keywordPatterns = <String, List<String>>{
      'screenshot': <String>[
        'screenshot',
        'screen_shot',
        'screen shot',
        'screencap',
        'screen_capture',
        'screen capture',
      ],
      'receipt': <String>['receipt'],
      'invoice': <String>['invoice'],
      'wallpaper': <String>['wallpaper'],
      'recording': <String>['recording', 'voice_note', 'voice note', 'voicemail'],
      'scan': <String>['scan', 'scanned'],
      'backup': <String>['backup'],
      'report': <String>['report'],
      'statement': <String>['statement'],
      'ticket': <String>['ticket'],
      'contract': <String>['contract'],
    };

    for (final entry in keywordPatterns.entries) {
      for (final needle in entry.value) {
        if (stem.contains(needle)) {
          return entry.key;
        }
      }
    }

    final tokens = stem.split(RegExp(r'[-_\s.]+'));
    if (tokens.isNotEmpty) {
      final first = tokens.first;
      if (RegExp(r'^[a-z]{3,}$').hasMatch(first) &&
          !_genericPrefixes.contains(first)) {
        return first;
      }
    }
    return null;
  }

  /// Formats a human-friendly plural label for a pattern.
  static String formatPatternDisplay(String patternType, String pattern) {
    final type = FilingPatternType.fromStorageValue(patternType);
    switch (type) {
      case FilingPatternType.keyword:
        final clean = pattern.trim();
        if (clean.isEmpty) {
          return 'matching files';
        }
        return clean.endsWith('s') ? clean : '${clean}s';
      case FilingPatternType.extension:
        final ext = pattern.startsWith('.') ? pattern : '.$pattern';
        return '$ext files';
      case FilingPatternType.sourceFolder:
        return 'files from ${_basename(pattern)}';
      case FilingPatternType.fileType:
        return switch (pattern.toLowerCase()) {
          'photo' => 'photos',
          'video' => 'videos',
          'audio' => 'audio files',
          'document' => 'documents',
          'archive' => 'archives',
          _ => 'files',
        };
    }
  }

  FilingPreferenceOffer? _detectOffer({
    required List<FilingDecisionRecord> history,
    required String destinationPath,
    required String destinationLabel,
    required List<FilingPreferenceEntry> existingPrefs,
    required Set<String> dismissedKeys,
  }) {
    // Check candidate pattern types in order of specificity.
    final candidates = <_PatternCandidate>[];

    // 1. Name pattern (keyword)
    final recentForDest = history
        .where((r) => r.destinationPath == destinationPath)
        .toList(growable: false);
    if (recentForDest.isEmpty) {
      return null;
    }
    final latest = recentForDest.last;

    if (latest.namePattern != null && latest.namePattern!.isNotEmpty) {
      candidates.add(
        _PatternCandidate(
          patternType: FilingPatternType.keyword.storageValue,
          pattern: latest.namePattern!,
          matcher: (r) => r.namePattern == latest.namePattern,
        ),
      );
    }

    // 2. File extension
    if (latest.extension.isNotEmpty) {
      candidates.add(
        _PatternCandidate(
          patternType: FilingPatternType.extension.storageValue,
          pattern: latest.extension,
          matcher: (r) => r.extension == latest.extension,
        ),
      );
    }

    // 3. Source folder
    if (latest.sourceFolderLabel.isNotEmpty) {
      candidates.add(
        _PatternCandidate(
          patternType: FilingPatternType.sourceFolder.storageValue,
          pattern: latest.sourceFolder,
          matcher: (r) => r.sourceFolder == latest.sourceFolder,
        ),
      );
    }

    // 4. Broad file type
    candidates.add(
      _PatternCandidate(
        patternType: FilingPatternType.fileType.storageValue,
        pattern: latest.fileType,
        matcher: (r) => r.fileType == latest.fileType,
      ),
    );

    for (final candidate in candidates) {
      final matchingAll = history.where(candidate.matcher).toList();
      final matchingDestCount = matchingAll
          .where((r) => r.destinationPath == destinationPath)
          .length;
      if (matchingDestCount < patternThreshold) {
        continue;
      }
      final ratio = matchingDestCount / matchingAll.length;
      if (ratio < consistencyRatio) {
        continue;
      }

      final alreadyRemembered = existingPrefs.any(
        (pref) =>
            pref.patternType == candidate.patternType &&
            pref.pattern.toLowerCase() == candidate.pattern.toLowerCase() &&
            _normalizeDirPath(pref.destinationPath) == destinationPath,
      );
      if (alreadyRemembered) {
        return null;
      }

      final patternLabel = formatPatternDisplay(
        candidate.patternType,
        candidate.pattern,
      );
      final offer = FilingPreferenceOffer(
        pattern: candidate.pattern,
        patternType: candidate.patternType,
        patternLabel: patternLabel,
        promptText: 'Remember this destination for future $patternLabel?',
        destinationPath: destinationPath,
        destinationLabel: destinationLabel,
        matchCount: matchingDestCount,
      );
      if (dismissedKeys.contains(offer.offerKey)) {
        return null;
      }
      return offer;
    }

    return null;
  }

  FilingDecisionRecord _buildRecord(
    FilingItemMetadata item, {
    required String destinationPath,
    required String destinationLabel,
    required DateTime recordedAt,
  }) {
    final sourceFolder = _parentDir(item.filePath);
    final sourceLabel = (item.sourceFolderLabel?.trim().isNotEmpty ?? false)
        ? item.sourceFolderLabel!.trim()
        : _basename(sourceFolder);
    return FilingDecisionRecord(
      fileType: item.fileType.toLowerCase(),
      extension: _extension(item.fileName),
      sourceFolder: sourceFolder,
      sourceFolderLabel: sourceLabel,
      namePattern: extractNamePattern(item.fileName),
      destinationPath: destinationPath,
      destinationLabel: destinationLabel,
      recordedAt: recordedAt,
    );
  }

  bool _matchesPreference(
    FilingItemMetadata item,
    FilingDecisionRecord record,
    FilingPreferenceEntry pref,
  ) {
    final pattern = pref.pattern.trim().toLowerCase();
    if (pattern.isEmpty) {
      return false;
    }
    return switch (FilingPatternType.fromStorageValue(pref.patternType)) {
      FilingPatternType.keyword =>
        record.namePattern == pattern ||
            item.fileName.toLowerCase().contains(pattern),
      FilingPatternType.extension =>
        record.extension == (pattern.startsWith('.') ? pattern : '.$pattern'),
      FilingPatternType.sourceFolder =>
        _normalizeDirPath(pref.pattern) == record.sourceFolder ||
            record.sourceFolderLabel.toLowerCase() == pattern,
      FilingPatternType.fileType => record.fileType == pattern,
    };
  }

  int _patternSpecificity(String patternType) {
    return switch (FilingPatternType.fromStorageValue(patternType)) {
      FilingPatternType.keyword => 4,
      FilingPatternType.extension => 3,
      FilingPatternType.sourceFolder => 2,
      FilingPatternType.fileType => 1,
    };
  }

  Future<List<FilingDecisionRecord>> _loadHistory() async {
    final raw = await settingsService.getString(
      LearnedFilingPreferencesService.decisionHistoryKey,
    );
    if (raw == null || raw.trim().isEmpty) {
      return <FilingDecisionRecord>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return <FilingDecisionRecord>[];
      }
      return decoded
          .whereType<Map<String, Object?>>()
          .map(FilingDecisionRecord.fromJson)
          .toList();
    } catch (_) {
      return <FilingDecisionRecord>[];
    }
  }

  Future<void> _saveHistory(List<FilingDecisionRecord> history) {
    final encoded = jsonEncode(
      history.map((e) => e.toJson()).toList(growable: false),
    );
    return settingsService.setString(
      LearnedFilingPreferencesService.decisionHistoryKey,
      encoded,
    );
  }

  Future<Set<String>> _loadDismissedOfferKeys() async {
    final raw = await settingsService.getString(
      LearnedFilingPreferencesService.dismissedOffersKey,
    );
    if (raw == null || raw.trim().isEmpty) {
      return <String>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return <String>{};
      }
      return decoded.whereType<String>().toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> _saveDismissedOfferKeys(Set<String> keys) {
    return settingsService.setString(
      LearnedFilingPreferencesService.dismissedOffersKey,
      jsonEncode(keys.toList(growable: false)),
    );
  }

  static String _extension(String fileName) {
    final dotIndex = fileName.lastIndexOf('.');
    if (dotIndex <= 0 || dotIndex == fileName.length - 1) {
      return '';
    }
    return fileName.substring(dotIndex).toLowerCase();
  }

  static String _parentDir(String filePath) {
    final normalized = _normalizeDirPath(File(filePath).parent.path);
    return normalized;
  }

  static String _normalizeDirPath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty || trimmed == '/') {
      return trimmed;
    }
    return trimmed.replaceAll(RegExp(r'/+$'), '');
  }

  static String _basename(String path) {
    final normalized = _normalizeDirPath(path);
    if (normalized.isEmpty || normalized == '/') {
      return normalized;
    }
    final idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }
}

class _PatternCandidate {
  const _PatternCandidate({
    required this.patternType,
    required this.pattern,
    required this.matcher,
  });

  final String patternType;
  final String pattern;
  final bool Function(FilingDecisionRecord record) matcher;
}
