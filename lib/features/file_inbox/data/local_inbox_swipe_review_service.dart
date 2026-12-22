import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/database/models/inbox_item_entry.dart';
import '../../../core/database/repositories/favourite_folders_repository.dart';
import '../../../core/database/repositories/inbox_items_repository.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/database/repositories/reviewed_markers_repository.dart';
import '../../../core/services/learned_filing_preferences_models.dart';
import '../../../core/services/learned_filing_preferences_service.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../../core/services/safe_file_mover.dart';
import '../../../core/services/settings_service.dart';
import '../domain/file_inbox_models.dart';
import '../domain/file_inbox_service.dart';
import '../domain/inbox_swipe_review_models.dart';
import '../domain/inbox_swipe_review_service.dart';

/// Pure-Dart [InboxSwipeReviewService] backed by [FileInboxService],
/// [FavouriteFoldersRepository], [SafeFileMover], [InboxItemsRepository], and
/// [SettingsService].
class LocalInboxSwipeReviewService implements InboxSwipeReviewService {
  /// Creates a [LocalInboxSwipeReviewService].
  LocalInboxSwipeReviewService({
    required this.fileInboxService,
    required this.favouriteFoldersRepository,
    required this.inboxItemsRepository,
    required this.reviewedMarkersRepository,
    required this.safeFileMover,
    required this.settingsService,
    this.protectedLocationsRepository,
    this.learnedFilingPreferencesService,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const int _maxFullImageBytes = 25 * 1024 * 1024;
  static const int _maxTextPreviewBytes = 16 * 1024;

  static const Set<String> _textExtensions = <String>{
    'txt',
    'md',
    'markdown',
    'json',
    'yaml',
    'yml',
    'csv',
    'tsv',
    'log',
    'xml',
    'html',
    'htm',
    'css',
    'js',
    'ts',
    'dart',
    'py',
    'sh',
    'bash',
    'zsh',
    'conf',
    'cfg',
    'ini',
    'toml',
    'sql',
  };

  /// File Inbox service for keep/Recovery/preview delegation.
  final FileInboxService fileInboxService;

  /// Repository storing favourite filing folders.
  final FavouriteFoldersRepository favouriteFoldersRepository;

  /// Repository storing inbox item review statuses.
  final InboxItemsRepository inboxItemsRepository;

  /// Repository storing keep-in-place reviewed markers.
  final ReviewedMarkersRepository reviewedMarkersRepository;

  /// Safe file mover for filing and undoing moves.
  final SafeFileMover safeFileMover;

  /// Settings service for persisting resumable session state.
  final SettingsService settingsService;

  /// Optional repository of user-protected locations.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Optional learned filing preferences service for recording habits & suggestions.
  final LearnedFilingPreferencesService? learnedFilingPreferencesService;

  final DateTime Function() _clock;

  @override
  Future<List<FavouriteFolderEntry>> getFavouriteFolders() {
    return favouriteFoldersRepository.getAll();
  }

  @override
  Future<FavouriteFolderEntry> addFavouriteFolder({
    required String path,
    String? label,
  }) async {
    final normalizedPath = _normalizeDirPath(path);
    if (normalizedPath.isEmpty) {
      throw ArgumentError('Folder path cannot be empty.');
    }
    final dir = Directory(normalizedPath);
    if (!await dir.exists()) {
      throw FileSystemException('Folder does not exist', normalizedPath);
    }

    final existing = await favouriteFoldersRepository.getAll();
    final existingMatch = existing.where((e) => e.path == normalizedPath);
    if (existingMatch.isNotEmpty) {
      return existingMatch.first;
    }

    final nextOrder = existing.isEmpty
        ? 0
        : existing.map((e) => e.sortOrder).reduce((a, b) => a > b ? a : b) + 1;
    final resolvedLabel = (label?.trim().isNotEmpty ?? false)
        ? label!.trim()
        : _basename(normalizedPath);

    final entry = FavouriteFolderEntry(
      path: normalizedPath,
      label: resolvedLabel,
      sortOrder: nextOrder,
      createdAt: _clock().toUtc(),
    );
    await favouriteFoldersRepository.upsert(entry);
    return entry;
  }

  @override
  Future<FavouriteFolderEntry> createAndAddFavouriteFolder({
    required String parentPath,
    required String folderName,
  }) async {
    final trimmedName = folderName.trim();
    if (trimmedName.isEmpty ||
        trimmedName.contains('/') ||
        trimmedName.contains('\\') ||
        trimmedName == '.' ||
        trimmedName == '..') {
      throw ArgumentError('Please enter a valid folder name.');
    }

    final normalizedParent = _normalizeDirPath(parentPath);
    if (normalizedParent.isEmpty) {
      throw ArgumentError('Parent folder cannot be empty.');
    }

    final newPath = normalizedParent == '/'
        ? '/$trimmedName'
        : '$normalizedParent/$trimmedName';
    final dir = Directory(newPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    return addFavouriteFolder(path: newPath, label: trimmedName);
  }

  @override
  Future<void> removeFavouriteFolder(String path) {
    return favouriteFoldersRepository.remove(_normalizeDirPath(path));
  }

  @override
  Future<String?> pickFolder({String? initialPath}) {
    return fileInboxService.pickFolder(initialPath: initialPath);
  }

  @override
  Future<InboxFileMoveResult> fileItemsToFolder(
    List<FileInboxItem> items, {
    required FavouriteFolderEntry target,
  }) async {
    final moved = <InboxFiledRecord>[];
    final failures = <String>[];
    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
    );

    for (final item in items) {
      final protectedMatch = checker.check(
        item.path,
        operation: ProtectedOperation.filing,
      );
      if (protectedMatch != null) {
        failures.add('${item.name}: ${protectedMatch.reason}');
        continue;
      }
      try {
        final moveRecord = await safeFileMover.moveFile(
          sourcePath: item.path,
          destinationDir: target.path,
          actionType: 'move_to_folder',
          extraUndoData: <String, Object?>{'targetLabel': target.label},
        );
        await inboxItemsRepository.markReviewed(
          item.path,
          reviewStatus: 'filed',
          reviewAction: 'filed',
          reviewedAt: _clock().toUtc(),
        );
        await reviewedMarkersRepository.remove(item.path);
        moved.add(
          InboxFiledRecord(
            item: item,
            destinationFolder: target.path,
            moveRecord: moveRecord,
          ),
        );
      } catch (error) {
        failures.add('${item.name}: $error');
      }
    }

    FilingPreferenceOffer? offer;
    final learned = learnedFilingPreferencesService;
    if (learned != null && moved.isNotEmpty) {
      offer = await learned.recordFilingDecisions(
        moved
            .map(
              (record) => FilingItemMetadata(
                filePath: record.item.path,
                fileName: record.item.name,
                fileType: record.item.kind.storageValue,
                sourceFolderLabel: record.item.sourceFolderLabel,
              ),
            )
            .toList(growable: false),
        destinationPath: target.path,
        destinationLabel: target.label,
      );
    }

    return InboxFileMoveResult(
      moved: moved,
      failures: failures,
      preferenceOffer: offer,
    );
  }

  @override
  Future<void> undoFiledMoves(List<InboxFiledRecord> records) async {
    for (final record in records.reversed) {
      final restoredPath = await safeFileMover.undoMove(record.moveRecord);
      await inboxItemsRepository.upsert(
        InboxItemEntry(
          path: restoredPath,
          source: record.item.sourceFolderLabel,
          name: record.item.name,
          mediaType: record.item.kind.storageValue,
          sizeBytes: record.item.sizeBytes,
          modifiedAt: record.item.modifiedAt,
          detectedAt: record.item.detectedAt,
        ),
      );
    }
  }

  @override
  Future<List<FileInboxUndoToken>> keepItemsInPlace(
    List<FileInboxItem> items,
  ) async {
    final tokens = <FileInboxUndoToken>[];
    for (final item in items) {
      tokens.add(await fileInboxService.keepInPlace(item));
    }
    return tokens;
  }

  @override
  Future<void> undoKeepTokens(List<FileInboxUndoToken> tokens) async {
    for (final token in tokens.reversed) {
      await fileInboxService.undoAction(token);
    }
  }

  @override
  Future<List<FileInboxUndoToken>> moveTrayToRecovery(
    List<FileInboxItem> items,
  ) async {
    final tokens = <FileInboxUndoToken>[];
    for (final item in items) {
      tokens.add(await fileInboxService.moveToRecovery(item));
    }
    return tokens;
  }

  @override
  Future<void> undoRecoveryTokens(List<FileInboxUndoToken> tokens) async {
    for (final token in tokens.reversed) {
      await fileInboxService.undoAction(token);
    }
  }

  @override
  Future<Uint8List?> loadPreviewBytes(FileInboxItem item) {
    return fileInboxService.loadPreviewBytes(item);
  }

  @override
  Future<InboxFullPreviewData> loadFullPreview(FileInboxItem item) async {
    final file = File(item.path);
    if (!await file.exists()) {
      return InboxFullPreviewData(
        item: item,
        errorMessage: 'File no longer exists on disk.',
      );
    }

    if (item.kind == FileInboxKind.photo) {
      try {
        final stat = await file.stat();
        if (stat.size > _maxFullImageBytes) {
          return InboxFullPreviewData(
            item: item,
            errorMessage:
                'Full-size preview is skipped for images over 25 MB.',
          );
        }
        final bytes = await file.readAsBytes();
        return InboxFullPreviewData(item: item, imageBytes: bytes);
      } catch (error) {
        return InboxFullPreviewData(
          item: item,
          errorMessage: 'Could not load full image: $error',
        );
      }
    }

    if (item.kind == FileInboxKind.document) {
      final ext = _extensionLower(item.name);
      if (ext == 'pdf') {
        final pdfText = await _tryExtractPdfText(item.path);
        if (pdfText != null && pdfText.isNotEmpty) {
          final truncated = pdfText.length > _maxTextPreviewBytes;
          return InboxFullPreviewData(
            item: item,
            textPreview: truncated
                ? pdfText.substring(0, _maxTextPreviewBytes)
                : pdfText,
            isTruncated: truncated,
          );
        }
        return InboxFullPreviewData(item: item);
      }
      if (_textExtensions.contains(ext)) {
        try {
          final bytes = await file
              .openRead(0, _maxTextPreviewBytes + 1)
              .fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
          final truncated = bytes.length > _maxTextPreviewBytes;
          final slice = truncated
              ? bytes.sublist(0, _maxTextPreviewBytes)
              : bytes;
          final text = utf8.decode(slice, allowMalformed: true);
          return InboxFullPreviewData(
            item: item,
            textPreview: text,
            isTruncated: truncated,
          );
        } catch (error) {
          return InboxFullPreviewData(
            item: item,
            errorMessage: 'Could not read document preview: $error',
          );
        }
      }
    }

    return InboxFullPreviewData(item: item);
  }

  Future<String?> _tryExtractPdfText(String path) async {
    try {
      final result = await Process.run('pdftotext', <String>[
        '-l',
        '3',
        path,
        '-',
      ]);
      if (result.exitCode == 0 && result.stdout is String) {
        return (result.stdout as String).trim();
      }
    } catch (_) {
      // pdftotext is optional; fall back to metadata card cleanly.
    }
    return null;
  }

  @override
  Future<InboxSwipeSessionState?> loadSessionState() async {
    final raw = await settingsService.getString(
      InboxSwipeReviewService.sessionStateKey,
    );
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        return InboxSwipeSessionState.fromJson(decoded);
      }
      if (decoded is Map) {
        return InboxSwipeSessionState.fromJson(
          decoded.map((k, v) => MapEntry(k.toString(), v)),
        );
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  @override
  Future<void> saveSessionState(InboxSwipeSessionState state) {
    return settingsService.setString(
      InboxSwipeReviewService.sessionStateKey,
      jsonEncode(state.toJson()),
    );
  }

  @override
  Future<void> clearSessionState() {
    return settingsService.setString(
      InboxSwipeReviewService.sessionStateKey,
      '',
    );
  }

  @override
  Future<void> openInFolder(String filePath) {
    return fileInboxService.openInFolder(filePath);
  }

  @override
  Future<FilingDestinationSuggestion?> suggestDestination(
    FileInboxItem item,
  ) async {
    final learned = learnedFilingPreferencesService;
    if (learned == null) {
      return null;
    }
    return learned.suggestDestination(
      FilingItemMetadata(
        filePath: item.path,
        fileName: item.name,
        fileType: item.kind.storageValue,
        sourceFolderLabel: item.sourceFolderLabel,
      ),
    );
  }

  @override
  Future<void> acceptPreferenceOffer(FilingPreferenceOffer offer) async {
    await learnedFilingPreferencesService?.acceptOffer(offer);
  }

  @override
  Future<void> dismissPreferenceOffer(FilingPreferenceOffer offer) async {
    await learnedFilingPreferencesService?.dismissOffer(offer);
  }

  String _normalizeDirPath(String path) {
    var normalized = path.trim();
    while (normalized.length > 1 && normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  String _basename(String path) {
    final idx = path.lastIndexOf('/');
    if (idx < 0 || idx == path.length - 1) {
      return path;
    }
    return path.substring(idx + 1);
  }

  String _extensionLower(String name) {
    final idx = name.lastIndexOf('.');
    if (idx < 0 || idx == name.length - 1) {
      return '';
    }
    return name.substring(idx + 1).toLowerCase();
  }
}
