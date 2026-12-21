import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../../core/database/models/media_index_entry.dart';
import '../../../core/database/repositories/media_index_repository.dart';
import '../../../core/services/settings_service.dart';
import '../domain/media_index_service.dart';
import '../domain/media_models.dart';
import 'media_metadata_extractor.dart';
import 'media_thumbnail_generator.dart';

/// Pure-Dart local implementation of [MediaIndexService] backed by SQLite,
/// background isolates, `ffprobe`, and `ffmpeg`.
class LocalMediaIndexService implements MediaIndexService {
  /// Creates a [LocalMediaIndexService].
  LocalMediaIndexService({
    required this.repository,
    required this.settingsService,
    MediaThumbnailGenerator? thumbnailGenerator,
    this.allowFfprobe = true,
  }) : _thumbnailGenerator = thumbnailGenerator ?? MediaThumbnailGenerator();

  static const String _keyIncludedFolders = 'media_included_folders';
  static const String _keyExcludedFolders = 'media_excluded_folders';

  /// Backing SQLite repository for indexed media entries.
  final MediaIndexRepository repository;

  /// Settings service for persisted folder configuration.
  final SettingsService settingsService;

  final MediaThumbnailGenerator _thumbnailGenerator;

  /// Whether `ffprobe` may be invoked for media metadata extraction.
  final bool allowFfprobe;

  SendPort? _cancelPort;
  bool _isCancelled = false;

