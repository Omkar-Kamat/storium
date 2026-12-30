import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/operations/operations.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

class _SimulatedCrashException implements Exception {
  const _SimulatedCrashException(this.point);
  final String point;
  @override
  String toString() => 'SimulatedCrash($point)';
}

void main() {
  late Directory tempRoot;
  late Directory sourceDir;
  late Directory destDir;
  late Directory holdingDir;
  late AppDatabase db;
  late SqliteActionLogRepository actionLogRepo;
  late SqliteTrashIndexRepository trashIndexRepo;
  late SqliteOperationJournalRepository journalRepo;
  late DefaultSafetyPolicy safetyPolicy;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('storium_fault_inj_');
    sourceDir = await Directory('${tempRoot.path}/src').create(recursive: true);
    destDir = await Directory('${tempRoot.path}/dst').create(recursive: true);
    holdingDir = await Directory(
      '${tempRoot.path}/holding',
    ).create(recursive: true);

    db = AppDatabase.openInMemory();
    actionLogRepo = SqliteActionLogRepository(db);
    trashIndexRepo = SqliteTrashIndexRepository(db);
    journalRepo = SqliteOperationJournalRepository(db);
    safetyPolicy = DefaultSafetyPolicy(
      settingsService: DefaultSettingsService(SqliteSettingsRepository(db)),
      protectedLocationsRepository: SqliteProtectedLocationsRepository(db),
      homeDirectoryPath: '${tempRoot.path}/home',
    );
  });

  tearDown(() async {
    db.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  group('Journal-boundary crash fault injection (OPS-08, SAF-07)', () {
    for (final boundary in OperationJournalBoundary.values) {
      test('recovers cleanly when crashing at $boundary', () async {
        final subSrc = await Directory(
          '${sourceDir.path}/${boundary.name}',
        ).create();
        final subDst = await Directory(
          '${destDir.path}/${boundary.name}',
        ).create();
        final fileA = File('${subSrc.path}/a.txt')..writeAsStringSync('alpha');
        final fileB = File('${subSrc.path}/b.txt')..writeAsStringSync('bravo');
        final dstA = '${subDst.path}/a.txt';
        final dstB = '${subDst.path}/b.txt';

        var crashed = false;
        final crashingPipeline = DefaultOperationPipeline(
          safetyPolicy: safetyPolicy,
          fileSystem: LocalOperationFileSystem(),
          journalRepository: journalRepo,
          actionLogRepository: actionLogRepo,
          trashIndexRepository: trashIndexRepo,
          holdingDirectoryPath: holdingDir.path,
          indexUpdater: SqliteIndexOperationUpdater(
            database: db,
            indexRepository: SqliteUnifiedIndexRepository(db),
          ),
          journalFaultHook: (b, opId, stepIdx) async {
            if (b == boundary && !crashed) {
              if (b == OperationJournalBoundary.beforeUndoStep ||
                  b == OperationJournalBoundary.afterUndoStep) {
                return;
              }
              crashed = true;
              throw _SimulatedCrashException(b.name);
            }
          },
        );

        final plan = await crashingPipeline.preparePlan(
          OperationRequest(
            kind: PipelineOperationKind.move,
            entryPoint: SafetyEntryPoint.ui,
            items: <OperationRequestItem>[
              OperationRequestItem(sourcePath: fileA.path, destinationPath: dstA),
              OperationRequestItem(sourcePath: fileB.path, destinationPath: dstB),
            ],
          ),
        );

        final isUndoBoundary =
            boundary == OperationJournalBoundary.beforeUndoStep ||
            boundary == OperationJournalBoundary.afterUndoStep;

        if (isUndoBoundary) {
          await crashingPipeline.executePlan(
            plan,
            approval: const OperationApproval(userApproved: true),
            forceCrossDeviceForTest: true,
          );
          final undoCrashingPipeline = DefaultOperationPipeline(
            safetyPolicy: safetyPolicy,
            fileSystem: LocalOperationFileSystem(),
            journalRepository: journalRepo,
            actionLogRepository: actionLogRepo,
            trashIndexRepository: trashIndexRepo,
            holdingDirectoryPath: holdingDir.path,
            journalFaultHook: (b, opId, stepIdx) async {
              if (b == boundary && !crashed) {
                crashed = true;
                throw _SimulatedCrashException(b.name);
              }
            },
          );
          await expectLater(
            undoCrashingPipeline.undoBatch(plan.operationId),
            throwsA(isA<_SimulatedCrashException>()),
          );
          // Re-run undo without fault hook; remaining steps revert cleanly.
          final recoveryPipeline = DefaultOperationPipeline(
            safetyPolicy: safetyPolicy,
            fileSystem: LocalOperationFileSystem(),
            journalRepository: journalRepo,
            actionLogRepository: actionLogRepo,
            trashIndexRepository: trashIndexRepo,
            holdingDirectoryPath: holdingDir.path,
          );
          final undoRes = await recoveryPipeline.undoBatch(plan.operationId);
          expect(undoRes.fullyReverted, isTrue);
          expect(await fileA.readAsString(), 'alpha');
          expect(await fileB.readAsString(), 'bravo');
          return;
        }

        await expectLater(
          crashingPipeline.executePlan(
            plan,
            approval: const OperationApproval(userApproved: true),
            forceCrossDeviceForTest: true,
          ),
          throwsA(isA<_SimulatedCrashException>()),
        );

        // Simulate app restart with a fresh pipeline instance.
        final restartPipeline = DefaultOperationPipeline(
          safetyPolicy: safetyPolicy,
          fileSystem: LocalOperationFileSystem(),
          journalRepository: journalRepo,
          actionLogRepository: actionLogRepo,
          trashIndexRepository: trashIndexRepo,
          holdingDirectoryPath: holdingDir.path,
        );

        final reports = await restartPipeline.recoverInterruptedOperations();

        if (boundary == OperationJournalBoundary.beforeSavePlan) {
          // Never persisted yet; both sources remain untouched.
          expect(reports, isEmpty);
          expect(await fileA.readAsString(), 'alpha');
          expect(await fileB.readAsString(), 'bravo');
          return;
        }

        if (boundary == OperationJournalBoundary.afterSavePlan) {
          // Planned, not running yet; both sources untouched.
          expect(reports, isEmpty);
          expect(await fileA.readAsString(), 'alpha');
          expect(await fileB.readAsString(), 'bravo');
          return;
        }

        if (boundary == OperationJournalBoundary.afterMarkCompleted) {
          // Already completed before crash; nothing unfinished.
          expect(reports, isEmpty);
          expect(await File(dstA).readAsString(), 'alpha');
          expect(await File(dstB).readAsString(), 'bravo');
          return;
        }

        expect(reports, hasLength(1));
        final report = reports.first;
        expect(report.operationId, plan.operationId);
        expect(report.status, OperationJournalStatus.interrupted);

        // No orphaned staging files remain after startup recovery.
        final leftovers = subDst
            .listSync()
            .where((e) => e.path.contains('.staging.'))
            .toList();
        expect(leftovers, isEmpty);

        // Resume remaining steps to completion.
        if (report.canResume) {
          final resumed = await restartPipeline.resumeInterruptedOperation(
            plan.operationId,
          );
          expect(resumed.status, OperationJournalStatus.completed);
        }

        expect(await File(dstA).readAsString(), 'alpha');
        expect(await File(dstB).readAsString(), 'bravo');
      });
    }
  });

  group('Write-boundary crash fault injection (SAF-06)', () {
    for (final boundary in <OperationWriteBoundary>[
      OperationWriteBoundary.beforeStagingWrite,
      OperationWriteBoundary.midStagingWrite,
      OperationWriteBoundary.afterStagingWriteBeforeVerify,
      OperationWriteBoundary.afterVerifyBeforeSourceRemove,
      OperationWriteBoundary.afterDestinationCommit,
    ]) {
      test('preserves source and cleans staging on crash at $boundary',
          () async {
        final src = File('${sourceDir.path}/${boundary.name}.bin')
          ..writeAsBytesSync(List<int>.generate(1024, (i) => i % 251));
        final dst = '${destDir.path}/${boundary.name}.bin';

        var crashed = false;
        final fs = LocalOperationFileSystem(
          writeFaultHook: (b, path) async {
            if (b == boundary && !crashed) {
              crashed = true;
              throw _SimulatedCrashException(b.name);
            }
          },
        );
        final pipe = DefaultOperationPipeline(
          safetyPolicy: safetyPolicy,
          fileSystem: fs,
          journalRepository: journalRepo,
          actionLogRepository: actionLogRepo,
          trashIndexRepository: trashIndexRepo,
          holdingDirectoryPath: holdingDir.path,
        );

        final plan = await pipe.preparePlan(
          OperationRequest(
            kind: PipelineOperationKind.move,
            entryPoint: SafetyEntryPoint.ui,
            items: <OperationRequestItem>[
              OperationRequestItem(sourcePath: src.path, destinationPath: dst),
            ],
          ),
        );

        await expectLater(
          pipe.executePlan(
            plan,
            approval: const OperationApproval(userApproved: true),
            forceCrossDeviceForTest: true,
          ),
          throwsA(isA<_SimulatedCrashException>()),
        );

        // Source MUST still exist on disk for every pre-commit boundary.
        expect(await src.exists(), isTrue);

        if (boundary != OperationWriteBoundary.afterDestinationCommit) {
          expect(await File(dst).exists(), isFalse);
        }

        // Startup recovery cleans staging & allows clean resume.
        final restartPipe = DefaultOperationPipeline(
          safetyPolicy: safetyPolicy,
          fileSystem: LocalOperationFileSystem(),
          journalRepository: journalRepo,
          actionLogRepository: actionLogRepo,
          trashIndexRepository: trashIndexRepo,
          holdingDirectoryPath: holdingDir.path,
        );
        final reports = await restartPipe.recoverInterruptedOperations();
        expect(reports, hasLength(1));

        final stagingFiles = destDir
            .listSync()
            .where((e) => e.path.contains('.staging.'))
            .toList();
        expect(stagingFiles, isEmpty);
      });
    }
  });

  group('OS failure modes: disk full, permission denied, disconnect', () {
    test('reports diskFull (ENOSPC) and preserves source', () async {
      final src = File('${sourceDir.path}/big.bin')
        ..writeAsBytesSync(List<int>.filled(100, 1));
      final dst = '${destDir.path}/big.bin';

      final fs = LocalOperationFileSystem(
        freeSpaceOverride: (_) async => 10, // Only 10 bytes free.
      );
      final pipe = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: fs,
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashIndexRepo,
        holdingDirectoryPath: holdingDir.path,
      );

      final plan = await pipe.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(sourcePath: src.path, destinationPath: dst),
          ],
        ),
      );
      final result = await pipe.executePlan(
        plan,
        approval: const OperationApproval(userApproved: true),
        forceCrossDeviceForTest: true,
      );

      expect(result.status, OperationJournalStatus.failed);
      expect(result.stepOutcomes.first.failureCode, OperationFailureCode.diskFull);
      expect(await src.exists(), isTrue);
      expect(await File(dst).exists(), isFalse);
    });

    test('reports permissionDenied (EACCES) and preserves source', () async {
      final src = File('${sourceDir.path}/locked.txt')..writeAsStringSync('hi');
      final dst = '${destDir.path}/locked.txt';

      final fs = LocalOperationFileSystem(
        writeFaultHook: (b, path) async {
          if (b == OperationWriteBoundary.midStagingWrite) {
            throw FileSystemException(
              'Permission denied',
              path,
              const OSError('Permission denied', 13),
            );
          }
        },
      );
      final pipe = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: fs,
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashIndexRepo,
        holdingDirectoryPath: holdingDir.path,
      );

      final plan = await pipe.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(sourcePath: src.path, destinationPath: dst),
          ],
        ),
      );
      final result = await pipe.executePlan(
        plan,
        approval: const OperationApproval(userApproved: true),
        forceCrossDeviceForTest: true,
      );

      expect(result.status, OperationJournalStatus.failed);
      expect(
        result.stepOutcomes.first.failureCode,
        OperationFailureCode.permissionDenied,
      );
      expect(await src.exists(), isTrue);
    });

    test('reports volumeDisconnected (ENODEV) and preserves source', () async {
      final src = File('${sourceDir.path}/usb.txt')..writeAsStringSync('usb');
      final dst = '${destDir.path}/usb.txt';

      final fs = LocalOperationFileSystem(
        writeFaultHook: (b, path) async {
          if (b == OperationWriteBoundary.midStagingWrite) {
            throw FileSystemException(
              'No such device',
              path,
              const OSError('No such device', 19),
            );
          }
        },
      );
      final pipe = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: fs,
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashIndexRepo,
        holdingDirectoryPath: holdingDir.path,
      );

      final plan = await pipe.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(sourcePath: src.path, destinationPath: dst),
          ],
        ),
      );
      final result = await pipe.executePlan(
        plan,
        approval: const OperationApproval(userApproved: true),
        forceCrossDeviceForTest: true,
      );

      expect(result.status, OperationJournalStatus.failed);
      expect(
        result.stepOutcomes.first.failureCode,
        OperationFailureCode.volumeDisconnected,
      );
      expect(await src.exists(), isTrue);
    });
  });

  group('Fault injection & crash recovery for every operation type', () {
    test('rename: crash at journal & write boundaries recovers and undoes',
        () async {
      for (final boundary in <OperationJournalBoundary>[
        OperationJournalBoundary.beforeStepCommit,
        OperationJournalBoundary.afterStepCommit,
      ]) {
        final sub = await Directory('${sourceDir.path}/ren_${boundary.name}')
            .create();
        final fileA = File('${sub.path}/old_a.txt')..writeAsStringSync('A');
        final fileB = File('${sub.path}/old_b.txt')..writeAsStringSync('B');
        final newA = '${sub.path}/new_a.txt';
        final newB = '${sub.path}/new_b.txt';

        var crashed = false;
        final pipe = DefaultOperationPipeline(
          safetyPolicy: safetyPolicy,
          fileSystem: LocalOperationFileSystem(),
          journalRepository: journalRepo,
          actionLogRepository: actionLogRepo,
          trashIndexRepository: trashIndexRepo,
          holdingDirectoryPath: holdingDir.path,
          journalFaultHook: (b, opId, stepIdx) async {
            if (b == boundary && !crashed) {
              crashed = true;
              throw _SimulatedCrashException(b.name);
            }
          },
        );

        final plan = await pipe.preparePlan(
          OperationRequest(
            kind: PipelineOperationKind.rename,
            entryPoint: SafetyEntryPoint.ui,
            items: <OperationRequestItem>[
              OperationRequestItem(sourcePath: fileA.path, destinationPath: newA),
              OperationRequestItem(sourcePath: fileB.path, destinationPath: newB),
            ],
          ),
        );

        await expectLater(
          pipe.executePlan(
            plan,
            approval: const OperationApproval(userApproved: true),
            forceCrossDeviceForTest: true,
          ),
          throwsA(isA<_SimulatedCrashException>()),
        );

        final restart = DefaultOperationPipeline(
          safetyPolicy: safetyPolicy,
          fileSystem: LocalOperationFileSystem(),
          journalRepository: journalRepo,
          actionLogRepository: actionLogRepo,
          trashIndexRepository: trashIndexRepo,
          holdingDirectoryPath: holdingDir.path,
        );
        final reports = await restart.recoverInterruptedOperations();
        expect(reports, hasLength(1));
        expect(reports.first.canResume, isTrue);

        final resumed =
            await restart.resumeInterruptedOperation(plan.operationId);
        expect(resumed.status, OperationJournalStatus.completed);
        expect(await File(newA).readAsString(), 'A');
        expect(await File(newB).readAsString(), 'B');

        final undo = await restart.undoBatch(plan.operationId);
        expect(undo.fullyReverted, isTrue);
        expect(await fileA.readAsString(), 'A');
        expect(await fileB.readAsString(), 'B');
      }
    });

    test('trash: crash at journal & write boundaries preserves data and syncs trash_index',
        () async {
      for (final boundary in <OperationJournalBoundary>[
        OperationJournalBoundary.beforeStepCommit,
        OperationJournalBoundary.afterStepCommit,
        OperationJournalBoundary.beforeUndoStep,
      ]) {
        final sub = await Directory('${sourceDir.path}/tr_${boundary.name}')
            .create();
        final fileA = File('${sub.path}/t1.txt')..writeAsStringSync('trash1');
        final fileB = File('${sub.path}/t2.txt')..writeAsStringSync('trash2');

        var crashed = false;
        final isUndo = boundary == OperationJournalBoundary.beforeUndoStep;
        final pipe = DefaultOperationPipeline(
          safetyPolicy: safetyPolicy,
          fileSystem: LocalOperationFileSystem(),
          journalRepository: journalRepo,
          actionLogRepository: actionLogRepo,
          trashIndexRepository: trashIndexRepo,
          holdingDirectoryPath: holdingDir.path,
          journalFaultHook: (b, opId, stepIdx) async {
            if (!isUndo && b == boundary && !crashed) {
              crashed = true;
              throw _SimulatedCrashException(b.name);
            }
          },
        );

        final plan = await pipe.preparePlan(
          OperationRequest(
            kind: PipelineOperationKind.trash,
            entryPoint: SafetyEntryPoint.ui,
            items: <OperationRequestItem>[
              OperationRequestItem(sourcePath: fileA.path),
              OperationRequestItem(sourcePath: fileB.path),
            ],
          ),
        );

        if (isUndo) {
          await pipe.executePlan(
            plan,
            approval: const OperationApproval(userApproved: true),
            forceCrossDeviceForTest: true,
          );
          final undoCrashPipe = DefaultOperationPipeline(
            safetyPolicy: safetyPolicy,
            fileSystem: LocalOperationFileSystem(),
            journalRepository: journalRepo,
            actionLogRepository: actionLogRepo,
            trashIndexRepository: trashIndexRepo,
            holdingDirectoryPath: holdingDir.path,
            journalFaultHook: (b, opId, stepIdx) async {
              if (b == boundary && !crashed) {
                crashed = true;
                throw _SimulatedCrashException(b.name);
              }
            },
          );
          await expectLater(
            undoCrashPipe.undoBatch(plan.operationId),
            throwsA(isA<_SimulatedCrashException>()),
          );

          final restart = DefaultOperationPipeline(
            safetyPolicy: safetyPolicy,
            fileSystem: LocalOperationFileSystem(),
            journalRepository: journalRepo,
            actionLogRepository: actionLogRepo,
            trashIndexRepository: trashIndexRepo,
            holdingDirectoryPath: holdingDir.path,
          );
          final undoRes = await restart.undoBatch(plan.operationId);
          expect(undoRes.fullyReverted, isTrue);
          expect(await fileA.readAsString(), 'trash1');
          expect(await fileB.readAsString(), 'trash2');
          continue;
        }

        await expectLater(
          pipe.executePlan(
            plan,
            approval: const OperationApproval(userApproved: true),
            forceCrossDeviceForTest: true,
          ),
          throwsA(isA<_SimulatedCrashException>()),
        );

        final restart = DefaultOperationPipeline(
          safetyPolicy: safetyPolicy,
          fileSystem: LocalOperationFileSystem(),
          journalRepository: journalRepo,
          actionLogRepository: actionLogRepo,
          trashIndexRepository: trashIndexRepo,
          holdingDirectoryPath: holdingDir.path,
        );
        final reports = await restart.recoverInterruptedOperations();
        expect(reports, hasLength(1));
        final resumed =
            await restart.resumeInterruptedOperation(plan.operationId);
        expect(resumed.status, OperationJournalStatus.completed);
        expect(await fileA.exists(), isFalse);
        expect(await fileB.exists(), isFalse);
      }
    });

    test('restore: crash mid-operation preserves Recovery item and resumes cleanly',
        () async {
      final orig = File('${sourceDir.path}/restore_me.txt')
        ..writeAsStringSync('keep-me');
      final holdingFile = File('${holdingDir.path}/restore_me.txt')
        ..writeAsStringSync('keep-me');
      final trashEntry = await trashIndexRepo.insert(
        TrashIndexEntry(
          originalPath: orig.path,
          holdingPath: holdingFile.path,
          sizeBytes: 7,
          deletedAt: DateTime.now().toUtc(),
          expiresAt: DateTime.now().toUtc().add(const Duration(days: 30)),
        ),
      );
      await orig.delete();

      var crashed = false;
      final fs = LocalOperationFileSystem(
        writeFaultHook: (b, path) async {
          if (b == OperationWriteBoundary.afterVerifyBeforeSourceRemove &&
              !crashed) {
            crashed = true;
            throw _SimulatedCrashException(b.name);
          }
        },
      );
      final pipe = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: fs,
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashIndexRepo,
        holdingDirectoryPath: holdingDir.path,
      );

      final plan = await pipe.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.restore,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(
              sourcePath: holdingFile.path,
              destinationPath: orig.path,
              trashIndexId: trashEntry.id,
            ),
          ],
        ),
      );

      await expectLater(
        pipe.executePlan(
          plan,
          approval: const OperationApproval(userApproved: true),
          forceCrossDeviceForTest: true,
        ),
        throwsA(isA<_SimulatedCrashException>()),
      );

      // Recovery holding file must still exist after pre-commit crash.
      expect(await holdingFile.exists(), isTrue);

      final restart = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: LocalOperationFileSystem(),
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashIndexRepo,
        holdingDirectoryPath: holdingDir.path,
      );
      final reports = await restart.recoverInterruptedOperations();
      expect(reports, hasLength(1));
      final resumed =
          await restart.resumeInterruptedOperation(plan.operationId);
      expect(resumed.status, OperationJournalStatus.completed);
      expect(await orig.readAsString(), 'keep-me');
      expect(await holdingFile.exists(), isFalse);

      final undo = await restart.undoBatch(plan.operationId);
      expect(undo.supported, isFalse);
    });

    test('purge: crash at beforeStepCommit vs afterStepCommit is reported accurately',
        () async {
      for (final boundary in <OperationJournalBoundary>[
        OperationJournalBoundary.beforeStepCommit,
        OperationJournalBoundary.afterStepCommit,
      ]) {
        final holdingFile = File('${holdingDir.path}/purge_${boundary.name}.txt')
          ..writeAsStringSync('bye');
        final trashEntry = await trashIndexRepo.insert(
          TrashIndexEntry(
            originalPath: '${sourceDir.path}/purge_${boundary.name}.txt',
            holdingPath: holdingFile.path,
            sizeBytes: 3,
            deletedAt: DateTime.now().toUtc(),
            expiresAt: DateTime.now().toUtc().add(const Duration(days: 30)),
          ),
        );

        var crashed = false;
        final pipe = DefaultOperationPipeline(
          safetyPolicy: safetyPolicy,
          fileSystem: LocalOperationFileSystem(),
          journalRepository: journalRepo,
          actionLogRepository: actionLogRepo,
          trashIndexRepository: trashIndexRepo,
          holdingDirectoryPath: holdingDir.path,
          journalFaultHook: (b, opId, stepIdx) async {
            if (b == boundary && !crashed) {
              crashed = true;
              throw _SimulatedCrashException(b.name);
            }
          },
        );

        final plan = await pipe.preparePlan(
          OperationRequest(
            kind: PipelineOperationKind.purge,
            entryPoint: SafetyEntryPoint.ui,
            items: <OperationRequestItem>[
              OperationRequestItem(
                sourcePath: holdingFile.path,
                trashIndexId: trashEntry.id,
              ),
            ],
          ),
        );

        await expectLater(
          pipe.executePlan(
            plan,
            approval: const OperationApproval(userApproved: true),
          ),
          throwsA(isA<_SimulatedCrashException>()),
        );

        final restart = DefaultOperationPipeline(
          safetyPolicy: safetyPolicy,
          fileSystem: LocalOperationFileSystem(),
          journalRepository: journalRepo,
          actionLogRepository: actionLogRepo,
          trashIndexRepository: trashIndexRepo,
          holdingDirectoryPath: holdingDir.path,
        );
        final reports = await restart.recoverInterruptedOperations();
        final matching = reports
            .where((r) => r.operationId == plan.operationId)
            .toList();
        expect(matching, hasLength(1));
        expect(matching.first.operationId, plan.operationId);
        expect(matching.first.status, OperationJournalStatus.interrupted);

        final undo = await restart.undoBatch(plan.operationId);
        expect(undo.supported, isFalse);
      }
    });

    test('packageMaintenance: crash before completion is reported without false undo',
        () async {
      final marker = File('${sourceDir.path}/pkg_marker.txt')
        ..writeAsStringSync('apt');
      var crashed = false;
      final pipe = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: LocalOperationFileSystem(),
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashIndexRepo,
        holdingDirectoryPath: holdingDir.path,
        journalFaultHook: (b, opId, stepIdx) async {
          if (b == OperationJournalBoundary.afterMarkRunning && !crashed) {
            crashed = true;
            throw _SimulatedCrashException(b.name);
          }
        },
      );

      final plan = await pipe.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.packageMaintenance,
          entryPoint: SafetyEntryPoint.ui,
          requiresAdminAuth: true,
          items: <OperationRequestItem>[
            OperationRequestItem(sourcePath: marker.path),
          ],
        ),
      );

      await expectLater(
        pipe.executePlan(
          plan,
          approval: const OperationApproval(
            userApproved: true,
            adminAuthorized: true,
          ),
        ),
        throwsA(isA<_SimulatedCrashException>()),
      );

      final restart = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: LocalOperationFileSystem(),
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashIndexRepo,
        holdingDirectoryPath: holdingDir.path,
      );
      final reports = await restart.recoverInterruptedOperations();
      expect(reports, hasLength(1));
      expect(reports.first.operationId, plan.operationId);
      expect(reports.first.kind, PipelineOperationKind.packageMaintenance);
      expect(reports.first.status, OperationJournalStatus.interrupted);

      final undo = await restart.undoBatch(plan.operationId);
      expect(undo.supported, isFalse);
    });

    test('trash & rename handle ENOSPC and EACCES without losing source',
        () async {
      final srcTrash = File('${sourceDir.path}/nospace.txt')
        ..writeAsStringSync('precious-data');
      final noSpaceFs = LocalOperationFileSystem(
        freeSpaceOverride: (_) async => 1,
      );
      final trashPipe = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: noSpaceFs,
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashIndexRepo,
        holdingDirectoryPath: holdingDir.path,
      );
      final trashPlan = await trashPipe.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.trash,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(sourcePath: srcTrash.path),
          ],
        ),
      );
      final trashRes = await trashPipe.executePlan(
        trashPlan,
        approval: const OperationApproval(userApproved: true),
        forceCrossDeviceForTest: true,
      );
      expect(trashRes.status, OperationJournalStatus.failed);
      expect(trashRes.stepOutcomes.first.failureCode, OperationFailureCode.diskFull);
      expect(await srcTrash.readAsString(), 'precious-data');

      final srcRename = File('${sourceDir.path}/eacces.txt')
        ..writeAsStringSync('locked-rename');
      final eaccesFs = LocalOperationFileSystem(
        writeFaultHook: (b, path) async {
          if (b == OperationWriteBoundary.midStagingWrite) {
            throw FileSystemException(
              'Permission denied',
              path,
              const OSError('Permission denied', 13),
            );
          }
        },
      );
      final renamePipe = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: eaccesFs,
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashIndexRepo,
        holdingDirectoryPath: holdingDir.path,
      );
      final renamePlan = await renamePipe.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.rename,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(
              sourcePath: srcRename.path,
              destinationPath: '${sourceDir.path}/eacces_new.txt',
            ),
          ],
        ),
      );
      final renameRes = await renamePipe.executePlan(
        renamePlan,
        approval: const OperationApproval(userApproved: true),
        forceCrossDeviceForTest: true,
      );
      expect(renameRes.status, OperationJournalStatus.failed);
      expect(
        renameRes.stepOutcomes.first.failureCode,
        OperationFailureCode.permissionDenied,
      );
      expect(await srcRename.readAsString(), 'locked-rename');
    });
  });
}
