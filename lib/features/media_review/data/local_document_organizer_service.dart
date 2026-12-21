import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/database/repositories/action_log_repository.dart';
import '../../../core/services/safe_file_mover.dart';
import '../../../core/services/safe_trash_service.dart';
import '../domain/document_models.dart';
import '../domain/document_organizer_service.dart';
import '../domain/media_index_service.dart';

/// Local isolate-backed implementation of [DocumentOrganizerService].
class LocalDocumentOrganizerService implements DocumentOrganizerService {
  /// Creates a [LocalDocumentOrganizerService].
  LocalDocumentOrganizerService({
    required this.safeTrashService,
    required ActionLogRepository actionLogRepository,
    this.mediaIndexService,
    SafeFileMover? fileMover,
    this.pdftotextExecutable = 'pdftotext',
  }) : _fileMover =
            fileMover ?? SafeFileMover(actionLogRepository: actionLogRepository);

  /// Safe Trash service for confirmed deletions.
  final SafeTrashService safeTrashService;

  /// Optional media index service for excluded folder configuration.
  final MediaIndexService? mediaIndexService;
  final SafeFileMover _fileMover;

  /// Executable name or path for `pdftotext`.
  final String pdftotextExecutable;

  static const int _maxPreviewBytes = 32 * 1024;
  static const int _maxPreviewChars = 4000;

  static const Map<String, DocumentType> _extensionMap = <String, DocumentType>{
    'pdf': DocumentType.pdf,
    'txt': DocumentType.textAndNotes,
    'md': DocumentType.textAndNotes,
    'rtf': DocumentType.textAndNotes,
    'log': DocumentType.textAndNotes,
    'csv': DocumentType.spreadsheet,
    'tsv': DocumentType.spreadsheet,
    'xlsx': DocumentType.spreadsheet,
    'xls': DocumentType.spreadsheet,
    'ods': DocumentType.spreadsheet,
    'doc': DocumentType.office,
    'docx': DocumentType.office,
    'odt': DocumentType.office,
    'ppt': DocumentType.office,
    'pptx': DocumentType.office,
    'odp': DocumentType.office,
    'json': DocumentType.dataAndConfig,
    'yaml': DocumentType.dataAndConfig,
    'yml': DocumentType.dataAndConfig,
    'xml': DocumentType.dataAndConfig,
    'toml': DocumentType.dataAndConfig,
    'ini': DocumentType.dataAndConfig,
    'conf': DocumentType.dataAndConfig,
  };

