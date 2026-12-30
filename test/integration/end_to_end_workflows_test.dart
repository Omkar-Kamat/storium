import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/auth/auth.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/operations/operations.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/scanner/persistent_scan_service.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/bulk_rename/data/local_bulk_rename_service.dart';
import 'package:storage_keeper/features/bulk_rename/domain/bulk_rename_models.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';

class _E2ePrivilegedAdapter implements PrivilegedMaintenanceAdapter {
  _E2ePrivilegedAdapter({required this.clock});

  final DateTime Function() clock;
  final StreamController<({String sessionId, String reason})> _revoked =
      StreamController<({String sessionId, String reason})>.broadcast();

  int openCount = 0;
  int lockCount = 0;
  String? activeSessionId;
  Set<PrivilegedOperationId> allowedOps = <PrivilegedOperationId>{};
  final List<PrivilegedOperationRequest> executed =
      <PrivilegedOperationRequest>[];

  @override
  Stream<({String sessionId, String reason})> get sessionRevokedEvents =>
      _revoked.stream;

  @override
  Future<bool> isHelperAvailable() async => true;

  @override
  Future<({String sessionId, DateTime expiresAt})> openSession({
    required AdminAuthMode mode,
    required int inactivityTimeoutMinutes,
    required List<PrivilegedOperationId> allowedOperations,
    required String planDigest,
    required bool lockOnScreenLock,
  }) async {
    openCount++;
    activeSessionId = 'e2e-session-$openCount';
    allowedOps = allowedOperations.toSet();
    return (
      sessionId: activeSessionId!,
      expiresAt: clock().add(Duration(minutes: inactivityTimeoutMinutes)),
    );
  }

  @override
  Future<PrivilegedExecutionResult> executeOperation({
    required String sessionId,
    required PrivilegedOperationRequest request,
    void Function(String line)? onLogLine,
  }) async {
    if (sessionId != activeSessionId) {
      throw const PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.sessionExpired,
        message: 'Session expired.',
      );
    }
    if (!allowedOps.contains(request.operationId)) {
      throw const PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.accessDenied,
        message: 'Out of scope.',
      );
    }
    executed.add(request);
    onLogLine?.call('Executed ${request.operationId.name}');
    return PrivilegedExecutionResult(
      exitCode: 0,
      stdout: 'ok: ${request.label}',
    );
  }

  @override
  Future<bool> lockSession(String sessionId) async {
    lockCount++;
    if (activeSessionId == sessionId) {
      activeSessionId = null;
      return true;
    }
    return false;
  }

  @override
  Future<void> dispose() async {
    await _revoked.close();
  }
}

class _NoopCommandRunner implements UpdateCommandRunner {
  @override
  Future<CommandOutput> run(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(minutes: 2),
  }) async =>
      const CommandOutput(exitCode: 0, stdout: '', stderr: '');

  @override
  Future<CommandOutput> runStreaming(
    String executable,
    List<String> arguments, {
    void Function(String line)? onLine,
    Duration timeout = const Duration(minutes: 10),
  }) async =>
      const CommandOutput(exitCode: 0, stdout: '', stderr: '');
}

