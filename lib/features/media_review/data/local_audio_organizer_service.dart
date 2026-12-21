import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/database/repositories/action_log_repository.dart';
import '../../../core/database/repositories/media_index_repository.dart';
import '../../../core/services/safe_file_mover.dart';
import '../../../core/services/safe_trash_service.dart';
import '../domain/audio_organizer_models.dart';
import '../domain/audio_organizer_service.dart';
import '../domain/media_index_service.dart';
import '../domain/media_models.dart';
import 'media_metadata_extractor.dart';

/// Local isolate-backed implementation of [AudioOrganizerService].
class LocalAudioOrganizerService implements AudioOrganizerService {
  /// Creates a [LocalAudioOrganizerService].
  LocalAudioOrganizerService({
    required this.safeTrashService,
    required ActionLogRepository actionLogRepository,
    this.mediaIndexService,
    this.mediaIndexRepository,
    SafeFileMover? fileMover,
    this.ffprobeExecutable = 'ffprobe',
  }) : _fileMover =
            fileMover ?? SafeFileMover(actionLogRepository: actionLogRepository);

  /// Safe Trash service for confirmed deletions.
  final SafeTrashService safeTrashService;

  /// Optional media index service for folder configuration.
  final MediaIndexService? mediaIndexService;

  /// Optional media index repository to keep in sync after moves/deletes.
  final MediaIndexRepository? mediaIndexRepository;
  final SafeFileMover _fileMover;

  /// Executable name or path for `ffprobe`.
  final String ffprobeExecutable;

  @override
  Future<AudioScanResult> scanAudio({List<String>? folders}) async {
    final config = await mediaIndexService?.loadConfig();
    final included = folders ??
        ((config != null && config.includedFolders.isNotEmpty)
            ? config.includedFolders
            : await _resolveDefaultFolders());
    final excluded = config?.excludedFolders ?? const <String>[];

    final request = _AudioScanRequest(
      includedFolders: included,
      excludedFolders: excluded,
      ffprobeExecutable: ffprobeExecutable,
    );
    return Isolate.run(() => _runAudioScanIsolate(request));
  }

