import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/operation_journal_service.dart';
import 'package:storage_keeper/core/services/operation_recovery_models.dart';
import 'package:storage_keeper/core/services/resumable_batch_move_runner.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

void main() {
  late Directory tempRoot;
  late Directory sourceDir;
  late Directory destDir;
  late AppDatabase database;
  late ActionLogRepository actionLogRepo;
  late SettingsService settingsService;
  late SafeFileMover mover;
  late SettingsOperationJournalService journal;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('storium_op_recovery_');
    sourceDir = await Directory('${tempRoot.path}/src').create();
    destDir = await Directory('${tempRoot.path}/dst').create();
    database = AppDatabase.openInMemory();
    actionLogRepo = SqliteActionLogRepository(database);
    settingsService = DefaultSettingsService(SqliteSettingsRepository(database));
    mover = SafeFileMover(actionLogRepository: actionLogRepo);
    journal = SettingsOperationJournalService(
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      safeFileMover: mover,
    );
  });

  tearDown(() async {
    // Restore permissions so tempRoot can be deleted cleanly.
    if (await destDir.exists()) {
      await Process.run('chmod', <String>['-R', 'u+rwx', destDir.path]);
    }
    database.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  Future<File> createTestFile(String name, String content) async {
    final file = File('${sourceDir.path}/$name');
    await file.writeAsString(content);
    return file;
  }

  group('SafeFileMover safety & error classification', () {
    test('detects file modified before move', () async {
      final file = await createTestFile('doc.txt', 'original');
      final stat = await file.stat();
      await file.writeAsString('modified content');

      await expectLater(
        () => mover.moveFile(
          sourcePath: file.path,
          destinationDir: destDir.path,
          expectedSizeBytes: stat.size,
        ),
        throwsA(
          isA<SafeMoveException>().having(
            (e) => e.reason,
            'reason',
            SafeMoveFailureReason.fileChanged,
          ),
        ),
      );
      expect(await file.exists(), isTrue);
    });

    test('cleans up orphaned .staging files', () async {
      final orphan = File('${destDir.path}/.photo.jpg.staging.1');
      await orphan.writeAsString('partial');
      final normal = File('${destDir.path}/photo.jpg');
      await normal.writeAsString('complete');

      final removed = await mover.cleanupOrphanedStagingFiles(destDir.path);
      expect(removed, 1);
      expect(await orphan.exists(), isFalse);
      expect(await normal.exists(), isTrue);
    });

    test('records action_log as applied on success', () async {
      final file = await createTestFile('note.txt', 'hello');
      final record = await mover.moveFile(
        sourcePath: file.path,
        destinationDir: destDir.path,
      );

      final entry = await actionLogRepo.getById(record.actionLogId);
      expect(entry, isNotNull);
      expect(entry!.status, ActionLogStatus.applied);
      expect(await File(record.destinationPath).exists(), isTrue);
    });
  });

  group('ResumableBatchMoveRunner & OperationJournalService', () {
    test('pauses, survives app restart, and resumes to completion', () async {
      final f1 = await createTestFile('a.txt', 'alpha');
      final f2 = await createTestFile('b.txt', 'beta');
      final f3 = await createTestFile('c.txt', 'gamma');

      final runner = ResumableBatchMoveRunner(
        journalService: journal,
        safeFileMover: mover,
      );

      final session = await runner.startBatch(
        title: 'Moving 3 files',
        sourcePaths: <String>[f1.path, f2.path, f3.path],
        destinationDir: destDir.path,
      );

      // Pause after the first item completes.
      await session.progress.firstWhere((p) => p.completedCount >= 1);
      await session.pause();

      // Simulate app restart: create fresh journal & runner on same DB/settings.
      final restartedJournal = SettingsOperationJournalService(
        settingsService: settingsService,
        actionLogRepository: actionLogRepo,
        safeFileMover: mover,
      );
      final unfinished = await restartedJournal.detectUnfinishedOperations();
      expect(unfinished, hasLength(1));
      expect(unfinished.first.canResume, isTrue);
      expect(unfinished.first.canRollBack, isTrue);

      final record = await restartedJournal.getRecord(unfinished.first.id);
      expect(record, isNotNull);

      final restartedRunner = ResumableBatchMoveRunner(
        journalService: restartedJournal,
        safeFileMover: mover,
      );
      final resumedSession = await restartedRunner.resumeBatch(record!);
      final finalRecord = await resumedSession.result;

      expect(finalRecord.status, LongOperationStatus.completed);
      expect(finalRecord.completedCount, 3);
      expect(await File('${destDir.path}/a.txt').exists(), isTrue);
      expect(await File('${destDir.path}/b.txt').exists(), isTrue);
      expect(await File('${destDir.path}/c.txt').exists(), isTrue);
    });

    test('detects interrupted power-loss operation and rolls back via action_log', () async {
      final f1 = await createTestFile('one.txt', '111');
      final f2 = await createTestFile('two.txt', '222');

      // Move f1 as if it completed before power loss.
      final moved1 = await mover.moveFile(
        sourcePath: f1.path,
        destinationDir: destDir.path,
      );
      // Leave an orphaned staging file in destDir.
      await File('${destDir.path}/.two.txt.staging.1').writeAsString('part');

      final now = DateTime.now().toUtc();
      await journal.saveRecord(
        LongOperationRecord(
          id: 'op_power_loss',
          kind: LongOperationKind.batchMove,
          title: 'Moving 2 files',
          status: LongOperationStatus.running,
          rootOrTarget: destDir.path,
          items: <LongOperationItemState>[
            LongOperationItemState(
              sourcePath: f1.path,
              destinationDir: destDir.path,
              expectedSizeBytes: 3,
              status: LongOperationItemStatus.completed,
              actualDestinationPath: moved1.destinationPath,
              actionLogId: moved1.actionLogId,
            ),
            LongOperationItemState(
              sourcePath: f2.path,
              destinationDir: destDir.path,
              expectedSizeBytes: 3,
            ),
          ],
          currentIndex: 1,
          createdAtUtc: now,
          updatedAtUtc: now,
        ),
      );

      final unfinished = await journal.detectUnfinishedOperations();
      expect(unfinished, hasLength(1));
      expect(unfinished.first.id, 'op_power_loss');
      expect(unfinished.first.canRollBack, isTrue);
      // Orphaned staging file should have been cleaned up.
      expect(
        await File('${destDir.path}/.two.txt.staging.1').exists(),
        isFalse,
      );

      final rollback = await journal.rollbackOperation('op_power_loss');
      expect(rollback.isClean, isTrue);
      expect(rollback.revertedCount, 1);
      // f1 is restored to original path; action_log is undone.
      expect(await f1.exists(), isTrue);
      expect(await File(moved1.destinationPath).exists(), isFalse);
      final log = await actionLogRepo.getById(moved1.actionLogId);
      expect(log?.status, ActionLogStatus.undone);
    });

    test('skips missing files and pauses cleanly when file changes mid-batch', () async {
      final f1 = await createTestFile('missing.txt', 'gone');
      final f2 = await createTestFile('changing.txt', 'before');

      final runner = ResumableBatchMoveRunner(
        journalService: journal,
        safeFileMover: mover,
      );

      // Queue f1 and f2, then delete f1 and modify f2 before runner reaches them.
      final now = DateTime.now().toUtc();
      final f2Stat = await f2.stat();
      final record = LongOperationRecord(
        id: 'op_changed',
        kind: LongOperationKind.batchMove,
        title: 'Moving 2 files',
        status: LongOperationStatus.paused,
        rootOrTarget: destDir.path,
        items: <LongOperationItemState>[
          LongOperationItemState(
            sourcePath: f1.path,
            destinationDir: destDir.path,
            expectedSizeBytes: 4,
          ),
          LongOperationItemState(
            sourcePath: f2.path,
            destinationDir: destDir.path,
            expectedSizeBytes: f2Stat.size,
          ),
        ],
        currentIndex: 0,
        createdAtUtc: now,
        updatedAtUtc: now,
      );
      await journal.saveRecord(record);

      await f1.delete();
      await f2.writeAsString('after modification');

      final session = await runner.resumeBatch(record);
      await session.progress.firstWhere(
        (p) => p.status == LongOperationStatus.paused && p.failedCount == 1,
      );

      expect(session.currentRecord.skippedCount, 1);
      expect(session.currentRecord.errorMessage, contains('changed'));

      await session.cancel();
      final cancelled = await session.result;
      expect(cancelled.status, LongOperationStatus.cancelled);
    });

    test('pauses cleanly on permission denied (chmod 0555)', () async {
      final f1 = await createTestFile('perm.txt', 'secret');
      await Process.run('chmod', <String>['0555', destDir.path]);

      final runner = ResumableBatchMoveRunner(
        journalService: journal,
        safeFileMover: mover,
      );

      final session = await runner.startBatch(
        title: 'Moving 1 file',
        sourcePaths: <String>[f1.path],
        destinationDir: destDir.path,
      );

      final pausedProgress = await session.progress.firstWhere(
        (p) => p.status == LongOperationStatus.paused,
      );
      expect(pausedProgress.failedCount, 1);
      expect(pausedProgress.message?.toLowerCase(), contains('permission'));

      // Restore permissions and resume.
      await Process.run('chmod', <String>['0755', destDir.path]);
      await session.resume();
      final finished = await session.result;
      expect(finished.status, LongOperationStatus.completed);
      expect(finished.completedCount, 1);
    });

    test('handles laptop sleep clock jump and verifies destination', () async {
      final f1 = await createTestFile('sleep1.txt', 'one');
      final f2 = await createTestFile('sleep2.txt', 'two');

      var tick = 0;
      final baseTime = DateTime.utc(2026, 12, 22, 10);
      DateTime fakeClock() {
        tick++;
        // Simulate a 2-hour laptop sleep jump on tick 3.
        if (tick >= 3) {
          return baseTime.add(const Duration(hours: 2));
        }
        return baseTime.add(Duration(seconds: tick));
      }

      final runner = ResumableBatchMoveRunner(
        journalService: journal,
        safeFileMover: mover,
        clock: fakeClock,
      );

      final session = await runner.startBatch(
        title: 'Sleep-resilient move',
        sourcePaths: <String>[f1.path, f2.path],
        destinationDir: destDir.path,
      );
      final finalRecord = await session.result;
      expect(finalRecord.status, LongOperationStatus.completed);
      expect(finalRecord.completedCount, 2);
    });

    test('detects interrupted scan and unfinished review session on start', () async {
      await settingsService.setString(
        'dashboard_scan_checkpoint',
        jsonEncode(<String, Object?>{
          'rootPath': tempRoot.path,
          'pendingDirs': <String>[sourceDir.path],
          'scannedFiles': 42,
          'scannedBytes': 1024,
          'changedFilesCount': 5,
          'isFullRescan': false,
          'startedAtUtc': DateTime.now().toUtc().millisecondsSinceEpoch,
        }),
      );
      await settingsService.setString(
        'v2_inbox_swipe_session',
        jsonEncode(<String, Object?>{
          'queuePaths': <String>['a', 'b', 'c'],
          'currentIndex': 1,
          'reviewTrayPaths': <String>[],
          'laterPaths': <String>[],
          'keptCount': 1,
          'filedCount': 0,
          'trashedCount': 0,
          'savedBytes': 0,
          'viewMode': 'single',
          'updatedAtUtc': DateTime.now().toUtc().millisecondsSinceEpoch,
        }),
      );

      final unfinished = await journal.detectUnfinishedOperations();
      expect(unfinished.length, 2);
      expect(
        unfinished.map((u) => u.kind),
        containsAll(<LongOperationKind>[
          LongOperationKind.storageScan,
          LongOperationKind.reviewSession,
        ]),
      );

      await journal.discardOperation(OperationJournalService.interruptedScanId);
      await journal.discardOperation(
        OperationJournalService.unfinishedReviewSessionId,
      );
      expect(await journal.detectUnfinishedOperations(), isEmpty);
    });
  });
}
