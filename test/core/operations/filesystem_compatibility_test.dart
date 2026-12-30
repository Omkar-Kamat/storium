import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/operations/operations.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/scanner/persistent_scan_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/bulk_rename/data/local_bulk_rename_service.dart';
import 'package:storage_keeper/features/bulk_rename/domain/bulk_rename_models.dart';
import 'package:storage_keeper/features/external_drives/domain/external_drive_models.dart';

void main() {
  late Directory tempRoot;
  late Directory scanRoot;
  late Directory destRoot;
  late Directory holdingDir;
  late Directory protectedDir;
  late AppDatabase db;
  late SqliteUnifiedIndexRepository indexRepo;
  late SqliteActionLogRepository actionLogRepo;
  late SqliteTrashIndexRepository trashIndexRepo;
  late SqliteOperationJournalRepository journalRepo;
  late SqliteProtectedLocationsRepository protectedRepo;
  late DefaultSafetyPolicy safetyPolicy;
  late DefaultOperationPipeline pipeline;
  final chmodToRestore = <String, String>{};

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('storium_fs_compat_');
    scanRoot = await Directory('${tempRoot.path}/scan').create(recursive: true);
    destRoot = await Directory('${tempRoot.path}/dest').create(recursive: true);
    holdingDir = await Directory(
      '${tempRoot.path}/holding',
    ).create(recursive: true);
    protectedDir = await Directory(
      '${tempRoot.path}/protected',
    ).create(recursive: true);

    db = AppDatabase.openInMemory();
    indexRepo = SqliteUnifiedIndexRepository(db);
    actionLogRepo = SqliteActionLogRepository(db);
    trashIndexRepo = SqliteTrashIndexRepository(db);
    journalRepo = SqliteOperationJournalRepository(db);
    protectedRepo = SqliteProtectedLocationsRepository(db);
    await protectedRepo.upsert(
      ProtectedLocationEntry(
        path: protectedDir.path,
        reason: 'Protected Test Dir',
        createdAt: DateTime.now().toUtc(),
      ),
    );

    safetyPolicy = DefaultSafetyPolicy(
      settingsService: DefaultSettingsService(SqliteSettingsRepository(db)),
      protectedLocationsRepository: protectedRepo,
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
  });

  tearDown(() async {
    for (final entry in chmodToRestore.entries) {
      await Process.run('chmod', <String>[entry.value, entry.key]);
    }
    chmodToRestore.clear();
    db.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  group('POSIX filesystem features (ext4/tmpfs): symlinks, hard links, sparse, permissions', () {
    test('handles symlink loops safely without infinite traversal (SCN-20)',
        () async {
      final subA = await Directory('${scanRoot.path}/loop_a').create();
      final subB = await Directory('${scanRoot.path}/loop_b').create();
      await File('${subA.path}/real.txt').writeAsString('real-content');
      await Link('${subA.path}/to_b').create(subB.path);
      await Link('${subB.path}/to_a').create(subA.path);

      final scanService = DefaultPersistentScanService(database: db);
      final handle = await scanService.startScan(
        PersistentScanRequest(
          rootPath: scanRoot.path,
          mountPath: scanRoot.path,
          filesystemType: 'ext4',
          homeDirectoryPath: '${tempRoot.path}/home',
          includeSymlinks: true,
        ),
      );
      final result = await handle.result;
      expect(result.status, ScanSessionStatus.completed);

      final realEntry = await indexRepo.getByPath('${subA.path}/real.txt');
      expect(realEntry, isNotNull);
    });

    test('blocks symlink escape into protected location (SAF-03, SAF-04)',
        () async {
      final secret = File('${protectedDir.path}/secret.txt')
        ..writeAsStringSync('top-secret');
      final escapeLink = Link('${scanRoot.path}/escape_link')
        ..createSync(secret.path);

      final plan = await pipeline.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.trash,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(sourcePath: escapeLink.path),
          ],
        ),
      );

      final checks = await pipeline.runChecks(plan);
      expect(checks.passed, isFalse);
      expect(
        checks.blockingIssues.any(
          (i) => i.code == OperationFailureCode.safetyBlocked,
        ),
        isTrue,
      );
      expect(await secret.exists(), isTrue);
    });

    test('deduplicates hard-linked files in physical accounting (SCN-20, IDX-03)',
        () async {
      final payload = List<int>.filled(8192, 65);
      final file1 = File('${scanRoot.path}/hard_orig.bin')
        ..writeAsBytesSync(payload);
      final hardPath = '${scanRoot.path}/hard_link.bin';
      final lnRes = Process.runSync('ln', <String>[file1.path, hardPath]);
      expect(lnRes.exitCode, 0, reason: 'ln failed: ${lnRes.stderr}');

      final scanService = DefaultPersistentScanService(database: db);
      final handle = await scanService.startScan(
        PersistentScanRequest(
          rootPath: scanRoot.path,
          mountPath: scanRoot.path,
          filesystemType: 'ext4',
          homeDirectoryPath: '${tempRoot.path}/home',
        ),
      );
      final result = await handle.result;
      expect(result.status, ScanSessionStatus.completed);

      final e1 = await indexRepo.getByPath(file1.path);
      final e2 = await indexRepo.getByPath(hardPath);
      expect(e1, isNotNull);
      expect(e2, isNotNull);
      expect(e1!.inode, e2!.inode);
      expect(e1.linkCount, greaterThanOrEqualTo(2));

      final accounting = await indexRepo.computeVolumeAccounting(result.volumeId);
      expect(accounting.logicalSizeBytes, 16384);
      expect(accounting.allocatedSizeBytes, lessThanOrEqualTo(8192));
    });

    test('accounts sparse files with logical vs allocated size (IDX-03)',
        () async {
      final sparse = File('${scanRoot.path}/sparse.img');
      final raf = sparse.openSync(mode: FileMode.write);
      try {
        raf.setPositionSync(4 * 1024 * 1024);
        raf.writeByteSync(42);
      } finally {
        raf.closeSync();
      }

      final scanService = DefaultPersistentScanService(database: db);
      final handle = await scanService.startScan(
        PersistentScanRequest(
          rootPath: scanRoot.path,
          mountPath: scanRoot.path,
          filesystemType: 'btrfs',
          homeDirectoryPath: '${tempRoot.path}/home',
        ),
      );
      final result = await handle.result;
      expect(result.status, ScanSessionStatus.completed);

      final entry = await indexRepo.getByPath(sparse.path);
      expect(entry, isNotNull);
      expect(entry!.logicalSizeBytes, 4 * 1024 * 1024 + 1);
      expect(entry.allocatedSizeBytes, lessThan(entry.logicalSizeBytes));
    });

    test('handles odd filenames across scan, move, rename, trash, and undo',
        () async {
      final oddNames = <String>[
        'spaces in name.txt',
        'résumé 日本語 📁.txt',
        'it\'s "quoted".txt',
        '-leading-dash.txt',
        'a..b.tar.gz',
      ];
      for (final name in oddNames) {
        await File('${scanRoot.path}/$name').writeAsString('content:$name');
      }

      final scanService = DefaultPersistentScanService(database: db);
      final handle = await scanService.startScan(
        PersistentScanRequest(
          rootPath: scanRoot.path,
          mountPath: scanRoot.path,
          filesystemType: 'ext4',
          homeDirectoryPath: '${tempRoot.path}/home',
        ),
      );
      final scanResult = await handle.result;
      expect(scanResult.status, ScanSessionStatus.completed);
      for (final name in oddNames) {
        expect(await indexRepo.getByPath('${scanRoot.path}/$name'), isNotNull);
      }

      final movePlan = await pipeline.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: oddNames
              .map(
                (n) => OperationRequestItem(
                  sourcePath: '${scanRoot.path}/$n',
                  destinationPath: '${destRoot.path}/$n',
                ),
              )
              .toList(),
        ),
      );
      final moveRes = await pipeline.executePlan(
        movePlan,
        approval: const OperationApproval(userApproved: true),
      );
      expect(moveRes.status, OperationJournalStatus.completed);
      for (final name in oddNames) {
        expect(await File('${destRoot.path}/$name').exists(), isTrue);
        expect(await File('${scanRoot.path}/$name').exists(), isFalse);
      }

      final undoRes = await pipeline.undoBatch(movePlan.operationId);
      expect(undoRes.fullyReverted, isTrue);
      for (final name in oddNames) {
        expect(
          await File('${scanRoot.path}/$name').readAsString(),
          'content:$name',
        );
      }
    });

    test('reports inaccessible directories and permission errors cleanly (SCN-23)',
        () async {
      final lockedDir = await Directory('${scanRoot.path}/locked_dir').create();
      await File('${lockedDir.path}/hidden.txt').writeAsString('secret');
      await File('${scanRoot.path}/visible.txt').writeAsString('ok');

      // Only run chmod 0000 assertion when not running as root (uid 0 ignores 0000).
      final uidRes = Process.runSync('id', <String>['-u']);
      final isRoot = uidRes.stdout.toString().trim() == '0';
      if (!isRoot) {
        Process.runSync('chmod', <String>['0000', lockedDir.path]);
        chmodToRestore[lockedDir.path] = '0755';

        final scanService = DefaultPersistentScanService(database: db);
        final handle = await scanService.startScan(
          PersistentScanRequest(
            rootPath: scanRoot.path,
            mountPath: scanRoot.path,
            filesystemType: 'ext4',
            homeDirectoryPath: '${tempRoot.path}/home',
          ),
        );
        final scanResult = await handle.result;
        expect(scanResult.errorCount, greaterThanOrEqualTo(1));
        expect(
          await indexRepo.getByPath('${scanRoot.path}/visible.txt'),
          isNotNull,
        );

        final readOnlyDest =
            await Directory('${destRoot.path}/ro_dir').create();
        Process.runSync('chmod', <String>['0555', readOnlyDest.path]);
        chmodToRestore[readOnlyDest.path] = '0755';

        final movePlan = await pipeline.preparePlan(
          OperationRequest(
            kind: PipelineOperationKind.move,
            entryPoint: SafetyEntryPoint.ui,
            items: <OperationRequestItem>[
              OperationRequestItem(
                sourcePath: '${scanRoot.path}/visible.txt',
                destinationPath: '${readOnlyDest.path}/visible.txt',
              ),
            ],
          ),
        );
        final moveRes = await pipeline.executePlan(
          movePlan,
          approval: const OperationApproval(userApproved: true),
          forceCrossDeviceForTest: true,
        );
        expect(moveRes.status, OperationJournalStatus.failed);
        expect(
          moveRes.stepOutcomes.first.failureCode,
          OperationFailureCode.permissionDenied,
        );
        expect(
          await File('${scanRoot.path}/visible.txt').readAsString(),
          'ok',
        );
      }
    });
  });

  group('Filesystem capability matrix: ext4, btrfs, ntfs, exfat, vfat, iso9660 (DRV-06, DRV-07)', () {
    test('models capabilities accurately for ext4, btrfs, ntfs, and exfat', () {
      final ext4 = FilesystemCapabilities.forFilesystem('ext4');
      expect(ext4.supportsPosixPermissions, isTrue);
      expect(ext4.supportsHardLinks, isTrue);
      expect(ext4.supportsSymlinks, isTrue);
      expect(ext4.isCaseSensitive, isTrue);
      expect(ext4.isReadOnly, isFalse);

      final btrfs = FilesystemCapabilities.forFilesystem('btrfs');
      expect(btrfs.supportsPosixPermissions, isTrue);
      expect(btrfs.supportsHardLinks, isTrue);
      expect(btrfs.supportsSymlinks, isTrue);
      expect(btrfs.isCaseSensitive, isTrue);
      expect(btrfs.isReadOnly, isFalse);

      final ntfs = FilesystemCapabilities.forFilesystem('ntfs');
      expect(ntfs.isCaseSensitive, isFalse);
      expect(ntfs.supportsPosixPermissions, isFalse);
      expect(ntfs.supportsHardLinks, isTrue);
      expect(ntfs.forbidsTrailingDotOrSpace, isTrue);
      expect(ntfs.forbiddenFilenameChars, containsAll(<String>[':', '*', '?']));
      expect(ntfs.isReadOnly, isFalse);

      final exfat = FilesystemCapabilities.forFilesystem('exfat');
      expect(exfat.isCaseSensitive, isFalse);
      expect(exfat.supportsPosixPermissions, isFalse);
      expect(exfat.supportsHardLinks, isFalse);
      expect(exfat.supportsSymlinks, isFalse);
      expect(exfat.forbidsTrailingDotOrSpace, isTrue);
      expect(exfat.isReadOnly, isFalse);
    });

    test('BulkRenameService detects case-insensitive collisions on NTFS/exFAT',
        () async {
      final fileA = File('${scanRoot.path}/item_Report.jpg')
        ..writeAsStringSync('1');
      final fileB = File('${scanRoot.path}/item_report.jpg')
        ..writeAsStringSync('2');

      final ntfsRenameService = LocalBulkRenameService(
        operationPipeline: pipeline,
        safetyPolicy: safetyPolicy,
        caseInsensitiveProbe: (_) async => true,
      );

      final preview = await ntfsRenameService.preview(
        <BulkRenameItemInput>[
          BulkRenameItemInput(
            path: fileA.path,
            sizeBytes: 1,
            modifiedAt: DateTime.now(),
          ),
          BulkRenameItemInput(
            path: fileB.path,
            sizeBytes: 1,
            modifiedAt: DateTime.now(),
          ),
        ],
        const BulkRenameRuleConfig(
          findText: 'item_',
        ),
      );

      expect(preview.hasBlockingIssues, isTrue);
      expect(
        preview.items.any(
          (e) => e.issue == RenameIssueKind.caseSensitivityConflict,
        ),
        isTrue,
      );
    });

    test('OperationPipeline blocks writes on read-only mounts (iso9660 / ro)',
        () async {
      final src = File('${scanRoot.path}/ro_test.txt')..writeAsStringSync('ro');
      final roPipeline = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: LocalOperationFileSystem(),
        journalRepository: journalRepo,
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashIndexRepo,
        holdingDirectoryPath: holdingDir.path,
        driveVerifier: (
          String path, {
          int? expectedDeviceId,
          bool requireWritable = false,
        }) async =>
            (
              isAvailable: !requireWritable,
              reason: 'Drive is mounted read-only (iso9660).',
              isReadOnly: true,
            ),
      );

      final plan = await roPipeline.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(
              sourcePath: src.path,
              destinationPath: '${destRoot.path}/ro_test.txt',
            ),
          ],
        ),
      );
      final checks = await roPipeline.runChecks(plan);
      expect(checks.passed, isFalse);
      expect(
        checks.blockingIssues.first.code,
        OperationFailureCode.safetyBlocked,
      );
    });
  });
}
