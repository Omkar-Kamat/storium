import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/auto_care/data/local_auto_care_service.dart';
import 'package:storage_keeper/features/auto_care/domain/auto_care_models.dart';
import 'package:storage_keeper/features/auto_care/domain/auto_care_service.dart';
import 'package:storage_keeper/features/automation/data/headless_cli_parser.dart';
import 'package:storage_keeper/features/automation/domain/automation_models.dart';
import 'package:storage_keeper/features/automation/domain/automation_scheduler_service.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_service.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_models.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_service.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_models.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_service.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

class _FakePowerIdleProvider implements PowerIdleStateProvider {
  _FakePowerIdleProvider({this.onBattery = false});

  bool onBattery;

  @override
  Future<AutoCareSystemState> readSystemState() async =>
      AutoCareSystemState(onBattery: onBattery);
}

class _FakeNotificationService extends Fake
    implements DesktopNotificationService {
  final List<(NotificationType, String, String)> sent = [];

  @override
  Future<bool> notify({
    required NotificationType type,
    required String title,
    required String body,
    Duration? cooldown,
    bool ignoreCooldown = false,
  }) async {
    sent.add((type, title, body));
    return true;
  }
}

class _FakeSchedulerService extends Fake implements AutomationSchedulerService {
  List<AutomationJobConfig>? lastSyncedJobs;

  @override
  Future<void> syncJobs(List<AutomationJobConfig> jobs) async {
    lastSyncedJobs = jobs;
  }
}

class _FakeCleanupService extends Fake implements CleanupService {
  _FakeCleanupService(this.categories);

  final List<CleanupCategory> categories;

  @override
  Future<CleanupScanResult> scanCategories() async => CleanupScanResult(
        categories: categories,
        scannedAt: DateTime.utc(2026, 12, 22),
      );
}

class _FakeSafeTrashService extends Fake implements SafeTrashService {
  final List<String> movedPaths = [];

  @override
  Future<TrashIndexEntry> moveToHolding(
    String filePath, {
    int? retentionDays,
    Object? entryPoint,
  }) async {
    movedPaths.add(filePath);
    return TrashIndexEntry(
      id: movedPaths.length,
      originalPath: filePath,
      holdingPath: '/tmp/holding/${movedPaths.length}',
      sizeBytes: 100,
      deletedAt: DateTime.utc(2026, 12, 22),
      expiresAt: DateTime.utc(2027, 1, 21),
    );
  }
}

class _FakeSmartCleanupService extends Fake implements SmartCleanupService {
  _FakeSmartCleanupService(this.items);

  final List<SmartCleanupItem> items;
  int scanCalls = 0;

  @override
  Future<SmartCleanupScanResult> scan({
    String? rootPath,
    int largeFileThresholdBytes = 0,
    int oldFileThresholdDays = 0,
    bool includeDuplicates = true,
  }) async {
    scanCalls++;
    return SmartCleanupScanResult(
      items: items,
      scannedAt: DateTime.utc(2026, 12, 22),
      rootPath: rootPath ?? '/home/user',
    );
  }
}

class _FakeUpdateService extends Fake implements UpdateService {
  _FakeUpdateService({
    this.updates = const [],
  });

  final List<PendingUpdate> updates;
  int checkCalls = 0;

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async {
    checkCalls++;
    return UpdateCheckSnapshot(
      updates: updates,
      sourceStatuses: const [],
      checkedAt: DateTime.utc(2026, 12, 22),
    );
  }

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    return UpdateInstallResult(
      outcome: UpdateHistoryOutcome.success,
      targetedUpdates: updates,
      succeededIds: updates.map((u) => u.id).toList(),
      failedIds: const [],
      logs: const [],
      completedAt: DateTime.utc(2026, 12, 22),
    );
  }
}

class _FakeFileInboxService extends Fake implements FileInboxService {
  _FakeFileInboxService(this.items);

  final List<FileInboxItem> items;
  int scanCalls = 0;

  @override
  Future<FileInboxSnapshot> scanInbox() async {
    scanCalls++;
    return FileInboxSnapshot(
      items: items,
      watchedFolders: const ['/home/user/Downloads'],
      keptCount: 0,
      scannedAt: DateTime.utc(2026, 12, 22),
    );
  }
}

