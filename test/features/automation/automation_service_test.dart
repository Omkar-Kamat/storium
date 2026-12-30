import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/auto_care/domain/auto_care_models.dart';
import 'package:storage_keeper/features/automation/data/headless_cli_parser.dart';
import 'package:storage_keeper/features/automation/data/headless_task_runner.dart';
import 'package:storage_keeper/features/automation/data/local_automation_service.dart';
import 'package:storage_keeper/features/automation/data/systemd_scheduler_service.dart';
import 'package:storage_keeper/features/automation/domain/automation_models.dart';
import 'package:storage_keeper/features/automation/domain/automation_scheduler_service.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_service.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

class _FakeCleanupService implements CleanupService {
  CleanupScanResult scanResult = CleanupScanResult(
    categories: const <CleanupCategory>[],
    scannedAt: DateTime.utc(2026, 12, 21),
  );
  List<CleanupCategory> lastCleanedCategories = const <CleanupCategory>[];
  bool? lastDryRun;

  @override
  Future<CleanupScanResult> scanCategories() async => scanResult;

  @override
  Future<CleanupExecutionResult> cleanSelected({
    required List<CleanupCategory> categories,
    required bool dryRun,
  }) async {
    lastCleanedCategories = categories;
    lastDryRun = dryRun;
    final items = categories.expand((c) => c.items).toList();
    final bytes = items.fold<int>(0, (sum, i) => sum + i.sizeBytes);
    return CleanupExecutionResult(
      isDryRun: dryRun,
      recoveredBytes: bytes,
      cleanedItemCount: items.length,
      movedEntries: const <TrashIndexEntry>[],
      failures: const <CleanupFailure>[],
      completedAt: DateTime.utc(2026, 12, 21),
    );
  }

  @override
  Future<CleanupUndoResult> undoCleanup(CleanupExecutionResult result) async {
    return const CleanupUndoResult(
      restoredCount: 0,
      restoredBytes: 0,
      failures: <CleanupFailure>[],
    );
  }
}

class _FakeSafeTrashService implements SafeTrashService {
  List<TrashIndexEntry> activeEntries = <TrashIndexEntry>[];
  int purgeCalls = 0;

  @override
  Future<String> get holdingDirectoryPath async => '/tmp/holding';

  @override
  Future<int> getRetentionDays() async => 30;

  @override
  Future<void> setRetentionDays(int days) async {}

  @override
  Future<int> getDevArtifactRetentionDays() async => 7;

  @override
  Future<void> setDevArtifactRetentionDays(int days) async {}

  @override
  Future<List<TrashIndexEntry>> listActive() async => activeEntries;

  @override
  Future<TrashBatchRestoreResult> restoreBatch(
    List<TrashIndexEntry> items, {
    RestoreConflictStrategy conflictStrategy =
        RestoreConflictStrategy.autoRename,
    RestoreDestinationPrompt? onDestinationTaken,
  }) =>
      throw UnimplementedError();

  @override
  Future<TrashPurgeResult> purgeSelected(
    List<TrashIndexEntry> items, {
    required bool userConfirmed,
  }) =>
      throw UnimplementedError();

  @override
  Future<TrashPurgeResult> emptyRecovery({required bool userConfirmed}) =>
      throw UnimplementedError();

  @override
  Future<RecoveryMigrationResult> migrateV1HoldingItems() async =>
      const RecoveryMigrationResult(
        migratedCount: 0,
        skippedCount: 0,
        failedCount: 0,
        migratedBytes: 0,
      );

  @override
  Future<RecoverySpaceSummary> getRecoveryStats({
    int potentialSavingsBytes = 0,
  }) async =>
      RecoverySpaceSummary(
        potentialSavingsBytes: potentialSavingsBytes,
        heldInRecoveryBytes: activeEntries.fold<int>(
          0,
          (sum, e) => sum + e.sizeBytes,
        ),
        actuallyRecoveredBytes: 0,
        activeItemCount: activeEntries.length,
      );

