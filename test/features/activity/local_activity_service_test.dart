import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/activity/data/local_activity_service.dart';
import 'package:storage_keeper/features/activity/domain/activity_models.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late SqliteActionLogRepository actionLogRepo;
  late SqliteTrashIndexRepository trashRepo;
  late DefaultSafeTrashService safeTrashService;
  late SafeFileMover fileMover;
  late LocalActivityService activityService;
  late DateTime now;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('sk_activity_test_');
    db = AppDatabase.openInMemory();
    actionLogRepo = SqliteActionLogRepository(db);
    trashRepo = SqliteTrashIndexRepository(db);
    final settings = DefaultSettingsService(SqliteSettingsRepository(db));
    now = DateTime.utc(2026, 12, 21, 12);

    safeTrashService = DefaultSafeTrashService(
      trashIndexRepository: trashRepo,
      actionLogRepository: actionLogRepo,
      settingsService: settings,
      holdingDirectoryPath: '${tempDir.path}/holding',
      clock: () => now,
    );
    fileMover = SafeFileMover(
      actionLogRepository: actionLogRepo,
      clock: () => now,
    );
    activityService = LocalActivityService(
      actionLogRepository: actionLogRepo,
      trashIndexRepository: trashRepo,
      safeTrashService: safeTrashService,
      fileMover: fileMover,
      clock: () => now,
    );
  });

  tearDown(() {
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('computes weekly report metrics from recent applied actions', () async {
    final sourceFile = File('${tempDir.path}/junk.tmp')
      ..writeAsBytesSync(List<int>.filled(2048, 7));
    final trashedEntry = await safeTrashService.moveToHolding(sourceFile.path);

    // Moving to Recovery on the same drive does NOT free space yet.
    final midReport = await activityService.getWeeklyReport(asOf: now);
    expect(midReport.spaceRecoveredBytes, 0);
    expect(midReport.heldInRecoveryBytes, 2048);

    // Permanently clearing from Recovery actually frees space.
    await safeTrashService.purgeSelected(
      <TrashIndexEntry>[trashedEntry],
      userConfirmed: true,
    );

    final photoFile = File('${tempDir.path}/photo.jpg')
      ..writeAsBytesSync(List<int>.filled(512, 1));
    await fileMover.moveFile(
      sourcePath: photoFile.path,
      destinationDir: '${tempDir.path}/Sorted',
      actionType: 'move_to_folder',
    );

    await actionLogRepo.insert(
      ActionLogEntry(
        actionType: 'install_updates',
        targetPath: 'apt, flatpak',
        undoData: jsonEncode(<String, Object?>{'succeededCount': 3}),
        createdAt: now.subtract(const Duration(days: 2)),
      ),
    );

    // Older than 7 days — excluded from weekly report.
    await actionLogRepo.insert(
      ActionLogEntry(
        actionType: 'install_updates',
        targetPath: 'old',
        undoData: jsonEncode(<String, Object?>{'succeededCount': 9}),
        createdAt: now.subtract(const Duration(days: 10)),
      ),
    );

    final report = await activityService.getWeeklyReport(asOf: now);
    expect(report.spaceRecoveredBytes, 2048);
    expect(report.heldInRecoveryBytes, 0);
    expect(report.itemsSortedCount, 1);
    expect(report.updatesInstalledCount, 3);
    expect(report.totalActionsCount, 4);
  });

  test('filters activities by type and date and undoes trash & move', () async {
    final trashed = File('${tempDir.path}/old_cache.bin')
      ..writeAsStringSync('cache');
    await safeTrashService.moveToHolding(trashed.path);

    final doc = File('${tempDir.path}/receipt.pdf')
      ..writeAsStringSync('pdf');
    await fileMover.moveFile(
      sourcePath: doc.path,
      destinationDir: '${tempDir.path}/Finance',
      actionType: 'move_document',
    );

    await actionLogRepo.insert(
      ActionLogEntry(
        actionType: 'automation_safe-junk-cleanup',
        targetPath: 'safe-junk-cleanup',
        undoData: jsonEncode(<String, Object?>{'summary': 'Clean run'}),
        createdAt: now.subtract(const Duration(days: 15)),
      ),
    );

    final sortingToday = await activityService.loadActivities(
      typeFilter: ActivityTypeFilter.mediaAndSorting,
      dateFilter: ActivityDateFilter.today,
    );
    expect(sortingToday, hasLength(1));
    expect(sortingToday.single.canUndo, isTrue);

    final undoMoveResult = await activityService.undoActivity(sortingToday.single);
    expect(undoMoveResult.success, isTrue);
    expect(doc.existsSync(), isTrue);

    final trashItems = await activityService.loadActivities(
      typeFilter: ActivityTypeFilter.cleanupAndTrash,
    );
    expect(trashItems, hasLength(1));
    expect(trashItems.single.canUndo, isTrue);

    final undoTrashResult = await activityService.undoActivity(trashItems.single);
    expect(undoTrashResult.success, isTrue);
    expect(trashed.existsSync(), isTrue);
  });
}
