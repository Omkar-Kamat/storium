import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/operation_journal_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/operations/operations.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

void main() {
  group('OperationScheduler & mid-op disconnect (OPS-02, OPS-03, SAF-09, SAF-10, CON-08)', () {
    late Directory tempRoot;
    late Directory srcDir;
    late Directory dstDir;
    late Directory holdingDir;
    late AppDatabase db;
    late SqliteActionLogRepository actionLogRepo;
    late SqliteTrashIndexRepository trashRepo;
    late SqliteOperationJournalRepository journalRepo;
    late DefaultSafetyPolicy safetyPolicy;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('op_scheduler_test_');
      srcDir = Directory('${tempRoot.path}/src')..createSync(recursive: true);
      dstDir = Directory('${tempRoot.path}/dst')..createSync(recursive: true);
      holdingDir = Directory('${tempRoot.path}/holding')
        ..createSync(recursive: true);
      db = AppDatabase.openInMemory();
      actionLogRepo = SqliteActionLogRepository(db);
      trashRepo = SqliteTrashIndexRepository(db);
      journalRepo = SqliteOperationJournalRepository(db);
      safetyPolicy = DefaultSafetyPolicy(
        settingsService: DefaultSettingsService(SqliteSettingsRepository(db)),
      );
    });

    tearDown(() {
      db.close();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('schedules by priority and queues conflicting paths (OPS-03, SAF-09)', () async {
      final f1 = File('${srcDir.path}/a.txt')..writeAsStringSync('aaa');
      final f2 = File('${srcDir.path}/b.txt')..writeAsStringSync('bbb');
      final f3 = File('${srcDir.path}/c.txt')..writeAsStringSync('ccc');

      final stepGate = Completer<void>();
      final executionOrder = <String>[];

      final pipeline = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: LocalOperationFileSystem(),
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashRepo,
        holdingDirectoryPath: holdingDir.path,
        journalFaultHook: (boundary, opId, stepIdx) async {
          if (boundary == OperationJournalBoundary.beforeStepExecute &&
              opId == 'op_first') {
            await stepGate.future;
          }
          if (boundary == OperationJournalBoundary.afterMarkCompleted) {
            executionOrder.add(opId);
          }
        },
      );
      final scheduler = DefaultOperationScheduler(
        pipeline: pipeline,
        maxConcurrentOperations: 1,
      );
      final logs = <OperationLogEvent>[];
      final logSub = scheduler.logStream.listen(logs.add);

      final plan1 = await pipeline.preparePlan(
        OperationRequest(
          operationId: 'op_first',
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(
              sourcePath: f1.path,
              destinationPath: '${dstDir.path}/a.txt',
              allowedDestinationRoot: dstDir.path,
            ),
          ],
        ),
      );
      final planBg = await pipeline.preparePlan(
        OperationRequest(
          operationId: 'op_bg',
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.automation,
          items: <OperationRequestItem>[
            OperationRequestItem(
              sourcePath: f2.path,
              destinationPath: '${dstDir.path}/b.txt',
              allowedDestinationRoot: dstDir.path,
            ),
          ],
        ),
      );
      final planImmediate = await pipeline.preparePlan(
        OperationRequest(
          operationId: 'op_immediate',
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(
              sourcePath: f3.path,
              destinationPath: '${dstDir.path}/c.txt',
              allowedDestinationRoot: dstDir.path,
            ),
          ],
        ),
      );

      final h1 = scheduler.submitPlan(
        plan1,
        approval: const OperationApproval(userApproved: true),
      );
      final hBg = scheduler.submitPlan(
        planBg,
        approval: const OperationApproval(userApproved: true),
        priority: OperationPriority.background,
      );
      final hImm = scheduler.submitPlan(
        planImmediate,
        approval: const OperationApproval(userApproved: true),
        priority: OperationPriority.userImmediate,
      );

      // Wait a microtask so op_first reaches stepGate.
      await Future<void>.delayed(Duration.zero);
      expect(hBg.state, OperationLifecycleState.queued);
      expect(hImm.state, OperationLifecycleState.queued);

      stepGate.complete();
      await Future.wait(<Future<OperationExecutionResult>>[
        h1.result,
        hBg.result,
        hImm.result,
      ]);

      // userImmediate must run before background once op_first completes.
      expect(executionOrder, <String>['op_first', 'op_immediate', 'op_bg']);
      expect(logs, isNotEmpty);

      await logSub.cancel();
      await scheduler.dispose();
    });

    test('queues conflicting ancestor/descendant path operations even when concurrency > 1 (SAF-09)', () async {
      final subDir = Directory('${srcDir.path}/sub')..createSync();
      final f1 = File('${subDir.path}/one.txt')..writeAsStringSync('111');

      final gate = Completer<void>();
      final order = <String>[];

      final pipeline = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: LocalOperationFileSystem(),
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashRepo,
        holdingDirectoryPath: holdingDir.path,
        journalFaultHook: (boundary, opId, stepIdx) async {
          if (boundary == OperationJournalBoundary.beforeStepExecute &&
              opId == 'op_file') {
            await gate.future;
          }
          if (boundary == OperationJournalBoundary.afterMarkCompleted) {
            order.add(opId);
          }
        },
      );
      final scheduler = DefaultOperationScheduler(
        pipeline: pipeline,
        maxConcurrentOperations: 4,
      );

      final pFile = await pipeline.preparePlan(
        OperationRequest(
          operationId: 'op_file',
          kind: PipelineOperationKind.trash,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(sourcePath: f1.path),
          ],
        ),
      );
      final pDir = await pipeline.preparePlan(
        OperationRequest(
          operationId: 'op_dir',
          kind: PipelineOperationKind.trash,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(sourcePath: subDir.path),
          ],
        ),
      );

      final hFile = scheduler.submitPlan(
        pFile,
        approval: const OperationApproval(userApproved: true),
      );
      final hDir = scheduler.submitPlan(
        pDir,
        approval: const OperationApproval(userApproved: true),
      );

      await Future<void>.delayed(Duration.zero);
      expect(hDir.state, OperationLifecycleState.queued);
      expect(
        scheduler.recentLogs.any(
          (l) =>
              l.operationId == 'op_dir' &&
              l.severity == OperationLogSeverity.warning &&
              l.message.contains('conflicting'),
        ),
        isTrue,
      );

      gate.complete();
      await Future.wait(<Future<OperationExecutionResult>>[
        hFile.result,
        hDir.result,
      ]);
      expect(order, <String>['op_file', 'op_dir']);

      await scheduler.dispose();
    });

    test('supports cooperative pause/resume and safe-boundary cancellation (OPS-02)', () async {
      final f1 = File('${srcDir.path}/1.txt')..writeAsStringSync('1');
      final f2 = File('${srcDir.path}/2.txt')..writeAsStringSync('2');
      final f3 = File('${srcDir.path}/3.txt')..writeAsStringSync('3');

      final step1Reached = Completer<void>();
      final step1Proceed = Completer<void>();

      final pipeline = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: LocalOperationFileSystem(),
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashRepo,
        holdingDirectoryPath: holdingDir.path,
        journalFaultHook: (boundary, opId, stepIdx) async {
          if (boundary == OperationJournalBoundary.beforeStepExecute &&
              stepIdx == 0) {
            step1Reached.complete();
            await step1Proceed.future;
          }
        },
      );
      final scheduler = DefaultOperationScheduler(pipeline: pipeline);
      final progressEvents = <OperationProgress>[];
      final sub = scheduler.progressStream.listen(progressEvents.add);

      final plan = await pipeline.preparePlan(
        OperationRequest(
          operationId: 'op_pause_cancel',
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(
              sourcePath: f1.path,
              destinationPath: '${dstDir.path}/1.txt',
              allowedDestinationRoot: dstDir.path,
            ),
            OperationRequestItem(
              sourcePath: f2.path,
              destinationPath: '${dstDir.path}/2.txt',
              allowedDestinationRoot: dstDir.path,
            ),
            OperationRequestItem(
              sourcePath: f3.path,
              destinationPath: '${dstDir.path}/3.txt',
              allowedDestinationRoot: dstDir.path,
            ),
          ],
        ),
      );

      final handle = scheduler.submitPlan(
        plan,
        approval: const OperationApproval(userApproved: true),
      );

      await step1Reached.future;
      expect(await handle.pause(), isTrue);
      step1Proceed.complete();

      // Wait until paused state is emitted before step 2.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(handle.state, OperationLifecycleState.paused);
      expect(File('${dstDir.path}/1.txt').existsSync(), isTrue);
      expect(File('${dstDir.path}/2.txt').existsSync(), isFalse);

      // Cancel while paused -> cancels cleanly at safe boundary without moving 2 or 3.
      await handle.cancel();
      final result = await handle.result;
      expect(result.status, OperationJournalStatus.cancelled);
      expect(result.completedCount, 1);
      expect(result.skippedCount, 2);
      expect(File('${dstDir.path}/1.txt').existsSync(), isTrue);
      expect(f2.existsSync(), isTrue);
      expect(f3.existsSync(), isTrue);
      expect(
        progressEvents.any((p) => p.state == OperationLifecycleState.paused),
        isTrue,
      );
      expect(
        progressEvents.any((p) => p.state == OperationLifecycleState.cancelled),
        isTrue,
      );

      await sub.cancel();
      await scheduler.dispose();
    });

    test('detects drive disconnecting mid-operation and stops remaining steps safely (SAF-10)', () async {
      final f1 = File('${srcDir.path}/d1.txt')..writeAsStringSync('one');
      final f2 = File('${srcDir.path}/d2.txt')..writeAsStringSync('two');

      var volumeOnline = true;
      final fs = LocalOperationFileSystem(
        volumePresenceChecker: _ToggleVolumeChecker(() => volumeOnline),
      );

      final pipeline = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: fs,
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashRepo,
        holdingDirectoryPath: holdingDir.path,
        journalFaultHook: (boundary, opId, stepIdx) async {
          if (boundary == OperationJournalBoundary.afterStepCommit &&
              stepIdx == 0) {
            // Simulate drive disconnecting after step 0 commits.
            volumeOnline = false;
          }
        },
      );
      final scheduler = DefaultOperationScheduler(pipeline: pipeline);

      final plan = await pipeline.preparePlan(
        OperationRequest(
          operationId: 'op_disconnect',
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(
              sourcePath: f1.path,
              destinationPath: '${dstDir.path}/d1.txt',
              allowedDestinationRoot: dstDir.path,
            ),
            OperationRequestItem(
              sourcePath: f2.path,
              destinationPath: '${dstDir.path}/d2.txt',
              allowedDestinationRoot: dstDir.path,
            ),
          ],
        ),
      );

      final handle = scheduler.submitPlan(
        plan,
        approval: const OperationApproval(userApproved: true),
      );
      final result = await handle.result;

      expect(result.status, OperationJournalStatus.partiallyCompleted);
      expect(result.completedCount, 1);
      expect(result.failedCount, 1);
      expect(
        result.stepOutcomes[1].failureCode,
        OperationFailureCode.volumeDisconnected,
      );
      expect(result.errorMessage, contains('disconnected'));
      expect(File('${dstDir.path}/d1.txt').existsSync(), isTrue);
      expect(f2.existsSync(), isTrue);

      await scheduler.dispose();
    });

    test('pauseOperation, resumeOperation, and cancelOperation control by ID (OPS-02)', () async {
      final f1 = File('${srcDir.path}/a.txt')..writeAsStringSync('a');
      final f2 = File('${srcDir.path}/b.txt')..writeAsStringSync('b');

      final step1Reached = Completer<void>();
      final step1Proceed = Completer<void>();

      final pipeline = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: LocalOperationFileSystem(),
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashRepo,
        holdingDirectoryPath: holdingDir.path,
        journalFaultHook: (boundary, opId, stepIdx) async {
          if (boundary == OperationJournalBoundary.beforeStepExecute &&
              stepIdx == 0) {
            step1Reached.complete();
            await step1Proceed.future;
          }
        },
      );
      final scheduler = DefaultOperationScheduler(pipeline: pipeline);

      final plan = await pipeline.preparePlan(
        OperationRequest(
          operationId: 'op_by_id',
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(
              sourcePath: f1.path,
              destinationPath: '${dstDir.path}/a.txt',
              allowedDestinationRoot: dstDir.path,
            ),
            OperationRequestItem(
              sourcePath: f2.path,
              destinationPath: '${dstDir.path}/b.txt',
              allowedDestinationRoot: dstDir.path,
            ),
          ],
        ),
      );

      final handle = scheduler.submitPlan(
        plan,
        approval: const OperationApproval(userApproved: true),
      );

      await step1Reached.future;
      expect(await scheduler.pauseOperation('op_by_id'), isTrue);
      step1Proceed.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(handle.state, OperationLifecycleState.paused);

      expect(await scheduler.resumeOperation('op_by_id'), isTrue);
      final result = await handle.result;
      expect(result.status, OperationJournalStatus.completed);
      expect(result.completedCount, 2);

      // Unknown ID returns false safely.
      expect(await scheduler.pauseOperation('missing_id'), isFalse);
      await scheduler.cancelOperation('missing_id');

      await scheduler.dispose();
    });
  });
}

class _ToggleVolumeChecker implements VolumePresenceChecker {
  _ToggleVolumeChecker(this.isOnline);

  final bool Function() isOnline;

  @override
  Future<bool> isVolumeAvailable(String path, {int? expectedDeviceId}) async =>
      isOnline();
}
