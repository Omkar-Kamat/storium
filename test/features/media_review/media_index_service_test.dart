import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/media_review/data/local_media_index_service.dart';
import 'package:storage_keeper/features/media_review/data/media_metadata_extractor.dart';
import 'package:storage_keeper/features/media_review/data/media_thumbnail_generator.dart';
import 'package:storage_keeper/features/media_review/domain/media_models.dart';

void main() {
  group('SqliteMediaIndexRepository & v2 schema', () {
    late AppDatabase db;
    late SqliteMediaIndexRepository repo;

    setUp(() {
      db = AppDatabase.openInMemory();
      repo = SqliteMediaIndexRepository(db);
    });

    tearDown(() => db.close());

    test('creates media_index table at schema version 2 or later', () {
      expect(db.schemaVersion, greaterThanOrEqualTo(2));
      final rows = db.raw.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'media_index'",
      );
      expect(rows, hasLength(1));
    });

    test('batch upserts, filters by type, updates paths, and prunes', () async {
      final now = DateTime.utc(2026, 12, 19, 12);
      await repo.upsertBatch(<MediaIndexEntry>[
        MediaIndexEntry(
          path: '/a/pic.png',
          name: 'pic.png',
          folder: '/a',
          mediaType: 'photo',
          sizeBytes: 1024,
          modifiedAt: now,
          dateTaken: now,
          width: 800,
          height: 600,
          indexedAt: now,
        ),
        MediaIndexEntry(
          path: '/a/clip.mp4',
          name: 'clip.mp4',
          folder: '/a',
          mediaType: 'video',
          sizeBytes: 4096,
          modifiedAt: now,
          dateTaken: now.subtract(const Duration(days: 1)),
          durationMs: 5000,
          width: 1280,
          height: 720,
          indexedAt: now,
        ),
      ]);

      final all = await repo.getAll();
      expect(all, hasLength(2));
      expect(all.first.path, '/a/pic.png');

      final videos = await repo.getAll(mediaType: 'video');
      expect(videos, hasLength(1));
      expect(videos.first.durationMs, 5000);

      await repo.updateThumbnailPath('/a/clip.mp4', '/cache/thumb.jpg');
      await repo.updatePreviewClipPath('/a/clip.mp4', '/cache/preview.mp4');
      final updated = await repo.getByPath('/a/clip.mp4');
      expect(updated?.thumbnailPath, '/cache/thumb.jpg');
      expect(updated?.previewClipPath, '/cache/preview.mp4');

      await repo.deleteWherePathNotIn(<String>{'/a/pic.png'});
      expect(await repo.getAll(), hasLength(1));
    });
  });

  group('LocalMediaIndexService', () {
    late Directory tempDir;
    late Directory cacheDir;
    late AppDatabase db;
    late LocalMediaIndexService service;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('storium_media_test_');
      cacheDir = Directory('${tempDir.path}/cache')..createSync();
      db = AppDatabase.openInMemory();
      final repo = SqliteMediaIndexRepository(db);
      final settings = DefaultSettingsService(SqliteSettingsRepository(db));
      service = LocalMediaIndexService(
        repository: repo,
        settingsService: settings,
        thumbnailGenerator: MediaThumbnailGenerator(
          cacheRootPath: cacheDir.path,
        ),
      );
    });

    tearDown(() {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('indexes photos, videos, audio and respects never-touch excluded folders', () async {
      final included = Directory('${tempDir.path}/included')..createSync();
      final excluded = Directory('${included.path}/private_never_touch')
        ..createSync();

      // Create valid 64x32 PNG in included
      final photoFile = File('${included.path}/photo.png')
        ..writeAsBytesSync(_minimalPng(64, 32));

      // Create valid 1-second WAV in included
      final audioFile = File('${included.path}/tone.wav')
        ..writeAsBytesSync(_minimalWav(sampleRate: 8000, seconds: 1));

      // Create a file inside excluded folder that must NEVER be indexed
      File('${excluded.path}/secret.png')
          .writeAsBytesSync(_minimalPng(16, 16));

      // Create a short MP4 video if ffmpeg is installed
      final videoPath = '${included.path}/sample.mp4';
      final ffmpegCheck = await Process.run('ffmpeg', <String>[
        '-y',
        '-f',
        'lavfi',
        '-i',
        'color=c=blue:s=160x120:d=2',
        '-pix_fmt',
        'yuv420p',
        videoPath,
      ]);
      final hasVideo = ffmpegCheck.exitCode == 0;

      await service.saveConfig(
        MediaLibraryConfig(
          includedFolders: <String>[included.path],
          excludedFolders: <String>[excluded.path],
        ),
      );

      final progressEvents = await service.indexLibrary().toList();
      expect(progressEvents.last.isComplete, isTrue);

      final items = await service.getIndexedItems();
      expect(items.any((i) => i.path.contains('private_never_touch')), isFalse);

      final photo = items.firstWhere((i) => i.path == photoFile.path);
      expect(photo.type, MediaType.photo);
      expect(photo.width, 64);
      expect(photo.height, 32);

      final audio = items.firstWhere((i) => i.path == audioFile.path);
      expect(audio.type, MediaType.audio);
      expect(audio.durationMs, inInclusiveRange(900, 1100));

      // Thumbnail generation
      final photoThumb = await service.getOrGenerateThumbnail(photo);
      expect(photoThumb, isNotNull);
      expect(File(photoThumb!).existsSync(), isTrue);

      final audioThumb = await service.getOrGenerateThumbnail(audio);
      expect(audioThumb, isNull); // No cover art -> waveform icon in UI

      if (hasVideo) {
        final video = items.firstWhere((i) => i.path == videoPath);
        expect(video.type, MediaType.video);
        expect(video.width, 160);
        expect(video.height, 120);
        expect(video.durationMs, inInclusiveRange(1800, 2200));

        final videoThumb = await service.getOrGenerateThumbnail(video);
        expect(videoThumb, isNotNull);
        expect(File(videoThumb!).existsSync(), isTrue);

        final previewClip = await service.generateVideoPreviewClip(video);
        expect(previewClip, isNotNull);
        expect(File(previewClip!).existsSync(), isTrue);
      }
    });

    test('MediaMetadataExtractor classifies extensions accurately', () {
      expect(MediaMetadataExtractor.classifyPath('/a/b.JPG'), MediaType.photo);
      expect(MediaMetadataExtractor.classifyPath('/a/b.mkv'), MediaType.video);
      expect(MediaMetadataExtractor.classifyPath('/a/b.flac'), MediaType.audio);
      expect(MediaMetadataExtractor.classifyPath('/a/b.pdf'), isNull);
    });
  });
}

