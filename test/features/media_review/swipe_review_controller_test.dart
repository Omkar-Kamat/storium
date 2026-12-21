import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/media_index_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/media_index_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/media_review/data/local_swipe_review_service.dart';
import 'package:storage_keeper/features/media_review/domain/media_index_service.dart';
import 'package:storage_keeper/features/media_review/domain/media_models.dart';
import 'package:storage_keeper/features/media_review/domain/swipe_review_models.dart';
import 'package:storage_keeper/features/media_review/domain/swipe_review_service.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_review_controller.dart';

void main() {
  group('SwipeReviewController', () {
    test('preloads current and next 3 cards and updates on swipe', () async {
      final service = _FakeSwipeReviewService();
      final items = List<MediaItem>.generate(
        6,
        (i) => _photoItem('/media/photo_$i.png', sizeBytes: (i + 1) * 1000),
      );

      final controller = SwipeReviewController(
        items: items,
        service: service,
      );

      await Future<void>.delayed(Duration.zero);

      expect(
        service.fullImageRequests,
        equals(<String>[
          '/media/photo_0.png',
          '/media/photo_1.png',
          '/media/photo_2.png',
          '/media/photo_3.png',
        ]),
      );

      controller.applyDecision(SwipeDecision.keep);
      await Future<void>.delayed(Duration.zero);

      expect(controller.currentIndex, 1);
      expect(
        service.fullImageRequests,
        contains('/media/photo_4.png'),
      );
    });

    test('tracks Review Tray, running space saved, and one-step undo', () async {
      final service = _FakeSwipeReviewService();
      final items = <MediaItem>[
        _photoItem('/media/a.png'),
        _photoItem('/media/b.png', sizeBytes: 2048),
        _photoItem('/media/c.png', sizeBytes: 4096),
      ];

      final controller = SwipeReviewController(
        items: items,
        service: service,
      );

      expect(controller.reviewedCount, 0);
      expect(controller.totalCount, 3);
      expect(controller.spaceSavedBytes, 0);
      expect(controller.canUndo, isFalse);

      // Swipe left (delete -> Review Tray)
      controller.applyDecision(SwipeDecision.delete);
      expect(controller.reviewedCount, 1);
      expect(controller.progress, closeTo(1 / 3, 0.001));
      expect(controller.reviewTray.length, 1);
      expect(controller.spaceSavedBytes, 1024);
      expect(controller.canUndo, isTrue);

      // Swipe down (decide later)
      controller.applyDecision(SwipeDecision.later);
      expect(controller.reviewedCount, 2);
      expect(controller.laterItems.length, 1);
      expect(controller.canUndo, isTrue);

      // One-step undo restores photo_b and disables further undo
      await controller.undo();
      expect(controller.currentIndex, 1);
      expect(controller.currentItem?.path, '/media/b.png');
      expect(controller.laterItems, isEmpty);
      expect(controller.canUndo, isFalse);

      // Second undo is a no-op (strictly one-step)
      await controller.undo();
      expect(controller.currentIndex, 1);
      expect(controller.reviewTray.length, 1);

      // Confirm delete all moves Review Tray to Safe Trash
      final trashedCallbacks = <List<String>>[];
      final controller2 = SwipeReviewController(
        items: items,
        service: service,
        onItemsTrashed: trashedCallbacks.add,
      );
      controller2.applyDecision(SwipeDecision.delete);
      final result = await controller2.confirmDeleteAll();

      expect(result, isNotNull);
      expect(result!.trashedCount, 1);
      expect(controller2.reviewTray, isEmpty);
      expect(controller2.spaceSavedBytes, 1024);
      expect(trashedCallbacks, hasLength(1));
      expect(trashedCallbacks.first, equals(<String>['/media/a.png']));
    });
  });

  group('LocalSwipeReviewService', () {
    test('confirmDeleteAll moves files to Safe Trash and deletes from media_index',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('storium_swipe_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final fileA = File('${tempDir.path}/a.png')..writeAsBytesSync(<int>[1, 2, 3]);
      final fileB = File('${tempDir.path}/b.png')..writeAsBytesSync(<int>[4, 5, 6, 7]);
      final holdingDir = '${tempDir.path}/holding';

      final db = AppDatabase.openInMemory();
      addTearDown(db.close);

      final mediaRepo = SqliteMediaIndexRepository(db);
      final trashRepo = SqliteTrashIndexRepository(db);
      final actionRepo = SqliteActionLogRepository(db);
      final settingsService = DefaultSettingsService(
        SqliteSettingsRepository(db),
      );
      final safeTrash = DefaultSafeTrashService(
        trashIndexRepository: trashRepo,
        actionLogRepository: actionRepo,
        settingsService: settingsService,
        holdingDirectoryPath: holdingDir,
      );

      final now = DateTime.now().toUtc();
      await mediaRepo.upsertBatch(<MediaIndexEntry>[
        MediaIndexEntry(
          path: fileA.path,
          name: 'a.png',
          folder: tempDir.path,
          mediaType: 'photo',
          sizeBytes: 3,
          modifiedAt: now,
          dateTaken: now,
          indexedAt: now,
        ),
        MediaIndexEntry(
          path: fileB.path,
          name: 'b.png',
          folder: tempDir.path,
          mediaType: 'photo',
          sizeBytes: 4,
          modifiedAt: now,
          dateTaken: now,
          indexedAt: now,
        ),
      ]);

      final service = LocalSwipeReviewService(
        mediaIndexService: _DummyMediaIndexService(),
        mediaIndexRepository: mediaRepo,
        safeTrashService: safeTrash,
      );

      final result = await service.confirmDeleteAll(<MediaItem>[
        _photoItem(fileA.path, sizeBytes: 3),
      ]);

      expect(result.trashedCount, 1);
      expect(result.failedCount, 0);
      expect(result.bytesMovedToTrash, 3);
      expect(await fileA.exists(), isFalse);
      expect(await fileB.exists(), isTrue);

      final activeTrash = await safeTrash.listActive();
      expect(activeTrash, hasLength(1));
      expect(activeTrash.first.originalPath, fileA.path);

      final remainingIndex = await mediaRepo.getAll();
      expect(remainingIndex.map((e) => e.path), equals(<String>[fileB.path]));
    });
  });
}

