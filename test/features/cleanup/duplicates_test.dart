import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_duplicate_service.dart';
import 'package:storage_keeper/features/cleanup/data/perceptual_hash.dart';
import 'package:storage_keeper/features/cleanup/domain/duplicate_models.dart';
import 'package:storage_keeper/features/cleanup/ui/duplicate_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/duplicates_view.dart';

void main() {
  late Directory tempDir;
  late AppDatabase database;
  late DefaultSafeTrashService safeTrashService;
  late LocalDuplicateService service;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('storium_duplicates_test_');
    database = AppDatabase.openInMemory();
    final settingsService = DefaultSettingsService(
      SqliteSettingsRepository(database),
    );
    safeTrashService = DefaultSafeTrashService(
      trashIndexRepository: SqliteTrashIndexRepository(database),
      actionLogRepository: SqliteActionLogRepository(database),
      settingsService: settingsService,
      holdingDirectoryPath: '${tempDir.path}/holding',
    );
    service = LocalDuplicateService(
      safeTrashService: safeTrashService,
      settingsService: settingsService,
    );
  });

  tearDown(() {
    database.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test(
    'Stage 1 confirms exact duplicates and rejects partial-fingerprint collisions',
    () async {
      final picturesDir = Directory('${tempDir.path}/Pictures/2023')
        ..createSync(recursive: true);
      final downloadsDir = Directory('${tempDir.path}/Downloads')
        ..createSync();

      // 40 KB files: identical head/mid/tail 8KB slices, different byte at 12KB.
      final bytesA = Uint8List(40 * 1024);
      final bytesB = Uint8List.fromList(bytesA);
      bytesB[12000] = 0x7F;
      final bytesACopy = Uint8List.fromList(bytesA);

      final fileA = File('${picturesDir.path}/doc.bin')
        ..writeAsBytesSync(bytesA);
      final fileACopy = File('${downloadsDir.path}/doc_copy.bin')
        ..writeAsBytesSync(bytesACopy);
      final fileB = File('${downloadsDir.path}/doc_different.bin')
        ..writeAsBytesSync(bytesB);

      fileA.setLastModifiedSync(DateTime(2023, 5));
      fileACopy.setLastModifiedSync(DateTime(2024, 5));
      fileB.setLastModifiedSync(DateTime(2024, 5, 2));

      final result = await service.scanDuplicates(rootPath: tempDir.path);

      expect(result.exactGroups, hasLength(1));
      final group = result.exactGroups.first;
      expect(group.kind, DuplicateKind.exact);
      expect(group.similarityPercent, 100);
      expect(
        group.items.map((e) => e.path).toSet(),
        <String>{fileA.path, fileACopy.path},
      );
      expect(group.suggestedKeepPath, fileA.path);
    },
  );

  test(
    'Stage 2 detects resized similar photos, separates unrelated ones, and '
    'suggests highest quality copy to keep',
    () async {
      final picturesDir = Directory('${tempDir.path}/Pictures/2024')
        ..createSync(recursive: true);
      final downloadsDir = Directory('${tempDir.path}/Downloads')
        ..createSync();

      final originalRgb = _buildDiagonalGradientRgb(64, 64);
      final resizedRgb = _downsampleRgb(originalRgb, 64, 64, 32, 32);
      final unrelatedRgb = _buildCheckerboardRgb(64, 64);

      final originalPng = File('${picturesDir.path}/photo.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, originalRgb));
      final resizedPng = File('${downloadsDir.path}/photo_resized.png')
        ..writeAsBytesSync(_encodePngRgb(32, 32, resizedRgb));
      final unrelatedPng = File('${picturesDir.path}/unrelated.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, unrelatedRgb));

      expect(PerceptualHasher.tryHashPngBytes(originalPng.readAsBytesSync()),
          isNotNull);
      expect(unrelatedPng.existsSync(), isTrue);

      final result = await service.scanDuplicates(
        rootPath: tempDir.path,
        similarityPercent: 88,
      );

      expect(result.exactGroups, isEmpty);
      expect(result.similarPhotoGroups, hasLength(1));

      final group = result.similarPhotoGroups.first;
      expect(group.kind, DuplicateKind.similarPhoto);
      expect(
        group.items.map((e) => e.path).toSet(),
        <String>{originalPng.path, resizedPng.path},
      );
      expect(group.suggestedKeepPath, originalPng.path);
      expect(group.items.first.keepReason, contains('Highest quality'));
    },
  );

  test(
    'DuplicateController supports keep override, Safe Trash move, and Undo',
    () async {
      final dir = Directory('${tempDir.path}/Pictures/2025')
        ..createSync(recursive: true);
      final payload = Uint8List.fromList(List<int>.generate(256, (i) => i));
      final first = File('${dir.path}/a.bin')..writeAsBytesSync(payload);
      final second = File('${dir.path}/b.bin')..writeAsBytesSync(payload);
      first.setLastModifiedSync(DateTime(2025));
      second.setLastModifiedSync(DateTime(2025, 2));

      final controller = DuplicateController(service: service);
      await controller.scan(rootPath: tempDir.path);

      expect(controller.exactGroups, hasLength(1));
      final group = controller.exactGroups.first;
      expect(controller.keepPathFor(group), first.path);
      expect(controller.isSelectedForRemoval(second.path), isTrue);

      // Override Keep to second file.
      controller.setKeepPath(group, second.path);
      expect(controller.keepPathFor(group), second.path);
      expect(controller.isSelectedForRemoval(first.path), isTrue);
      expect(controller.isSelectedForRemoval(second.path), isFalse);

      await controller.moveSelectedToSafeTrash();
      expect(first.existsSync(), isFalse);
      expect(second.existsSync(), isTrue);
      expect(controller.lastResult?.cleanedItemCount, 1);

      await controller.undoLastMove();
      expect(first.existsSync(), isTrue);
      expect(second.existsSync(), isTrue);
    },
  );

  testWidgets(
    'DuplicatesView renders side-by-side copies and adjustable similarity slider',
    (tester) async {
      final dir = Directory('${tempDir.path}/Pictures/2025')
        ..createSync(recursive: true);
      final rgb = _buildDiagonalGradientRgb(64, 64);
      final small = _downsampleRgb(rgb, 64, 64, 32, 32);
      File('${dir.path}/orig.png').writeAsBytesSync(_encodePngRgb(64, 64, rgb));
      File('${dir.path}/small.png')
          .writeAsBytesSync(_encodePngRgb(32, 32, small));

      final controller = DuplicateController(service: service);
      await tester.runAsync(() => controller.scan(rootPath: tempDir.path));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (_, _) => DuplicatesView(controller: controller),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('orig.png'), findsOneWidget);
      expect(find.text('small.png'), findsOneWidget);
      expect(find.text('Photo similarity: 92%'), findsOneWidget);
      expect(find.text('Keeping'), findsOneWidget);
      expect(find.text('Keep this'), findsOneWidget);
      controller.dispose();
    },
  );

  test(
    'Similar photos require manual approval and edited photos are never penalized',
    () async {
      final picturesDir = Directory('${tempDir.path}/Pictures/2024')
        ..createSync(recursive: true);
      final rgb = _buildDiagonalGradientRgb(64, 64);

      final origFile = File('${picturesDir.path}/sunset.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, rgb));
      final editedFile = File('${picturesDir.path}/sunset_edited.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, rgb));

      // Make editedFile slightly different (e.g. a few pixels brighter) so it
      // is a similar photo rather than an exact duplicate.
      final editedRgb = Uint8List.fromList(rgb);
      for (var i = 0; i < 60; i++) {
        editedRgb[i] = (editedRgb[i] + 5).clamp(0, 255);
      }
      editedFile.writeAsBytesSync(_encodePngRgb(64, 64, editedRgb));

      origFile.setLastModifiedSync(DateTime(2024, 6));
      editedFile.setLastModifiedSync(DateTime(2024, 6, 2));

      final controller = DuplicateController(service: service);
      await controller.scan(rootPath: tempDir.path);

      expect(controller.exactGroups, isEmpty);
      expect(controller.similarGroups, hasLength(1));

      final group = controller.similarGroups.first;
      expect(group.hasEditedCopy, isTrue);
      expect(group.keepExplanation, contains('Edited version present'));

      // Similar photos must NEVER be auto-selected for removal.
      expect(controller.isSelectedForRemoval(origFile.path), isFalse);
      expect(controller.isSelectedForRemoval(editedFile.path), isFalse);
      expect(controller.selectedRemovalCount, 0);

      // Changing keep copy still does not auto-select the other for removal.
      controller.setKeepPath(group, editedFile.path);
      expect(controller.isSelectedForRemoval(origFile.path), isFalse);
      expect(controller.isSelectedForRemoval(editedFile.path), isFalse);

      // User manually approves moving origFile to Recovery.
      controller.toggleRemoval(group, origFile.path, true);
      expect(controller.selectedRemovalCount, 1);

      await controller.moveSelectedToSafeTrash();
      expect(origFile.existsSync(), isFalse);
      expect(editedFile.existsSync(), isTrue);

      await controller.undoLastMove();
      expect(origFile.existsSync(), isTrue);
      controller.dispose();
    },
  );
}

Uint8List _buildDiagonalGradientRgb(int w, int h) {
  final out = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final idx = (y * w + x) * 3;
      out[idx] = ((x * 255) ~/ w).clamp(0, 255);
      out[idx + 1] = ((y * 255) ~/ h).clamp(0, 255);
      out[idx + 2] = (((x + y) * 127) ~/ (w + h)).clamp(0, 255);
    }
  }
  return out;
}

Uint8List _buildCheckerboardRgb(int w, int h) {
  final out = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final idx = (y * w + x) * 3;
      final on = ((x ~/ 8) + (y ~/ 8)).isEven;
      final v = on ? 240 : 15;
      out[idx] = v;
      out[idx + 1] = 255 - v;
      out[idx + 2] = v;
    }
  }
  return out;
}

