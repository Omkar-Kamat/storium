import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/auth/admin_session_models.dart';
import 'package:storage_keeper/core/auth/admin_session_service.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/filing_preference_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/auto_care_settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/filing_preferences_repository.dart';
import 'package:storage_keeper/core/database/repositories/rules_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/scanner/filesystem_watcher.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_models.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_service.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/auto_care/data/auto_care_file_change_trigger.dart';
import 'package:storage_keeper/features/auto_care/data/linux_power_idle_state_provider.dart';
import 'package:storage_keeper/features/auto_care/data/local_auto_care_service.dart';
import 'package:storage_keeper/features/auto_care/domain/auto_care_models.dart';
import 'package:storage_keeper/features/auto_care/domain/auto_care_service.dart';
import 'package:storage_keeper/features/automation/data/local_sorting_rule_service.dart';
import 'package:storage_keeper/features/automation/data/systemd_scheduler_service.dart';
import 'package:storage_keeper/features/automation/domain/sorting_rule_models.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_service.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_models.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_service.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

class _ConfigurablePowerIdleProvider implements PowerIdleStateProvider {
  _ConfigurablePowerIdleProvider({required this.state});

  AutoCareSystemState state;

  @override
  Future<AutoCareSystemState> readSystemState() async => state;
}

class _FakeCleanupService extends Fake implements CleanupService {
  _FakeCleanupService(this.categories);
  final List<CleanupCategory> categories;

  @override
  Future<CleanupScanResult> scanCategories() async => CleanupScanResult(
        categories: categories,
        scannedAt: DateTime.utc(2026, 12, 30),
      );
}

class _ThrowingUpdateService extends Fake implements UpdateService {
  bool shouldThrow = true;

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async {
    if (shouldThrow) {
      throw StateError('network unreachable');
    }
    return UpdateCheckSnapshot(
      checkedAt: DateTime.utc(2026, 12, 30),
      sourceStatuses: const <SourceCheckStatus>[],
      updates: const <PendingUpdate>[
        PendingUpdate(
          id: 'apt:openssl',
          packageName: 'openssl',
          name: 'openssl',
          currentVersion: '3.0.1',
          newVersion: '3.0.2',
          source: UpdateSource.system,
          isSecurity: true,
        ),
      ],
    );
  }

  int installCalls = 0;

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    installCalls++;
    return UpdateInstallResult(
      outcome: UpdateHistoryOutcome.success,
      targetedUpdates: updates,
      succeededIds: updates.map((u) => u.id).toList(growable: false),
      failedIds: const <String>[],
      logs: const <String>[],
      completedAt: DateTime.utc(2026, 12, 30),
    );
  }
}

class _FakeFileInboxService extends Fake implements FileInboxService {
  _FakeFileInboxService(this.items);
  final List<FileInboxItem> items;

  @override
  Future<FileInboxSnapshot> scanInbox() async {
    return FileInboxSnapshot(
      items: items,
      keptCount: 0,
      watchedFolders: const <String>[],
      scannedAt: DateTime.utc(2026, 12, 30),
    );
  }
}

class _FakeAdminSessionService extends Fake implements AdminSessionService {
  _FakeAdminSessionService(this._status);
  final AdminSessionStatus _status;

  @override
  AdminSessionStatus get currentStatus => _status;
}

class _FakeWatcher implements FilesystemWatcher {
  final StreamController<void> _controller = StreamController<void>.broadcast();
  WatcherEventBatch pending = WatcherEventBatch.empty;

  @override
  Stream<void> get changes => _controller.stream;

  @override
  WatcherEventBatch drainEvents() {
    final batch = pending;
    pending = WatcherEventBatch.empty;
    return batch;
  }

  void emit(WatcherEventBatch batch) {
    pending = batch;
    _controller.add(null);
  }

  @override
  bool get isWatching => true;

  @override
  void markNeedsReconciliation(String reason) {}

  @override
  bool get needsReconciliation => false;

  @override
  String? get reconciliationReason => null;

