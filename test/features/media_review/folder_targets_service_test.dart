import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/core/database/models/media_index_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/media_index_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_file_system.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/media_review/data/local_folder_target_service.dart';
import 'package:storage_keeper/features/media_review/domain/folder_target_models.dart';
import 'package:storage_keeper/features/media_review/domain/media_models.dart';
import 'package:storage_keeper/features/media_review/ui/folder_targets_controller.dart';

void main() {
  late AppDatabase db;
  late SqliteActionLogRepository actionLogRepo;
  late SqliteMediaIndexRepository mediaIndexRepo;
  late DefaultSettingsService settingsService;
  late Directory tempDir;

  setUp(() {
    db = AppDatabase.openInMemory();
    actionLogRepo = SqliteActionLogRepository(db);
    mediaIndexRepo = SqliteMediaIndexRepository(db);
    settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    tempDir = Directory.systemTemp.createTempSync('storium_folder_targets_');
  });

  tearDown(() {
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  MediaItem createRealFileItem(
    String name, {
    MediaType type = MediaType.photo,
    DateTime? dateTaken,
    String contents = 'hello storium',
  }) {
    final srcDir = Directory('${tempDir.path}/src')..createSync(recursive: true);
    final file = File('${srcDir.path}/$name')..writeAsStringSync(contents);
    final taken = dateTaken ?? DateTime.utc(2025, 4, 15, 10, 30);
    final item = MediaItem(
      path: file.path,
      name: name,
      folder: srcDir.path,
      type: type,
      sizeBytes: file.lengthSync(),
      modifiedAt: taken,
      dateTaken: taken,
      indexedAt: taken,
    );
    return item;
  }

  Future<void> seedIndex(MediaItem item) async {
    await mediaIndexRepo.upsert(
      MediaIndexEntry(
        path: item.path,
        name: item.name,
        folder: item.folder,
        mediaType: item.type.storageValue,
        sizeBytes: item.sizeBytes,
        modifiedAt: item.modifiedAt,
        dateTaken: item.dateTaken,
        indexedAt: item.indexedAt,
      ),
    );
  }

  test('moves photo, video, and audio, logs to action_log, and undoes cleanly',
      () async {
    final service = LocalFolderTargetService(
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      mediaIndexRepository: mediaIndexRepo,
    );

    final photo = createRealFileItem('trip.png', contents: 'photo-bytes');
    final video = createRealFileItem(
      'clip.mp4',
      type: MediaType.video,
      contents: 'video-bytes',
    );
    final audio = createRealFileItem(
      'memo.mp3',
      type: MediaType.audio,
      contents: 'audio-bytes',
    );
    await seedIndex(photo);
    await seedIndex(video);
    await seedIndex(audio);

    final destDir = Directory('${tempDir.path}/Albums')..createSync();
    final target = FolderTarget(
      id: 't1',
      name: 'Albums',
      path: destDir.path,
    );

    final moveResult = await service.moveItems(
      <MediaItem>[photo, video, audio],
      target: target,
    );

    expect(moveResult.movedItems, hasLength(3));
    expect(moveResult.failures, isEmpty);
    expect(File(photo.path).existsSync(), isFalse);
    expect(File('${destDir.path}/trip.png').existsSync(), isTrue);
    expect(File('${destDir.path}/clip.mp4').existsSync(), isTrue);
    expect(File('${destDir.path}/memo.mp3').existsSync(), isTrue);

    final logs = await actionLogRepo.getRecent(limit: 10);
    expect(logs, hasLength(3));
    expect(logs.every((l) => l.actionType == 'move_to_folder'), isTrue);
    expect(logs.every((l) => l.status == ActionLogStatus.applied), isTrue);

    expect(await mediaIndexRepo.getByPath(photo.path), isNull);
    expect(
      await mediaIndexRepo.getByPath('${destDir.path}/trip.png'),
      isNotNull,
    );

    // Undo restores files, media_index, and marks action_log undone.
    final undoResult = await service.undoMoves(moveResult.movedItems);
    expect(undoResult.isCompleteSuccess, isTrue);
    expect(File(photo.path).existsSync(), isTrue);
    expect(File(video.path).existsSync(), isTrue);
    expect(File(audio.path).existsSync(), isTrue);
    expect(File('${destDir.path}/trip.png').existsSync(), isFalse);

    final logsAfterUndo = await actionLogRepo.getRecent(limit: 10);
    expect(
      logsAfterUndo.every((l) => l.status == ActionLogStatus.undone),
      isTrue,
    );
    expect(await mediaIndexRepo.getByPath(photo.path), isNotNull);
  });

  test('supports optional year and year/month date subfolders', () async {
    final service = LocalFolderTargetService(
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      mediaIndexRepository: mediaIndexRepo,
    );

    final itemA = createRealFileItem(
      'a.png',
      dateTaken: DateTime(2024, 11, 5),
    );
    final itemB = createRealFileItem(
      'b.mp4',
      type: MediaType.video,
      dateTaken: DateTime(2025, 3, 9),
    );
    final destDir = Directory('${tempDir.path}/Archive')..createSync();

    final yearTarget = FolderTarget(
      id: 'y',
      name: 'By Year',
      path: destDir.path,
      dateSubfolderMode: DateSubfolderMode.year,
    );
    final resA = await service.moveItems(<MediaItem>[itemA], target: yearTarget);
    expect(resA.movedItems, hasLength(1));
    expect(
      resA.movedItems.first.destinationPath,
      '${destDir.path}/2024/a.png',
    );
    expect(File('${destDir.path}/2024/a.png').existsSync(), isTrue);

    final ymTarget = FolderTarget(
      id: 'ym',
      name: 'By Year/Month',
      path: destDir.path,
      dateSubfolderMode: DateSubfolderMode.yearMonth,
    );
    final resB = await service.moveItems(<MediaItem>[itemB], target: ymTarget);
    expect(resB.movedItems, hasLength(1));
    expect(
      resB.movedItems.first.destinationPath,
      '${destDir.path}/2025/2025-03/b.mp4',
    );
    expect(File('${destDir.path}/2025/2025-03/b.mp4').existsSync(), isTrue);
  });

  test('handles name clashes with rename or skip without overwriting', () async {
    final service = LocalFolderTargetService(
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      mediaIndexRepository: mediaIndexRepo,
    );

    final destDir = Directory('${tempDir.path}/ClashDest')..createSync();
    File('${destDir.path}/dup.png').writeAsStringSync('existing-file');

    final item1 = createRealFileItem('dup.png', contents: 'new-file-1');
    final target = FolderTarget(id: 'c', name: 'Clash', path: destDir.path);

    // Rename keeps both
    final renameRes = await service.moveItems(
      <MediaItem>[item1],
      target: target,
      onNameClash: (_, _) async => NameClashAction.rename,
    );
    expect(renameRes.movedItems, hasLength(1));
    expect(
      renameRes.movedItems.first.destinationPath,
      '${destDir.path}/dup (1).png',
    );
    expect(File('${destDir.path}/dup.png').readAsStringSync(), 'existing-file');
    expect(
      File('${destDir.path}/dup (1).png').readAsStringSync(),
      'new-file-1',
    );

    // Skip leaves source untouched
    final item2 = createRealFileItem('dup.png', contents: 'new-file-2');
    final skipRes = await service.moveItems(
      <MediaItem>[item2],
      target: target,
      onNameClash: (_, _) async => NameClashAction.skip,
    );
    expect(skipRes.movedItems, isEmpty);
    expect(skipRes.skippedPaths, equals(<String>[item2.path]));
    expect(File(item2.path).existsSync(), isTrue);
  });

  test('handles cross-device EXDEV fallback and read-only destinations',
      () async {
    final fakeFs = _FakeMoveFileSystem(
      existingFiles: <String, int>{'/drive1/photo.jpg': 1024},
      throwExdevOnRename: true,
      availableBytes: 4096,
    );
    final service = LocalFolderTargetService(
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      mediaIndexRepository: mediaIndexRepo,
      fileSystem: fakeFs,
    );

    final item = MediaItem(
      path: '/drive1/photo.jpg',
      name: 'photo.jpg',
      folder: '/drive1',
      type: MediaType.photo,
      sizeBytes: 1024,
      modifiedAt: DateTime.utc(2026),
      dateTaken: DateTime.utc(2026),
      indexedAt: DateTime.utc(2026),
    );
    const target = FolderTarget(
      id: 'ext',
      name: 'External Drive',
      path: '/drive2/Photos',
    );

    final exdevResult = await service.moveItems(<MediaItem>[item], target: target);
    expect(exdevResult.movedItems, hasLength(1));
    expect(fakeFs.copiedFiles, isNotEmpty);
    expect(fakeFs.verifiedFiles, isNotEmpty);
    expect(fakeFs.deletedFiles, contains('/drive1/photo.jpg'));
    expect(fakeFs.existingFiles.containsKey('/drive2/Photos/photo.jpg'), isTrue);

    // Read-only destination reports clear error and leaves source untouched
    final readOnlyFs = _FakeMoveFileSystem(
      existingFiles: <String, int>{'/drive1/video.mp4': 2048},
      throwReadOnlyOnEnsureDir: true,
    );
    final readOnlyService = LocalFolderTargetService(
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      mediaIndexRepository: mediaIndexRepo,
      fileSystem: readOnlyFs,
    );
    final videoItem = MediaItem(
      path: '/drive1/video.mp4',
      name: 'video.mp4',
      folder: '/drive1',
      type: MediaType.video,
      sizeBytes: 2048,
      modifiedAt: DateTime.utc(2026),
      dateTaken: DateTime.utc(2026),
      indexedAt: DateTime.utc(2026),
    );
    final roResult = await readOnlyService.moveItems(
      <MediaItem>[videoItem],
      target: const FolderTarget(
        id: 'ro',
        name: 'Locked',
        path: '/mnt/readonly',
      ),
    );
    expect(roResult.movedItems, isEmpty);
    expect(roResult.failures, hasLength(1));
    expect(
      roResult.failures.first.reason,
      FolderMoveFailureReason.readOnlyDestination,
    );
    expect(
      roResult.failures.first.message,
      contains('read-only or permission was denied'),
    );
  });

  test('FolderTargetsController supports add, rename, reorder, pin, and persistence',
      () async {
    final service = LocalFolderTargetService(
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      mediaIndexRepository: mediaIndexRepo,
    );
    final ctrl = FolderTargetsController(service: service);
    await ctrl.initialize();

    final a = await ctrl.addTarget(path: '/tmp/A', name: 'Alpha');
    final b = await ctrl.addTarget(path: '/tmp/B', name: 'Beta');
    await ctrl.renameTarget(b.id, 'Beta Renamed');
    await ctrl.moveTargetUp(b.id);
    expect(ctrl.targets.first.name, 'Beta Renamed');

    // Pinning Alpha moves it above Beta Renamed
    await ctrl.togglePin(a.id);
    expect(ctrl.targets.first.id, a.id);
    expect(ctrl.targets.first.isPinned, isTrue);

    // Reloading in a new controller preserves state
    final ctrl2 = FolderTargetsController(service: service);
    await ctrl2.initialize();
    expect(ctrl2.targets, hasLength(2));
    expect(ctrl2.targets.first.name, 'Alpha');
    expect(ctrl2.targets.first.isPinned, isTrue);
    expect(ctrl2.targets.last.name, 'Beta Renamed');
  });
}

class _FakeMoveFileSystem implements SafeTrashFileSystem {
  _FakeMoveFileSystem({
    required this.existingFiles,
    this.throwExdevOnRename = false,
    this.throwReadOnlyOnEnsureDir = false,
    this.availableBytes = 100000,
  });

  final Map<String, int> existingFiles;
  final bool throwExdevOnRename;
  final bool throwReadOnlyOnEnsureDir;
  final int availableBytes;

  final List<String> copiedFiles = <String>[];
  final List<String> verifiedFiles = <String>[];
  final List<String> deletedFiles = <String>[];

  @override
  Future<int?> availableSpaceBytes(String directoryPath) async => availableBytes;

  @override
  Future<void> copyFile(String sourcePath, String destinationPath) async {
    copiedFiles.add('$sourcePath -> $destinationPath');
    existingFiles[destinationPath] = existingFiles[sourcePath] ?? 0;
  }

  @override
  Future<void> deleteFile(String path) async {
    deletedFiles.add(path);
    existingFiles.remove(path);
  }

  @override
  Future<void> ensureDirectory(String path) async {
    if (throwReadOnlyOnEnsureDir) {
      throw const FileSystemException(
        'Read-only file system',
        '/mnt/readonly',
        OSError('Read-only file system', 30),
      );
    }
  }

  @override
  Future<FileSystemEntityType> entityType(
    String path, {
    bool followLinks = false,
  }) async {
    return existingFiles.containsKey(path)
        ? FileSystemEntityType.file
        : FileSystemEntityType.notFound;
  }

  @override
  Future<bool> exists(String path) async => existingFiles.containsKey(path);

  @override
  Future<int> fileSize(String path) async => existingFiles[path] ?? 0;

  @override
  Future<int> directorySize(String path) async => 0;

  @override
  Future<void> copyDirectory(String sourcePath, String destinationPath) async {}

  @override
  Future<void> writeString(String path, String contents) async {}

  @override
  Future<bool> verifyDirectoryIdentical(
    String firstPath,
    String secondPath,
  ) async =>
      false;

  @override
  Future<void> deleteDirectory(String path) async {}

  @override
  Future<void> rename(String sourcePath, String destinationPath) async {
    if (throwExdevOnRename && !sourcePath.contains('.storium_move_')) {
      throw FileSystemException(
        'Invalid cross-device link',
        sourcePath,
        const OSError('Invalid cross-device link', 18),
      );
    }
    final size = existingFiles.remove(sourcePath) ?? 0;
    existingFiles[destinationPath] = size;
  }

  @override
  Future<bool> verifyIdentical(String firstPath, String secondPath) async {
    verifiedFiles.add('$firstPath == $secondPath');
    return existingFiles[firstPath] == existingFiles[secondPath];
  }
}