MediaItem _photoItem(String path, {int sizeBytes = 1024}) {
  final now = DateTime.utc(2026);
  return MediaItem(
    path: path,
    name: path.split('/').last,
    folder: '/media',
    type: MediaType.photo,
    sizeBytes: sizeBytes,
    modifiedAt: now,
    dateTaken: now,
    indexedAt: now,
  );
}

class _FakeSwipeReviewService implements SwipeReviewService {
  final List<String> fullImageRequests = <String>[];
  final List<String> thumbnailRequests = <String>[];

  @override
  Future<Uint8List?> loadFullImageBytes(MediaItem item) async {
    fullImageRequests.add(item.path);
    return Uint8List.fromList(<int>[1, 2, 3, 4]);
  }

  @override
  Future<Uint8List?> loadThumbnailBytes(MediaItem item) async {
    thumbnailRequests.add(item.path);
    return Uint8List.fromList(<int>[5, 6, 7, 8]);
  }

  @override
  Future<SwipeTrashResult> confirmDeleteAll(List<MediaItem> items) async {
    final paths = items.map((e) => e.path).toList(growable: false);
    final total = items.fold<int>(0, (sum, item) => sum + item.sizeBytes);
    return SwipeTrashResult(
      trashedPaths: paths,
      failedPaths: const <String>[],
      bytesMovedToTrash: total,
    );
  }
}

class _DummyMediaIndexService implements MediaIndexService {
  @override
  Future<void> cancelIndexing() async {}

  @override
  Future<String?> generateVideoPreviewClip(
    MediaItem item, {
    int maxDurationSeconds = 4,
  }) async =>
      null;

  @override
  Future<List<MediaItem>> getIndexedItems({MediaType? type}) async =>
      const <MediaItem>[];

  @override
  Future<String?> getOrGenerateThumbnail(MediaItem item) async => null;

  @override
  Stream<MediaIndexProgress> indexLibrary({bool forceRefresh = false}) =>
      const Stream<MediaIndexProgress>.empty();

  @override
  Future<MediaLibraryConfig> loadConfig() async => const MediaLibraryConfig();

  @override
  Future<Uint8List?> loadThumbnailBytes(MediaItem item) async => null;

  @override
  Future<void> openInSystemViewer(String path) async {}

  @override
  Future<String?> pickFolder({String? initialPath}) async => null;

  @override
  Future<void> saveConfig(MediaLibraryConfig config) async {}
}
