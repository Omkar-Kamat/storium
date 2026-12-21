import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/developer/data/local_developer_cache_service.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

void main() {
  late Directory tempRoot;
  late Directory homeDir;
  late Directory holdingDir;
  late AppDatabase db;
  late SafeTrashService safeTrashService;
  late LocalDeveloperCacheService service;

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('dev_cache_test_');
    homeDir = Directory('${tempRoot.path}/home')..createSync();
    holdingDir = Directory('${tempRoot.path}/holding')..createSync();

    db = AppDatabase.openInMemory();
    final settingsService = DefaultSettingsService(
      SqliteSettingsRepository(db),
    );
    safeTrashService = DefaultSafeTrashService(
      trashIndexRepository: SqliteTrashIndexRepository(db),
      actionLogRepository: SqliteActionLogRepository(db),
      settingsService: settingsService,
      holdingDirectoryPath: holdingDir.path,
    );
    service = LocalDeveloperCacheService(
      safeTrashService: safeTrashService,
      actionLogRepository: SqliteActionLogRepository(db),
      homeDirectory: homeDir.path,
    );
  });

  tearDown(() async {
    db.close();
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  void initGitRepo(Directory dir, {required bool dirty}) {
    dir.createSync(recursive: true);
    Process.runSync('git', <String>['init'], workingDirectory: dir.path);
    Process.runSync(
      'git',
      <String>['config', 'user.email', 'test@example.com'],
      workingDirectory: dir.path,
    );
    Process.runSync(
      'git',
      <String>['config', 'user.name', 'Test'],
      workingDirectory: dir.path,
    );
    File('${dir.path}/.gitignore').writeAsStringSync('build/\nnode_modules/\n');
    File('${dir.path}/pubspec.yaml').writeAsStringSync('name: sample\n');
    Process.runSync('git', <String>['add', '.'], workingDirectory: dir.path);
    Process.runSync(
      'git',
      <String>['commit', '-m', 'init'],
      workingDirectory: dir.path,
    );
    if (dirty) {
      File('${dir.path}/pubspec.yaml').writeAsStringSync('name: changed\n');
    }
  }

  test('scans project artifacts, enforces dirty-repo safety, and uses 7d Safe Trash',
      () async {
    final cleanRepoDir = Directory('${tempRoot.path}/clean_app');
    initGitRepo(cleanRepoDir, dirty: false);
    final cleanBuild = Directory('${cleanRepoDir.path}/build')..createSync();
    File('${cleanBuild.path}/app.bin')
        .writeAsBytesSync(List<int>.filled(1024, 1));

    final dirtyRepoDir = Directory('${tempRoot.path}/dirty_app');
    initGitRepo(dirtyRepoDir, dirty: true);
    final dirtyBuild = Directory('${dirtyRepoDir.path}/build')..createSync();
    File('${dirtyBuild.path}/app.bin')
        .writeAsBytesSync(List<int>.filled(2048, 2));

    final repos = <GitRepoInfo>[
      GitRepoInfo(
        name: 'clean_app',
        path: cleanRepoDir.path,
        projectType: ProjectType.flutterDart,
        currentBranch: 'main',
        remoteName: null,
        remoteUrl: null,
        lastCommitDate: DateTime.now().subtract(const Duration(days: 120)),
        uncommittedCount: 0,
        unpushedCommits: 0,
        commitsBehind: 0,
        sizeBytes: 4096,
        regenerableBytes: 1024,
        regenerableDirs: const <String>['build'],
      ),
      GitRepoInfo(
        name: 'dirty_app',
        path: dirtyRepoDir.path,
        projectType: ProjectType.flutterDart,
        currentBranch: 'main',
        remoteName: null,
        remoteUrl: null,
        lastCommitDate: DateTime.now().subtract(const Duration(days: 120)),
        uncommittedCount: 1,
        unpushedCommits: 0,
        commitsBehind: 0,
        sizeBytes: 4096,
        regenerableBytes: 2048,
        regenerableDirs: const <String>['build'],
      ),
    ];

    final artifacts = await service.scanProjectArtifacts(repos);
    expect(artifacts, hasLength(2));

    final cleanArtifact =
        artifacts.firstWhere((a) => a.repoName == 'clean_app');
    final dirtyArtifact =
        artifacts.firstWhere((a) => a.repoName == 'dirty_app');
    expect(cleanArtifact.isSafeByDefault, isTrue);
    expect(cleanArtifact.rebuildCommand, contains('flutter build'));
    expect(dirtyArtifact.isSafeByDefault, isFalse);

    // Dry run for stale projects skips dirty repo by default.
    final dryRun = service.planStaleProjectCleanup(
      repos: repos,
      artifacts: artifacts,
      notTouchedInDays: 90,
    );
    expect(dryRun.eligibleItems.map((e) => e.repoName), <String>['clean_app']);
    expect(
      dryRun.skippedDirtyItems.map((e) => e.repoName),
      <String>['dirty_app'],
    );

    // Attempting to clean dirty artifact without confirmation is refused.
    final refused = await service.cleanProjectArtifacts(
      <ProjectArtifact>[dirtyArtifact],
    );
    expect(refused.cleanedCount, 0);
    expect(refused.failures, hasLength(1));
    expect(dirtyBuild.existsSync(), isTrue);

    // Attempting to clean .git is always refused.
    final gitRefused = await service.cleanProjectArtifacts(<ProjectArtifact>[
      ProjectArtifact(
        id: 'git',
        repoPath: cleanRepoDir.path,
        repoName: 'clean_app',
        projectType: ProjectType.flutterDart,
        dirName: '.git',
        path: '${cleanRepoDir.path}/.git',
        kind: DeveloperArtifactKind.projectCache,
        sizeBytes: 100,
        lastActivity: null,
        rebuildCommand: 'none',
        isGitClean: true,
      ),
    ]);
    expect(gitRefused.cleanedCount, 0);
    expect(Directory('${cleanRepoDir.path}/.git').existsSync(), isTrue);

    // Cleaning clean artifact moves it to Safe Trash with 7-day dev retention.
    final result = await service.cleanProjectArtifacts(
      <ProjectArtifact>[cleanArtifact],
    );
    expect(result.cleanedCount, 1);
    expect(result.freedBytes, 1024);
    expect(result.retentionDaysUsed, 7);
    expect(cleanBuild.existsSync(), isFalse);
    expect(
      result.trashedEntries.single.expiresAt
          .difference(result.trashedEntries.single.deletedAt)
          .inDays,
      7,
    );

    // Undo restores the build directory.
    await service.undoLastTrash();
    expect(cleanBuild.existsSync(), isTrue);
  });

  test('scans global caches and keeps newest SDK version untouched', () async {
    final npmDir = Directory('${homeDir.path}/.npm')..createSync(recursive: true);
    File('${npmDir.path}/pkg.tgz').writeAsBytesSync(List<int>.filled(512, 7));

    final v18 = Directory('${homeDir.path}/.nvm/versions/node/v18.0.0')
      ..createSync(recursive: true);
    final v20 = Directory('${homeDir.path}/.nvm/versions/node/v20.0.0')
      ..createSync(recursive: true);
    final oldFile = File('${v18.path}/node')..writeAsBytesSync(<int>[1, 2, 3]);
    oldFile.setLastModifiedSync(DateTime(2024));
    final newFile = File('${v20.path}/node')..writeAsBytesSync(<int>[1, 2, 3]);
    newFile.setLastModifiedSync(DateTime(2026, 12));

    final caches = await service.scanGlobalCaches();
    expect(caches.any((c) => c.id == 'npm-cache'), isTrue);
    // Only older v18 is offered; v20 is preserved.
    expect(caches.any((c) => c.path == v18.path), isTrue);
    expect(caches.any((c) => c.path == v20.path), isFalse);

    await service.setDevArtifactRetentionDays(3);
    expect(await service.getDevArtifactRetentionDays(), 3);

    final cleanResult = await service.cleanGlobalCaches(
      caches.where((c) => c.id == 'npm-cache').toList(),
    );
    expect(cleanResult.cleanedCount, 1);
    expect(cleanResult.retentionDaysUsed, 3);
    expect(npmDir.existsSync(), isFalse);
  });
}