  /// Classifies [path] as a [DocumentType], or `null` if not a supported document.
  static DocumentType? classifyPath(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0 || dot == path.length - 1) {
      return null;
    }
    final ext = path.substring(dot + 1).toLowerCase();
    return _extensionMap[ext];
  }

  @override
  Future<DocumentScanResult> scanDocuments({List<String>? folders}) async {
    final config = await mediaIndexService?.loadConfig();
    final included = folders ?? await _resolveDefaultFolders();
    final excluded = config?.excludedFolders ?? const <String>[];

    final request = _DocScanRequest(
      includedFolders: included,
      excludedFolders: excluded,
      nowMs: DateTime.now().millisecondsSinceEpoch,
    );
    return Isolate.run(() => _runDocumentScanIsolate(request));
  }

  Future<List<String>> _resolveDefaultFolders() async {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) {
      return const <String>[];
    }
    final candidates = <String>[
      '$home/Documents',
      '$home/Downloads',
    ];
    final existing = <String>[];
    for (final path in candidates) {
      if (await Directory(path).exists()) {
        existing.add(path);
      }
    }
    return existing;
  }

  @override
  Future<DocumentPreview> loadPreview(DocumentItem item) async {
    final file = File(item.path);
    if (!await file.exists()) {
      return DocumentPreview(
        path: item.path,
        isPdf: item.type == DocumentType.pdf,
        errorMessage: 'File no longer exists.',
      );
    }

    if (item.type == DocumentType.pdf) {
      return _loadPdfPreview(item.path);
    }

    if (_isTextPreviewable(item.extension)) {
      return _loadTextPreview(item.path);
    }

    return DocumentPreview(
      path: item.path,
      isPdf: false,
      errorMessage:
          'Inline preview is not available for .${item.extension} binary files.',
    );
  }

  bool _isTextPreviewable(String ext) {
    return const <String>{
      'txt',
      'md',
      'log',
      'csv',
      'tsv',
      'json',
      'yaml',
      'yml',
      'xml',
      'toml',
      'ini',
      'conf',
      'rtf',
    }.contains(ext.toLowerCase());
  }

  Future<DocumentPreview> _loadTextPreview(String path) async {
    try {
      final bytes = await File(path).openRead(0, _maxPreviewBytes).fold<List<int>>(
            <int>[],
            (acc, chunk) => acc..addAll(chunk),
          );
      var text = utf8.decode(bytes, allowMalformed: true);
      final fileLen = await File(path).length();
      var truncated = fileLen > _maxPreviewBytes;
      if (text.length > _maxPreviewChars) {
        text = text.substring(0, _maxPreviewChars);
        truncated = true;
      }
      return DocumentPreview(
        path: path,
        isPdf: false,
        textContent: text,
        isTruncated: truncated,
      );
    } catch (error) {
      return DocumentPreview(
        path: path,
        isPdf: false,
        errorMessage: 'Could not read text preview: $error',
      );
    }
  }

  Future<DocumentPreview> _loadPdfPreview(String path) async {
    try {
      final result = await Process.run(pdftotextExecutable, <String>[
        '-f',
        '1',
        '-l',
        '3',
        path,
        '-',
      ]);
      if (result.exitCode == 0) {
        var text = (result.stdout as String).trim();
        if (text.isNotEmpty) {
          var truncated = false;
          if (text.length > _maxPreviewChars) {
            text = text.substring(0, _maxPreviewChars);
            truncated = true;
          }
          return DocumentPreview(
            path: path,
            isPdf: true,
            textContent: text,
            isTruncated: truncated,
          );
        }
      }
    } catch (_) {
      // pdftotext optional; fall back to pure-Dart PDF text stream parser.
    }

    try {
      final bytes = await File(path).openRead(0, 128 * 1024).fold<List<int>>(
            <int>[],
            (acc, chunk) => acc..addAll(chunk),
          );
      final raw = latin1.decode(bytes, allowInvalid: true);
      final extracted = extractPdfTextFallback(raw);
      if (extracted.isNotEmpty) {
        return DocumentPreview(
          path: path,
          isPdf: true,
          textContent: extracted,
        );
      }
      return DocumentPreview(
        path: path,
        isPdf: true,
        errorMessage:
            'No extractable text found in PDF (it may be scanned or compressed).',
      );
    } catch (error) {
      return DocumentPreview(
        path: path,
        isPdf: true,
        errorMessage: 'Could not read PDF preview: $error',
      );
    }
  }

  /// Extracts literal `(text) Tj` / `TJ` strings from uncompressed PDF streams
  /// when `pdftotext` is unavailable.
  static String extractPdfTextFallback(String rawPdf) {
    final buffer = StringBuffer();
    final tjRegex = RegExp(r'\(([^()\\]*(?:\\.[^()\\]*)*)\)\s*Tj');
    for (final match in tjRegex.allMatches(rawPdf)) {
      final snippet = match.group(1);
      if (snippet != null && snippet.trim().isNotEmpty) {
        if (buffer.isNotEmpty) {
          buffer.writeln();
        }
        buffer.write(snippet.replaceAll(r'\(', '(').replaceAll(r'\)', ')'));
      }
      if (buffer.length >= _maxPreviewChars) {
        break;
      }
    }
    return buffer.toString().trim();
  }

  @override
  Future<List<TrashIndexEntry>> moveToTrash(List<DocumentItem> items) async {
    final entries = <TrashIndexEntry>[];
    for (final item in items) {
      entries.add(await safeTrashService.moveToHolding(item.path));
    }
    return entries;
  }

  @override
  Future<void> undoTrash(List<TrashIndexEntry> entries) async {
    for (final entry in entries.reversed) {
      await safeTrashService.restore(entry);
    }
  }

  @override
  Future<List<SafeMoveRecord>> moveToFolder(
    List<DocumentItem> items, {
    required String destinationDir,
  }) async {
    final records = <SafeMoveRecord>[];
    for (final item in items) {
      records.add(
        await _fileMover.moveFile(
          sourcePath: item.path,
          destinationDir: destinationDir,
          actionType: 'move_document',
        ),
      );
    }
    return records;
  }

  @override
  Future<void> undoMove(List<SafeMoveRecord> records) async {
    for (final record in records.reversed) {
      await _fileMover.undoMove(record);
    }
  }
}