void main() {
  late Directory tempRoot;
  late Directory workspaceDir;
  late Directory organisedDir;
  late Directory holdingDir;
  late AppDatabase db;
  late DefaultSettingsService settingsService;
  late SqliteUnifiedIndexRepository indexRepo;
  late SqliteActionLogRepository actionLogRepo;
  late SqliteTrashIndexRepository trashIndexRepo;
  late SqliteOperationJournalRepository journalRepo;
  late DefaultSafetyPolicy safetyPolicy;
  late DefaultOperationPipeline pipeline;
  late DefaultOperationScheduler scheduler;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('storium_e2e_');
    workspaceDir = await Directory('${tempRoot.path}/workspace').create();
    organisedDir = await Directory('${tempRoot.path}/organised').create();
    holdingDir = await Directory('${tempRoot.path}/holding').create();

    db = AppDatabase.openInMemory();
    settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    indexRepo = SqliteUnifiedIndexRepository(db);
    actionLogRepo = SqliteActionLogRepository(db);
    trashIndexRepo = SqliteTrashIndexRepository(db);
    journalRepo = SqliteOperationJournalRepository(db);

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
        indexRepository: indexRepo,
      ),
    );
    scheduler = DefaultOperationScheduler(pipeline: pipeline);
  });

  tearDown(() async {
    await scheduler.dispose();
    db.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  group('End-to-end workflows', () {
    test('scan -> review -> bulk rename & organise -> undo restores disk and index',
        () async {
      final img1 = File('${workspaceDir.path}/IMG 001.jpg')
        ..writeAsStringSync('photo-1');
      final img2 = File('${workspaceDir.path}/IMG 002.jpg')
        ..writeAsStringSync('photo-2');
      final doc1 = File('${workspaceDir.path}/notes.txt')
        ..writeAsStringSync('meeting-notes');

      // 1. Scan workspace into Unified Index.
      final scanService = DefaultPersistentScanService(database: db);
      final scanHandle = await scanService.startScan(
        PersistentScanRequest(
          rootPath: workspaceDir.path,
          mountPath: workspaceDir.path,
          filesystemType: 'ext4',
          homeDirectoryPath: '${tempRoot.path}/home',
        ),
      );
      final scanResult = await scanHandle.result;
      expect(scanResult.status, ScanSessionStatus.completed);
      expect(scanResult.filesDiscovered, 3);
      expect(await indexRepo.getByPath(img1.path), isNotNull);

      // 2. Review & Bulk Rename via LocalBulkRenameService + OperationPipeline.
      final renameService = LocalBulkRenameService(
        operationPipeline: pipeline,
        safetyPolicy: safetyPolicy,
        operationScheduler: scheduler,
        indexRepository: indexRepo,
      );
      final loaded = await renameService.loadItems(
        <String>[img1.path, img2.path],
      );
      const renameConfig = BulkRenameRuleConfig(
        findText: 'IMG ',
        replaceText: 'Holiday_',
      );
      final preview = await renameService.preview(loaded, renameConfig);
      expect(preview.canApply, isTrue);
      expect(preview.changedCount, 2);

      final renameExec = await renameService.apply(
        items: loaded,
        config: renameConfig,
        approval: const OperationApproval(userApproved: true),
      );
      expect(renameExec.succeeded, isTrue);
      expect(renameExec.renamedCount, 2);

      final renamed1 = File('${workspaceDir.path}/Holiday_001.jpg');
      final renamed2 = File('${workspaceDir.path}/Holiday_002.jpg');
      expect(await renamed1.readAsString(), 'photo-1');
      expect(await renamed2.readAsString(), 'photo-2');
      expect(await img1.exists(), isFalse);
      expect(await indexRepo.getByPath(renamed1.path), isNotNull);
      expect(await indexRepo.getByPath(img1.path), isNull);

      // 3. Organise (move) doc into organised folder through OperationScheduler.
      final movePlan = await pipeline.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(
              sourcePath: doc1.path,
              destinationPath: '${organisedDir.path}/notes.txt',
            ),
          ],
        ),
      );
      final moveHandle = scheduler.submitPlan(
        movePlan,
        approval: const OperationApproval(userApproved: true),
      );
      final moveOutcome = await moveHandle.result;
      expect(moveOutcome.status, OperationJournalStatus.completed);
      expect(await File('${organisedDir.path}/notes.txt').exists(), isTrue);
      expect(await doc1.exists(), isFalse);

      // 4. Undo both operations in reverse order.
      final undoMove = await pipeline.undoBatch(movePlan.operationId);
      expect(undoMove.fullyReverted, isTrue);
      expect(await doc1.readAsString(), 'meeting-notes');

      final undoRename = await renameService.undoBatch(renameExec.operationId!);
      expect(undoRename.fullyReverted, isTrue);
      expect(await img1.readAsString(), 'photo-1');
      expect(await img2.readAsString(), 'photo-2');
      expect(await indexRepo.getByPath(img1.path), isNotNull);
      expect(await indexRepo.getByPath(renamed1.path), isNull);
    });

    test('cleanup -> Recovery -> restore one item & purge remaining item',
        () async {
      final junkA = File('${workspaceDir.path}/cache_a.tmp')
        ..writeAsStringSync('tmp-a');
      final junkB = File('${workspaceDir.path}/cache_b.tmp')
        ..writeAsStringSync('tmp-b');

      // Scan first.
      final scanService = DefaultPersistentScanService(database: db);
      final handle = await scanService.startScan(
        PersistentScanRequest(
          rootPath: workspaceDir.path,
          mountPath: workspaceDir.path,
          filesystemType: 'ext4',
          homeDirectoryPath: '${tempRoot.path}/home',
        ),
      );
      await handle.result;

      // Move to Recovery via central OperationPipeline (trash).
      final trashPlan = await pipeline.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.trash,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(sourcePath: junkA.path),
            OperationRequestItem(sourcePath: junkB.path),
          ],
        ),
      );
      final trashRes = await pipeline.executePlan(
        trashPlan,
        approval: const OperationApproval(userApproved: true),
      );
      expect(trashRes.status, OperationJournalStatus.completed);
      expect(await junkA.exists(), isFalse);
      expect(await junkB.exists(), isFalse);

      // Recovery holds both items; no space claimed freed until purge (SAF-01).
      final safeTrash = DefaultSafeTrashService(
        holdingDirectoryPath: holdingDir.path,
        trashIndexRepository: trashIndexRepo,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
      );
      final activeBeforeRestore = await safeTrash.listActive();
      expect(activeBeforeRestore, hasLength(2));

      // Restore junkA via SafeTrashService.
      final entryA = activeBeforeRestore.firstWhere(
        (e) => e.originalPath == junkA.path,
      );
      final restoreRes = await safeTrash.restore(entryA);
      expect(restoreRes.status, RestoreStatus.restored);
      expect(await junkA.readAsString(), 'tmp-a');

      // Purge junkB permanently via OperationPipeline.
      final entryB = activeBeforeRestore.firstWhere(
        (e) => e.originalPath == junkB.path,
      );
      final purgePlan = await pipeline.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.purge,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(
              sourcePath: entryB.holdingPath,
              trashIndexId: entryB.id,
              extraUndoData: <String, Object?>{'sizeBytes': entryB.sizeBytes},
            ),
          ],
        ),
      );
      final purgeRes = await pipeline.executePlan(
        purgePlan,
        approval: const OperationApproval(userApproved: true),
      );
      expect(purgeRes.status, OperationJournalStatus.completed);
      expect(await File(entryB.holdingPath).exists(), isFalse);
      expect(await safeTrash.listActive(), isEmpty);
    });

    test('maintenance: single admin auth for batch, session reuse, and lock revocation',
        () async {
      final now = DateTime.utc(2026, 12, 30, 12);
      final adapter = _E2ePrivilegedAdapter(clock: () => now);
      final adminService = DefaultAdminSessionService(
        settingsService: settingsService,
        adapter: adapter,
        commandRunner: _NoopCommandRunner(),
        clock: () => now,
      );
      addTearDown(adminService.dispose);

      const reqRefresh = PrivilegedOperationRequest(
        operationId: PrivilegedOperationId.aptRefresh,
        label: 'Refresh package lists',
      );
      const reqUpgrade = PrivilegedOperationRequest(
        operationId: PrivilegedOperationId.aptUpgrade,
        label: 'Install system updates',
      );
      final plan = MaintenancePlan(
        summary: 'System updates batch',
        requests: const <PrivilegedOperationRequest>[reqRefresh, reqUpgrade],
      );

      final res1 = await adminService.executePlanStep(
        plan: plan,
        request: reqRefresh,
      );
      final res2 = await adminService.executePlanStep(
        plan: plan,
        request: reqUpgrade,
      );
      expect(res1.exitCode, 0);
      expect(res2.exitCode, 0);
      // One native authorisation prompt for the entire batch (AUTH-01, AUTH-03).
      expect(adapter.openCount, 1);

      // Manual lock revokes session; next privileged operation requires fresh auth.
      await adminService.lockNow();
      expect(adapter.lockCount, 1);
      await adminService.executePlanStep(
        plan: plan,
        request: reqRefresh,
      );
      expect(adapter.openCount, 2);
    });
  });
}
