import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/cleanup/data/perceptual_hash.dart';
import 'package:storage_keeper/features/media_review/data/local_smart_session_service.dart';
import 'package:storage_keeper/features/media_review/domain/folder_target_models.dart';
import 'package:storage_keeper/features/media_review/domain/media_models.dart';
import 'package:storage_keeper/features/media_review/domain/smart_session_models.dart';

void main() {
  late Directory tempDir;
  late LocalSmartSessionService service;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('smart_sessions_test_');
    service = LocalSmartSessionService();
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  Uint8List encodeSimplePng({
    required int width,
    required int height,
    required Uint8List rgb,
  }) {
    final rawRows = BytesBuilder(copy: false);
    for (var y = 0; y < height; y++) {
      rawRows.addByte(0); // filter type 0
      final start = y * width * 3;
      rawRows.add(Uint8List.sublistView(rgb, start, start + width * 3));
    }
    final compressed = zlib.encode(rawRows.toBytes());

    final ihdr = BytesDataBuilder()
      ..addUint32BE(width)
      ..addUint32BE(height)
      ..addByte(8) // bit depth
      ..addByte(2) // RGB
      ..addByte(0)
      ..addByte(0)
      ..addByte(0);

    final out = BytesBuilder(copy: false)
      ..add(const <int>[137, 80, 78, 71, 13, 10, 26, 10]);
    _writeChunk(out, 'IHDR', ihdr.toBytes());
    _writeChunk(out, 'IDAT', Uint8List.fromList(compressed));
    _writeChunk(out, 'IEND', Uint8List(0));
    return out.toBytes();
  }

  String writePng(String name, {required bool sharp}) {
    const w = 32;
    const h = 32;
    final rgb = Uint8List(w * h * 3);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final v = sharp
            ? (((x + y) % 2 == 0) ? 255 : 0)
            : (120 + ((x + y) % 2 == 0 ? 1 : 0));
        final idx = (y * w + x) * 3;
        rgb[idx] = v;
        rgb[idx + 1] = v;
        rgb[idx + 2] = v;
      }
    }
    final file = File('${tempDir.path}/$name');
    file.writeAsBytesSync(encodeSimplePng(width: w, height: h, rgb: rgb));
    return file.path;
  }

  MediaItem makeItem({
    required String path,
    MediaType type = MediaType.photo,
    int sizeBytes = 1024,
    DateTime? dateTaken,
  }) {
    final name = path.split('/').last;
    final folder = path.substring(0, path.lastIndexOf('/'));
    final dt = dateTaken ?? DateTime.utc(2026, 12, 10);
    return MediaItem(
      path: path,
      name: name,
      folder: folder,
      type: type,
      sizeBytes: sizeBytes,
      modifiedAt: dt,
      dateTaken: dt,
      indexedAt: dt,
    );
  }

  test('sharpnessFromPixels distinguishes sharp vs blurry images', () {
    final sharpPath = writePng('sharp.png', sharp: true);
    final blurryPath = writePng('blurry.png', sharp: false);

    final sharpScore = PerceptualHasher.computeSharpnessScore(sharpPath);
    final blurryScore = PerceptualHasher.computeSharpnessScore(blurryPath);

    expect(sharpScore, completion(greaterThan(100)));
    expect(blurryScore, completion(lessThan(20)));
  });

  test('buildSessionSummaries and buildSessionDeck cover all 6 sessions', () async {
    final now = DateTime.utc(2026, 12, 21);

    final screenshotPath = writePng('Screenshot_2026-12-20.png', sharp: true);
    final blurryPath = writePng('IMG_blurry_001.png', sharp: false);
    final dupA = writePng('IMG_dup_a.png', sharp: true);
    final dupB = '${tempDir.path}/IMG_dup_b.png';
    File(dupA).copySync(dupB);

    final vidSmall = File('${tempDir.path}/vid_small.mp4')
      ..writeAsBytesSync(List<int>.filled(500, 1));
    final vidLarge = File('${tempDir.path}/vid_large.mp4')
      ..writeAsBytesSync(List<int>.filled(5000, 2));

    final items = <MediaItem>[
      makeItem(
        path: screenshotPath,
        sizeBytes: File(screenshotPath).lengthSync(),
        dateTaken: DateTime.utc(2026, 12, 20),
      ),
      makeItem(
        path: blurryPath,
        sizeBytes: File(blurryPath).lengthSync(),
        dateTaken: DateTime.utc(2025, 6),
      ),
      makeItem(
        path: dupA,
        sizeBytes: File(dupA).lengthSync(),
        dateTaken: DateTime.utc(2024, 3),
      ),
      makeItem(
        path: dupB,
        sizeBytes: File(dupB).lengthSync(),
        dateTaken: DateTime.utc(2024, 3, 2),
      ),
      makeItem(
        path: vidSmall.path,
        type: MediaType.video,
        sizeBytes: 500,
        dateTaken: DateTime.utc(2026, 11),
      ),
      makeItem(
        path: vidLarge.path,
        type: MediaType.video,
        sizeBytes: 5000,
        dateTaken: DateTime.utc(2026, 12, 5),
      ),
    ];

    final summaries = await service.buildSessionSummaries(items, now: now);
    expect(summaries.length, 6);

    final byKind = {for (final s in summaries) s.kind: s};
    expect(byKind[SmartSessionKind.screenshots]!.itemCount, 1);
    expect(byKind[SmartSessionKind.blurryPhotos]!.itemCount, 1);
    expect(byKind[SmartSessionKind.duplicates]!.itemCount, greaterThanOrEqualTo(2));
    expect(byKind[SmartSessionKind.largestVideos]!.itemCount, 2);
    expect(byKind[SmartSessionKind.thisMonthsMedia]!.itemCount, 2);
    expect(byKind[SmartSessionKind.quick20]!.itemCount, lessThanOrEqualTo(20));
    expect(
      byKind[SmartSessionKind.quick20]!.estimatedDuration.inSeconds,
      lessThanOrEqualTo(120),
    );

    final videosDeck = await service.buildSessionDeck(
      SmartSessionKind.largestVideos,
      items,
      now: now,
    );
    expect(videosDeck.items.first.path, vidLarge.path);
    expect(videosDeck.items.last.path, vidSmall.path);

    final blurryDeck = await service.buildSessionDeck(
      SmartSessionKind.blurryPhotos,
      items,
      now: now,
    );
    expect(blurryDeck.items.single.path, blurryPath);
    expect(blurryDeck.itemHints[blurryPath], contains('Blurry'));
  });

  test('suggestFolderForItem matches type and date without touching disk', () {
    const targets = <FolderTarget>[
      FolderTarget(id: '1', name: 'Photos Archive', path: '/media/Photos'),
      FolderTarget(id: '2', name: 'Video Clips', path: '/media/Videos'),
      FolderTarget(id: '3', name: 'Screenshots', path: '/media/Screenshots'),
    ];

    final screenshot = makeItem(
      path: '/home/user/Screenshot_1.png',
      dateTaken: DateTime.utc(2026, 12, 15),
    );
    final video = makeItem(
      path: '/home/user/VID_01.mp4',
      type: MediaType.video,
      dateTaken: DateTime.utc(2025, 4, 3),
    );

    final screenshotSuggestion = service.suggestFolderForItem(
      screenshot,
      targets,
    );
    expect(screenshotSuggestion, isNotNull);
    expect(screenshotSuggestion!.target.id, '3');
    expect(screenshotSuggestion.suggestedSubfolderLabel, '2026/2026-12');
    expect(screenshotSuggestion.reason, contains('Screenshot'));

    final videoSuggestion = service.suggestFolderForItem(video, targets);
    expect(videoSuggestion, isNotNull);
    expect(videoSuggestion!.target.id, '2');
    expect(videoSuggestion.suggestedSubfolderLabel, '2025/2025-04');
    expect(videoSuggestion.reason, contains('Video'));
  });
}

void _writeChunk(BytesBuilder out, String type, Uint8List data) {
  final len = BytesDataBuilder()..addUint32BE(data.length);
  out.add(len.toBytes());
  final typeBytes = Uint8List.fromList(type.codeUnits);
  out.add(typeBytes);
  out.add(data);
  final crcInput = BytesBuilder(copy: false)
    ..add(typeBytes)
    ..add(data);
  final crc = _crc32(crcInput.toBytes());
  final crcBytes = BytesDataBuilder()..addUint32BE(crc);
  out.add(crcBytes.toBytes());
}

int _crc32(Uint8List bytes) {
  var crc = 0xFFFFFFFF;
  for (final b in bytes) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
    }
  }
  return crc ^ 0xFFFFFFFF;
}

class BytesDataBuilder {
  final BytesBuilder _builder = BytesBuilder(copy: false);

  void addByte(int b) => _builder.addByte(b & 0xFF);

  void addUint32BE(int v) {
    _builder.add(<int>[
      (v >> 24) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 8) & 0xFF,
      v & 0xFF,
    ]);
  }

  Uint8List toBytes() => _builder.toBytes();
}