class _DocScanRequest {
  const _DocScanRequest({
    required this.includedFolders,
    required this.excludedFolders,
    required this.nowMs,
  });

  final List<String> includedFolders;
  final List<String> excludedFolders;
  final int nowMs;
}

Future<DocumentScanResult> _runDocumentScanIsolate(
  _DocScanRequest request,
) async {
  final now = DateTime.fromMillisecondsSinceEpoch(request.nowMs);
  final excludedPrefixes = request.excludedFolders
      .map(_normalizePath)
      .where((p) => p.isNotEmpty)
      .toSet();

  final scannedFolders = <String>[];
  final items = <DocumentItem>[];
  final seenPaths = <String>{};

  for (final rootPath in request.includedFolders) {
    final normalizedRoot = _normalizePath(rootPath);
    if (normalizedRoot.isEmpty || _isExcluded(normalizedRoot, excludedPrefixes)) {
      continue;
    }
    final rootDir = Directory(normalizedRoot);
    if (!await rootDir.exists()) {
      continue;
    }
    scannedFolders.add(normalizedRoot);

    final stack = <Directory>[rootDir];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      Stream<FileSystemEntity> entries;
      try {
        entries = current.list(followLinks: false);
      } catch (_) {
        continue;
      }

      await for (final entity in entries) {
        final path = entity.path;
        if (_isExcluded(path, excludedPrefixes)) {
          continue;
        }
        if (entity is Directory) {
          final name = _basename(path);
          if (!name.startsWith('.')) {
            stack.add(entity);
          }
          continue;
        }
        if (entity is! File || !seenPaths.add(path)) {
          continue;
        }
        final type = LocalDocumentOrganizerService.classifyPath(path);
        if (type == null) {
          continue;
        }
        final stat = await entity.stat();
        if (stat.type != FileSystemEntityType.file) {
          continue;
        }
        final name = _basename(path);
        final dot = name.lastIndexOf('.');
        final ext = (dot >= 0 && dot < name.length - 1)
            ? name.substring(dot + 1).toLowerCase()
            : '';

        items.add(
          DocumentItem(
            path: path,
            name: name,
            folder: _dirname(path),
            extension: ext,
            sizeBytes: stat.size,
            modifiedAt: stat.modified,
            type: type,
            ageBucket: DocumentAgeBucket.fromDate(stat.modified, now: now),
          ),
        );
      }
    }
  }

  items.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
  return DocumentScanResult(items: items, scannedFolders: scannedFolders);
}

String _normalizePath(String path) {
  var p = path.trim();
  while (p.length > 1 && p.endsWith(Platform.pathSeparator)) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

bool _isExcluded(String path, Set<String> excludedPrefixes) {
  for (final prefix in excludedPrefixes) {
    if (path == prefix || path.startsWith('$prefix${Platform.pathSeparator}')) {
      return true;
    }
  }
  return false;
}

String _basename(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx < 0 ? path : path.substring(idx + 1);
}

String _dirname(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx <= 0 ? Platform.pathSeparator : path.substring(0, idx);
}