Uint8List _downsampleRgb(Uint8List src, int sw, int sh, int dw, int dh) {
  final out = Uint8List(dw * dh * 3);
  for (var y = 0; y < dh; y++) {
    final sy = (y * sh) ~/ dh;
    for (var x = 0; x < dw; x++) {
      final sx = (x * sw) ~/ dw;
      final sIdx = (sy * sw + sx) * 3;
      final dIdx = (y * dw + x) * 3;
      out[dIdx] = src[sIdx];
      out[dIdx + 1] = src[sIdx + 1];
      out[dIdx + 2] = src[sIdx + 2];
    }
  }
  return out;
}

Uint8List _encodePngRgb(int width, int height, Uint8List rgb) {
  final raw = BytesBuilder(copy: false);
  for (var y = 0; y < height; y++) {
    raw.addByte(0); // Filter None.
    final start = y * width * 3;
    raw.add(Uint8List.sublistView(rgb, start, start + width * 3));
  }
  final compressed = zlib.encode(raw.takeBytes());

  final out = BytesBuilder(copy: false)
    ..add(const <int>[137, 80, 78, 71, 13, 10, 26, 10]);

  void addChunk(String type, List<int> data) {
    final lenBytes = ByteData(4)..setUint32(0, data.length);
    final typeBytes = type.codeUnits;
    final crcInput = Uint8List(4 + data.length)
      ..setAll(0, typeBytes)
      ..setAll(4, data);
    final crcBytes = ByteData(4)..setUint32(0, _crc32(crcInput));
    out
      ..add(lenBytes.buffer.asUint8List())
      ..add(typeBytes)
      ..add(data)
      ..add(crcBytes.buffer.asUint8List());
  }

  final ihdr = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 2) // RGB
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  addChunk('IHDR', ihdr.buffer.asUint8List());
  addChunk('IDAT', compressed);
  addChunk('IEND', const <int>[]);
  return out.takeBytes();
}

int _crc32(Uint8List bytes) {
  var crc = 0xFFFFFFFF;
  for (final b in bytes) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      final mask = -(crc & 1);
      crc = (crc >>> 1) ^ (0xEDB88320 & mask);
    }
  }
  return crc ^ 0xFFFFFFFF;
}
