import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/app_database_schema.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/auto_care_settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/inbox_items_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/reviewed_markers_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_cache_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/operation_journal_service.dart';
import 'package:storage_keeper/core/services/operation_recovery_models.dart';
import 'package:storage_keeper/core/services/protected_location_checker.dart';
import 'package:storage_keeper/core/services/resumable_batch_move_runner.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/auto_care/data/local_auto_care_service.dart';
import 'package:storage_keeper/features/auto_care/domain/auto_care_models.dart';
import 'package:storage_keeper/features/auto_care/domain/auto_care_service.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_service.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/external_drives/domain/external_drive_models.dart';
import 'package:storage_keeper/features/external_drives/domain/external_drive_service.dart';
import 'package:storage_keeper/features/external_drives/ui/external_drives_controller.dart';
import 'package:storage_keeper/features/file_inbox/data/local_file_inbox_service.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_models.dart';
import 'package:storage_keeper/features/storage/data/local_smart_cleanup_service.dart';
import 'package:storage_keeper/features/storage/data/local_storage_explorer_service.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_models.dart';
import 'package:storage_keeper/features/storage/ui/recovery_controller.dart';

class _FakeCleanupService implements CleanupService {
  _FakeCleanupService(this.categories);

  final List<CleanupCategory> categories;

