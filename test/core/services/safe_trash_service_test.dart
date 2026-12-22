import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_file_system.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

class _FaultInjectingFileSystem implements SafeTrashFileSystem {
  _FaultInjectingFileSystem(this._inner);

  final SafeTrashFileSystem _inner;

  FileSystemException? renameError;
  FileSystemException? copyError;
  FileSystemException? deleteError;
  bool? forceVerifyIdentical;
  int? overrideAvailableSpaceBytes;

  @override
  Future<int?> availableSpaceBytes(String directoryPath) {
    if (overrideAvailableSpaceBytes != null) {
      return Future<int?>.value(overrideAvailableSpaceBytes);
    }
    return _inner.availableSpaceBytes(directoryPath);
  }

  @override
  Future<void> copyFile(String sourcePath, String destinationPath) {
    final error = copyError;
    if (error != null) {
      return Future<void>.error(error);
    }
    return _inner.copyFile(sourcePath, destinationPath);
  }

  @override
  Future<void> deleteFile(String path) {
    final error = deleteError;
    if (error != null) {
      return Future<void>.error(error);
    }
    return _inner.deleteFile(path);
  }

  @override
  Future<void> ensureDirectory(String path) => _inner.ensureDirectory(path);

  @override
  Future<FileSystemEntityType> entityType(
    String path, {
    bool followLinks = false,
  }) =>
      _inner.entityType(path, followLinks: followLinks);

  @override
  Future<bool> exists(String path) => _inner.exists(path);

  @override
  Future<int> fileSize(String path) => _inner.fileSize(path);

  @override
  Future<int> directorySize(String path) => _inner.directorySize(path);

  @override
  Future<void> copyDirectory(String sourcePath, String destinationPath) =>
      _inner.copyDirectory(sourcePath, destinationPath);

  @override
  Future<bool> verifyDirectoryIdentical(String firstPath, String secondPath) =>
      _inner.verifyDirectoryIdentical(firstPath, secondPath);

  @override
  Future<void> deleteDirectory(String path) => _inner.deleteDirectory(path);

  @override
  Future<void> writeString(String path, String contents) =>
      _inner.writeString(path, contents);

  @override
  Future<void> rename(String sourcePath, String destinationPath) {
    final error = renameError;
    if (error != null && !sourcePath.contains('.staging.')) {
      return Future<void>.error(error);
    }
    return _inner.rename(sourcePath, destinationPath);
  }

  @override
  Future<bool> verifyIdentical(String firstPath, String secondPath) {
    final forced = forceVerifyIdentical;
    if (forced != null) {
      return Future<bool>.value(forced);
    }
    return _inner.verifyIdentical(firstPath, secondPath);
  }
}

class _FailingInsertTrashIndexRepository implements TrashIndexRepository {
  _FailingInsertTrashIndexRepository(this._inner);

  final TrashIndexRepository _inner;

  @override
  Future<void> deleteById(int id) => _inner.deleteById(id);

  @override
  Future<int> getTotalActiveBytes() => _inner.getTotalActiveBytes();

  @override
  Future<void> updateHoldingPath(int id, String newHoldingPath) =>
      _inner.updateHoldingPath(id, newHoldingPath);

  @override
  Future<List<TrashIndexEntry>> getActive() => _inner.getActive();

  @override
  Future<TrashIndexEntry?> getByHoldingPath(String holdingPath) =>
      _inner.getByHoldingPath(holdingPath);

  @override
  Future<TrashIndexEntry?> getById(int id) => _inner.getById(id);

  @override
  Future<List<TrashIndexEntry>> getExpired(DateTime asOf) =>
      _inner.getExpired(asOf);

  @override
  Future<TrashIndexEntry> insert(TrashIndexEntry entry) {
    return Future<TrashIndexEntry>.error(StateError('Simulated DB failure'));
  }

  @override
  Future<void> markRestored(int id, {DateTime? restoredAt}) =>
      _inner.markRestored(id, restoredAt: restoredAt);
}

