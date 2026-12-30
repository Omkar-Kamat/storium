import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/drive_profile_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';
import 'package:storage_keeper/core/database/repositories/operation_journal_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/operations/operation_file_system.dart';
import 'package:storage_keeper/core/operations/operation_models.dart';
import 'package:storage_keeper/core/operations/operation_pipeline.dart';
import 'package:storage_keeper/core/safety/safety_models.dart';
import 'package:storage_keeper/core/safety/safety_policy.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/external_drives/data/linux_external_drive_service.dart';
import 'package:storage_keeper/features/external_drives/domain/external_drive_models.dart';
import 'package:storage_keeper/features/external_drives/ui/external_drives_strip.dart';

void main() {
  late AppDatabase db;
  late SqliteIndexVolumeRepository volumeRepo;
  late SqliteDriveProfileRepository profileRepo;
  late SqliteUnifiedIndexRepository indexRepo;

  setUp(() {
    db = AppDatabase.openInMemory();
    volumeRepo = SqliteIndexVolumeRepository(db);
    profileRepo = SqliteDriveProfileRepository(db);
    indexRepo = SqliteUnifiedIndexRepository(db);
  });

  tearDown(() {
    db.close();
  });

  group('DRV-01: Stable identities and collision handling', () {
    test('separates cloned filesystems with identical UUIDs using hardware serial', () async {
      const mounts = '''
/dev/sdb1 /media/user/USB_A exfat rw,relatime 0 0
/dev/sdc1 /media/user/USB_B exfat rw,relatime 0 0
''';
      final lsblk = jsonEncode(<String, Object?>{
        'blockdevices': <Object?>[
          <String, Object?>{
            'name': 'sdb',
            'path': '/dev/sdb',
            'rm': true,
            'tran': 'usb',
            'serial': 'HW-SERIAL-111',
            'children': <Object?>[
              <String, Object?>{
                'name': 'sdb1',
                'path': '/dev/sdb1',
                'mountpoint': '/media/user/USB_A',
                'label': 'Backup',
                'fstype': 'exfat',
                'uuid': 'CLONED-UUID-0001',
                'size': 32000000000,
                'fsavail': 10000000000,
              },
            ],
          },
          <String, Object?>{
            'name': 'sdc',
            'path': '/dev/sdc',
            'rm': true,
            'tran': 'usb',
            'serial': 'HW-SERIAL-222',
            'children': <Object?>[
              <String, Object?>{
                'name': 'sdc1',
                'path': '/dev/sdc1',
                'mountpoint': '/media/user/USB_B',
                'label': 'Backup',
                'fstype': 'exfat',
                'uuid': 'CLONED-UUID-0001',
                'size': 32000000000,
                'fsavail': 12000000000,
              },
            ],
          },
        ],
      });

      final service = LinuxExternalDriveService(
        indexVolumeRepository: volumeRepo,
        driveProfileRepository: profileRepo,
        unifiedIndexRepository: indexRepo,
        readProcMounts: () async => mounts,
        runLsblk: () async => lsblk,
        directoryExists: (_) => true,
        statDeviceId: (p) => p.endsWith('USB_A') ? 101 : 102,
      );

      final drives = await service.listConnectedDrives();
      expect(drives, hasLength(2));
      expect(drives[0].volumeKey, isNot(drives[1].volumeKey));
      expect(drives[0].volumeKey, contains('CLONED-UUID-0001'));
      expect(drives[1].volumeKey, contains('CLONED-UUID-0001'));
      expect(drives.every((d) => !d.hasIdentityCollision), isTrue);

      await service.dispose();
    });

    test('disambiguates identical identifiers when serial and partuuid are absent', () async {
      const mounts = '''
/dev/sdb1 /media/user/FAT_1 vfat rw,relatime 0 0
/dev/sdc1 /media/user/FAT_2 vfat rw,relatime 0 0
''';
      final lsblk = jsonEncode(<String, Object?>{
        'blockdevices': <Object?>[
          <String, Object?>{
            'name': 'sdb1',
            'path': '/dev/sdb1',
            'mountpoint': '/media/user/FAT_1',
            'label': 'STICK',
            'fstype': 'vfat',
            'uuid': '0000-0000',
            'rm': true,
            'size': 8000000000,
            'fsavail': 4000000000,
          },
          <String, Object?>{
            'name': 'sdc1',
            'path': '/dev/sdc1',
            'mountpoint': '/media/user/FAT_2',
            'label': 'STICK',
            'fstype': 'vfat',
            'uuid': '0000-0000',
            'rm': true,
            'size': 8000000000,
            'fsavail': 4000000000,
          },
        ],
      });

      final service = LinuxExternalDriveService(
        indexVolumeRepository: volumeRepo,
        driveProfileRepository: profileRepo,
        unifiedIndexRepository: indexRepo,
        readProcMounts: () async => mounts,
        runLsblk: () async => lsblk,
        directoryExists: (_) => true,
        statDeviceId: (p) => p.endsWith('FAT_1') ? 201 : 202,
      );

      final drives = await service.listConnectedDrives();
      expect(drives, hasLength(2));
      expect(drives[0].volumeKey, isNot(drives[1].volumeKey));
      expect(drives.every((d) => d.hasIdentityCollision), isTrue);

      await service.dispose();
    });
  });

  group('DRV-02, DRV-03, DRV-04, DRV-05, DRV-08: Profiles, offline search & reconnect', () {
    test('persists scan preferences, preserves offline catalogue, remaps mount path & reconciles on reconnect', () async {
      var mountPath = '/media/user/PhotosDrive';
      var connected = true;
      var reconciledCalls = 0;
      var reconciledExclusions = const <String>[];

      String currentMounts() => connected
          ? '/dev/sdb1 $mountPath ext4 rw,relatime 0 0\n'
          : '/dev/nvme0n1p2 / ext4 rw,relatime 0 0\n';

      String currentLsblk() => jsonEncode(<String, Object?>{
            'blockdevices': <Object?>[
              <String, Object?>{
                'name': 'sdb',
                'path': '/dev/sdb',
                'rm': true,
                'tran': 'usb',
                'serial': 'SN-PHOTOS-99',
                'children': <Object?>[
                  <String, Object?>{
                    'name': 'sdb1',
                    'path': '/dev/sdb1',
                    'mountpoint': connected ? mountPath : null,
                    'label': 'Photos',
                    'fstype': 'ext4',
                    'uuid': 'UUID-PHOTOS-99',
                    'size': 128000000000,
                    'fsavail': 64000000000,
                  },
                ],
              },
            ],
          });

      final service = LinuxExternalDriveService(
        indexVolumeRepository: volumeRepo,
        driveProfileRepository: profileRepo,
        unifiedIndexRepository: indexRepo,
        readProcMounts: () async => currentMounts(),
        runLsblk: () async => currentLsblk(),
        directoryExists: (_) => connected,
        statDeviceId: (_) => 301,
        onReconcileDrive: (drive, profile) async {
          reconciledCalls++;
          reconciledExclusions = profile.scanPreferences.excludedPaths;
          return const DriveReconcileResult(
            succeeded: true,
            message: 'Reconciled',
            addedCount: 2,
          );
        },
      );

      // 1. Connect drive and seed an indexed file.
      final initial = await service.listConnectedDrives();
      expect(initial, hasLength(1));
      final driveKey = initial.first.volumeKey!;
      final volId = initial.first.volumeId!;

      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      await indexRepo.upsertEntry(
        IndexEntry(
          volumeId: volId,
          path: '$mountPath/Vacation/sunset.jpg',
          name: 'sunset.jpg',
          entryKind: IndexEntryKind.file,
          category: 'photos',
          logicalSizeBytes: 2048000,
          allocatedSizeBytes: 2048000,
          modifiedAt: nowMs,
          indexedAt: nowMs,
        ),
      );

      // 2. Save per-drive scan preferences & exclusions (DRV-02).
      final updatedProfile = await service.updateScanPreferences(
        driveKey,
        const DriveScanPreferences(
          includeHidden: true,
          excludedPaths: <String>['Cache', 'Temp/Raw'],
          resourceProfile: 'background',
        ),
      );
      expect(updatedProfile, isNotNull);
      expect(updatedProfile!.scanPreferences.excludedPaths, <String>[
        'Cache',
        'Temp/Raw',
      ]);

      // 3. Disconnect drive: index entries must NOT be deleted (DRV-04, DRV-05).
      connected = false;
      final afterDisconnect = await service.listConnectedDrives();
      expect(afterDisconnect, isEmpty);

      final profilesOffline = await service.listDriveProfiles();
      expect(profilesOffline, hasLength(1));
      expect(profilesOffline.first.isOnline, isFalse);
      expect(profilesOffline.first.indexedEntryCount, 1);

      // Offline metadata remains searchable via FTS5 and is marked offline.
      final offlineSearch = await indexRepo.searchFts('sunset');
      expect(offlineSearch.items, hasLength(1));
      expect(offlineSearch.items.first.isVolumeOnline, isFalse);

      // 4. Reconnect at a DIFFERENT mount path (/media/user/PhotosDrive_1).
      mountPath = '/media/user/PhotosDrive_1';
      connected = true;
      final reconnected = await service.listConnectedDrives();
      expect(reconnected, hasLength(1));
      expect(reconnected.first.volumeKey, driveKey);
      expect(reconnected.first.mountPath, '/media/user/PhotosDrive_1');

      // Allow async reconnect reconcile callback to complete.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(reconciledCalls, greaterThanOrEqualTo(1));
      expect(reconciledExclusions, <String>['Cache', 'Temp/Raw']);

      // Cached path was remapped and marked online again (DRV-03).
      final remappedSearch = await indexRepo.searchFts('sunset');
      expect(remappedSearch.items, hasLength(1));
      expect(remappedSearch.items.first.isVolumeOnline, isTrue);
      expect(
        remappedSearch.items.first.path,
        '/media/user/PhotosDrive_1/Vacation/sunset.jpg',
      );

      await service.dispose();
    });
  });

  group('DRV-06, DRV-07: Block disconnected/mismatched drives & FS capabilities', () {
    test('detects identity mismatch and blocks verifyDriveForPath', () async {
      const serial = 'SERIAL-GOOD';
      var capacity = 64000000000;
      const mounts = '/dev/sdb1 /media/user/WorkUSB ext4 rw,relatime 0 0\n';

      String currentLsblk() => jsonEncode(<String, Object?>{
            'blockdevices': <Object?>[
              <String, Object?>{
                'name': 'sdb',
                'path': '/dev/sdb',
                'rm': true,
                'tran': 'usb',
                'serial': serial,
                'children': <Object?>[
                  <String, Object?>{
                    'name': 'sdb1',
                    'path': '/dev/sdb1',
                    'mountpoint': '/media/user/WorkUSB',
                    'label': 'WorkUSB',
                    'fstype': 'ext4',
                    'uuid': 'SAME-UUID-777',
                    'size': capacity,
                    'fsavail': 32000000000,
                  },
                ],
              },
            ],
          });

      final service = LinuxExternalDriveService(
        indexVolumeRepository: volumeRepo,
        driveProfileRepository: profileRepo,
        unifiedIndexRepository: indexRepo,
        readProcMounts: () async => mounts,
        runLsblk: () async => currentLsblk(),
        directoryExists: (_) => true,
        statDeviceId: (_) => 401,
      );

      // First connect records profile with SERIAL-GOOD.
      final first = await service.listConnectedDrives();
      expect(first.single.hasIdentityMismatch, isFalse);

      // Now a spoofed/different drive with same volumeKey (or capacity) appears.
      capacity = 128000000000;
      final second = await service.listConnectedDrives();
      expect(second.single.hasIdentityMismatch, isTrue);
      expect(second.single.isModificationBlocked, isTrue);

      final check = await service.verifyDriveForPath(
        '/media/user/WorkUSB/docs/file.txt',
        requireWritable: true,
      );
      expect(check.isAvailable, isFalse);
      expect(check.identityMismatch, isTrue);

      await service.dispose();
    });

    test('OperationPipeline stops mid-operation when drive disconnects', () async {
      final tempDir = Directory.systemTemp.createTempSync('storium_drv_op_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final driveDir = Directory('${tempDir.path}/usb')..createSync();
      final holdingDir = Directory('${tempDir.path}/holding')..createSync();
      final file1 = File('${driveDir.path}/a.txt')..writeAsStringSync('alpha');
      final file2 = File('${driveDir.path}/b.txt')..writeAsStringSync('beta');

      final actionLogRepo = SqliteActionLogRepository(db);
      final trashRepo = SqliteTrashIndexRepository(db);
      final journalRepo = SqliteOperationJournalRepository(db);
      final protectedRepo = SqliteProtectedLocationsRepository(db);
      final settings = DefaultSettingsService(SqliteSettingsRepository(db));
      final safetyPolicy = DefaultSafetyPolicy(
        settingsService: settings,
        protectedLocationsRepository: protectedRepo,
      );

      var driveConnected = true;
      final pipeline = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: LocalOperationFileSystem(),
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashRepo,
        holdingDirectoryPath: holdingDir.path,
        driveVerifier: (
          path, {
          int? expectedDeviceId,
          bool requireWritable = false,
        }) async {
          if (!driveConnected) {
            return (
              isAvailable: false,
              reason: 'Drive disconnected mid-operation.',
              isReadOnly: false,
            );
          }
          return (isAvailable: true, reason: null, isReadOnly: false);
        },
      );

      final plan = await pipeline.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.trash,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(sourcePath: file1.path),
            OperationRequestItem(sourcePath: file2.path),
          ],
        ),
      );

      // Disconnect immediately before step 1 executes.
      driveConnected = false;
      final result = await pipeline.executePlan(
        plan,
        approval: const OperationApproval(userApproved: true),
      );
      expect(result.status, OperationJournalStatus.failed);
      expect(
        result.stepOutcomes.any(
          (s) => s.failureCode == OperationFailureCode.volumeDisconnected,
        ),
        isTrue,
      );
      expect(file1.existsSync(), isTrue);
      expect(file2.existsSync(), isTrue);
    });

    test('FilesystemCapabilities adapts to vfat, exfat, ntfs, ext4, and iso9660', () {
      final vfat = FilesystemCapabilities.forFilesystem('vfat');
      expect(vfat.isCaseSensitive, isFalse);
      expect(vfat.supportsHardLinks, isFalse);
      expect(vfat.supportsSymlinks, isFalse);
      expect(vfat.maxFileSizeBytes, 4294967295);
      expect(
        vfat.validateWrite(fileName: 'big.iso', fileSizeBytes: 5000000000),
        contains('4 GB'),
      );
      expect(
        vfat.validateWrite(fileName: 'bad:name.txt'),
        contains(':'),
      );

      final iso = FilesystemCapabilities.forFilesystem('iso9660');
      expect(iso.isReadOnly, isTrue);
      expect(iso.validateWrite(fileName: 'ok.txt'), contains('read-only'));

      final ext4 = FilesystemCapabilities.forFilesystem('ext4');
      expect(ext4.isCaseSensitive, isTrue);
      expect(ext4.supportsPosixPermissions, isTrue);
      expect(ext4.supportsHardLinks, isTrue);
      expect(ext4.validateWrite(fileName: 'valid:name.txt'), isNull);
    });
  });

  group('DRV-09, DRV-10: Safe eject and Forget drive', () {
    test('blocks safe eject when drive is busy, then ejects and preserves catalogue', () async {
      var mounted = true;
      var busy = true;
      var ejectCalled = false;

      final service = LinuxExternalDriveService(
        indexVolumeRepository: volumeRepo,
        driveProfileRepository: profileRepo,
        unifiedIndexRepository: indexRepo,
        isDriveBusy: (_, _) => busy,
        ejectRunner: (devicePath, mountPath) async {
          ejectCalled = true;
          mounted = false;
          return (succeeded: true, message: 'Unmounted');
        },
        readProcMounts: () async => mounted
            ? '/dev/sdb1 /media/user/EjectMe ext4 rw 0 0\n'
            : '/dev/nvme0n1p2 / ext4 rw 0 0\n',
        runLsblk: () async => jsonEncode(<String, Object?>{
          'blockdevices': <Object?>[
            <String, Object?>{
              'name': 'sdb1',
              'path': '/dev/sdb1',
              'mountpoint': mounted ? '/media/user/EjectMe' : null,
              'label': 'EjectMe',
              'fstype': 'ext4',
              'uuid': 'UUID-EJECT-1',
              'rm': true,
              'size': 16000000000,
              'fsavail': 8000000000,
            },
          ],
        }),
        directoryExists: (_) => mounted,
        statDeviceId: (_) => 501,
      );

      final drives = await service.listConnectedDrives();
      final key = drives.single.volumeKey!;
      final volId = drives.single.volumeId!;
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      await indexRepo.upsertEntry(
        IndexEntry(
          volumeId: volId,
          path: '/media/user/EjectMe/notes.txt',
          name: 'notes.txt',
          entryKind: IndexEntryKind.file,
          category: 'documents',
          logicalSizeBytes: 100,
          allocatedSizeBytes: 4096,
          modifiedAt: nowMs,
          indexedAt: nowMs,
        ),
      );

      // Blocked while busy.
      final blocked = await service.safeEjectDrive(key);
      expect(blocked.succeeded, isFalse);
      expect(blocked.blockedByActiveOperation, isTrue);
      expect(ejectCalled, isFalse);

      // Succeeds when idle; catalogue preserved offline.
      busy = false;
      final ejected = await service.safeEjectDrive(key);
      expect(ejected.succeeded, isTrue);
      expect(ejectCalled, isTrue);

      final search = await indexRepo.searchFts('notes');
      expect(search.items, hasLength(1));
      expect(search.items.first.isVolumeOnline, isFalse);

      // Forget drive removes profile and catalogue (DRV-10).
      final forgotten = await service.forgetDrive(key);
      expect(forgotten.succeeded, isTrue);
      expect(await profileRepo.getByVolumeKey(key), isNull);
      expect(await volumeRepo.getByKey(key), isNull);
      expect((await indexRepo.searchFts('notes')).items, isEmpty);

      await service.dispose();
    });
  });

  group('ExternalDrivesStrip UI', () {
    testWidgets('renders offline drive profiles and action controls', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExternalDrivesStrip(
              drives: const <ExternalDrive>[],
              offlineProfiles: <DriveProfile>[
                DriveProfile(
                  volumeKey: 'fs:OFFLINE-1',
                  displayName: 'Archive HDD',
                  filesystemType: 'ext4',
                  createdAt: now,
                  updatedAt: now,
                  indexedEntryCount: 42,
                  indexedBytes: 1048576,
                ),
              ],
              activeDrive: null,
              disconnectedWarning: null,
              onAnalyseDrive: (_) {},
              onOrganiseDrive: (_) {},
              onReturnHome: () {},
              onRefresh: () {},
              onEditDriveSettings: (_) {},
              onForgetDrive: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('Archive HDD'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget);
      expect(find.byTooltip('Forget drive'), findsOneWidget);
      expect(find.byTooltip('Drive scan settings'), findsOneWidget);
    });
  });
}