Uint8List _minimalPng(int width, int height) {
  // Minimal valid PNG header + IHDR + IEND for dimension parsing & ffmpeg.
  final bytes = BytesBuilder();
  bytes.add(const <int>[137, 80, 78, 71, 13, 10, 26, 10]); // PNG signature
  final ihdr = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  bytes.add(_pngChunk('IHDR', ihdr.buffer.asUint8List()));
  // Minimal uncompressed IDAT block for 1x... isn't needed for header parse,
  // but adding a valid zlib-compressed scanline makes ffmpeg happy too.
  final raw = BytesBuilder();
  for (var y = 0; y < height; y++) {
    raw.addByte(0);
    raw.add(Uint8List(width * 3));
  }
  bytes.add(_pngChunk('IDAT', Uint8List.fromList(zlib.encode(raw.toBytes()))));
  bytes.add(_pngChunk('IEND', Uint8List(0)));
  return bytes.toBytes();
}

Uint8List _pngChunk(String type, Uint8List data) {
  final out = BytesBuilder();
  final len = ByteData(4)..setUint32(0, data.length);
  out.add(len.buffer.asUint8List());
  final typeBytes = type.codeUnits;
  out.add(typeBytes);
  out.add(data);
  final crc = _crc32(<int>[...typeBytes, ...data]);
  final crcBytes = ByteData(4)..setUint32(0, crc);
  out.add(crcBytes.buffer.asUint8List());
  return out.toBytes();
}

int _crc32(List<int> data) {
  var crc = 0xFFFFFFFF;
  for (final b in data) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
    }
  }
  return crc ^ 0xFFFFFFFF;
}

Uint8List _minimalWav({required int sampleRate, required int seconds}) {
  final dataSize = sampleRate * 2 * seconds; // 16-bit mono
  final byteRate = sampleRate * 2;
  final header = ByteData(44);
  // "RIFF"
  header.setUint8(0, 0x52);
  header.setUint8(1, 0x49);
  header.setUint8(2, 0x46);
  header.setUint8(3, 0x46);
  header.setUint32(4, 36 + dataSize, Endian.little);
  // "WAVE"
  header.setUint8(8, 0x57);
  header.setUint8(9, 0x41);
  header.setUint8(10, 0x56);
  header.setUint8(11, 0x45);
  // "fmt "
  header.setUint8(12, 0x66);
  header.setUint8(13, 0x6D);
  header.setUint8(14, 0x74);
  header.setUint8(15, 0x20);
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little); // PCM
  header.setUint16(22, 1, Endian.little); // Mono
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, byteRate, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  // "data"
  header.setUint8(36, 0x64);
  header.setUint8(37, 0x61);
  header.setUint8(38, 0x74);
  header.setUint8(39, 0x61);
  header.setUint32(40, dataSize, Endian.little);

  final out = BytesBuilder()
    ..add(header.buffer.asUint8List())
    ..add(Uint8List(dataSize));
  return out.toBytes();
}