void main() {
  late Directory tempRoot;
  late Directory workDir;
  late Directory holdingDir;
  late AppDatabase db;
  late SqliteTrashIndexRepository trashRepo;
  late SqliteActionLogRepository actionLogRepo;
  late DefaultSettingsService settingsService;
  late DateTime currentNow;
  late DefaultSafeTrashService service;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('safe_trash_test_');
    workDir = Directory('${tempRoot.path}/work')..createSync(recursive: true);
    holdingDir = Directory('${tempRoot.path}/holding');
    db = AppDatabase.openInMemory();
    trashRepo = SqliteTrashIndexRepository(db);
    actionLogRepo = SqliteActionLogRepository(db);
    settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    currentNow = DateTime.utc(2026, 12, 19, 12);

    service = DefaultSafeTrashService(
      trashIndexRepository: trashRepo,
      actionLogRepository: actionLogRepo,
      settingsService: settingsService,
      holdingDirectoryPath: holdingDir.path,
      clock: () => currentNow,
    );
  });

  tearDown(() {
    db.close();
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  File createSampleFile(String relativePath, String content) {
    final file = File('${workDir.path}/$relativePath');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
    return file;
  }

  group('moveToHolding', () {
    test('moves file, records trash_index with 30d expiry, and logs action',
        () async {
      final file = createSampleFile('docs/report.txt', 'important content');

      final entry = await service.moveToHolding(file.path);

      expect(file.existsSync(), isFalse);
      expect(File(entry.holdingPath).existsSync(), isTrue);
      expect(
        File(entry.holdingPath).readAsStringSync(),
        'important content',
      );
      expect(entry.originalPath, file.path);
      expect(entry.sizeBytes, 'important content'.length);
      expect(entry.deletedAt, currentNow);
      expect(entry.expiresAt, currentNow.add(const Duration(days: 30)));
      expect(entry.restoredAt, isNull);
      expect(entry.actionLogId, isNotNull);

      final log = await actionLogRepo.getById(entry.actionLogId!);
      expect(log, isNotNull);
      expect(log!.actionType, 'trash');
      expect(log.status, ActionLogStatus.applied);
      expect(log.targetPath, file.path);
      expect(log.destinationPath, entry.holdingPath);
    });

    test('handles zero-byte files and Unicode/space filenames', () async {
      final file = createSampleFile('café résumé (1).txt', '');

      final entry = await service.moveToHolding(file.path);

      expect(file.existsSync(), isFalse);
      expect(File(entry.holdingPath).existsSync(), isTrue);
      expect(entry.sizeBytes, 0);
      expect(entry.originalPath, file.path);
    });

    test('handles name clashes in holding area without overwriting', () async {
      final fileA = createSampleFile('folder_a/photo.png', 'alpha-bytes');
      final fileB = createSampleFile('folder_b/photo.png', 'beta-bytes');

      final entryA = await service.moveToHolding(fileA.path);
      final entryB = await service.moveToHolding(fileB.path);

      expect(entryA.holdingPath, isNot(equals(entryB.holdingPath)));
      expect(File(entryA.holdingPath).readAsStringSync(), 'alpha-bytes');
      expect(File(entryB.holdingPath).readAsStringSync(), 'beta-bytes');
      expect(entryA.originalPath, fileA.path);
      expect(entryB.originalPath, fileB.path);
    });

    test('throws fileNotFound for missing file without logging', () async {
      final missingPath = '${workDir.path}/does_not_exist.txt';

      await expectLater(
        () => service.moveToHolding(missingPath),
        throwsA(
          isA<SafeTrashException>().having(
            (e) => e.code,
            'code',
            SafeTrashErrorCode.fileNotFound,
          ),
        ),
      );

      expect(await trashRepo.getActive(), isEmpty);
      expect(await actionLogRepo.getRecent(), isEmpty);
    });

    test('moves directories to holding with custom retention and restores them',
        () async {
      final dir = Directory('${workDir.path}/build')..createSync();
      File('${dir.path}/app.bin').writeAsBytesSync(<int>[1, 2, 3, 4, 5]);
      final devDays = await service.getDevArtifactRetentionDays();
      expect(devDays, 7);

      final entry = await service.moveToHolding(dir.path, retentionDays: devDays);

      expect(dir.existsSync(), isFalse);
      expect(Directory(entry.holdingPath).existsSync(), isTrue);
      expect(entry.sizeBytes, 5);
      expect(entry.expiresAt.difference(entry.deletedAt).inDays, 7);

      final restored = await service.restore(entry);
      expect(restored.status, RestoreStatus.restored);
      expect(dir.existsSync(), isTrue);
      expect(File('${dir.path}/app.bin').readAsBytesSync(), <int>[1, 2, 3, 4, 5]);
    });
  });

  group('restore', () {
    test('restores file to original location and recreates missing parent dir',
        () async {
      final file = createSampleFile('nested/sub/note.md', 'hello world');
      final entry = await service.moveToHolding(file.path);
      file.parent.deleteSync(recursive: true);

      final result = await service.restore(entry);

      expect(result.status, RestoreStatus.restored);
      expect(result.restoredPath, file.path);
      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), 'hello world');
      expect(File(entry.holdingPath).existsSync(), isFalse);
      expect(await service.listActive(), isEmpty);
    });

    test('returns destinationTaken without overwriting when original is taken',
        () async {
      final file = createSampleFile('doc.txt', 'original-data');
      final entry = await service.moveToHolding(file.path);
      file.writeAsStringSync('newer-file-data');

      final result = await service.restore(entry);

      expect(result.status, RestoreStatus.destinationTaken);
      expect(result.occupiedPath, file.path);
      expect(file.readAsStringSync(), 'newer-file-data');
      expect(File(entry.holdingPath).readAsStringSync(), 'original-data');
      expect(await service.listActive(), hasLength(1));
    });

    test('uses onDestinationTaken callback when original path is occupied',
        () async {
      final file = createSampleFile('doc.txt', 'original-data');
      final entry = await service.moveToHolding(file.path);
      file.writeAsStringSync('newer-file-data');
      final alternatePath = '${workDir.path}/doc_restored.txt';

      final result = await service.restore(
        entry,
        onDestinationTaken: (item, occupied) async {
          expect(occupied, file.path);
          return alternatePath;
        },
      );

      expect(result.status, RestoreStatus.restored);
      expect(result.restoredPath, alternatePath);
      expect(file.readAsStringSync(), 'newer-file-data');
      expect(File(alternatePath).readAsStringSync(), 'original-data');
    });

    test('refuses to overwrite even if alternate path is also occupied',
        () async {
      final file = createSampleFile('doc.txt', 'original-data');
      final entry = await service.moveToHolding(file.path);
      file.writeAsStringSync('occupied-1');
      final alternate = createSampleFile('doc_alt.txt', 'occupied-2');

      final result = await service.restore(
        entry,
        onDestinationTaken: (_, _) async => alternate.path,
      );

      expect(result.status, RestoreStatus.destinationTaken);
      expect(result.occupiedPath, alternate.path);
      expect(alternate.readAsStringSync(), 'occupied-2');
      expect(File(entry.holdingPath).existsSync(), isTrue);
    });

    test('throws holdingFileMissing if holding copy disappeared', () async {
      final file = createSampleFile('ghost.txt', 'boo');
      final entry = await service.moveToHolding(file.path);
      File(entry.holdingPath).deleteSync();

      await expectLater(
        () => service.restore(entry),
        throwsA(
          isA<SafeTrashException>().having(
            (e) => e.code,
            'code',
            SafeTrashErrorCode.holdingFileMissing,
          ),
        ),
      );
    });
  });

  group('purgeExpired and retention config', () {
    test('purges only items past retention period and logs purge action',
        () async {
      final oldFile = createSampleFile('old.bin', '123456');
      final oldEntry = await service.moveToHolding(oldFile.path);

      currentNow = currentNow.add(const Duration(days: 20));
      final recentFile = createSampleFile('recent.bin', 'abcdef');
      final recentEntry = await service.moveToHolding(recentFile.path);

      // Advance to day 31: oldEntry expired (at day 30), recentEntry expires at day 50.
      currentNow = DateTime.utc(2026, 12, 19, 12).add(const Duration(days: 31));
      final purgeResult = await service.purgeExpired();

      expect(purgeResult.purgedCount, 1);
      expect(purgeResult.freedBytes, 6);
      expect(purgeResult.failures, isEmpty);
      expect(File(oldEntry.holdingPath).existsSync(), isFalse);
      expect(File(recentEntry.holdingPath).existsSync(), isTrue);

      final active = await service.listActive();
      expect(active, hasLength(1));
      expect(active.first.id, recentEntry.id);

      final logs = await actionLogRepo.getRecent(limit: 10);
      expect(logs.first.actionType, 'purge');
      expect(logs.first.targetPath, oldEntry.holdingPath);
    });

    test('supports configurable retention period and validates >= 1 day',
        () async {
      expect(await service.getRetentionDays(), 30);

      await expectLater(
        () => service.setRetentionDays(0),
        throwsA(
          isA<SafeTrashException>().having(
            (e) => e.code,
            'code',
            SafeTrashErrorCode.invalidArgument,
          ),
        ),
      );

      await service.setRetentionDays(7);
      expect(await service.getRetentionDays(), 7);

      final file = createSampleFile('short.txt', '7-days');
      final entry = await service.moveToHolding(file.path);
      expect(entry.expiresAt, currentNow.add(const Duration(days: 7)));

      currentNow = currentNow.add(const Duration(days: 7));
      final purgeResult = await service.purgeExpired();
      expect(purgeResult.purgedCount, 1);
    });

    test('records failure and preserves index row when purge delete fails',
        () async {
      final faultFs = _FaultInjectingFileSystem(const LocalSafeTrashFileSystem());
      final faultService = DefaultSafeTrashService(
        trashIndexRepository: trashRepo,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        fileSystem: faultFs,
        holdingDirectoryPath: holdingDir.path,
        clock: () => currentNow,
      );

      final file = createSampleFile('locked.txt', 'cannot-delete');
      final entry = await faultService.moveToHolding(file.path);

      currentNow = currentNow.add(const Duration(days: 31));
      faultFs.deleteError = FileSystemException(
        'Cannot delete',
        entry.holdingPath,
        const OSError('Permission denied', 13),
      );

      final result = await faultService.purgeExpired();
      expect(result.purgedCount, 0);
      expect(result.failures, hasLength(1));
      expect(
        result.failures.first.error.code,
        SafeTrashErrorCode.permissionDenied,
      );
      expect(await faultService.listActive(), hasLength(1));
    });
  });

  group('undoLast', () {
    test('reverses trash action and marks action log as undone', () async {
      final file = createSampleFile('undo_me.txt', 'keep safe');
      await service.moveToHolding(file.path);
      expect(file.existsSync(), isFalse);

      final undoResult = await service.undoLast();

      expect(undoResult.status, TrashUndoStatus.undone);
      expect(undoResult.restoredPath, file.path);
      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), 'keep safe');
      expect(undoResult.actionLogEntry?.status, ActionLogStatus.undone);
    });

    test('reverses restore action by moving file back to holding', () async {
      final file = createSampleFile('re_trash.txt', 'flip-flop');
      final trashed = await service.moveToHolding(file.path);
      await service.restore(trashed);
      expect(file.existsSync(), isTrue);

      final undoResult = await service.undoLast();

      expect(undoResult.status, TrashUndoStatus.undone);
      expect(file.existsSync(), isFalse);
      expect(await service.listActive(), hasLength(1));
    });

    test('returns nothingToUndo when log has no applied actions', () async {
      final result = await service.undoLast();
      expect(result.status, TrashUndoStatus.nothingToUndo);
    });

    test('returns notUndoable when latest action is permanent purge', () async {
      final file = createSampleFile('purged.txt', 'gone');
      await service.moveToHolding(file.path);
      currentNow = currentNow.add(const Duration(days: 31));
      await service.purgeExpired();

      final result = await service.undoLast();
      expect(result.status, TrashUndoStatus.notUndoable);
    });
  });

  group('failure resilience (cross-device, permissions, low space, rollback)',
      () {
    test('cross-device EXDEV falls back to copy + verify + delete source',
        () async {
      final faultFs = _FaultInjectingFileSystem(const LocalSafeTrashFileSystem())
        ..renameError = const FileSystemException(
          'Rename failed',
          '',
          OSError('Invalid cross-device link', 18),
        )
        ..overrideAvailableSpaceBytes = 1024 * 1024;

      final faultService = DefaultSafeTrashService(
        trashIndexRepository: trashRepo,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        fileSystem: faultFs,
        holdingDirectoryPath: holdingDir.path,
        clock: () => currentNow,
      );

      final file = createSampleFile('other_drive.dat', 'cross-drive-payload');
      final entry = await faultService.moveToHolding(file.path);

      expect(file.existsSync(), isFalse);
      expect(
        File(entry.holdingPath).readAsStringSync(),
        'cross-drive-payload',
      );
      expect(
        holdingDir.listSync().where((e) => e.path.contains('.staging.')),
        isEmpty,
      );
    });

    test('aborts cross-device move on low disk space without losing data',
        () async {
      final faultFs = _FaultInjectingFileSystem(const LocalSafeTrashFileSystem())
        ..renameError = const FileSystemException(
          'Rename failed',
          '',
          OSError('Invalid cross-device link', 18),
        )
        ..overrideAvailableSpaceBytes = 4;

      final faultService = DefaultSafeTrashService(
        trashIndexRepository: trashRepo,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        fileSystem: faultFs,
        holdingDirectoryPath: holdingDir.path,
        clock: () => currentNow,
      );

      final file = createSampleFile('large.bin', 'more than 4 bytes');

      await expectLater(
        () => faultService.moveToHolding(file.path),
        throwsA(
          isA<SafeTrashException>().having(
            (e) => e.code,
            'code',
            SafeTrashErrorCode.insufficientDiskSpace,
          ),
        ),
      );

      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), 'more than 4 bytes');
      expect(await trashRepo.getActive(), isEmpty);
      final logs = await actionLogRepo.getRecent();
      expect(logs.single.status, ActionLogStatus.failed);
    });

    test('aborts cross-device move if byte verification fails', () async {
      final faultFs = _FaultInjectingFileSystem(const LocalSafeTrashFileSystem())
        ..renameError = const FileSystemException(
          'Rename failed',
          '',
          OSError('Invalid cross-device link', 18),
        )
        ..overrideAvailableSpaceBytes = 1024 * 1024
        ..forceVerifyIdentical = false;

      final faultService = DefaultSafeTrashService(
        trashIndexRepository: trashRepo,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        fileSystem: faultFs,
        holdingDirectoryPath: holdingDir.path,
        clock: () => currentNow,
      );

      final file = createSampleFile('verify_fail.bin', 'precious data');

      await expectLater(
        () => faultService.moveToHolding(file.path),
        throwsA(
          isA<SafeTrashException>().having(
            (e) => e.code,
            'code',
            SafeTrashErrorCode.verificationFailed,
          ),
        ),
      );

      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), 'precious data');
      expect(holdingDir.listSync(), isEmpty);
      final logs = await actionLogRepo.getRecent();
      expect(logs.single.status, ActionLogStatus.failed);
    });

    test('handles permission error on rename without losing source file',
        () async {
      final faultFs = _FaultInjectingFileSystem(const LocalSafeTrashFileSystem())
        ..renameError = const FileSystemException(
          'Rename failed',
          '',
          OSError('Permission denied', 13),
        );

      final faultService = DefaultSafeTrashService(
        trashIndexRepository: trashRepo,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        fileSystem: faultFs,
        holdingDirectoryPath: holdingDir.path,
        clock: () => currentNow,
      );

      final file = createSampleFile('protected.txt', 'cant touch this');

      await expectLater(
        () => faultService.moveToHolding(file.path),
        throwsA(
          isA<SafeTrashException>().having(
            (e) => e.code,
            'code',
            SafeTrashErrorCode.permissionDenied,
          ),
        ),
      );

      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), 'cant touch this');
      final logs = await actionLogRepo.getRecent();
      expect(logs.single.status, ActionLogStatus.failed);
    });

    test('rolls back file move if trash_index DB insert fails', () async {
      final failingTrashRepo = _FailingInsertTrashIndexRepository(trashRepo);
      final failingService = DefaultSafeTrashService(
        trashIndexRepository: failingTrashRepo,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        holdingDirectoryPath: holdingDir.path,
        clock: () => currentNow,
      );

      final file = createSampleFile('db_fail.txt', 'must not vanish');

      await expectLater(
        () => failingService.moveToHolding(file.path),
        throwsStateError,
      );

      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), 'must not vanish');
      expect(holdingDir.listSync(), isEmpty);
      final logs = await actionLogRepo.getRecent();
      expect(logs.single.status, ActionLogStatus.failed);
    });
  });
}