  @override
  Future<List<RecoveryHistoryItem>> getRecoveryHistory({
    String query = '',
    int limit = 200,
  }) async =>
      const <RecoveryHistoryItem>[];

  @override
  Future<int> getActuallyRecoveredBytes() async => 0;

  @override
  Future<TrashIndexEntry> moveToHolding(
    String filePath, {
    int? retentionDays,
    Object? entryPoint,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<TrashPurgeResult> purgeExpired({DateTime? asOf}) async {
    purgeCalls++;
    final cutoff = asOf ?? DateTime.now().toUtc();
    final expired =
        activeEntries.where((e) => !e.expiresAt.isAfter(cutoff)).toList();
    final freed = expired.fold<int>(0, (sum, e) => sum + e.sizeBytes);
    return TrashPurgeResult(
      purgedEntries: expired,
      failures: const <TrashPurgeFailure>[],
      freedBytes: freed,
    );
  }

  @override
  Future<TrashRestoreResult> restore(
    TrashIndexEntry item, {
    String? destinationPath,
    RestoreDestinationPrompt? onDestinationTaken,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<TrashUndoResult> undoLast({
    RestoreDestinationPrompt? onDestinationTaken,
  }) {
    throw UnimplementedError();
  }
}

class _FakeUpdateService implements UpdateService {
  UpdateCheckSnapshot snapshot = UpdateCheckSnapshot(
    updates: const <PendingUpdate>[],
    sourceStatuses: const <SourceCheckStatus>[],
    checkedAt: DateTime.utc(2026, 12, 21),
  );
  List<PendingUpdate> installedUpdates = const <PendingUpdate>[];

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async => snapshot;

  @override
  Future<DateTime?> getLastCheckedAt() async => snapshot.checkedAt;

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    installedUpdates = updates;
    return UpdateInstallResult(
      outcome: UpdateHistoryOutcome.success,
      targetedUpdates: updates,
      succeededIds: updates.map((u) => u.id).toList(),
      failedIds: const <String>[],
      logs: const <String>[],
      completedAt: DateTime.utc(2026, 12, 21),
    );
  }

  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async => snapshot;

  @override
  Future<List<UpdateHistoryEntry>> loadHistory() async =>
      const <UpdateHistoryEntry>[];

  @override
  Future<void> requestSystemRestart() async {}

  @override
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> options, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() async =>
      const <PostUpdateCleanupOption>[];
}

class _FakeSchedulerService implements AutomationSchedulerService {
  List<AutomationJobConfig> lastSynced = const <AutomationJobConfig>[];
  bool autoCareSynced = false;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<bool> isJobRegistered(AutomationTaskKind task) async =>
      lastSynced.any((j) => j.task == task && j.isEnabled);

  @override
  Future<void> syncJobs(List<AutomationJobConfig> jobs) async {
    lastSynced = jobs;
  }

  @override
  Future<void> syncAutoCare({
    required bool enabled,
    AutoCarePreferences? preferences,
  }) async {
    autoCareSynced = enabled;
  }

  @override
  Future<bool> isAutoCareRegistered() async => autoCareSynced;
}

void main() {
  group('HeadlessCliParser', () {
    test('returns non-headless when no CLI flags are passed', () {
      final opts = HeadlessCliParser.parse(const <String>[]);
      expect(opts.isHeadless, isFalse);
    });

    test('parses --task=safe-junk-cleanup and --dry-run', () {
      final opts = HeadlessCliParser.parse(const <String>[
        '--task=safe-junk-cleanup',
        '--dry-run',
      ]);
      expect(opts.isHeadless, isTrue);
      expect(opts.taskKind, AutomationTaskKind.safeJunkCleanup);
      expect(opts.dryRun, isTrue);
      expect(opts.errorMessage, isNull);
    });

    test('parses --task <name> with space separator', () {
      final opts = HeadlessCliParser.parse(const <String>[
        '--headless',
        '--task',
        'purge_expired_trash',
      ]);
      expect(opts.isHeadless, isTrue);
      expect(opts.taskKind, AutomationTaskKind.purgeExpiredTrash);
      expect(opts.dryRun, isFalse);
    });

    test('reports error for unknown task', () {
      final opts = HeadlessCliParser.parse(const <String>['--task=unknown']);
      expect(opts.isHeadless, isTrue);
      expect(opts.errorMessage, isNotNull);
    });
  });

  group('SystemdSchedulerService', () {
    test('writes service and timer units and invokes systemctl --user', () async {
      final tempDir = Directory.systemTemp.createTempSync('storium_systemd_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final invoked = <List<String>>[];
      final scheduler = SystemdSchedulerService(
        systemdUserDirectory: tempDir.path,
        executablePath: '/usr/local/bin/storage_keeper',
        commandRunner: (exe, args) async {
          invoked.add(<String>[exe, ...args]);
          return const SystemdCommandResult(exitCode: 0, stdout: '', stderr: '');
        },
      );

      await scheduler.syncJobs(const <AutomationJobConfig>[
        AutomationJobConfig(
          task: AutomationTaskKind.safeJunkCleanup,
          isEnabled: true,
          schedule: AutomationSchedule.whenIdle,
        ),
        AutomationJobConfig(
          task: AutomationTaskKind.purgeExpiredTrash,
          isEnabled: false,
          schedule: AutomationSchedule.weekly,
        ),
      ]);

      final serviceFile = File(
        '${tempDir.path}/storage-keeper-safe-junk-cleanup.service',
      );
      final timerFile = File(
        '${tempDir.path}/storage-keeper-safe-junk-cleanup.timer',
      );
      expect(serviceFile.existsSync(), isTrue);
      expect(timerFile.existsSync(), isTrue);
      expect(
        serviceFile.readAsStringSync(),
        contains('--headless --task=safe-junk-cleanup'),
      );
      expect(serviceFile.readAsStringSync(), contains('IOSchedulingClass=idle'));
      expect(timerFile.readAsStringSync(), contains('OnBootSec=10min'));
      expect(
        invoked.any((cmd) => cmd.contains('daemon-reload')),
        isTrue,
      );
      expect(
        invoked.any(
          (cmd) =>
              cmd.contains('enable') &&
              cmd.contains('storage-keeper-safe-junk-cleanup.timer'),
        ),
        isTrue,
      );
    });
  });

  group('LocalAutomationService', () {
    late AppDatabase db;
    late DefaultSettingsService settings;
    late _FakeCleanupService cleanup;
    late _FakeSafeTrashService safeTrash;
    late _FakeUpdateService updates;
    late _FakeSchedulerService scheduler;
    late LocalAutomationService service;

    setUp(() {
      db = AppDatabase.openInMemory();
      settings = DefaultSettingsService(SqliteSettingsRepository(db));
      cleanup = _FakeCleanupService();
      safeTrash = _FakeSafeTrashService();
      updates = _FakeUpdateService();
      scheduler = _FakeSchedulerService();
      service = LocalAutomationService(
        settingsService: settings,
        cleanupService: cleanup,
        safeTrashService: safeTrash,
        updateService: updates,
        schedulerService: scheduler,
        actionLogRepository: SqliteActionLogRepository(db),
        clock: () => DateTime.utc(2026, 12, 21, 12),
      );
    });

    tearDown(() => db.close());

    test('safeJunkCleanup skips admin categories and never-touch folders', () async {
      await service.addNeverTouchFolder('/home/user/.cache/protected');

      cleanup.scanResult = CleanupScanResult(
        scannedAt: DateTime.utc(2026, 12, 21),
        categories: const <CleanupCategory>[
          CleanupCategory(
            id: CleanupCategoryId.userCaches,
            title: 'User Caches',
            explanation: 'Safe cache',
            requiresAdmin: false,
            totalBytes: 300,
            items: <CleanupItem>[
              CleanupItem(
                path: '/home/user/.cache/app/temp.bin',
                name: 'temp.bin',
                sizeBytes: 100,
              ),
              CleanupItem(
                path: '/home/user/.cache/protected/keep.bin',
                name: 'keep.bin',
                sizeBytes: 200,
              ),
            ],
          ),
          CleanupCategory(
            id: CleanupCategoryId.oldLogs,
            title: 'Old Logs',
            explanation: 'Admin logs',
            requiresAdmin: true,
            totalBytes: 500,
            items: <CleanupItem>[
              CleanupItem(
                path: '/var/log/syslog.1',
                name: 'syslog.1',
                sizeBytes: 500,
              ),
            ],
          ),
        ],
      );

      final result = await service.runTask(AutomationTaskKind.safeJunkCleanup);
      expect(result.success, isTrue);
      expect(result.itemsAffected, 1);
      expect(result.bytesReclaimed, 100);
      expect(cleanup.lastCleanedCategories.length, 1);
      expect(
        cleanup.lastCleanedCategories.first.items.single.path,
        '/home/user/.cache/app/temp.bin',
      );
    });

    test('purgeExpiredTrash dryRun does not call purgeExpired', () async {
      safeTrash.activeEntries = <TrashIndexEntry>[
        TrashIndexEntry(
          id: 1,
          originalPath: '/home/user/.cache/a',
          holdingPath: '/tmp/holding/a',
          sizeBytes: 256,
          deletedAt: DateTime.utc(2026, 11, 2),
          expiresAt: DateTime.utc(2026, 12, 2),
          actionLogId: 1,
        ),
        TrashIndexEntry(
          id: 2,
          originalPath: '/home/user/.cache/b',
          holdingPath: '/tmp/holding/b',
          sizeBytes: 512,
          deletedAt: DateTime.utc(2026, 12, 20),
          expiresAt: DateTime.utc(2027, 1, 19),
          actionLogId: 2,
        ),
      ];

      final dry = await service.runTask(
        AutomationTaskKind.purgeExpiredTrash,
        dryRun: true,
      );
      expect(dry.dryRun, isTrue);
      expect(dry.itemsAffected, 1);
      expect(dry.bytesReclaimed, 256);
      expect(safeTrash.purgeCalls, 0);

      final live = await service.runTask(AutomationTaskKind.purgeExpiredTrash);
      expect(live.success, isFalse);
      expect(live.summary, contains('never purged automatically'));
      expect(safeTrash.purgeCalls, 0);
    });

    test('installUpdates only installs non-interactive Flatpak updates', () async {
      updates.snapshot = UpdateCheckSnapshot(
        checkedAt: DateTime.utc(2026, 12, 21),
        sourceStatuses: const <SourceCheckStatus>[],
        updates: const <PendingUpdate>[
          PendingUpdate(
            id: 'apt:openssl',
            name: 'openssl',
            packageName: 'openssl',
            source: UpdateSource.system,
            currentVersion: '1.0',
            newVersion: '1.1',
            isSecurity: true,
          ),
          PendingUpdate(
            id: 'flatpak:org.gimp.GIMP',
            name: 'GIMP',
            packageName: 'org.gimp.GIMP',
            source: UpdateSource.flatpak,
            currentVersion: '2.10',
            newVersion: '3.0',
          ),
        ],
      );

      final result = await service.runTask(AutomationTaskKind.installUpdates);
      expect(result.success, isTrue);
      expect(result.itemsAffected, 1);
      expect(updates.installedUpdates.single.source, UpdateSource.flatpak);
    });

    test('HeadlessTaskRunner executes task and returns exit code 0', () async {
      final out = <String>[];
      final runner = HeadlessTaskRunner(
        automationService: service,
        stdoutWrite: out.add,
      );
      final code = await runner.run(
        const HeadlessCliOptions(
          isHeadless: true,
          taskKind: AutomationTaskKind.updateChecks,
          dryRun: true,
        ),
      );
      expect(code, 0);
      expect(out.single, contains('check-updates'));
    });
  });
}
