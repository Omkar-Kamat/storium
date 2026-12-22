import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/media_index_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/media_index_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_file_system.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/media_review/data/local_folder_target_service.dart';
import 'package:storage_keeper/features/media_review/domain/media_index_service.dart';
import 'package:storage_keeper/features/media_review/domain/media_models.dart';
import 'package:storage_keeper/features/media_review/domain/swipe_review_models.dart';
import 'package:storage_keeper/features/media_review/domain/swipe_review_service.dart';
import 'package:storage_keeper/features/media_review/ui/folder_targets_controller.dart';
import 'package:storage_keeper/features/media_review/ui/media_library_controller.dart';
import 'package:storage_keeper/features/media_review/ui/media_review_page.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_media_player.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_review_controller.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_review_page.dart';

void main() {
  final validPngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );

  late AppDatabase db;
  late SqliteActionLogRepository actionLogRepo;
  late SqliteMediaIndexRepository mediaIndexRepo;
  late DefaultSettingsService settingsService;
  late _InMemoryFileSystem fakeFs;

  setUp(() {
    db = AppDatabase.openInMemory();
    actionLogRepo = SqliteActionLogRepository(db);
    mediaIndexRepo = SqliteMediaIndexRepository(db);
    settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    fakeFs = _InMemoryFileSystem();
  });

  tearDown(() {
    db.close();
  });

  Future<MediaItem> createItem(
    String name, {
    MediaType type = MediaType.photo,
    int? durationMs,
  }) async {
    const srcDir = '/sandbox/src';
    final path = '$srcDir/$name';
    fakeFs.files[path] = validPngBytes.length;
    final now = DateTime.utc(2026, 2, 10);
    final item = MediaItem(
      path: path,
      name: name,
      folder: srcDir,
      type: type,
      sizeBytes: validPngBytes.length,
      modifiedAt: now,
      dateTaken: now,
      indexedAt: now,
      durationMs: durationMs,
    );
    await mediaIndexRepo.upsert(
      MediaIndexEntry(
        path: item.path,
        name: item.name,
        folder: item.folder,
        mediaType: item.type.storageValue,
        sizeBytes: item.sizeBytes,
        modifiedAt: item.modifiedAt,
        dateTaken: item.dateTaken,
        durationMs: item.durationMs,
        indexedAt: item.indexedAt,
      ),
    );
    return item;
  }

  testWidgets(
      'SwipeReviewPage drags photo and video onto folder target, '
      'advances stack, and Z undo restores file and card', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final photo = await createItem('vacation.png');
    final video = await createItem(
      'clip.mp4',
      type: MediaType.video,
      durationMs: 5000,
    );
    const destDir = '/sandbox/Favorites';

    final folderService = LocalFolderTargetService(
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      mediaIndexRepository: mediaIndexRepo,
      fileSystem: fakeFs,
    );
    final foldersCtrl = FolderTargetsController(service: folderService);
    await foldersCtrl.initialize();
    final target = await foldersCtrl.addTarget(
      path: destDir,
      name: 'Favorites',
    );

    final swipeCtrl = SwipeReviewController(
      items: <MediaItem>[photo, video],
      service: _FakeSwipeReviewService(validPngBytes),
      onUndoFiledMove: foldersCtrl.undoMoveRecords,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SwipeReviewPage(
          controller: swipeCtrl,
          folderTargetsController: foldersCtrl,
          playerFactory: _FakeSwipeMediaPlayer.new,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('0 / 2'), findsOneWidget);
    expect(find.text('vacation.png'), findsOneWidget);
    expect(find.text('Favorites'), findsOneWidget);

    // Drag current photo onto Favorites folder target
    final cardFinder = find.byKey(ValueKey<String>(photo.path));
    final targetFinder =
        find.byKey(ValueKey<String>('folder_target_${target.id}'));
    final drag = await tester.startGesture(tester.getCenter(cardFinder));
    await drag.moveTo(tester.getCenter(targetFinder));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();

    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.text('clip.mp4'), findsOneWidget);
    expect(fakeFs.files.containsKey('$destDir/vacation.png'), isTrue);
    expect(fakeFs.files.containsKey(photo.path), isFalse);

    // Press Z to undo -> restores file AND restores card onto stack
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.pumpAndSettle();

    expect(find.text('0 / 2'), findsOneWidget);
    expect(find.text('vacation.png'), findsOneWidget);
    expect(fakeFs.files.containsKey(photo.path), isTrue);
    expect(fakeFs.files.containsKey('$destDir/vacation.png'), isFalse);
  });

  testWidgets('MediaReviewPage supports multi-select bulk drag onto folder target and undo',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final photo = await createItem('grid_photo.png');
    final video = await createItem(
      'grid_video.mp4',
      type: MediaType.video,
      durationMs: 4000,
    );
    const destDir = '/sandbox/SelectedAlbum';

    final folderService = LocalFolderTargetService(
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      mediaIndexRepository: mediaIndexRepo,
      fileSystem: fakeFs,
    );
    final foldersCtrl = FolderTargetsController(service: folderService);
    await foldersCtrl.initialize();
    final target = await foldersCtrl.addTarget(
      path: destDir,
      name: 'SelectedAlbum',
    );

    final mediaCtrl = MediaLibraryController(
      service: _RepoBackedMediaIndexService(mediaIndexRepo, validPngBytes),
    );
    await mediaCtrl.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaReviewPage(
            controller: mediaCtrl,
            folderTargetsController: foldersCtrl,
            swipeReviewService: _FakeSwipeReviewService(validPngBytes),
            playerFactory: _FakeSwipeMediaPlayer.new,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Enter Select mode and select both items
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 selected'), findsOneWidget);

    // Bulk drag from first tile onto SelectedAlbum folder target
    final firstTile = find.byKey(ValueKey<String>(photo.path));
    final targetFinder =
        find.byKey(ValueKey<String>('folder_target_${target.id}'));
    final drag = await tester.startGesture(tester.getCenter(firstTile));
    await drag.moveTo(tester.getCenter(targetFinder));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();

    expect(fakeFs.files.containsKey('$destDir/grid_photo.png'), isTrue);
    expect(fakeFs.files.containsKey('$destDir/grid_video.mp4'), isTrue);
    expect(fakeFs.files.containsKey(photo.path), isFalse);
    expect(fakeFs.files.containsKey(video.path), isFalse);
    expect(find.textContaining('Moved 2 items to SelectedAlbum.'), findsOneWidget);

    // Click Undo in status banner
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(fakeFs.files.containsKey(photo.path), isTrue);
    expect(fakeFs.files.containsKey(video.path), isTrue);
    expect(fakeFs.files.containsKey('$destDir/grid_photo.png'), isFalse);
  });
}