void main() {
  late AppDatabase db;
  late SqliteAutoCareSettingsRepository autoCareRepo;
  late DefaultSettingsService settingsService;
  late SqliteActionLogRepository actionLogRepo;
  late SqliteProtectedLocationsRepository protectedRepo;

  setUp(() async {
    db = AppDatabase.openInMemory();
    autoCareRepo = SqliteAutoCareSettingsRepository(db);
    settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    actionLogRepo = SqliteActionLogRepository(db);
    protectedRepo = SqliteProtectedLocationsRepository(db);
  });

  tearDown(() {
    db.close();
  });

  test('loadConfig initializes sensible defaults with master switch off',
      () async {
    final service = LocalAutoCareService(
      autoCareSettingsRepository: autoCareRepo,
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
    );

    final config = await service.loadConfig();

    expect(config.isEnabled, isFalse);
    expect(config.isSwitchEnabled(AutoCareSwitchKind.scanForClutter), isTrue);
    expect(config.isSwitchEnabled(AutoCareSwitchKind.checkForUpdates), isTrue);
    expect(config.isSwitchEnabled(AutoCareSwitchKind.cleanTempFiles), isFalse);
    expect(config.isSwitchEnabled(AutoCareSwitchKind.prepareFileInbox), isTrue);
    expect(
      config.isSwitchEnabled(AutoCareSwitchKind.installSecurityUpdates),
      isFalse,
    );
  });

  test('migrates V1 schedules idempotently and disables V1 timers', () async {
    await settingsService.setString(
      'automation_jobs_v1',
      jsonEncode(<Map<String, Object?>>[
        {'task': 'safe-junk-cleanup', 'isEnabled': true, 'schedule': 'daily'},
        {'task': 'check-updates', 'isEnabled': true, 'schedule': 'daily'},
        {'task': 'install-updates', 'isEnabled': false, 'schedule': 'weekly'},
      ]),
    );
    final scheduler = _FakeSchedulerService();
    final service = LocalAutoCareService(
      autoCareSettingsRepository: autoCareRepo,
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      schedulerService: scheduler,
    );

    final config = await service.loadConfig();
    expect(config.migratedFromV1, isTrue);
    expect(config.isEnabled, isTrue);
    expect(config.isSwitchEnabled(AutoCareSwitchKind.cleanTempFiles), isTrue);
    expect(config.isSwitchEnabled(AutoCareSwitchKind.checkForUpdates), isTrue);
    expect(
      config.isSwitchEnabled(AutoCareSwitchKind.installSecurityUpdates),
      isFalse,
    );
    expect(scheduler.lastSyncedJobs, isNotNull);
    expect(scheduler.lastSyncedJobs!.every((j) => !j.isEnabled), isTrue);

    final logs = await actionLogRepo.getRecent(limit: 10);
    expect(
      logs.any((l) => l.actionType == LocalAutoCareService.actionTypeMigrateV1),
      isTrue,
    );
  });

  test('avoids heavy work on battery while running light work', () async {
    final powerIdle = _FakePowerIdleProvider(onBattery: true);
    final smartCleanup = _FakeSmartCleanupService(const []);
    final updates = _FakeUpdateService();
    final inbox = _FakeFileInboxService(const []);
    final service = LocalAutoCareService(
      autoCareSettingsRepository: autoCareRepo,
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      powerIdleStateProvider: powerIdle,
      smartCleanupService: smartCleanup,
      updateService: updates,
      fileInboxService: inbox,
    );

    await service.setMasterEnabled(enabled: true);
    await service.setSwitchEnabled(
      AutoCareSwitchKind.cleanTempFiles,
      enabled: true,
    );

    final result = await service.runAutoCare();

    expect(
      result.skippedOnBattery,
      containsAll(<AutoCareSwitchKind>[
        AutoCareSwitchKind.scanForClutter,
        AutoCareSwitchKind.cleanTempFiles,
      ]),
    );
    expect(
      result.ranTasks,
      containsAll(<AutoCareSwitchKind>[
        AutoCareSwitchKind.checkForUpdates,
        AutoCareSwitchKind.prepareFileInbox,
      ]),
    );
    expect(smartCleanup.scanCalls, 0);
    expect(updates.checkCalls, 1);
    expect(inbox.scanCalls, 1);
  });

  test('cleanTempFiles only removes approved caches and protects personal/source',
      () async {
    final cleanup = _FakeCleanupService(<CleanupCategory>[
      const CleanupCategory(
        id: CleanupCategoryId.userCaches,
        title: 'User Caches',
        explanation: 'Safe cache',
        requiresAdmin: false,
        totalBytes: 400,
        items: <CleanupItem>[
          CleanupItem(
            path: '/home/user/.cache/app/cache.bin',
            name: 'cache.bin',
            sizeBytes: 100,
          ),
          CleanupItem(
            path: '/home/user/Documents/notes.txt',
            name: 'notes.txt',
            sizeBytes: 100,
          ),
          CleanupItem(
            path: '/home/user/.cache/dev/main.dart',
            name: 'main.dart',
            sizeBytes: 100,
          ),
        ],
      ),
      const CleanupCategory(
        id: CleanupCategoryId.desktopTrash,
        title: 'Desktop Trash',
        explanation: 'Trash',
        requiresAdmin: false,
        totalBytes: 100,
        items: <CleanupItem>[
          CleanupItem(
            path: '/home/user/.local/share/Trash/files/old.pdf',
            name: 'old.pdf',
            sizeBytes: 100,
          ),
        ],
      ),
    ]);
    final safeTrash = _FakeSafeTrashService();
    final service = LocalAutoCareService(
      autoCareSettingsRepository: autoCareRepo,
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      powerIdleStateProvider: _FakePowerIdleProvider(),
      cleanupService: cleanup,
      safeTrashService: safeTrash,
      protectedLocationsRepository: protectedRepo,
    );

    await service.setMasterEnabled(enabled: true);
    await service.setSwitchEnabled(
      AutoCareSwitchKind.scanForClutter,
      enabled: false,
    );
    await service.setSwitchEnabled(
      AutoCareSwitchKind.checkForUpdates,
      enabled: false,
    );
    await service.setSwitchEnabled(
      AutoCareSwitchKind.prepareFileInbox,
      enabled: false,
    );
    await service.setSwitchEnabled(
      AutoCareSwitchKind.cleanTempFiles,
      enabled: true,
    );

    final result = await service.runAutoCare();

    expect(safeTrash.movedPaths, <String>['/home/user/.cache/app/cache.bin']);
    expect(result.bytesMovedToRecovery, 100);
  });

  test('sends one combined notification only when something needs attention',
      () async {
    final notifications = _FakeNotificationService();
    final updates = _FakeUpdateService(
      updates: const <PendingUpdate>[
        PendingUpdate(
          id: 'sys-1',
          name: 'openssl',
          packageName: 'openssl',
          source: UpdateSource.system,
          currentVersion: '1.0',
          newVersion: '1.1',
          sizeBytes: 1024,
          isSecurity: true,
        ),
      ],
    );
    final inbox = _FakeFileInboxService(<FileInboxItem>[
      FileInboxItem(
        path: '/home/user/Downloads/photo.jpg',
        name: 'photo.jpg',
        folder: '/home/user/Downloads',
        sourceFolderLabel: 'Downloads',
        kind: FileInboxKind.photo,
        sizeBytes: 2048,
        modifiedAt: DateTime.utc(2026, 12, 22),
        detectedAt: DateTime.utc(2026, 12, 22),
      ),
    ]);
    final service = LocalAutoCareService(
      autoCareSettingsRepository: autoCareRepo,
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      notificationService: notifications,
      powerIdleStateProvider: _FakePowerIdleProvider(),
      updateService: updates,
      fileInboxService: inbox,
    );

    await service.setMasterEnabled(enabled: true);
    final result = await service.runAutoCare();

    expect(result.notificationSent, isTrue);
    expect(notifications.sent.length, 1);
    expect(notifications.sent.first.$2, 'Auto Care summary');
    expect(notifications.sent.first.$3, contains('1 updates available'));
    expect(
      notifications.sent.first.$3,
      contains('1 files waiting in File Inbox'),
    );

    final history = await service.loadHistory();
    expect(history.length, 1);
  });

  test('sends zero notifications when nothing needs attention', () async {
    final notifications = _FakeNotificationService();
    final service = LocalAutoCareService(
      autoCareSettingsRepository: autoCareRepo,
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      notificationService: notifications,
      powerIdleStateProvider: _FakePowerIdleProvider(),
      updateService: _FakeUpdateService(),
      fileInboxService: _FakeFileInboxService(const []),
    );

    await service.setMasterEnabled(enabled: true);
    final result = await service.runAutoCare();

    expect(result.notificationSent, isFalse);
    expect(notifications.sent, isEmpty);
  });

  test('HeadlessCliParser parses --task=auto-care', () {
    final parsed = HeadlessCliParser.parse(const <String>['--task=auto-care']);
    expect(parsed.isHeadless, isTrue);
    expect(parsed.isAutoCareTask, isTrue);
    expect(parsed.errorMessage, isNull);
  });
}