  @override
  Future<WatcherStartResult> startWatching(
    String rootPath, {
    List<String> protectedPaths = const <String>[],
    String? homeDirectoryPath,
    bool crossMountBoundaries = false,
  }) async =>
      const WatcherStartResult(
        attachedDirectories: 1,
        budgetExceeded: false,
        rootMissing: false,
      );

  @override
  Future<void> stop() async {
    await _controller.close();
  }

  @override
  int get watchedDirectoryCount => 1;

  @override
  String? get watchedRootPath => '/tmp';
}

void main() {
  group('Unified Auto Care Engine (AUT-01..AUT-10, CON-04)', () {
    late AppDatabase db;
    late SqliteAutoCareSettingsRepository autoCareRepo;
    late DefaultSettingsService settingsService;
    late SqliteActionLogRepository actionLogRepo;
    late Directory tempDir;

    setUp(() {
      db = AppDatabase.openInMemory();
      autoCareRepo = SqliteAutoCareSettingsRepository(db);
      settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
      actionLogRepo = SqliteActionLogRepository(db);
      tempDir = Directory.systemTemp.createTempSync('storium_unified_ac_');
    });

    tearDown(() {
      db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
      'AUT-01 / CON-04: SystemdSchedulerService unifies Auto Care timer and removes duplicate legacy units',
      () async {
        final systemdDir = Directory('${tempDir.path}/systemd')..createSync();
        File('${systemdDir.path}/storage-keeper-auto-care.timer')
            .writeAsStringSync('legacy');
        File('${systemdDir.path}/storage-keeper-auto-care.service')
            .writeAsStringSync('legacy');
        File('${systemdDir.path}/storage-keeper-safe-junk-cleanup.timer')
            .writeAsStringSync('legacy');
        File('${systemdDir.path}/storage-keeper-safe-junk-cleanup.service')
            .writeAsStringSync('legacy');
        File('${systemdDir.path}/storage-keeper-purge-expired-trash.timer')
            .writeAsStringSync('legacy');

        final scheduler = SystemdSchedulerService(
          systemdUserDirectory: systemdDir.path,
          executablePath: '/usr/bin/storium',
          commandRunner: (exe, args) async => const SystemdCommandResult(
            exitCode: 0,
            stdout: '',
            stderr: '',
          ),
        );

        await scheduler.syncAutoCare(
          enabled: true,
          preferences: const AutoCarePreferences(
            maintenanceWindowEnabled: true,
            maintenanceWindowStartHour: 3,
          ),
        );

        expect(
          File('${systemdDir.path}/storium-auto-care.service')
              .existsSync(),
          isTrue,
        );
        final timerText = File(
          '${systemdDir.path}/storium-auto-care.timer',
        ).readAsStringSync();
        expect(timerText, contains('OnCalendar=*-*-* 03:00:00'));
        expect(
          File('${systemdDir.path}/storage-keeper-auto-care.timer')
              .existsSync(),
          isFalse,
        );
        expect(
          File('${systemdDir.path}/storage-keeper-safe-junk-cleanup.timer')
              .existsSync(),
          isFalse,
        );
        expect(
          File('${systemdDir.path}/storage-keeper-purge-expired-trash.timer')
              .existsSync(),
          isFalse,
        );
      },
    );

    test(
      'AUT-02: LinuxPowerIdleStateProvider reads /proc/loadavg and skips heavy work under high load',
      () async {
        final loadFile = File('${tempDir.path}/loadavg')
          ..writeAsStringSync('4.50 3.20 2.10 1/200 1234\n');
        final provider = LinuxPowerIdleStateProvider(
          powerSupplyPath: '${tempDir.path}/missing_power',
          loadAvgPath: loadFile.path,
          cpuCountOverride: 4,
        );
        final sysState = await provider.readSystemState();
        expect(sysState.loadAverage1m, closeTo(4.5, 0.01));
        expect(sysState.loadRatio, closeTo(1.125, 0.01));

        final service = LocalAutoCareService(
          autoCareSettingsRepository: autoCareRepo,
          settingsService: settingsService,
          actionLogRepository: actionLogRepo,
          powerIdleStateProvider: _ConfigurablePowerIdleProvider(
            state: sysState,
          ),
          cleanupService: _FakeCleanupService(const <CleanupCategory>[]),
          safeTrashService: DefaultSafeTrashService(
            trashIndexRepository: SqliteTrashIndexRepository(db),
            actionLogRepository: actionLogRepo,
            settingsService: settingsService,
          ),
        );
        await service.setMasterEnabled(enabled: true);
        await service.setSwitchEnabled(
          AutoCareSwitchKind.cleanTempFiles,
          enabled: true,
        );

        final res = await service.runAutoCare();
        expect(res.skippedHighLoad, contains(AutoCareSwitchKind.cleanTempFiles));
      },
    );

    test(
      'AUT-07: respects maintenance window and temporary pause',
      () async {
        var now = DateTime(2026, 12, 30, 14).toUtc();
        final service = LocalAutoCareService(
          autoCareSettingsRepository: autoCareRepo,
          settingsService: settingsService,
          actionLogRepository: actionLogRepo,
          powerIdleStateProvider: _ConfigurablePowerIdleProvider(
            state: const AutoCareSystemState(),
          ),
          clock: () => now,
        );

        await service.setMasterEnabled(enabled: true);
        await service.updatePreferences(
          const AutoCarePreferences(
            maintenanceWindowEnabled: true,
          ),
        );

        final outsideWindow = await service.runAutoCare(ignoreIdle: false);
        expect(outsideWindow.deferredMaintenanceWindow, isTrue);

        await service.pauseAutoCare(const Duration(hours: 2));
        final paused = await service.runAutoCare();
        expect(paused.deferredPaused, isTrue);

        await service.resumeAutoCare();
        now = DateTime(2026, 12, 31, 3);
        final resumed = await service.runAutoCare(ignoreIdle: false);
        expect(resumed.deferredPaused, isFalse);
        expect(resumed.deferredMaintenanceWindow, isFalse);
      },
    );

    test(
      'AUT-03: AutoCareFileChangeTrigger ignores internal paths and triggers index + recommendations on relevant changes',
      () async {
        final watcher = _FakeWatcher();
        var indexCalls = 0;
        var recCalls = 0;
        final trigger = AutoCareFileChangeTrigger(
          watcher: watcher,
          onRefreshIndex: (dirs, needsRecon) async {
            indexCalls++;
          },
          onRefreshRecommendations: () async {
            recCalls++;
          },
          debounceDuration: const Duration(milliseconds: 10),
          minCooldown: Duration.zero,
        );

        watcher.emit(
          const WatcherEventBatch(
            dirtyDirectories: <String>{'/home/user/.local/share/storage_keeper'},
            dirtyPaths: <String>{
              '/home/user/.local/share/storage_keeper/storage_keeper.db-wal',
              '/home/user/repo/.git/index',
            },
            moveHints: <WatcherMoveHint>[],
            needsReconciliation: false,
          ),
        );
        final ignored = await trigger.processPendingChanges();
        expect(ignored, isFalse);
        expect(indexCalls, 0);
        expect(recCalls, 0);

        watcher.emit(
          const WatcherEventBatch(
            dirtyDirectories: <String>{'/home/user/Downloads'},
            dirtyPaths: <String>{'/home/user/Downloads/invoice.pdf'},
            moveHints: <WatcherMoveHint>[],
            needsReconciliation: false,
          ),
        );
        final triggered = await trigger.processPendingChanges();
        expect(triggered, isTrue);
        expect(indexCalls, 1);
        expect(recCalls, 1);
        await trigger.dispose();
        await watcher.stop();
      },
    );

    test(
      'AUT-04 / AUT-06: conservative defaults, cleanup limits, and exponential failure backoff',
      () async {
        var now = DateTime.utc(2026, 12, 30, 10);
        final cacheDir = Directory('${tempDir.path}/.cache')..createSync();
        final f1 = File('${cacheDir.path}/a.bin')
          ..writeAsBytesSync(List<int>.filled(60, 1));
        final f2 = File('${cacheDir.path}/b.bin')
          ..writeAsBytesSync(List<int>.filled(60, 2));
        final updates = _ThrowingUpdateService();

        final safeTrash = DefaultSafeTrashService(
          trashIndexRepository: SqliteTrashIndexRepository(db),
          actionLogRepository: actionLogRepo,
          settingsService: settingsService,
          holdingDirectoryPath: '${tempDir.path}/holding',
        );

        final service = LocalAutoCareService(
          autoCareSettingsRepository: autoCareRepo,
          settingsService: settingsService,
          actionLogRepository: actionLogRepo,
          powerIdleStateProvider: _ConfigurablePowerIdleProvider(
            state: const AutoCareSystemState(),
          ),
          cleanupService: _FakeCleanupService(<CleanupCategory>[
            CleanupCategory(
              id: CleanupCategoryId.userCaches,
              title: 'User Caches',
              explanation: 'Safe cache',
              requiresAdmin: false,
              totalBytes: 120,
              items: <CleanupItem>[
                CleanupItem(path: f1.path, name: 'a.bin', sizeBytes: 60),
                CleanupItem(path: f2.path, name: 'b.bin', sizeBytes: 60),
              ],
            ),
          ]),
          safeTrashService: safeTrash,
          updateService: updates,
          clock: () => now,
        );

        final initial = await service.loadConfig();
        expect(initial.isEnabled, isFalse);
        expect(initial.isSwitchEnabled(AutoCareSwitchKind.cleanTempFiles), isFalse);
        expect(
          initial.isSwitchEnabled(AutoCareSwitchKind.installSecurityUpdates),
          isFalse,
        );

        await service.setMasterEnabled(enabled: true);
        await service.setSwitchEnabled(
          AutoCareSwitchKind.cleanTempFiles,
          enabled: true,
        );
        await service.updatePreferences(
          const AutoCarePreferences(
            maxCleanupItemsPerRun: 1,
            maxCleanupBytesPerRun: 100,
            minIntervalMinutes: 0,
          ),
        );

        final first = await service.runAutoCare(ignoreIdle: false);
        expect(first.bytesMovedToRecovery, 60);
        expect(first.failedTasks, contains(AutoCareSwitchKind.checkForUpdates));

        now = now.add(const Duration(minutes: 5));
        final second = await service.runAutoCare(ignoreIdle: false);
        expect(
          second.skippedInBackoff,
          contains(AutoCareSwitchKind.checkForUpdates),
        );

        updates.shouldThrow = false;
        now = now.add(const Duration(minutes: 20));
        final third = await service.runAutoCare(ignoreIdle: false);
        expect(third.ranTasks, contains(AutoCareSwitchKind.checkForUpdates));
        final configAfter = await service.loadConfig();
        expect(
          configAfter.failureStates[AutoCareSwitchKind.checkForUpdates],
          isNull,
        );
      },
    );

    test(
      'AUT-05 / AUT-08 / AUT-09: reuses rules & learned preferences, queues personal-file approvals, and logs to Activity',
      () async {
        final inboxDir = Directory('${tempDir.path}/Downloads')..createSync();
        final destDir = Directory('${tempDir.path}/Finance')..createSync();
        final receipt = File('${inboxDir.path}/receipt_2026.pdf')
          ..writeAsStringSync('pdf');

        final rulesRepo = SqliteRulesRepository(db);
        final safeTrash = DefaultSafeTrashService(
          trashIndexRepository: SqliteTrashIndexRepository(db),
          actionLogRepository: actionLogRepo,
          settingsService: settingsService,
          holdingDirectoryPath: '${tempDir.path}/holding',
        );
        final fileMover = SafeFileMover(
          actionLogRepository: actionLogRepo,
          settingsService: settingsService,
          trashIndexRepository: SqliteTrashIndexRepository(db),
        );
        final sortingRules = LocalSortingRuleService(
          rulesRepository: rulesRepo,
          actionLogRepository: actionLogRepo,
          safeTrashService: safeTrash,
          settingsService: settingsService,
          fileMover: fileMover,
        );
        await sortingRules.saveRule(
          SortingRule(
            name: 'Receipts to Finance',
            conditionField: RuleConditionField.nameContains,
            pattern: 'receipt',
            actionType: RuleActionType.moveToFolder,
            destination: destDir.path,
            createdAt: DateTime.utc(2026, 12),
            updatedAt: DateTime.utc(2026, 12),
          ),
        );

        final prefsRepo = SqliteFilingPreferencesRepository(db);
        await prefsRepo.recordUsage(
          FilingPreferenceEntry(
            patternType: FilingPatternType.extension.storageValue,
            pattern: '.txt',
            destinationPath: '${tempDir.path}/Notes',
            lastUsedAt: DateTime.utc(2026, 12),
            createdAt: DateTime.utc(2026, 12),
          ),
        );
        final learnedPrefs = LocalLearnedFilingPreferencesService(
          preferencesRepository: prefsRepo,
          settingsService: settingsService,
        );

        final service = LocalAutoCareService(
          autoCareSettingsRepository: autoCareRepo,
          settingsService: settingsService,
          actionLogRepository: actionLogRepo,
          powerIdleStateProvider: _ConfigurablePowerIdleProvider(
            state: const AutoCareSystemState(),
          ),
          fileInboxService: _FakeFileInboxService(<FileInboxItem>[
            FileInboxItem(
              path: receipt.path,
              name: 'receipt_2026.pdf',
              extension: '.pdf',
              kind: FileInboxKind.document,
              folder: inboxDir.path,
              sourceFolderLabel: 'Downloads',
              sizeBytes: 3,
              modifiedAt: DateTime.utc(2026, 12, 30),
              detectedAt: DateTime.utc(2026, 12, 30),
            ),
          ]),
          sortingRuleService: sortingRules,
          learnedFilingPreferencesService: learnedPrefs,
          safeFileMover: fileMover,
        );

        await service.setMasterEnabled(enabled: true);
        final runResult = await service.runAutoCare();

        expect(receipt.existsSync(), isTrue);
        expect(runResult.queuedApprovalsCount, 1);

        final config = await service.loadConfig();
        expect(config.pendingApprovals, hasLength(1));
        expect(
          config.pendingApprovals.first.suggestedDestination,
          destDir.path,
        );

        final history = await service.loadHistory();
        expect(history, isNotEmpty);

        await service.approvePendingChange(config.pendingApprovals.first.id);
        expect(receipt.existsSync(), isFalse);
        expect(File('${destDir.path}/receipt_2026.pdf').existsSync(), isTrue);
      },
    );

    test(
      'AUT-10: never uses expired or background administrator authorisation',
      () async {
        final now = DateTime.utc(2026, 12, 30, 12);
        final updates = _ThrowingUpdateService()..shouldThrow = false;
        final expiredSession = _FakeAdminSessionService(
          AdminSessionStatus(
            state: AdminSessionState.active,
            expiresAt: now.subtract(const Duration(minutes: 1)),
          ),
        );

        final service = LocalAutoCareService(
          autoCareSettingsRepository: autoCareRepo,
          settingsService: settingsService,
          actionLogRepository: actionLogRepo,
          powerIdleStateProvider: _ConfigurablePowerIdleProvider(
            state: const AutoCareSystemState(),
          ),
          updateService: updates,
          adminSessionService: expiredSession,
          clock: () => now,
        );

        await service.setMasterEnabled(enabled: true);
        await service.setSwitchEnabled(
          AutoCareSwitchKind.installSecurityUpdates,
          enabled: true,
        );

        final result = await service.runAutoCare();
        expect(result.skippedExpiredAdminAuth, isTrue);
        expect(updates.installCalls, 0);
      },
    );
  });
}