class _FakeSwipeReviewService implements SwipeReviewService {
  _FakeSwipeReviewService(this.bytes);

  final Uint8List bytes;

  @override
  Future<SwipeTrashResult> confirmDeleteAll(List<MediaItem> items) async {
    return const SwipeTrashResult(
      trashedPaths: <String>[],
      failedPaths: <String>[],
      bytesMovedToTrash: 0,
    );
  }

  @override
  Future<Uint8List?> loadFullImageBytes(MediaItem item) async => bytes;

  @override
  Future<Uint8List?> loadThumbnailBytes(MediaItem item) async => bytes;
}

class _FakeSwipeMediaPlayer extends ChangeNotifier implements SwipeMediaPlayer {
  bool _isMuted = true;
  bool _isPlaying = false;
  bool _isReady = false;
  Duration _position = Duration.zero;
  final Duration _duration = const Duration(seconds: 5);

  @override
  bool get isMuted => _isMuted;

  @override
  bool get isPlaying => _isPlaying;

  @override
  Duration get position => _position;

  @override
  Duration get duration => _duration;

  @override
  bool get isReady => _isReady;

  @override
  Future<void> open(
    String path, {
    required bool muted,
    bool loop = true,
  }) async {
    _isMuted = muted;
    _isPlaying = true;
    _isReady = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    _isPlaying = false;
    notifyListeners();
  }

