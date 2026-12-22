import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_cache_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/safe_trash_file_system.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_duplicate_service.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/data/isolate_storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/developer/data/dependency_command_runner.dart';
import 'package:storage_keeper/features/developer/data/docker_inspector.dart';
import 'package:storage_keeper/features/developer/data/local_dependency_manager_service.dart';
import 'package:storage_keeper/features/developer/domain/dependency_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

class _FakeDiskSpaceProvider implements DiskSpaceProvider {
  @override
  Future<DiskVolumeStats> getVolumeStats(String targetPath) async {
    return const DiskVolumeStats(
      totalBytes: 100 * 1024 * 1024 * 1024,
      usedBytes: 40 * 1024 * 1024 * 1024,
      freeBytes: 60 * 1024 * 1024 * 1024,
      mountPath: '/',
    );
  }
}

class _FullDiskExdevFileSystem implements SafeTrashFileSystem {
  _FullDiskExdevFileSystem(this._inner);

  final SafeTrashFileSystem _inner;

  @override
  Future<int?> availableSpaceBytes(String directoryPath) async => 64;

  @override
  Future<void> copyDirectory(String sourcePath, String destinationPath) =>
      _inner.copyDirectory(sourcePath, destinationPath);

  @override
  Future<void> copyFile(String sourcePath, String destinationPath) =>
      _inner.copyFile(sourcePath, destinationPath);

  @override
  Future<void> deleteDirectory(String path) => _inner.deleteDirectory(path);

  @override
  Future<void> deleteFile(String path) => _inner.deleteFile(path);

  @override
  Future<void> writeString(String path, String contents) =>
      _inner.writeString(path, contents);

  @override
  Future<int> directorySize(String path) => _inner.directorySize(path);

  @override
  Future<void> ensureDirectory(String path) => _inner.ensureDirectory(path);

  @override
  Future<FileSystemEntityType> entityType(
    String path, {
    bool followLinks = false,
  }) =>
      _inner.entityType(path, followLinks: followLinks);

  @override
  Future<bool> exists(String path) => _inner.exists(path);

  @override
  Future<int> fileSize(String path) => _inner.fileSize(path);

  @override
  Future<void> rename(String sourcePath, String destinationPath) async {
    throw const FileSystemException(
      'Invalid cross-device link',
      '',
      OSError('EXDEV', 18),
    );
  }

  @override
  Future<bool> verifyDirectoryIdentical(String firstPath, String secondPath) =>
      _inner.verifyDirectoryIdentical(firstPath, secondPath);