  /// Normalizes a folder path by trimming whitespace and trailing separators.
  static String normalizePath(String rawPath) {
    var path = rawPath.trim();
    while (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return path;
  }

  /// Returns `true` if [candidatePath] is inside or equal to any folder in [excludedFolders].
  static bool isPathExcluded(
    String candidatePath,
    List<String> excludedFolders,
  ) {
    final normalized = normalizePath(candidatePath);
    for (final rawExcluded in excludedFolders) {
      final excluded = normalizePath(rawExcluded);
      if (excluded.isEmpty) {
        continue;
      }
      if (normalized == excluded || normalized.startsWith('$excluded/')) {
        return true;
      }
    }
    return false;
  }

  @override
  Future<MediaLibraryConfig> loadConfig() async {
    final included = await _readFolderList(_keyIncludedFolders);
    final excluded = await _readFolderList(_keyExcludedFolders);
    return MediaLibraryConfig(
      includedFolders: included,
      excludedFolders: excluded,
    );
  }

  @override
  Future<void> saveConfig(MediaLibraryConfig config) async {
    final included = config.includedFolders
        .map(normalizePath)
        .where((p) => p.isNotEmpty)
        .toSet()
        .toList(growable: false);
    final excluded = config.excludedFolders
        .map(normalizePath)
        .where((p) => p.isNotEmpty)
        .toSet()
        .toList(growable: false);

    await settingsService.setString(
      _keyIncludedFolders,
      jsonEncode(included),
    );
    await settingsService.setString(
      _keyExcludedFolders,
      jsonEncode(excluded),
    );
  }

  @override
  Future<String?> pickFolder({String? initialPath}) async {
    try {
      final args = <String>[
        '--file-selection',
        '--directory',
        '--title=Select Folder',
        if (initialPath != null && initialPath.isNotEmpty)
          '--filename=${normalizePath(initialPath)}/',
      ];
      final result = await Process.run('zenity', args);
      if (result.exitCode != 0) {
        return null;
      }
      final selected = (result.stdout as String).trim();
      return selected.isEmpty ? null : normalizePath(selected);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<MediaItem>> getIndexedItems({MediaType? type}) async {
    final entries = await repository.getAll(mediaType: type?.storageValue);
    return entries.map(_fromEntry).toList(growable: false);
  }

  @override
  Stream<MediaIndexProgress> indexLibrary({bool forceRefresh = false}) {
    final controller = StreamController<MediaIndexProgress>();
    _runIndex(controller, forceRefresh: forceRefresh);
    return controller.stream;
  }

  @override
  Future<void> cancelIndexing() async {
    _isCancelled = true;
    _cancelPort?.send('cancel');
  }

  @override
  Future<String?> getOrGenerateThumbnail(MediaItem item) async {
    final path = await _thumbnailGenerator.getOrGenerateThumbnail(item);
    if (path != null && path != item.thumbnailPath) {
      await repository.updateThumbnailPath(item.path, path);
    }
    return path;
  }

  @override
  Future<Uint8List?> loadThumbnailBytes(MediaItem item) async {
    final path = await getOrGenerateThumbnail(item);
    if (path == null) {
      return null;
    }
    try {
      final file = File(path);
      if (!file.existsSync()) {
        return null;
      }
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> generateVideoPreviewClip(
    MediaItem item, {
    int maxDurationSeconds = 4,
  }) async {
    final path = await _thumbnailGenerator.generateVideoPreviewClip(
      item,
      maxDurationSeconds: maxDurationSeconds,
    );
    if (path != null && path != item.previewClipPath) {
      await repository.updatePreviewClipPath(item.path, path);
    }
    return path;
  }

  @override
  Future<void> openInSystemViewer(String path) async {
    await Process.start(
      'xdg-open',
      <String>['--', path],
      mode: ProcessStartMode.detached,
    );
  }

  Future<void> _runIndex(
    StreamController<MediaIndexProgress> controller, {
    required bool forceRefresh,
  }) async {
    _isCancelled = false;
    final config = await loadConfig();
    if (config.includedFolders.isEmpty) {
      await repository.clearAll();
      controller.add(
        const MediaIndexProgress(
          scannedFiles: 0,
          indexedItems: 0,
          currentFolder: '',
          isComplete: true,
        ),
      );
      await controller.close();
      return;
    }

    final existingMap = <String, MediaIndexEntry>{};
    if (!forceRefresh) {
      for (final entry in await repository.getAll()) {
        existingMap[entry.path] = entry;
      }
    }

    final receivePort = ReceivePort();
    final exitPort = ReceivePort();
    final errorPort = ReceivePort();

    final seenPaths = <String>{};
    var pendingBatch = <MediaIndexEntry>[];

    try {
      await Isolate.spawn<_IndexWorkerRequest>(
        _indexWorkerEntrypoint,
        _IndexWorkerRequest(
          sendPort: receivePort.sendPort,
          includedFolders: config.includedFolders,
          excludedFolders: config.excludedFolders,
          cachedTimestamps: existingMap.map(
            (key, value) => MapEntry(
              key,
              (
                value.sizeBytes,
                value.modifiedAt.millisecondsSinceEpoch,
              ),
            ),
          ),
          allowFfprobe: allowFfprobe,
        ),
        onExit: exitPort.sendPort,
        onError: errorPort.sendPort,
      );

      final completer = Completer<void>();

      late final StreamSubscription<dynamic> msgSub;
      late final StreamSubscription<dynamic> errSub;
      late final StreamSubscription<dynamic> exitSub;

      msgSub = receivePort.listen((dynamic message) async {
        if (message is SendPort) {
          _cancelPort = message;
          if (_isCancelled) {
            message.send('cancel');
          }
          return;
        }
        if (message is _WorkerBatchMessage) {
          final now = DateTime.now().toUtc();
          for (final item in message.items) {
            seenPaths.add(item.path);
            pendingBatch.add(
              MediaIndexEntry(
                path: item.path,
                name: item.name,
                folder: item.folder,
                mediaType: item.type.storageValue,
                sizeBytes: item.sizeBytes,
                modifiedAt: item.modifiedAt,
                dateTaken: item.dateTaken,
                durationMs: item.durationMs,
                width: item.width,
                height: item.height,
                indexedAt: now,
              ),
            );
          }
          for (final unchangedPath in message.unchangedPaths) {
            seenPaths.add(unchangedPath);
          }
          if (pendingBatch.length >= 100) {
            final toWrite = pendingBatch;
            pendingBatch = <MediaIndexEntry>[];
            await repository.upsertBatch(toWrite);
          }
          controller.add(
            MediaIndexProgress(
              scannedFiles: message.scannedFiles,
              indexedItems: seenPaths.length,
              currentFolder: message.currentFolder,
            ),
          );
          return;
        }
        if (message is _WorkerDoneMessage) {
          if (pendingBatch.isNotEmpty) {
            await repository.upsertBatch(pendingBatch);
            pendingBatch = <MediaIndexEntry>[];
          }
          if (!message.cancelled) {
            await repository.deleteWherePathNotIn(seenPaths);
          }
          controller.add(
            MediaIndexProgress(
              scannedFiles: message.scannedFiles,
              indexedItems: seenPaths.length,
              currentFolder: '',
              isComplete: true,
            ),
          );
          if (!completer.isCompleted) {
            completer.complete();
          }
        }
      });

      errSub = errorPort.listen((dynamic err) {
        if (!completer.isCompleted) {
          completer.completeError(StateError('Media indexer isolate error: $err'));
        }
      });

      exitSub = exitPort.listen((_) {
        if (!completer.isCompleted) {
          completer.complete();
        }
      });

      await completer.future;
      await msgSub.cancel();
      await errSub.cancel();
      await exitSub.cancel();
    } catch (error, stackTrace) {
      if (!controller.isClosed) {
        controller.addError(error, stackTrace);
      }
    } finally {
      _cancelPort = null;
      receivePort.close();
      exitPort.close();
      errorPort.close();
      if (!controller.isClosed) {
        await controller.close();
      }
    }
  }

  Future<List<String>> _readFolderList(String key) async {
    final raw = await settingsService.getString(key);
    if (raw == null || raw.trim().isEmpty) {
      return const <String>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<String>()
            .map(normalizePath)
            .where((p) => p.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {
      return const <String>[];
    }
    return const <String>[];
  }

  MediaItem _fromEntry(MediaIndexEntry entry) {
    return MediaItem(
      path: entry.path,
      name: entry.name,
      folder: entry.folder,
      type: MediaType.fromStorageValue(entry.mediaType),
      sizeBytes: entry.sizeBytes,
      modifiedAt: entry.modifiedAt,
      dateTaken: entry.dateTaken,
      durationMs: entry.durationMs,
      width: entry.width,
      height: entry.height,
      thumbnailPath: entry.thumbnailPath,
      previewClipPath: entry.previewClipPath,
      indexedAt: entry.indexedAt,
    );
  }
}

class _IndexWorkerRequest {
  const _IndexWorkerRequest({
    required this.sendPort,
    required this.includedFolders,
    required this.excludedFolders,
    required this.cachedTimestamps,
    required this.allowFfprobe,
  });

  final SendPort sendPort;
  final List<String> includedFolders;
  final List<String> excludedFolders;
  final Map<String, (int, int)> cachedTimestamps;
  final bool allowFfprobe;
}

class _WorkerMediaPayload {
  const _WorkerMediaPayload({
    required this.path,
    required this.name,
    required this.folder,
    required this.type,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.dateTaken,
    this.durationMs,
    this.width,
    this.height,
  });

  final String path;
  final String name;
  final String folder;
  final MediaType type;
  final int sizeBytes;
  final DateTime modifiedAt;
  final DateTime dateTaken;
  final int? durationMs;
  final int? width;
  final int? height;
}

class _WorkerBatchMessage {
  const _WorkerBatchMessage({
    required this.items,
    required this.unchangedPaths,
    required this.scannedFiles,
    required this.currentFolder,
  });

  final List<_WorkerMediaPayload> items;
  final List<String> unchangedPaths;
  final int scannedFiles;
  final String currentFolder;
}

class _WorkerDoneMessage {
  const _WorkerDoneMessage({
    required this.scannedFiles,
    required this.cancelled,
  });

  final int scannedFiles;
  final bool cancelled;
}

Future<void> _indexWorkerEntrypoint(_IndexWorkerRequest request) async {
  final controlPort = ReceivePort();
  var cancelled = false;
  controlPort.listen((dynamic msg) {
    if (msg == 'cancel') {
      cancelled = true;
    }
  });
  request.sendPort.send(controlPort.sendPort);

  const extractor = MediaMetadataExtractor();
  var scannedFiles = 0;
  var batch = <_WorkerMediaPayload>[];
  var unchanged = <String>[];
  var lastFolder = '';

  void flushBatch() {
    if (batch.isEmpty && unchanged.isEmpty) {
      return;
    }
    request.sendPort.send(
      _WorkerBatchMessage(
        items: batch,
        unchangedPaths: unchanged,
        scannedFiles: scannedFiles,
        currentFolder: lastFolder,
      ),
    );
    batch = <_WorkerMediaPayload>[];
    unchanged = <String>[];
  }

  for (final root in request.includedFolders) {
    if (cancelled) {
      break;
    }
    if (LocalMediaIndexService.isPathExcluded(root, request.excludedFolders)) {
      continue;
    }
    final rootDir = Directory(root);
    if (!rootDir.existsSync()) {
      continue;
    }

    final stack = <Directory>[rootDir];
    while (stack.isNotEmpty && !cancelled) {
      final dir = stack.removeLast();
      if (LocalMediaIndexService.isPathExcluded(
        dir.path,
        request.excludedFolders,
      )) {
        continue;
      }
      lastFolder = dir.path;

      List<FileSystemEntity> children;
      try {
        children = dir.listSync(followLinks: false);
      } catch (_) {
        continue;
      }

      for (final entity in children) {
        if (cancelled) {
          break;
        }
        if (entity is Directory) {
          final name = entity.path.split('/').last;
          if (name.startsWith('.')) {
            continue;
          }
          if (!LocalMediaIndexService.isPathExcluded(
            entity.path,
            request.excludedFolders,
          )) {
            stack.add(entity);
          }
          continue;
        }
        if (entity is! File) {
          continue;
        }

        scannedFiles++;
        if (LocalMediaIndexService.isPathExcluded(
          entity.path,
          request.excludedFolders,
        )) {
          continue;
        }

        final mediaType = MediaMetadataExtractor.classifyPath(entity.path);
        if (mediaType == null) {
          continue;
        }

        FileStat stat;
        try {
          stat = entity.statSync();
        } catch (_) {
          continue;
        }

        final modifiedUtc = stat.modified.toUtc();
        final cached = request.cachedTimestamps[entity.path];
        if (cached != null &&
            cached.$1 == stat.size &&
            cached.$2 == modifiedUtc.millisecondsSinceEpoch) {
          unchanged.add(entity.path);
        } else {
          final metadata = await extractor.extract(
            path: entity.path,
            type: mediaType,
            modifiedAt: modifiedUtc,
            allowFfprobe: request.allowFfprobe,
          );
          final slashIndex = entity.path.lastIndexOf('/');
          final name = slashIndex >= 0
              ? entity.path.substring(slashIndex + 1)
              : entity.path;
          final folder = slashIndex > 0
              ? entity.path.substring(0, slashIndex)
              : '/';

          batch.add(
            _WorkerMediaPayload(
              path: entity.path,
              name: name,
              folder: folder,
              type: mediaType,
              sizeBytes: stat.size,
              modifiedAt: modifiedUtc,
              dateTaken: metadata.dateTaken,
              durationMs: metadata.durationMs,
              width: metadata.width,
              height: metadata.height,
            ),
          );
        }

        if (batch.length + unchanged.length >= 25) {
          flushBatch();
        }
      }
    }
  }

  flushBatch();
  request.sendPort.send(
    _WorkerDoneMessage(scannedFiles: scannedFiles, cancelled: cancelled),
  );
  controlPort.close();
}