  Future<List<String>> _resolveDefaultFolders() async {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) {
      return const <String>[];
    }
    final candidates = <String>[
      '$home/Music',
      '$home/Podcasts',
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
  Future<List<TrashIndexEntry>> moveToTrash(List<AudioTrackItem> tracks) async {
    final entries = <TrashIndexEntry>[];
    final paths = <String>[];
    for (final track in tracks) {
      final entry = await safeTrashService.moveToHolding(track.path);
      entries.add(entry);
      paths.add(track.path);
    }
    if (paths.isNotEmpty) {
      await mediaIndexRepository?.deleteByPaths(paths);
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
    List<AudioTrackItem> tracks, {
    required String destinationDir,
  }) async {
    final records = <SafeMoveRecord>[];
    final movedPaths = <String>[];
    for (final track in tracks) {
      final record = await _fileMover.moveFile(
        sourcePath: track.path,
        destinationDir: destinationDir,
        actionType: 'move_audio',
      );
      records.add(record);
      movedPaths.add(track.path);
    }
    if (movedPaths.isNotEmpty) {
      await mediaIndexRepository?.deleteByPaths(movedPaths);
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

class _AudioScanRequest {
  const _AudioScanRequest({
    required this.includedFolders,
    required this.excludedFolders,
    required this.ffprobeExecutable,
  });

  final List<String> includedFolders;
  final List<String> excludedFolders;
  final String ffprobeExecutable;
}

class _RawAudioCandidate {
  const _RawAudioCandidate({
    required this.path,
    required this.name,
    required this.folder,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.category,
    this.title,
    this.artist,
    this.album,
    this.durationMs,
    this.bitrateKbps,
    this.sampleRateHz,
    this.isLowQuality = false,
    this.lowQualityReason,
  });

  final String path;
  final String name;
  final String folder;
  final int sizeBytes;
  final DateTime modifiedAt;
  final AudioCategory category;
  final String? title;
  final String? artist;
  final String? album;
  final int? durationMs;
  final int? bitrateKbps;
  final int? sampleRateHz;
  final bool isLowQuality;
  final String? lowQualityReason;
}

Future<AudioScanResult> _runAudioScanIsolate(_AudioScanRequest request) async {
  final excludedPrefixes = request.excludedFolders
      .map(_normalizePath)
      .where((p) => p.isNotEmpty)
      .toSet();

  final scannedFolders = <String>[];
  final candidates = <_RawAudioCandidate>[];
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
        if (MediaMetadataExtractor.classifyPath(path) != MediaType.audio) {
          continue;
        }
        final stat = await entity.stat();
        if (stat.type != FileSystemEntityType.file) {
          continue;
        }

        final candidate = await _inspectAudioFile(
          path: path,
          sizeBytes: stat.size,
          modifiedAt: stat.modified,
          ffprobeExecutable: request.ffprobeExecutable,
        );
        candidates.add(candidate);
      }
    }
  }

  final duplicateGroups = await _detectExactDuplicates(candidates);
  final tracks = <AudioTrackItem>[];
  var duplicateCount = 0;
  var lowQualityCount = 0;

  for (final c in candidates) {
    final groupInfo = duplicateGroups[c.path];
    if (groupInfo != null) {
      duplicateCount++;
    }
    if (c.isLowQuality) {
      lowQualityCount++;
    }
    tracks.add(
      AudioTrackItem(
        path: c.path,
        name: c.name,
        folder: c.folder,
        sizeBytes: c.sizeBytes,
        modifiedAt: c.modifiedAt,
        category: c.category,
        title: c.title,
        artist: c.artist,
        album: c.album,
        durationMs: c.durationMs,
        bitrateKbps: c.bitrateKbps,
        sampleRateHz: c.sampleRateHz,
        isLowQuality: c.isLowQuality,
        lowQualityReason: c.lowQualityReason,
        duplicateGroupId: groupInfo?.$1,
        isSuggestedKeepInDuplicateGroup: groupInfo?.$2 ?? false,
      ),
    );
  }

  tracks.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return AudioScanResult(
    tracks: tracks,
    scannedFolders: scannedFolders,
    duplicateCount: duplicateCount,
    lowQualityCount: lowQualityCount,
  );
}

Future<_RawAudioCandidate> _inspectAudioFile({
  required String path,
  required int sizeBytes,
  required DateTime modifiedAt,
  required String ffprobeExecutable,
}) async {
  final name = _basename(path);
  final folder = _dirname(path);

  String? title;
  String? artist;
  String? album;
  String? genre;
  int? durationMs;
  int? bitrateKbps;
  int? sampleRateHz;

  try {
    final result = await Process.run(ffprobeExecutable, <String>[
      '-v',
      'quiet',
      '-print_format',
      'json',
      '-show_format',
      '-show_streams',
      path,
    ]);
    if (result.exitCode == 0) {
      final decoded = jsonDecode(result.stdout as String);
      if (decoded is Map<String, dynamic>) {
        final format = decoded['format'];
        if (format is Map<String, dynamic>) {
          final durSec = double.tryParse('${format['duration'] ?? ''}');
          if (durSec != null && durSec > 0) {
            durationMs = (durSec * 1000).round();
          }
          final bitRate = int.tryParse('${format['bit_rate'] ?? ''}');
          if (bitRate != null && bitRate > 0) {
            bitrateKbps = (bitRate / 1000).round();
          }
          final tags = format['tags'];
          if (tags is Map<String, dynamic>) {
            title = _readTag(tags, const <String>['title', 'TITLE']);
            artist = _readTag(
              tags,
              const <String>['artist', 'ARTIST', 'album_artist', 'ALBUM_ARTIST'],
            );
            album = _readTag(tags, const <String>['album', 'ALBUM']);
            genre = _readTag(tags, const <String>['genre', 'GENRE']);
          }
        }
        final streams = decoded['streams'];
        if (streams is List) {
          for (final stream in streams) {
            if (stream is Map<String, dynamic> &&
                stream['codec_type'] == 'audio') {
              final sr = int.tryParse('${stream['sample_rate'] ?? ''}');
              if (sr != null && sr > 0) {
                sampleRateHz = sr;
              }
              if (bitrateKbps == null) {
                final sBitRate = int.tryParse('${stream['bit_rate'] ?? ''}');
                if (sBitRate != null && sBitRate > 0) {
                  bitrateKbps = (sBitRate / 1000).round();
                }
              }
              break;
            }
          }
        }
      }
    }
  } catch (_) {
    // ffprobe optional; fall back to filename/extension heuristics.
  }

  final category = _classifyAudio(
    path: path,
    name: name,
    genre: genre,
  );

  String? lowQualityReason;
  if (bitrateKbps != null && bitrateKbps < 128) {
    lowQualityReason = 'Low bitrate ($bitrateKbps kbps)';
  } else if (sampleRateHz != null && sampleRateHz < 22050) {
    lowQualityReason = 'Low sample rate ($sampleRateHz Hz)';
  }

  return _RawAudioCandidate(
    path: path,
    name: name,
    folder: folder,
    sizeBytes: sizeBytes,
    modifiedAt: modifiedAt,
    category: category,
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs,
    bitrateKbps: bitrateKbps,
    sampleRateHz: sampleRateHz,
    isLowQuality: lowQualityReason != null,
    lowQualityReason: lowQualityReason,
  );
}

String? _readTag(Map<String, dynamic> tags, List<String> keys) {
  for (final key in keys) {
    final val = tags[key];
    if (val is String && val.trim().isNotEmpty) {
      return val.trim();
    }
  }
  return null;
}

AudioCategory _classifyAudio({
  required String path,
  required String name,
  String? genre,
}) {
  final lower = '$path ${genre ?? ''}'.toLowerCase();
  if (lower.contains('voice_memo') ||
      lower.contains('voice memo') ||
      lower.contains('voicenote') ||
      lower.contains('voice_note') ||
      lower.contains('dictation') ||
      lower.contains('recording') ||
      lower.contains('memo')) {
    return AudioCategory.voiceNote;
  }
  if (lower.contains('podcast') ||
      lower.contains('episode') ||
      lower.contains('audiobook') ||
      lower.contains('talk')) {
    return AudioCategory.podcast;
  }
  return AudioCategory.music;
}

Future<Map<String, (String, bool)>> _detectExactDuplicates(
  List<_RawAudioCandidate> candidates,
) async {
  final bySize = <int, List<_RawAudioCandidate>>{};
  for (final c in candidates) {
    if (c.sizeBytes <= 0) {
      continue;
    }
    bySize.putIfAbsent(c.sizeBytes, () => <_RawAudioCandidate>[]).add(c);
  }

  final result = <String, (String, bool)>{};
  var groupIndex = 1;

  for (final group in bySize.values) {
    if (group.length < 2) {
      continue;
    }
    final byFingerprint = <int, List<_RawAudioCandidate>>{};
    for (final item in group) {
      final fp = await _partialFingerprint(item.path, item.sizeBytes);
      byFingerprint.putIfAbsent(fp, () => <_RawAudioCandidate>[]).add(item);
    }

    for (final fpGroup in byFingerprint.values) {
      if (fpGroup.length < 2) {
        continue;
      }
      final visited = <int>{};
      for (var i = 0; i < fpGroup.length; i++) {
        if (visited.contains(i)) {
          continue;
        }
        final matches = <_RawAudioCandidate>[fpGroup[i]];
        visited.add(i);
        for (var j = i + 1; j < fpGroup.length; j++) {
          if (visited.contains(j)) {
            continue;
          }
          if (await _bytesEqual(fpGroup[i].path, fpGroup[j].path)) {
            matches.add(fpGroup[j]);
            visited.add(j);
          }
        }
        if (matches.length > 1) {
          matches.sort((a, b) => a.modifiedAt.compareTo(b.modifiedAt));
          final groupId = 'audio_dup_${groupIndex++}';
          for (var k = 0; k < matches.length; k++) {
            result[matches[k].path] = (groupId, k == 0);
          }
        }
      }
    }
  }

  return result;
}

Future<int> _partialFingerprint(String path, int sizeBytes) async {
  const slice = 4096;
  var hash = 0x811c9dc5;
  RandomAccessFile? raf;
  try {
    raf = await File(path).open();
    final head = await raf.read(slice);
    hash = _fnv1a(hash, head);
    if (sizeBytes > slice * 2) {
      await raf.setPosition((sizeBytes - slice) ~/ 2);
      hash = _fnv1a(hash, await raf.read(slice));
      await raf.setPosition(sizeBytes - slice);
      hash = _fnv1a(hash, await raf.read(slice));
    }
    return hash;
  } catch (_) {
    return path.hashCode;
  } finally {
    await raf?.close();
  }
}

int _fnv1a(int hash, List<int> bytes) {
  var h = hash;
  for (final b in bytes) {
    h ^= b;
    h = (h * 0x01000193) & 0x7fffffff;
  }
  return h;
}

Future<bool> _bytesEqual(String pathA, String pathB) async {
  RandomAccessFile? a;
  RandomAccessFile? b;
  try {
    a = await File(pathA).open();
    b = await File(pathB).open();
    const chunkSize = 16384;
    while (true) {
      final bufA = await a.read(chunkSize);
      final bufB = await b.read(chunkSize);
      if (bufA.length != bufB.length) {
        return false;
      }
      if (bufA.isEmpty) {
        return true;
      }
      for (var i = 0; i < bufA.length; i++) {
        if (bufA[i] != bufB[i]) {
          return false;
        }
      }
    }
  } catch (_) {
    return false;
  } finally {
    await a?.close();
    await b?.close();
  }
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
