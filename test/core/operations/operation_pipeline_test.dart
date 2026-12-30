import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/operations/operations.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/services/safe_trash_file_system.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

void main() {
  late Directory tempRoot;
  late Directory sourceDir;
  late Directory destDir;
  late Directory holdingDir;
  late AppDatabase db;
  late SqliteActionLogRepository actionLogRepo;
  late SqliteTrashIndexRepository trashIndexRepo;
  late SqliteOperationJournalRepository journalRepo;
  late SqliteUnifiedIndexRepository unifiedIndexRepo;
  late SqliteIndexVolumeRepository volumeRepo;
  late DefaultSafetyPolicy safetyPolicy;
  late DefaultOperationPipeline pipeline;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('storium_op_pipeline_');
    sourceDir = await Directory('${tempRoot.path}/src').create(recursive: true);
    destDir = await Directory('${tempRoot.path}/dst').create(recursive: true);
    holdingDir = await Directory(
      '${tempRoot.path}/holding',
    ).create(recursive: true);

    db = AppDatabase.openInMemory();
    actionLogRepo = SqliteActionLogRepository(db);
    trashIndexRepo = SqliteTrashIndexRepository(db);
    journalRepo = SqliteOperationJournalRepository(db);
    unifiedIndexRepo = SqliteUnifiedIndexRepository(db);
    volumeRepo = SqliteIndexVolumeRepository(db);

    final settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    safetyPolicy = DefaultSafetyPolicy(
      settingsService: settingsService,
      protectedLocationsRepository: SqliteProtectedLocationsRepository(db),
      homeDirectoryPath: '${tempRoot.path}/home',
    );

    pipeline = DefaultOperationPipeline(
      safetyPolicy: safetyPolicy,
      fileSystem: LocalOperationFileSystem(),
      journalRepository: journalRepo,
      actionLogRepository: actionLogRepo,
      trashIndexRepository: trashIndexRepo,
      holdingDirectoryPath: holdingDir.path,
      indexUpdater: SqliteIndexOperationUpdater(
        database: db,
        indexRepository: unifiedIndexRepo,
      ),
    );
  });

  tearDown(() async {
    db.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('executes 10-stage move pipeline, preserves metadata (SAF-05), '
      'verifies cross-drive copy (SAF-06), updates index (IDX-11), and '
      'supports batch undo (SAF-08)', () async {
    // Seed unified index with volume + source & dest dirs + file.
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final volume = await volumeRepo.upsertVolume(
      IndexVolume(
        volumeKey: 'test-vol',
        mountPath: tempRoot.path,
        filesystemType: 'ext4',
        lastSeenAt: nowMs,
        createdAt: nowMs,
        updatedAt: nowMs,
      ),
    );
    final srcIdxDir = await unifiedIndexRepo.upsertEntry(
      IndexEntry(
        volumeId: volume.id!,
        path: sourceDir.path,
        name: 'src',
        entryKind: IndexEntryKind.directory,
        category: 'folder',
        modifiedAt: nowMs,
        indexedAt: nowMs,
      ),
    );
    final dstIdxDir = await unifiedIndexRepo.upsertEntry(
      IndexEntry(
        volumeId: volume.id!,
        path: destDir.path,
        name: 'dst',
        entryKind: IndexEntryKind.directory,
        category: 'folder',
        modifiedAt: nowMs,
        indexedAt: nowMs,
      ),
    );
    await unifiedIndexRepo.upsertDirectoryAggregate(
      IndexDirectoryAggregate(
        directoryId: srcIdxDir.id!,
        volumeId: volume.id!,
        directFileCount: 1,
        recursiveFileCount: 1,
        logicalSizeBytes: 13,
        allocatedSizeBytes: 13,
        computedAt: nowMs,
      ),
    );
    await unifiedIndexRepo.upsertDirectoryAggregate(
      IndexDirectoryAggregate(
        directoryId: dstIdxDir.id!,
        volumeId: volume.id!,
        computedAt: nowMs,
      ),
    );

    final srcFile = File('${sourceDir.path}/hello.txt');
    await srcFile.writeAsString('Hello Storium');
    // Set custom permissions & timestamp for SAF-05.
    await Process.run('chmod', <String>['0740', srcFile.path]);
    final customMtime = DateTime.utc(2024, 5, 10, 12, 30);
    await srcFile.setLastModified(customMtime);

    await unifiedIndexRepo.upsertEntry(
      IndexEntry(
        volumeId: volume.id!,
        parentId: srcIdxDir.id,
        path: srcFile.path,
        name: 'hello.txt',
        entryKind: IndexEntryKind.file,
        category: 'documents',
        logicalSizeBytes: 13,
        allocatedSizeBytes: 13,
        modifiedAt: customMtime.millisecondsSinceEpoch,
        indexedAt: nowMs,
      ),
    );

    final destPath = '${destDir.path}/hello.txt';

    // Stage 1: Versioned plan.
    final plan = await pipeline.preparePlan(
      OperationRequest(
        kind: PipelineOperationKind.move,
        entryPoint: SafetyEntryPoint.ui,
        items: <OperationRequestItem>[
          OperationRequestItem(
            sourcePath: srcFile.path,
            destinationPath: destPath,
          ),
        ],
      ),
    );
    expect(plan.planVersion, OperationPlan.currentPlanVersion);
    expect(plan.supportsUndo, isTrue);

    // Stage 2: Checks.
    final checks = await pipeline.runChecks(plan);
    expect(checks.passed, isTrue);

    // Stage 3: Preview (SAF-13).
    final preview = await pipeline.buildPreview(plan, checks: checks);
    expect(preview.itemCount, 1);
    expect(preview.totalBytes, 13);
    expect(preview.potentialSavingsBytes, 0);
    expect(preview.heldInRecoveryBytes, 0);
    expect(preview.actuallyReclaimedBytes, 0);

    // Stages 4-10: Execute with forced cross-device copy (SAF-06).
    final result = await pipeline.executePlan(
      plan,
      approval: const OperationApproval(userApproved: true),
      forceCrossDeviceForTest: true,
    );

    expect(result.status, OperationJournalStatus.completed);
    expect(result.completedCount, 1);
    expect(result.indexUpdated, isTrue);
    expect(result.stepOutcomes.first.verifiedSha256, isNotNull);
    expect(await srcFile.exists(), isFalse);
    expect(await File(destPath).readAsString(), 'Hello Storium');

    // Verify SAF-05 permissions & mtime preserved.
    final destStat = await File(destPath).stat();
    expect(destStat.mode & 0x1FF, 0x1E0); // 0740
    expect(
      destStat.modified.toUtc().millisecondsSinceEpoch,
      customMtime.millisecondsSinceEpoch,
    );

    // Verify IDX-11 updated index & aggregates.
    expect(await unifiedIndexRepo.getByPath(srcFile.path), isNull);
    final movedIndexEntry = await unifiedIndexRepo.getByPath(destPath);
    expect(movedIndexEntry, isNotNull);
    expect(movedIndexEntry!.parentId, dstIdxDir.id);
    final srcAggAfter = await unifiedIndexRepo.getDirectoryAggregate(
      srcIdxDir.id!,
    );
    final dstAggAfter = await unifiedIndexRepo.getDirectoryAggregate(
      dstIdxDir.id!,
    );
    expect(srcAggAfter!.directFileCount, 0);
    expect(dstAggAfter!.directFileCount, 1);
    expect(dstAggAfter.logicalSizeBytes, 13);

    // Verify SAF-08 batch undo restores file & reverts index.
    final undoResult = await pipeline.undoBatch(plan.operationId);
    expect(undoResult.supported, isTrue);
    expect(undoResult.fullyReverted, isTrue);
    expect(undoResult.revertedCount, 1);
    expect(undoResult.indexUpdated, isTrue);
    expect(await File(destPath).exists(), isFalse);
    expect(await srcFile.readAsString(), 'Hello Storium');
    expect(await unifiedIndexRepo.getByPath(srcFile.path), isNotNull);
    expect(await unifiedIndexRepo.getByPath(destPath), isNull);
  });

  test('never overwrites conflicting destination or undo path silently', () async {
    final src = File('${sourceDir.path}/note.txt')..writeAsStringSync('new');
    final conflict = File('${destDir.path}/note.txt')
      ..writeAsStringSync('existing');

    final plan = await pipeline.preparePlan(
      OperationRequest(
        kind: PipelineOperationKind.move,
        entryPoint: SafetyEntryPoint.ui,
        items: <OperationRequestItem>[
          OperationRequestItem(
            sourcePath: src.path,
            destinationPath: conflict.path,
          ),
        ],
      ),
    );
    final checks = await pipeline.runChecks(plan);
    expect(checks.passed, isFalse);
    expect(
      checks.blockingIssues.first.code,
      OperationFailureCode.destinationConflict,
    );

    final result = await pipeline.executePlan(
      plan,
      approval: const OperationApproval(userApproved: true),
    );
    expect(result.status, OperationJournalStatus.failed);
    expect(
      result.stepOutcomes.first.failureCode,
      OperationFailureCode.destinationConflict,
    );
    expect(await src.readAsString(), 'new');
    expect(await conflict.readAsString(), 'existing');
  });

  test('revalidation (SAF-02) rejects file modified between plan and execution',
      () async {
    final src = File('${sourceDir.path}/raced.txt')
      ..writeAsStringSync('original');
    final destPath = '${destDir.path}/raced.txt';

    final plan = await pipeline.preparePlan(
      OperationRequest(
        kind: PipelineOperationKind.move,
        entryPoint: SafetyEntryPoint.ui,
        items: <OperationRequestItem>[
          OperationRequestItem(sourcePath: src.path, destinationPath: destPath),
        ],
      ),
    );

    // Mutate file after planning.
    await src.writeAsString('tampered-after-plan');

    final result = await pipeline.executePlan(
      plan,
      approval: const OperationApproval(userApproved: true),
    );
    expect(result.status, OperationJournalStatus.failed);
    expect(
      result.stepOutcomes.first.failureCode,
      OperationFailureCode.identityMismatch,
    );
    expect(await File(destPath).exists(), isFalse);
  });

  test('SAF-13 separates potential, held-in-Recovery, and reclaimed space, '
      'and SAF-08 refuses undo for irreversible purge', () async {
    final src = File('${sourceDir.path}/cache.bin')
      ..writeAsBytesSync(List<int>.filled(64, 7));

    // 1. Trash: heldInRecoveryBytes == 64, actuallyReclaimedBytes == 0.
    final trashPlan = await pipeline.preparePlan(
      OperationRequest(
        kind: PipelineOperationKind.trash,
        entryPoint: SafetyEntryPoint.ui,
        items: <OperationRequestItem>[OperationRequestItem(sourcePath: src.path)],
      ),
    );
    final trashPreview = await pipeline.buildPreview(trashPlan);
    expect(trashPreview.potentialSavingsBytes, 64);
    expect(trashPreview.heldInRecoveryBytes, 64);
    expect(trashPreview.actuallyReclaimedBytes, 0);
    expect(trashPreview.supportsUndo, isTrue);

    final trashResult = await pipeline.executePlan(
      trashPlan,
      approval: const OperationApproval(userApproved: true),
    );
    expect(trashResult.status, OperationJournalStatus.completed);
    expect(trashResult.heldInRecoveryBytes, 64);
    expect(trashResult.actuallyReclaimedBytes, 0);
    final heldPath = trashResult.stepOutcomes.first.destinationPath!;
    final trashId = trashResult.stepOutcomes.first.trashIndexId!;

    // 2. Purge: heldInRecoveryBytes == 0, actuallyReclaimedBytes == 64,
    // supportsUndo == false.
    final purgePlan = await pipeline.preparePlan(
      OperationRequest(
        kind: PipelineOperationKind.purge,
        entryPoint: SafetyEntryPoint.ui,
        items: <OperationRequestItem>[
          OperationRequestItem(sourcePath: heldPath, trashIndexId: trashId),
        ],
      ),
    );
    final purgePreview = await pipeline.buildPreview(purgePlan);
    expect(purgePreview.potentialSavingsBytes, 0);
    expect(purgePreview.heldInRecoveryBytes, 0);
    expect(purgePreview.actuallyReclaimedBytes, 64);
    expect(purgePreview.supportsUndo, isFalse);

    final purgeResult = await pipeline.executePlan(
      purgePlan,
      approval: const OperationApproval(userApproved: true),
    );
    expect(purgeResult.status, OperationJournalStatus.completed);
    expect(purgeResult.actuallyReclaimedBytes, 64);
    expect(await File(heldPath).exists(), isFalse);

    // Never claim undo for irreversible purge.
    final undoPurge = await pipeline.undoBatch(purgePlan.operationId);
    expect(undoPurge.supported, isFalse);
    expect(undoPurge.revertedCount, 0);
  });

  test('SAF-12: SafeTrashService.purgeExpired never automatically purges '
      'recoverable personal files', () async {
    final docsDir = await Directory(
      '${tempRoot.path}/home/Documents',
    ).create(recursive: true);
    final personalFile = File('${docsDir.path}/tax_return.pdf')
      ..writeAsStringSync('important');
    final cacheFile = File('${tempRoot.path}/tmp_cache.log')
      ..writeAsStringSync('temp');

    final trashService = DefaultSafeTrashService(
      actionLogRepository: actionLogRepo,
      trashIndexRepository: trashIndexRepo,
      settingsService: DefaultSettingsService(SqliteSettingsRepository(db)),
      fileSystem: const LocalSafeTrashFileSystem(),
      safetyPolicy: safetyPolicy,
      holdingDirectoryPath: holdingDir.path,
    );

    final personalEntry = await trashService.moveToHolding(personalFile.path);
    final cacheEntry = await trashService.moveToHolding(cacheFile.path);

    // Purge far in the future so both are expired.
    final purgeResult = await trashService.purgeExpired(
      asOf: DateTime.now().toUtc().add(const Duration(days: 365)),
    );

    expect(purgeResult.purgedEntries.length, 1);
    expect(purgeResult.purgedEntries.first.id, cacheEntry.id);
    // Personal file remains intact in Recovery!
    final active = await trashService.listActive();
    expect(active.map((e) => e.id), contains(personalEntry.id));
    expect(await File(personalEntry.holdingPath).exists(), isTrue);
  });
}
