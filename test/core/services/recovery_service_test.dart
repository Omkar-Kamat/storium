import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_data_path_resolver.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

void main() {
  late Directory tempDir;
  late Directory xdgDataDir;
  late Directory workDir;
  late AppDatabase db;
  late SqliteTrashIndexRepository trashRepo;
  late SqliteActionLogRepository actionLogRepo;
  late DefaultSettingsService settingsService;
  late AppDataPathResolver pathResolver;
  late DefaultSafeTrashService service;
  late DateTime now;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('recovery_service_test_');
    xdgDataDir = Directory('${tempDir.path}/xdg_data')..createSync();
    workDir = Directory('${tempDir.path}/work')..createSync();
    db = AppDatabase.openInMemory();
    trashRepo = SqliteTrashIndexRepository(db);
    actionLogRepo = SqliteActionLogRepository(db);
    settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    pathResolver = AppDataPathResolver(
      environment: <String, String>{'XDG_DATA_HOME': xdgDataDir.path},
    );
    now = DateTime.utc(2026, 12, 22, 12);
    service = DefaultSafeTrashService(
      trashIndexRepository: trashRepo,
      actionLogRepository: actionLogRepo,
      settingsService: settingsService,
      pathResolver: pathResolver,
      clock: () => now,
    );
  });

  tearDown(() {
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('uses standard Linux Trash (files + .trashinfo) and cleans up on restore', () async {
    final file = File('${workDir.path}/photo 1.jpg')
      ..writeAsStringSync('image-data');

    final entry = await service.moveToHolding(file.path);
    expect(entry.holdingPath, startsWith('${xdgDataDir.path}/Trash/files/'));
    expect(File(entry.holdingPath).existsSync(), isTrue);

    final baseName = entry.holdingPath.split('/').last;
    final infoFile = File('${xdgDataDir.path}/Trash/info/$baseName.trashinfo');
    expect(infoFile.existsSync(), isTrue);
    final infoText = infoFile.readAsStringSync();
    expect(infoText, contains('[Trash Info]'));
    expect(infoText, contains('Path='));
    expect(infoText, contains('photo%201.jpg'));
    expect(infoText, contains('DeletionDate=2026-12-22T12:00:00'));

    final restored = await service.restore(entry);
    expect(restored.status, RestoreStatus.restored);
    expect(file.existsSync(), isTrue);
    expect(infoFile.existsSync(), isFalse);
  });

  test('migrates V1 holding-area items into standard Linux Trash on load', () async {
    final v1HoldingDir = Directory('${xdgDataDir.path}/storage_keeper/holding')
      ..createSync(recursive: true);
    final v1File = File('${v1HoldingDir.path}/1000_1_legacy.txt')
      ..writeAsStringSync('legacy content');
    final originalPath = '${workDir.path}/legacy.txt';

    final inserted = await trashRepo.insert(
      TrashIndexEntry(
        originalPath: originalPath,
        holdingPath: v1File.path,
        sizeBytes: 14,
        deletedAt: now.subtract(const Duration(days: 5)),
        expiresAt: now.add(const Duration(days: 25)),
      ),
    );

    final active = await service.listActive();
    expect(active, hasLength(1));
    expect(active.first.id, inserted.id);
    expect(
      active.first.holdingPath,
      startsWith('${xdgDataDir.path}/Trash/files/'),
    );
    expect(File(active.first.holdingPath).existsSync(), isTrue);
    expect(v1File.existsSync(), isFalse);

    final baseName = active.first.holdingPath.split('/').last;
    expect(
      File('${xdgDataDir.path}/Trash/info/$baseName.trashinfo').existsSync(),
      isTrue,
    );

    final logs = await actionLogRepo.getRecent(limit: 10);
    expect(logs.any((l) => l.actionType == 'migrate_recovery'), isTrue);

    final restoreResult = await service.restore(active.first);
    expect(restoreResult.status, RestoreStatus.restored);
    expect(File(originalPath).readAsStringSync(), 'legacy content');
  });

  test('restoreBatch safely auto-renames when original name is taken', () async {
    final f1 = File('${workDir.path}/report.txt')..writeAsStringSync('old-1');
    final e1 = await service.moveToHolding(f1.path);

    // Recreate original path AND a first "(restored)" collision.
    File('${workDir.path}/report.txt').writeAsStringSync('newer-file');
    File('${workDir.path}/report (restored).txt')
        .writeAsStringSync('existing-restored');

    final f2 = File('${workDir.path}/notes.md')..writeAsStringSync('notes-1');
    final e2 = await service.moveToHolding(f2.path);

    final batch = await service.restoreBatch(<TrashIndexEntry>[e1, e2]);
    expect(batch.restoredCount, 2);
    expect(batch.skipped, isEmpty);
    expect(batch.failures, isEmpty);

    // Original files untouched; renamed copy created safely.
    expect(File('${workDir.path}/report.txt').readAsStringSync(), 'newer-file');
    expect(
      File('${workDir.path}/report (restored).txt').readAsStringSync(),
      'existing-restored',
    );
    expect(
      File('${workDir.path}/report (restored 2).txt').readAsStringSync(),
      'old-1',
    );
    expect(File('${workDir.path}/notes.md').readAsStringSync(), 'notes-1');
  });

  test('permanent clearing requires explicit userConfirmed=true and updates three-number accounting', () async {
    final file = File('${workDir.path}/big.bin')
      ..writeAsBytesSync(List<int>.filled(4096, 7));
    final entry = await service.moveToHolding(file.path);

    // Moving to Recovery does NOT free space.
    final beforePurge = await service.getRecoveryStats(
      potentialSavingsBytes: 8192,
    );
    expect(beforePurge.potentialSavingsBytes, 8192);
    expect(beforePurge.heldInRecoveryBytes, 4096);
    expect(beforePurge.actuallyRecoveredBytes, 0);
    expect(beforePurge.activeItemCount, 1);

    // Without explicit confirmation, purgeSelected & emptyRecovery throw.
    await expectLater(
      () => service.purgeSelected(
        <TrashIndexEntry>[entry],
        userConfirmed: false,
      ),
      throwsA(
        isA<SafeTrashException>().having(
          (e) => e.code,
          'code',
          SafeTrashErrorCode.confirmationRequired,
        ),
      ),
    );
    await expectLater(
      () => service.emptyRecovery(userConfirmed: false),
      throwsA(
        isA<SafeTrashException>().having(
          (e) => e.code,
          'code',
          SafeTrashErrorCode.confirmationRequired,
        ),
      ),
    );
    expect(File(entry.holdingPath).existsSync(), isTrue);

    // Confirmed permanent clear frees space.
    final purgeResult = await service.purgeSelected(
      <TrashIndexEntry>[entry],
      userConfirmed: true,
    );
    expect(purgeResult.purgedCount, 1);
    expect(purgeResult.freedBytes, 4096);
    expect(File(entry.holdingPath).existsSync(), isFalse);

    final afterPurge = await service.getRecoveryStats(
      potentialSavingsBytes: 8192,
    );
    expect(afterPurge.potentialSavingsBytes, 8192);
    expect(afterPurge.heldInRecoveryBytes, 0);
    expect(afterPurge.actuallyRecoveredBytes, 4096);
    expect(afterPurge.activeItemCount, 0);
  });

  test('getRecoveryHistory supports search by original path and action', () async {
    final a = File('${workDir.path}/alpha_doc.pdf')..writeAsStringSync('a');
    final b = File('${workDir.path}/beta_photo.png')..writeAsStringSync('b');
    final e1 = await service.moveToHolding(a.path);
    await service.moveToHolding(b.path);
    await service.restore(e1);

    final allHistory = await service.getRecoveryHistory();
    expect(allHistory.length, 3);

    final alphaOnly = await service.getRecoveryHistory(query: 'alpha_doc');
    expect(alphaOnly.length, 2);
    expect(
      alphaOnly.every((item) => item.originalPath.contains('alpha_doc')),
      isTrue,
    );

    final restoredOnly = await service.getRecoveryHistory(query: 'Restored');
    expect(restoredOnly.length, 1);
    expect(restoredOnly.first.actionType, 'restore');
  });
}