  @override
  Future<void> play() async {
    _isPlaying = true;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration position) async {
    _position = position;
    notifyListeners();
  }

  @override
  Future<void> setMuted(bool muted) async {
    _isMuted = muted;
    notifyListeners();
  }

  @override
  Future<void> toggleMute() => setMuted(!_isMuted);

  @override
  Future<void> togglePlayPause() => _isPlaying ? pause() : play();

  @override
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain}) {
    return const ColoredBox(color: Colors.black54);
  }
}

class _RepoBackedMediaIndexService implements MediaIndexService {
  _RepoBackedMediaIndexService(this.repo, this.bytes);

  final MediaIndexRepository repo;
  final Uint8List bytes;

  @override
  Future<void> cancelIndexing() async {}

  @override
  Future<String?> generateVideoPreviewClip(
    MediaItem item, {
    int maxDurationSeconds = 4,
  }) async =>
      null;

  @override
  Future<List<MediaItem>> getIndexedItems({MediaType? type}) async {
    final entries = await repo.getAll(mediaType: type?.storageValue);
    return entries
        .map(
          (e) => MediaItem(
            path: e.path,
            name: e.name,
            folder: e.folder,
            type: MediaType.fromStorageValue(e.mediaType),
            sizeBytes: e.sizeBytes,
            modifiedAt: e.modifiedAt,
            dateTaken: e.dateTaken,
            indexedAt: e.indexedAt,
            durationMs: e.durationMs,
            width: e.width,
            height: e.height,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<String?> getOrGenerateThumbnail(MediaItem item) async => null;

  @override
  Stream<MediaIndexProgress> indexLibrary({bool forceRefresh = false}) =>
      const Stream<MediaIndexProgress>.empty();

  @override
  Future<MediaLibraryConfig> loadConfig() async => const MediaLibraryConfig(
        includedFolders: <String>['/tmp'],
      );

  @override
  Future<Uint8List?> loadThumbnailBytes(MediaItem item) async => bytes;

  @override
  Future<void> openInSystemViewer(String path) async {}

  @override
  Future<String?> pickFolder({String? initialPath}) async => null;

  @override
  Future<void> saveConfig(MediaLibraryConfig config) async {}
}

class _InMemoryFileSystem implements SafeTrashFileSystem {
  final Map<String, int> files = <String, int>{};

  @override
  Future<int?> availableSpaceBytes(String directoryPath) async => 1000000;

  @override
  Future<void> copyFile(String sourcePath, String destinationPath) async {
    files[destinationPath] = files[sourcePath] ?? 0;
  }

  @override
  Future<void> deleteFile(String path) async {
    files.remove(path);
  }

  @override
  Future<void> ensureDirectory(String path) async {}

  @override
  Future<FileSystemEntityType> entityType(
    String path, {
    bool followLinks = false,
  }) async {
    return files.containsKey(path)
        ? FileSystemEntityType.file
        : FileSystemEntityType.notFound;
  }

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<int> fileSize(String path) async => files[path] ?? 0;

  @override
  Future<int> directorySize(String path) async => 0;

  @override
  Future<void> copyDirectory(String sourcePath, String destinationPath) async {}

  @override
  Future<bool> verifyDirectoryIdentical(
    String firstPath,
    String secondPath,
  ) async =>
      false;

  @override
  Future<void> deleteDirectory(String path) async {}

  @override
  Future<void> writeString(String path, String contents) async {}

  @override
  Future<void> rename(String sourcePath, String destinationPath) async {
    final size = files.remove(sourcePath) ?? 0;
    files[destinationPath] = size;
  }

  @override
  Future<bool> verifyIdentical(String firstPath, String secondPath) async =>
      files[firstPath] == files[secondPath];
}
