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
}