  @override
  Future<bool> verifyIdentical(String firstPath, String secondPath) =>
      _inner.verifyIdentical(firstPath, secondPath);
}

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late SqliteActionLogRepository actionLogRepo;
  late SqliteTrashIndexRepository trashIndexRepo;
  late SqliteScanCacheRepository scanCacheRepo;
  late DefaultSettingsService settingsService;
  late DefaultSafeTrashService safeTrash;
  final lockedDirs = <Directory>[];

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('storium_hardening_test_');
    db = AppDatabase.openInMemory();
    actionLogRepo = SqliteActionLogRepository(db);
    trashIndexRepo = SqliteTrashIndexRepository(db);
    scanCacheRepo = SqliteScanCacheRepository(db);
    settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    safeTrash = DefaultSafeTrashService(
      actionLogRepository: actionLogRepo,
      trashIndexRepository: trashIndexRepo,
      settingsService: settingsService,
      holdingDirectoryPath: '${tempDir.path}/holding',
    );
  });

  tearDown(() {
    for (final dir in lockedDirs) {
      if (dir.existsSync()) {
        Process.runSync('chmod', ['755', dir.path]);
      }
    }
    lockedDirs.clear();
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Failure cases & safety guards', () {
    test('SafeFileMover rejects missing files and directories', () async {
      final mover = SafeFileMover(actionLogRepository: actionLogRepo);
      await expectLater(
        mover.moveFile(
          sourcePath: '${tempDir.path}/does_not_exist.txt',
          destinationDir: '${tempDir.path}/dest',
        ),
        throwsA(isA<SafeMoveException>()),
      );

      final subDir = Directory('${tempDir.path}/subdir')..createSync();
      await expectLater(
        mover.moveFile(
          sourcePath: subDir.path,
          destinationDir: '${tempDir.path}/dest',
        ),
        throwsA(isA<SafeMoveException>()),
      );
    });

    test('LocalDependencyManagerService refuses revert when HEAD changed and rejects leading-dash package names', () async {
      final repoDir = Directory('${tempDir.path}/repo')..createSync();
      File('${repoDir.path}/pubspec.yaml').writeAsStringSync('name: test_app\n');
      final repo = GitRepoInfo(
        name: 'repo',
        path: repoDir.path,
        projectType: ProjectType.flutterDart,
        currentBranch: 'main',
        remoteName: 'origin',
        remoteUrl: null,
        lastCommitDate: DateTime(2026),
        uncommittedCount: 0,
        unpushedCommits: 0,
        commitsBehind: 0,
        sizeBytes: 100,
        regenerableBytes: 0,
        regenerableDirs: const [],
      );

      var resetCalled = false;
      final depService = LocalDependencyManagerService(
        actionLogRepository: actionLogRepo,
        commandRunner: (exe, args, {required workingDirectory, environment}) async {
          if (exe == 'git' && args.contains('reset')) {
            resetCalled = true;
          }
          if (exe == 'git' && args[0] == 'rev-parse' && args[1] == '--abbrev-ref') {
            return const DependencyCommandResult(
              exitCode: 0,
              stdout: 'other-feature-branch\n',
              stderr: '',
            );
          }
          return const DependencyCommandResult(exitCode: 0, stdout: '', stderr: '');
        },
      );

      final revertRes = await depService.revertDependencyUpdate(
        repo: repo,
        previousResult: DependencyUpdateResult(
          repoPath: repo.path,
          packageName: 'http',
          targetVersion: '1.2.0',
          succeeded: true,
          branchName: 'chore/update-http-1.2.0',
          previousBranch: 'main',
        ),
      );
      expect(revertRes.reverted, isFalse);
      expect(resetCalled, isFalse);

      final badPkgRes = await depService.updateDependencyOnNewBranch(
        repo: repo,
        dependency: const ProjectDependency(
          name: '--evil-flag',
          currentVersion: '1.0.0',
          latestVersion: '2.0.0',
          updateSeverity: UpdateSeverity.major,
        ),
      );
      expect(badPkgRes.succeeded, isFalse);
      expect(badPkgRes.refusalReason, isNotNull);
    });

    test('DockerInspector rejects leading-dash removal arguments', () async {
      const inspector = DockerInspector();
      await expectLater(
        inspector.removeItem(
          const GlobalCacheItem(
            id: 'docker-volume--bad',
            name: 'bad',
            categoryLabel: 'Docker',
            path: '--force',
            kind: DeveloperArtifactKind.dockerVolume,
            sizeBytes: 0,
            lastActivity: null,
            rebuildCommand: '',
            dockerCommand: 'docker',
            dockerArgs: <String>['volume', 'rm', '--force'],
          ),
        ),
        throwsArgumentError,
      );
    });
  });

  group('Full disk (ENOSPC) handling', () {
    test('SafeTrashService aborts cross-device move when disk space is insufficient', () async {
      final source = File('${tempDir.path}/large.bin')
        ..writeAsBytesSync(Uint8List(4096));
      final fullDiskTrash = DefaultSafeTrashService(
        actionLogRepository: actionLogRepo,
        trashIndexRepository: trashIndexRepo,
        settingsService: settingsService,
        holdingDirectoryPath: '${tempDir.path}/holding_full',
        fileSystem: _FullDiskExdevFileSystem(const LocalSafeTrashFileSystem()),
      );

      await expectLater(
        fullDiskTrash.moveToHolding(source.path),
        throwsA(isA<SafeTrashException>()),
      );
      expect(source.existsSync(), isTrue);
      expect(await safeTrash.listActive(), isEmpty);
    });
  });

  group('Unreadable files & directories', () {
    test('IsolateStorageScanner and LocalDuplicateService skip chmod 000 directories without crashing', () async {
      final readableDir = Directory('${tempDir.path}/readable')..createSync();
      File('${readableDir.path}/a.txt').writeAsStringSync('duplicate payload');
      File('${readableDir.path}/b.txt').writeAsStringSync('duplicate payload');

      final secretDir = Directory('${tempDir.path}/locked')..createSync();
      File('${secretDir.path}/hidden.txt').writeAsStringSync('secret');
      Process.runSync('chmod', ['000', secretDir.path]);
      lockedDirs.add(secretDir);

      final scanner = IsolateStorageScanner(
        scanCacheRepository: scanCacheRepo,
        settingsService: settingsService,
        diskSpaceProvider: _FakeDiskSpaceProvider(),
        defaultRootPath: tempDir.path,
      );
      final snapshot = await scanner.startScan(rootPath: tempDir.path).result;
      expect(snapshot.totalFiles, 2);

      final dupService = LocalDuplicateService(
        safeTrashService: safeTrash,
        settingsService: settingsService,
      );
      final dupResult = await dupService.scanDuplicates(rootPath: tempDir.path);
      expect(dupResult.exactGroups, hasLength(1));
    });
  });

  group('Huge folders & concurrent file changes', () {
    test('IsolateStorageScanner handles 10,000 files across 100 folders', () async {
      final hugeRoot = Directory('${tempDir.path}/huge')..createSync();
      for (var d = 0; d < 100; d++) {
        final sub = Directory('${hugeRoot.path}/d_$d')..createSync();
        for (var f = 0; f < 100; f++) {
          File('${sub.path}/f_$f.txt').writeAsStringSync('x');
        }
      }

      final scanner = IsolateStorageScanner(
        scanCacheRepository: scanCacheRepo,
        settingsService: settingsService,
        diskSpaceProvider: _FakeDiskSpaceProvider(),
        defaultRootPath: hugeRoot.path,
      );
      final snapshot = await scanner.startScan(rootPath: hugeRoot.path).result;
      expect(snapshot.totalFiles, 10000);
    });

    test('IsolateStorageScanner tolerates files deleted mid-scan', () async {
      final mutRoot = Directory('${tempDir.path}/mutating')..createSync();
      final files = <File>[];
      for (var i = 0; i < 400; i++) {
        final sub = Directory('${mutRoot.path}/sub_${i ~/ 20}')
          ..createSync(recursive: true);
        final file = File('${sub.path}/item_$i.txt')..writeAsStringSync('data');
        files.add(file);
      }

      final scanner = IsolateStorageScanner(
        scanCacheRepository: scanCacheRepo,
        settingsService: settingsService,
        diskSpaceProvider: _FakeDiskSpaceProvider(),
        defaultRootPath: mutRoot.path,
      );
      final session = scanner.startScan(rootPath: mutRoot.path);
      unawaited(
        Future<void>.delayed(Duration.zero, () {
          for (var i = 200; i < 300; i++) {
            if (files[i].existsSync()) {
              files[i].deleteSync();
            }
          }
        }),
      );

      final snapshot = await session.result;
      expect(snapshot.totalFiles, greaterThanOrEqualTo(0));
    });
  });

  group('Unusual file names', () {
    test('SafeTrashService, SafeFileMover, and LocalDuplicateService handle spaces, quotes, Unicode, newlines, and leading dashes', () async {
      final workDir = Directory('${tempDir.path}/unusual')..createSync();
      final destDir = Directory('${tempDir.path}/unusual_dest')..createSync();
      final names = <String>[
        'file with spaces.txt',
        "single'quote\"double.txt",
        'résumé 📸 2026.txt',
        '-rf.txt',
        'line1\nline2.txt',
      ];

      final mover = SafeFileMover(actionLogRepository: actionLogRepo);
      for (final name in names) {
        final file = File('${workDir.path}/$name')
          ..writeAsStringSync('content:$name');
        final trashEntry = await safeTrash.moveToHolding(file.path);
        expect(file.existsSync(), isFalse);
        await safeTrash.restore(trashEntry);
        expect(file.existsSync(), isTrue);

        final moveRec = await mover.moveFile(
          sourcePath: file.path,
          destinationDir: destDir.path,
        );
        expect(File(moveRec.destinationPath).existsSync(), isTrue);
        await mover.undoMove(moveRec);
        expect(file.existsSync(), isTrue);
      }

      // Also verify duplicate detection on leading-dash and Unicode files.
      File('${workDir.path}/-copy.txt').writeAsStringSync('same-unusual-bytes');
      File('${workDir.path}/📸-copy.txt').writeAsStringSync('same-unusual-bytes');

      final dupService = LocalDuplicateService(
        safeTrashService: safeTrash,
        settingsService: settingsService,
      );
      final dupResult = await dupService.scanDuplicates(rootPath: workDir.path);
      expect(dupResult.exactGroups, hasLength(1));
    });
  });
}