  @override
  Future<CleanupScanResult> scanCategories() async {
    return CleanupScanResult(
      categories: categories,
      scannedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<CleanupExecutionResult> cleanSelected({
    required List<CleanupCategory> categories,
    required bool dryRun,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<CleanupUndoResult> undoCleanup(CleanupExecutionResult result) {
    throw UnimplementedError();
  }
}

class _AlwaysIdlePowerProvider implements PowerIdleStateProvider {
  const _AlwaysIdlePowerProvider();

  @override
  Future<AutoCareSystemState> readSystemState() async =>
      const AutoCareSystemState();
}

class _FakeDiskSpaceProvider implements DiskSpaceProvider {
  @override
  Future<DiskVolumeStats> getVolumeStats(String path) async =>
      const DiskVolumeStats(
        totalBytes: 1000000,
        usedBytes: 400000,
        freeBytes: 600000,
        mountPath: '/',
      );
}

class _FakeExternalDriveService implements ExternalDriveService {
  List<ExternalDrive> drives = const <ExternalDrive>[];
  bool mounted = true;

  @override
  Future<List<ExternalDrive>> listConnectedDrives() async => drives;

  @override
  Future<DriveAvailabilityCheck> checkMountAvailable(String mountPath) async =>
      mounted
          ? const DriveAvailabilityCheck.available()
          : const DriveAvailabilityCheck.unavailable('Drive disconnected');

  @override
  Stream<List<ExternalDrive>> watchDrives() =>
      const Stream<List<ExternalDrive>>.empty();

  @override
  Future<DriveAvailabilityCheck> verifyDriveForPath(
    String path, {
    String? expectedVolumeKey,
    int? expectedDeviceId,
    bool requireWritable = false,
  }) async =>
      checkMountAvailable(path);

  @override
  Future<List<DriveProfile>> listDriveProfiles() async =>
      const <DriveProfile>[];

  @override
  Future<DriveProfile?> getDriveProfile(String volumeKey) async => null;

  @override
  Future<DriveProfile?> updateScanPreferences(
    String volumeKey,
    DriveScanPreferences preferences,
  ) async =>
      null;

  @override
  Future<DriveReconcileResult> reconcileDrive(String volumeKey) async =>
      const DriveReconcileResult(succeeded: true, message: 'OK');

  @override
  Future<DriveEjectResult> safeEjectDrive(String volumeKey) async =>
      const DriveEjectResult(succeeded: true, message: 'Ejected');

  @override
  Future<DriveForgetResult> forgetDrive(String volumeKey) async =>
      const DriveForgetResult(succeeded: true, message: 'Forgotten');

  @override
  Future<void> dispose() async {}
}

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late SqliteActionLogRepository actionLogRepo;
  late SqliteTrashIndexRepository trashIndexRepo;
  late SqliteScanCacheRepository scanCacheRepo;
  late SqliteProtectedLocationsRepository protectedRepo;
  late DefaultSettingsService settingsService;
  late DefaultSafeTrashService safeTrash;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('storium_audit_v2_');
    db = AppDatabase.openInMemory();
    actionLogRepo = SqliteActionLogRepository(db);
    trashIndexRepo = SqliteTrashIndexRepository(db);
    scanCacheRepo = SqliteScanCacheRepository(db);
    protectedRepo = SqliteProtectedLocationsRepository(db);
    settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    safeTrash = DefaultSafeTrashService(
      actionLogRepository: actionLogRepo,
      trashIndexRepository: trashIndexRepo,
      settingsService: settingsService,
      holdingDirectoryPath: '${tempDir.path}/trash_files',
    );
  });

  tearDown(() {
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Protected locations & source-code safety guards', () {
    test(
      'LocalSmartCleanupService.moveToRecovery blocks protected and source files',
      () async {
        final repoDir = Directory('${tempDir.path}/project')..createSync();
        final dartFile = File('${repoDir.path}/main.dart')
          ..writeAsStringSync('void main() {}');
        final gitHead = File('${repoDir.path}/.git/HEAD')
          ..createSync(recursive: true)
          ..writeAsStringSync('ref: refs/heads/main\n');

        final smartService = LocalSmartCleanupService(
          safeTrashService: safeTrash,
          scanCacheRepository: scanCacheRepo,
          protectedLocationsRepository: protectedRepo,
          settingsService: settingsService,
        );

        final result = await smartService.moveToRecovery(<SmartCleanupItem>[
          SmartCleanupItem(
            path: dartFile.path,
            name: 'main.dart',
            sizeBytes: 14,
            group: SmartCleanupGroup.needsReview,
            filters: <SmartCleanupFilter>{SmartCleanupFilter.largeFiles},
            reason: 'test',
          ),
          SmartCleanupItem(
            path: gitHead.path,
            name: 'HEAD',
            sizeBytes: 22,
            group: SmartCleanupGroup.needsReview,
            filters: <SmartCleanupFilter>{SmartCleanupFilter.largeFiles},
            reason: 'test',
          ),
        ]);

        expect(result.movedCount, 0);
        expect(
          result.failedPaths,
          containsAll(<String>[dartFile.path, gitHead.path]),
        );
        expect(dartFile.existsSync(), isTrue);
        expect(gitHead.existsSync(), isTrue);
      },
    );

    test(
      'LocalFileInboxService.moveToRecovery rejects protected locations',
      () async {
        final sshKey = File('${tempDir.path}/.ssh/id_ed25519')
          ..createSync(recursive: true)
          ..writeAsStringSync('secret');

        final inboxService = LocalFileInboxService(
          inboxItemsRepository: SqliteInboxItemsRepository(db),
          reviewedMarkersRepository: SqliteReviewedMarkersRepository(db),
          settingsService: settingsService,
          safeTrashService: safeTrash,
          protectedLocationsRepository: protectedRepo,
        );

        await expectLater(
          () => inboxService.moveToRecovery(
            FileInboxItem(
              path: sshKey.path,
              name: 'id_ed25519',
              folder: sshKey.parent.path,
              kind: FileInboxKind.document,
              sourceFolderLabel: '.ssh',
              sizeBytes: 6,
              modifiedAt: DateTime.now().toUtc(),
              detectedAt: DateTime.now().toUtc(),
            ),
          ),
          throwsA(isA<ProtectedLocationException>()),
        );
        expect(sshKey.existsSync(), isTrue);
      },
    );

    test(
      'LocalStorageExplorerService blocks hiddenConfig, .git, and never_touch_folders',
      () async {
        final sshDir = Directory('${tempDir.path}/.ssh')..createSync();
        final sshFile = File('${sshDir.path}/config')
          ..writeAsStringSync('Host *');
        final neverTouchDir = Directory('${tempDir.path}/Vault')..createSync();
        final vaultFile = File('${neverTouchDir.path}/keys.txt')
          ..writeAsStringSync('vault');

        await settingsService.setString(
          ProtectedLocationChecker.legacyNeverTouchKey,
          jsonEncode(<String>[neverTouchDir.path]),
        );

        final explorer = LocalStorageExplorerService(
          scanCacheRepository: scanCacheRepo,
          protectedLocationsRepository: protectedRepo,
          safeTrashService: safeTrash,
          settingsService: settingsService,
          diskSpaceProvider: _FakeDiskSpaceProvider(),
        );

        await expectLater(
          () => explorer.moveToRecovery(sshFile.path),
          throwsStateError,
        );
        await expectLater(
          () => explorer.moveToRecovery(vaultFile.path),
          throwsStateError,
        );
        expect(sshFile.existsSync(), isTrue);
        expect(vaultFile.existsSync(), isTrue);
      },
    );

    test(
      'LocalAutoCareService never removes personal files, source code, or never_touch_folders',
      () async {
        final cacheDir = Directory('${tempDir.path}/.cache')..createSync();
        final okCache = File('${cacheDir.path}/safe.bin')
          ..writeAsBytesSync(List<int>.filled(128, 1));
        final sourceInCache = File('${cacheDir.path}/script.py')
          ..writeAsStringSync('print(1)');
        final personalDoc = File('${tempDir.path}/Documents/tax.pdf')
          ..createSync(recursive: true)
          ..writeAsStringSync('pdf');
        final neverTouchDir = Directory('${cacheDir.path}/pinned')
          ..createSync();
        final neverTouchFile = File('${neverTouchDir.path}/keep.dat')
          ..writeAsBytesSync(List<int>.filled(64, 2));

        await settingsService.setString(
          ProtectedLocationChecker.legacyNeverTouchKey,
          jsonEncode(<String>[neverTouchDir.path]),
        );

        final autoCareRepo = SqliteAutoCareSettingsRepository(db);
        final autoCare = LocalAutoCareService(
          autoCareSettingsRepository: autoCareRepo,
          settingsService: settingsService,
          actionLogRepository: actionLogRepo,
          powerIdleStateProvider: const _AlwaysIdlePowerProvider(),
          cleanupService: _FakeCleanupService(<CleanupCategory>[
            CleanupCategory(
              id: CleanupCategoryId.userCaches,
              title: 'User caches',
              explanation: 'Safe cache',
              requiresAdmin: false,
              totalBytes: 203,
              items: <CleanupItem>[
                CleanupItem(
                  path: okCache.path,
                  name: 'safe.bin',
                  sizeBytes: 128,
                ),
                CleanupItem(
                  path: sourceInCache.path,
                  name: 'script.py',
                  sizeBytes: 8,
                ),
                CleanupItem(
                  path: personalDoc.path,
                  name: 'tax.pdf',
                  sizeBytes: 3,
                ),
                CleanupItem(
                  path: neverTouchFile.path,
                  name: 'keep.dat',
                  sizeBytes: 64,
                ),
              ],
            ),
          ]),
          safeTrashService: safeTrash,
          protectedLocationsRepository: protectedRepo,
        );

        await autoCare.setMasterEnabled(enabled: true);
        await autoCare.setSwitchEnabled(
          AutoCareSwitchKind.cleanTempFiles,
          enabled: true,
        );
        await autoCare.setSwitchEnabled(
          AutoCareSwitchKind.scanForClutter,
          enabled: false,
        );
        await autoCare.setSwitchEnabled(
          AutoCareSwitchKind.checkForUpdates,
          enabled: false,
        );
        await autoCare.setSwitchEnabled(
          AutoCareSwitchKind.prepareFileInbox,
          enabled: false,
        );

        final result = await autoCare.runAutoCare();
        expect(result.bytesMovedToRecovery, 128);
        expect(okCache.existsSync(), isFalse);
        expect(sourceInCache.existsSync(), isTrue);
        expect(personalDoc.existsSync(), isTrue);
        expect(neverTouchFile.existsSync(), isTrue);
      },
    );
  });

  group('V1 database upgrade & Recovery space accounting', () {
    test(
      'upgrades real V1 SQLite DB on disk and reconciles Recovery space after clearing',
      () async {
        final dbPath = '${tempDir.path}/v1_real.db';
        final v1TrashFile = File('${tempDir.path}/v1_holding/1_legacy.iso')
          ..createSync(recursive: true)
          ..writeAsBytesSync(List<int>.filled(2048, 9));

        final rawV1 = sqlite3.open(dbPath);
        try {
          for (final stmt in AppDatabaseSchema.createV1Statements) {
            rawV1.execute(stmt);
          }
          rawV1.execute(
            'INSERT INTO action_log (id, action_type, target_path, destination_path, undo_data, status, created_at) '
            "VALUES (1, 'trash', '/home/user/Downloads/legacy.iso', '${v1TrashFile.path}', "
            "'{\"sizeBytes\":2048}', 'applied', 1766100000000)",
          );
          rawV1.execute(
            'INSERT INTO trash_index (id, original_path, holding_path, size_bytes, deleted_at, expires_at, action_log_id) '
            "VALUES (1, '/home/user/Downloads/legacy.iso', '${v1TrashFile.path}', 2048, 1766100000000, 1768692000000, 1)",
          );
          rawV1.execute('PRAGMA user_version = 1');
        } finally {
          rawV1.close();
        }

        final upgradedDb = AppDatabase.openAtPath(dbPath);
        addTearDown(upgradedDb.close);
        expect(upgradedDb.schemaVersion, AppDatabaseSchema.currentVersion);

        final upgradedTrash = DefaultSafeTrashService(
          actionLogRepository: SqliteActionLogRepository(upgradedDb),
          trashIndexRepository: SqliteTrashIndexRepository(upgradedDb),
          settingsService: DefaultSettingsService(
            SqliteSettingsRepository(upgradedDb),
          ),
          holdingDirectoryPath: '${tempDir.path}/v2_holding',
        );

        final recoveryController = RecoveryController(
          safeTrashService: upgradedTrash,
          potentialSavingsProvider: () async => 5000,
        );
        await recoveryController.load();

        expect(recoveryController.spaceSummary.heldInRecoveryBytes, 2048);
        expect(recoveryController.spaceSummary.actuallyRecoveredBytes, 0);
        expect(recoveryController.spaceSummary.activeItemCount, 1);

        final purgeResult = await recoveryController.emptyRecoveryConfirmed();
        expect(purgeResult, isNotNull);
        expect(purgeResult!.purgedCount, 1);
        expect(purgeResult.freedBytes, 2048);
        expect(v1TrashFile.existsSync(), isFalse);

        expect(recoveryController.spaceSummary.heldInRecoveryBytes, 0);
        expect(recoveryController.spaceSummary.actuallyRecoveredBytes, 2048);
        expect(recoveryController.spaceSummary.activeItemCount, 0);
        expect(recoveryController.spaceSummary.potentialSavingsBytes, 5000);
      },
    );
  });

  group('Failure modes: interrupted ops, full disk, removed drive, unusual names', () {
    test(
      'SafeTrashService handles unusual file names including leading dash, quotes, unicode, and newlines',
      () async {
        final weirdNames = <String>[
          '-rf --no-preserve-root.txt',
          "quote's & \"double\".log",
          'emoji_📦_café.pdf',
          'line1\nline2.txt',
        ];
        for (final name in weirdNames) {
          final f = File('${tempDir.path}/$name')..writeAsStringSync('data');
          final entry = await safeTrash.moveToHolding(f.path);
          expect(f.existsSync(), isFalse);
          expect(File(entry.holdingPath).existsSync(), isTrue);

          final restored = await safeTrash.restore(entry);
          expect(restored.status, RestoreStatus.restored);
          expect(f.existsSync(), isTrue);
        }
      },
    );

    test(
      'SafeFileMover handles leading-dash dir and OperationJournalService rolls back batch moves',
      () async {
        final src = File('${tempDir.path}/payload.bin')
          ..writeAsBytesSync(List<int>.filled(1024, 3));
        final mover = SafeFileMover(
          actionLogRepository: actionLogRepo,
          freeSpaceChecker: (_) async => 100,
        );

        final destDir = Directory('${tempDir.path}/-dash-dir')..createSync();
        final rec = await mover.moveFile(
          sourcePath: src.path,
          destinationDir: destDir.path,
        );
        expect(File(rec.destinationPath).existsSync(), isTrue);

        final journal = SettingsOperationJournalService(
          settingsService: settingsService,
          actionLogRepository: actionLogRepo,
          safeFileMover: mover,
        );
        final batchRunner = ResumableBatchMoveRunner(
          journalService: journal,
          safeFileMover: mover,
        );

        final f1 = File('${tempDir.path}/batch1.txt')..writeAsStringSync('1');
        final f2 = File('${tempDir.path}/batch2.txt')..writeAsStringSync('2');
        final batchDest = Directory('${tempDir.path}/batch_dest')..createSync();
        final session = await batchRunner.startBatch(
          title: 'Audit batch',
          sourcePaths: <String>[f1.path, f2.path],
          destinationDir: batchDest.path,
        );
        final record = await session.result;
        expect(record.status, LongOperationStatus.completed);
        expect(f1.existsSync(), isFalse);
        expect(f2.existsSync(), isFalse);

        final rolledBack = await journal.rollbackOperation(record.id);
        expect(rolledBack.revertedCount, 2);
        expect(f1.existsSync(), isTrue);
        expect(f2.existsSync(), isTrue);
      },
    );

    test(
      'ExternalDrivesController pauses safely when an active drive is removed',
      () async {
        final driveService = _FakeExternalDriveService()
          ..drives = const <ExternalDrive>[
            ExternalDrive(
              devicePath: '/dev/sdb1',
              mountPath: '/media/rythm/USB',
              label: 'USB',
              fileSystemType: 'exfat',
              totalBytes: 1000,
              freeBytes: 500,
            ),
          ];
        final controller = ExternalDrivesController(service: driveService);
        await controller.refresh();
        expect(controller.drives, hasLength(1));

        controller.setActiveDrive(controller.drives.first);
        driveService.mounted = false;
        final stillConnected = await controller.verifyActiveDriveConnected();
        expect(stillConnected, isFalse);
        expect(controller.disconnectedWarning, isNotNull);
      },
    );
  });
}
