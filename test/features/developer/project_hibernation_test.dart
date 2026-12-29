import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';
import 'package:storage_keeper/core/database/repositories/operation_journal_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/operations/index_operation_updater.dart';
import 'package:storage_keeper/core/operations/operation_file_system.dart';
import 'package:storage_keeper/core/operations/operation_models.dart';
import 'package:storage_keeper/core/operations/operation_pipeline.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/developer/data/dependency_command_runner.dart';
import 'package:storage_keeper/features/developer/data/local_developer_cache_service.dart';
import 'package:storage_keeper/features/developer/data/local_developer_repo_service.dart';
import 'package:storage_keeper/features/developer/data/project_protection_guard.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_service.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_repo_service.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/developer/ui/project_hibernation_view.dart';
import 'package:storage_keeper/features/storage/domain/storage_explorer_models.dart';
import 'package:storage_keeper/features/storage/domain/storage_explorer_service.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_page.dart';

class _FakeExplorerService implements StorageExplorerService {
  @override
  Future<String> resolveRootPath() async => '/';

  @override
  Future<ExplorerViewSnapshot> browse({
    String? rootPath,
    String? folderPath,
    StorageCategory? categoryFilter,
    ExplorerSizeFilter sizeFilter = ExplorerSizeFilter.any,
    ExplorerAgeFilter ageFilter = ExplorerAgeFilter.any,
    String? locationFilter,
    String searchQuery = '',
    ExplorerSortField sortField = ExplorerSortField.size,
    ExplorerSortDirection sortDirection = ExplorerSortDirection.descending,
    bool forceReloadIndex = false,
  }) async {
    return const ExplorerViewSnapshot(
      rootPath: '/',
      currentPath: '/',
      totalScannedBytes: 500,
      totalFileCount: 0,
      volumeStats: DiskVolumeStats(
        totalBytes: 1000,
        usedBytes: 500,
        freeBytes: 500,
        mountPath: '/',
      ),
      breadcrumbs: [],
      categories: [],
      entries: [],
    );
  }

  @override
  Future<List<ExplorerEntry>> collectFilesForReview(
    ExplorerEntry entry, {
    int limit = 200,
  }) async =>
      entry.isFolder ? const <ExplorerEntry>[] : <ExplorerEntry>[entry];

  @override
  Future<ExplorerPreviewData> loadPreview(ExplorerEntry entry) async =>
      ExplorerPreviewData(kind: ExplorerPreviewKind.none, path: entry.path);

  @override
  Future<bool> showInFolder(String path) async => true;

  @override
  Future<void> addToProtectedLocations(String path, {String? label}) async {}

  @override
  Future<void> removeFromProtectedLocations(String path) async {}

  @override
  Future<TrashIndexEntry> moveToRecovery(String path) async {
    return TrashIndexEntry(
      id: 1,
      originalPath: path,
      holdingPath: path,
      sizeBytes: 0,
      deletedAt: DateTime(2026),
      expiresAt: DateTime(2026, 2),
      actionLogId: 1,
    );
  }

  @override
  Future<TrashRestoreResult> undoMoveToRecovery(TrashIndexEntry entry) async =>
      TrashRestoreResult.restored(
        entry: entry,
        restoredPath: entry.originalPath,
      );
}

class _FakeDevRepoService implements DeveloperRepoService {
  _FakeDevRepoService(this.folders, this.repos);

  final List<String> folders;
  final List<GitRepoInfo> repos;

  @override
  Future<List<String>> loadScanFolders() async => folders;

  @override
  Future<void> saveScanFolders(List<String> f) async {}

  @override
  Future<String?> pickScanFolder() async => null;

  @override
  Future<DeveloperScanResult?> loadCachedResult() async => DeveloperScanResult(
        scanFolders: folders,
        repositories: repos,
        scannedAt: DateTime(2026, 12, 22),
      );

  @override
  Future<DeveloperScanResult> discoverProjectsFromIndex({
    List<String> folders = const <String>[],
  }) =>
      scanRepositories(folders);

  @override
  Future<DeveloperScanResult> scanRepositories(
    List<String> f, {
    DeveloperScanProgressCallback? onProgress,
  }) async {
    return DeveloperScanResult(
      scanFolders: f,
      repositories: repos,
      scannedAt: DateTime(2026, 12, 22),
    );
  }
}

void main() {
  late Directory tempRoot;
  late Directory homeDir;
  late Directory holdingDir;
  late AppDatabase db;
  late SettingsService settingsService;
  late SafeTrashService safeTrashService;
  late List<String> executedCommands;
  late LocalDeveloperCacheService service;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('proj_hibernation_test_');
    homeDir = Directory('${tempRoot.path}/home')..createSync();
    holdingDir = Directory('${tempRoot.path}/holding')..createSync();
    db = AppDatabase.openInMemory();
    settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    safeTrashService = DefaultSafeTrashService(
      trashIndexRepository: SqliteTrashIndexRepository(db),
      actionLogRepository: SqliteActionLogRepository(db),
      settingsService: settingsService,
      holdingDirectoryPath: holdingDir.path,
    );
    executedCommands = <String>[];
    service = LocalDeveloperCacheService(
      safeTrashService: safeTrashService,
      actionLogRepository: SqliteActionLogRepository(db),
      settingsService: settingsService,
      homeDirectory: homeDir.path,
      processRunner: (
        executable,
        args, {
        required workingDirectory,
        environment,
      }) async {
        executedCommands.add('$executable ${args.join(' ')} @ $workingDirectory');
        return const DependencyCommandResult(
          exitCode: 0,
          stdout: 'Restored packages.',
          stderr: '',
        );
      },
    );
  });

  tearDown(() {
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
    File('${dir.path}/.gitignore').writeAsStringSync(
      'node_modules/\n.dart_tool/\nbuild/\n',
    );
    File('${dir.path}/pubspec.yaml').writeAsStringSync('name: sample_app\n');
    File('${dir.path}/pubspec.lock').writeAsStringSync('packages: {}\n');
    Directory('${dir.path}/lib').createSync();
    File('${dir.path}/lib/main.dart').writeAsStringSync('void main() {}\n');
    File('${dir.path}/notes.txt').writeAsStringSync('User notes\n');
    Process.runSync('git', <String>['add', '.'], workingDirectory: dir.path);
    Process.runSync(
      'git',
      <String>['commit', '-m', 'init'],
      workingDirectory: dir.path,
    );
    if (dirty) {
      File('${dir.path}/lib/main.dart').writeAsStringSync('void main() { }\n');
    }
  }

  test(
      'hibernates only verified regenerable items, preserves source/git/manifests/locks/user files, and blocks uncommitted unless confirmed',
      () async {
    final cleanDir = Directory('${tempRoot.path}/clean_app');
    final dirtyDir = Directory('${tempRoot.path}/dirty_app');
    initGitRepo(cleanDir, dirty: false);
    initGitRepo(dirtyDir, dirty: true);

    Directory('${cleanDir.path}/build').createSync();
    File('${cleanDir.path}/build/app.bin').writeAsBytesSync(List.filled(4096, 1));
    Directory('${cleanDir.path}/.dart_tool').createSync();
    File('${cleanDir.path}/.dart_tool/package_config.json')
        .writeAsStringSync('{}');

    Directory('${dirtyDir.path}/node_modules').createSync();
    File('${dirtyDir.path}/node_modules/pkg.js')
        .writeAsBytesSync(List.filled(2048, 2));

    final repos = <GitRepoInfo>[
      GitRepoInfo(
        name: 'clean_app',
        path: cleanDir.path,
        projectType: ProjectType.flutterDart,
        currentBranch: 'main',
        remoteName: 'origin',
        remoteUrl: 'https://example.com/clean.git',
        lastCommitDate: DateTime(2025, 1, 10),
        uncommittedCount: 0,
        unpushedCommits: 1,
        commitsBehind: 0,
        sizeBytes: 100000,
        regenerableBytes: 4096,
        regenerableDirs: const <String>['build', '.dart_tool'],
      ),
      GitRepoInfo(
        name: 'dirty_app',
        path: dirtyDir.path,
        projectType: ProjectType.node,
        currentBranch: 'main',
        remoteName: null,
        remoteUrl: null,
        lastCommitDate: DateTime(2025, 1, 10),
        uncommittedCount: 1,
        unpushedCommits: 0,
        commitsBehind: 0,
        sizeBytes: 50000,
        regenerableBytes: 2048,
        regenerableDirs: const <String>['node_modules'],
      ),
    ];

    final artifacts = await service.scanProjectArtifacts(repos);
    final summaries = service.buildProjectSummaries(
      repos: repos,
      artifacts: artifacts,
    );

    expect(summaries, hasLength(2));
    final cleanSummary = summaries.firstWhere((s) => s.repo.name == 'clean_app');
    final dirtySummary = summaries.firstWhere((s) => s.repo.name == 'dirty_app');

    expect(cleanSummary.gitStatusWarnings, contains('1 unpushed commit'));
    expect(dirtySummary.hasUncommittedChanges, isTrue);
    expect(dirtySummary.gitStatusWarnings, contains('1 uncommitted change'));

    // Attempt to hibernate both without confirming uncommitted changes:
    final blockedResult = await service.hibernateProjects(summaries);
    expect(blockedResult.cleanedCount, 2); // build + .dart_tool from clean_app
    expect(blockedResult.failures, hasLength(1));
    expect(blockedResult.failures.first.reason, contains('Blocked'));
    expect(Directory('${dirtyDir.path}/node_modules').existsSync(), isTrue);

    // Verify clean_app preserved source, .git, manifests, lock files, user files
    expect(Directory('${cleanDir.path}/.git').existsSync(), isTrue);
    expect(File('${cleanDir.path}/pubspec.yaml').existsSync(), isTrue);
    expect(File('${cleanDir.path}/pubspec.lock').existsSync(), isTrue);
    expect(File('${cleanDir.path}/lib/main.dart').existsSync(), isTrue);
    expect(File('${cleanDir.path}/notes.txt').existsSync(), isTrue);
    expect(Directory('${cleanDir.path}/build').existsSync(), isFalse);
    expect(Directory('${cleanDir.path}/.dart_tool').existsSync(), isFalse);

    // Restoration commands persisted and runnable with approval
    final persisted = await service.loadHibernatedProjects();
    expect(persisted, hasLength(1));
    expect(persisted.first.repoName, 'clean_app');
    expect(
      persisted.first.restorationCommands.map((c) => c.displayCommand),
      containsAll(<String>['flutter pub get', 'flutter build linux --debug']),
    );

    final restoreCmd = persisted.first.restorationCommands.firstWhere(
      (c) => c.isSupported,
    );
    final runResult = await service.runRestorationCommand(
      cleanDir.path,
      restoreCmd,
    );
    expect(runResult.succeeded, isTrue);
    expect(executedCommands, hasLength(1));

    // Confirm uncommitted changes on dirty_app -> succeeds
    final confirmedResult = await service.hibernateProjects(
      <HibernationProjectSummary>[dirtySummary],
      confirmedUncommitted: true,
    );
    expect(confirmedResult.cleanedCount, 1);
    expect(Directory('${dirtyDir.path}/node_modules').existsSync(), isFalse);
  });

  testWidgets(
      'StorageExplorerPage shows Hibernation module only when dev folders are chosen',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final explorerController =
        StorageExplorerController(service: _FakeExplorerService());
    final cacheController = DeveloperCacheController(service: service);

    // 1. No dev folders chosen -> Hibernation segment is hidden
    final emptyDevController = DeveloperController(
      service: _FakeDevRepoService(const <String>[], const <GitRepoInfo>[]),
    );
    await emptyDevController.initialize();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StorageExplorerPage(
            controller: explorerController,
            developerController: emptyDevController,
            hibernationController: cacheController,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Hibernation'), findsNothing);

    // 2. Dev folders chosen -> Hibernation segment appears
    final activeDevController = DeveloperController(
      service: _FakeDevRepoService(
        <String>[tempRoot.path],
        const <GitRepoInfo>[],
      ),
    );
    await activeDevController.initialize();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StorageExplorerPage(
            controller: explorerController,
            developerController: activeDevController,
            hibernationController: cacheController,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Hibernation'), findsOneWidget);
  });

  testWidgets(
      'ProjectHibernationView blocks uncommitted project until confirmed and runs supported restoration command with approval',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final repo = GitRepoInfo(
      name: 'dirty_widget_app',
      path: '/code/dirty_widget_app',
      projectType: ProjectType.flutterDart,
      currentBranch: 'main',
      remoteName: 'origin',
      remoteUrl: 'https://example.com/dirty.git',
      lastCommitDate: DateTime(2025),
      uncommittedCount: 1,
      unpushedCommits: 0,
      commitsBehind: 0,
      sizeBytes: 10240,
      regenerableBytes: 1024,
      regenerableDirs: const <String>['build'],
    );

    final widgetCacheService = _FakeWidgetHibernationService(repo);
    final cacheController = DeveloperCacheController(service: widgetCacheService);
    await cacheController.scanAll(<GitRepoInfo>[repo]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ProjectHibernationView(
              controller: cacheController,
              repositories: <GitRepoInfo>[repo],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('dirty_widget_app'), findsOneWidget);
    expect(find.text('1 uncommitted change'), findsOneWidget);

    // Click Hibernate -> confirm button is disabled until checkbox is checked
    await tester.tap(find.text('Hibernate'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Hibernation is blocked by default'),
      findsOneWidget,
    );
    final hibernateBtn = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Hibernate project'),
    );
    expect(hibernateBtn.onPressed, isNull);

    // Check confirmation checkbox and proceed
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hibernate project'));
    await tester.pumpAndSettle();

    // Restoration manifests appear after hibernation
    expect(find.text('Restoration Manifests'), findsOneWidget);
    expect(find.text('flutter build linux --debug'), findsOneWidget);

    // Run supported command with explicit approval
    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Restoring may need network access'),
      findsWidgets,
    );
    await tester.tap(find.text('Approve & run'));
    await tester.pumpAndSettle();

    expect(widgetCacheService.executedCommands, hasLength(1));
    expect(
      find.textContaining('Restoration succeeded: flutter build linux --debug'),
      findsOneWidget,
    );
  });

  test(
    'discovers supported projects from shared index with ecosystem, size, and activity (DEV-01, DEV-02)',
    () async {
      final indexRepo = SqliteUnifiedIndexRepository(db);
      final volRepo = SqliteIndexVolumeRepository(db);
      final nowMs = DateTime(2026, 12, 29).millisecondsSinceEpoch;
      final vol = await volRepo.upsertVolume(
        IndexVolume(
          volumeKey: 'vol-dev-test',
          mountPath: '/',
          filesystemType: 'ext4',
          lastSeenAt: nowMs,
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      );
      final projectDir = Directory('${tempRoot.path}/node_indexed_app')
        ..createSync(recursive: true);
      File('${projectDir.path}/package.json').writeAsStringSync('{"name":"x"}');
      final nodeModules = Directory('${projectDir.path}/node_modules')
        ..createSync();
      File('${nodeModules.path}/pkg.js').writeAsStringSync('module.exports={}');

      final rootEntry = await indexRepo.upsertEntry(
        IndexEntry(
          volumeId: vol.id!,
          path: projectDir.path,
          name: 'node_indexed_app',
          entryKind: IndexEntryKind.directory,
          deviceId: 1,
          inode: 100,
          modifiedAt: DateTime(2026, 12, 20).millisecondsSinceEpoch,
          scanGeneration: 1,
          indexedAt: nowMs,
        ),
      );
      await indexRepo.upsertDirectoryAggregate(
        IndexDirectoryAggregate(
          directoryId: rootEntry.id!,
          volumeId: vol.id!,
          computedAt: nowMs,
          logicalSizeBytes: 8192,
          allocatedSizeBytes: 8192,
          directFileCount: 1,
          directDirCount: 1,
          recursiveFileCount: 2,
          recursiveDirCount: 1,
        ),
      );
      await indexRepo.upsertEntry(
        IndexEntry(
          volumeId: vol.id!,
          parentId: rootEntry.id,
          path: '${projectDir.path}/package.json',
          name: 'package.json',
          entryKind: IndexEntryKind.file,
          category: 'code',
          deviceId: 1,
          inode: 101,
          logicalSizeBytes: 128,
          allocatedSizeBytes: 128,
          modifiedAt: DateTime(2026, 12, 25).millisecondsSinceEpoch,
          scanGeneration: 1,
          indexedAt: nowMs,
        ),
      );
      final nmEntry = await indexRepo.upsertEntry(
        IndexEntry(
          volumeId: vol.id!,
          parentId: rootEntry.id,
          path: nodeModules.path,
          name: 'node_modules',
          entryKind: IndexEntryKind.directory,
          deviceId: 1,
          inode: 102,
          modifiedAt: DateTime(2026, 12, 26).millisecondsSinceEpoch,
          scanGeneration: 1,
          indexedAt: nowMs,
        ),
      );
      await indexRepo.upsertDirectoryAggregate(
        IndexDirectoryAggregate(
          directoryId: nmEntry.id!,
          volumeId: vol.id!,
          computedAt: nowMs,
          logicalSizeBytes: 4096,
          allocatedSizeBytes: 4096,
          directFileCount: 1,
          recursiveFileCount: 1,
        ),
      );

      final repoService = LocalDeveloperRepoService(
        settingsService: settingsService,
        unifiedIndexRepository: indexRepo,
      );
      final discovered = await repoService.discoverProjectsFromIndex(
        folders: <String>[tempRoot.path],
      );

      expect(discovered.repositories, hasLength(1));
      final repo = discovered.repositories.first;
      expect(repo.name, 'node_indexed_app');
      expect(repo.projectType, ProjectType.node);
      expect(repo.sizeBytes, 8192);
      expect(repo.regenerableBytes, 4096);
      expect(repo.regenerableDirs, contains('node_modules'));
      expect(repo.lastCommitDate, isNotNull);
    },
  );

  test(
    'ProjectProtectionGuard blocks source, config, secrets, and repo data (DEV-03, DEV-04)',
    () {
      expect(ProjectProtectionGuard.isProtectedPath('/proj/.git'), isTrue);
      expect(ProjectProtectionGuard.isProtectedPath('/proj/src/main.dart'), isTrue);
      expect(ProjectProtectionGuard.isProtectedPath('/proj/lib/app.dart'), isTrue);
      expect(ProjectProtectionGuard.isProtectedPath('/proj/.env'), isTrue);
      expect(ProjectProtectionGuard.isProtectedPath('/proj/.env.local'), isTrue);
      expect(ProjectProtectionGuard.isProtectedPath('/proj/cert.pem'), isTrue);
      expect(ProjectProtectionGuard.isProtectedPath('/proj/private.key'), isTrue);
      expect(ProjectProtectionGuard.isProtectedPath('/proj/credentials.json'), isTrue);
      expect(ProjectProtectionGuard.isProtectedPath('/proj/tsconfig.json'), isTrue);
      expect(ProjectProtectionGuard.isProtectedPath('/proj/pubspec.yaml'), isTrue);

      final dirtyArtifactDir = Directory('${tempRoot.path}/secret_app/node_modules')
        ..createSync(recursive: true);
      File('${dirtyArtifactDir.path}/.env').writeAsStringSync('SECRET=1');
      expect(
        ProjectProtectionGuard.isSafeRegenerableArtifact(
          projectType: ProjectType.node,
          dirName: 'node_modules',
          dirPath: dirtyArtifactDir.path,
        ),
        isFalse,
      );
    },
  );

  test(
    'OperationPipeline hibernation plan, manifest states, and Wake Project approval flow (DEV-05 to DEV-09)',
    () async {
      final projectDir = Directory('${tempRoot.path}/wake_flutter_app')
        ..createSync(recursive: true);
      File('${projectDir.path}/pubspec.yaml').writeAsStringSync('name: wake_app');
      Directory('${projectDir.path}/lib').createSync();
      File('${projectDir.path}/lib/main.dart').writeAsStringSync('void main() {}');
      final dartTool = Directory('${projectDir.path}/.dart_tool')..createSync();
      File('${dartTool.path}/package_config.json').writeAsStringSync('{}');
      final buildDir = Directory('${projectDir.path}/build')..createSync();
      File('${buildDir.path}/app.bin').writeAsBytesSync(List<int>.filled(512, 7));

      final indexRepo = SqliteUnifiedIndexRepository(db);
      final journalRepo = SqliteOperationJournalRepository(db);
      final trashRepo = SqliteTrashIndexRepository(db);
      final actionRepo = SqliteActionLogRepository(db);
      final safetyPolicy = DefaultSafetyPolicy(
        settingsService: settingsService,
        homeDirectoryPath: tempRoot.path,
      );
      final pipeline = DefaultOperationPipeline(
        safetyPolicy: safetyPolicy,
        fileSystem: LocalOperationFileSystem(),
        holdingDirectoryPath: holdingDir.path,
        journalRepository: journalRepo,
        trashIndexRepository: trashRepo,
        actionLogRepository: actionRepo,
        indexUpdater: SqliteIndexOperationUpdater(
          database: db,
          indexRepository: indexRepo,
        ),
      );

      var failBuild = true;
      final ranCommands = <String>[];
      final cacheService = LocalDeveloperCacheService(
        safeTrashService: safeTrashService,
        actionLogRepository: actionRepo,
        settingsService: settingsService,
        safetyPolicy: safetyPolicy,
        operationPipeline: pipeline,
        processRunner: (
          executable,
          arguments, {
          required workingDirectory,
          environment,
        }) async {
          final cmd = '$executable ${arguments.join(' ')}';
          ranCommands.add(cmd);
          if (failBuild && cmd.contains('build')) {
            return const DependencyCommandResult(
              exitCode: 1,
              stdout: '',
              stderr: 'build failed offline',
            );
          }
          return const DependencyCommandResult(
            exitCode: 0,
            stdout: 'ok',
            stderr: '',
          );
        },
      );

      final repo = GitRepoInfo(
        name: 'wake_flutter_app',
        path: projectDir.path,
        projectType: ProjectType.flutterDart,
        currentBranch: 'main',
        remoteName: 'origin',
        remoteUrl: 'https://example.com/wake.git',
        lastCommitDate: DateTime(2026, 6, 2),
        uncommittedCount: 0,
        unpushedCommits: 0,
        commitsBehind: 0,
        sizeBytes: 4096,
        regenerableBytes: 512,
        regenerableDirs: const <String>['.dart_tool', 'build'],
      );
      final artifacts = await cacheService.scanProjectArtifacts(<GitRepoInfo>[repo]);
      final summaries = cacheService.buildProjectSummaries(
        repos: <GitRepoInfo>[repo],
        artifacts: artifacts,
      );
      expect(summaries.single.state, ProjectHibernationState.active);

      // Prepare & execute reviewable HibernationPlan via OperationPipeline
      final plan = await cacheService.prepareHibernationPlan(summaries);
      expect(plan.operationId, isNotNull);
      expect(plan.hasBlockingIssues, isFalse);
      expect(plan.includedArtifacts, hasLength(2));

      final cleanResult = await cacheService.executeHibernationPlan(plan);
      expect(cleanResult.operationIds, hasLength(1));
      expect(dartTool.existsSync(), isFalse);
      expect(buildDir.existsSync(), isFalse);
      expect(File('${projectDir.path}/lib/main.dart').existsSync(), isTrue);

      final manifests = await cacheService.loadHibernatedProjects();
      expect(manifests, hasLength(1));
      final manifest = manifests.single;
      expect(manifest.state, ProjectHibernationState.hibernated);
      expect(manifest.operationId, plan.operationId);

      // Wake Project refuses without explicit approval
      final wakePlan = await cacheService.buildWakeProjectPlan(manifest);
      expect(wakePlan.supportedCommands.length, 2);
      await expectLater(
        () => cacheService.executeWakeProject(wakePlan, approved: false),
        throwsA(isA<SafetyPolicyException>()),
      );
      expect(ranCommands, isEmpty);

      // First Wake attempt: pub get succeeds, build fails -> partiallyRestored
      final partialResult = await cacheService.executeWakeProject(
        wakePlan,
        approved: true,
      );
      expect(partialResult.updatedState, ProjectHibernationState.partiallyRestored);
      expect(partialResult.succeededCount, 1);
      expect(partialResult.failedCount, 1);

      final partialSummaries = cacheService.buildProjectSummaries(
        repos: <GitRepoInfo>[repo],
        artifacts: const <ProjectArtifact>[],
        hibernatedRecords: await cacheService.loadHibernatedProjects(),
      );
      expect(
        partialSummaries.single.state,
        ProjectHibernationState.partiallyRestored,
      );

      // Second Wake attempt: remaining command succeeds -> active
      failBuild = false;
      final retryPlan = await cacheService.buildWakeProjectPlan(
        partialResult.manifest,
      );
      final completeResult = await cacheService.executeWakeProject(
        retryPlan,
        approved: true,
        selectedCommandIds: const <String>{'flutter_build_debug'},
      );
      expect(completeResult.updatedState, ProjectHibernationState.active);
      expect(await cacheService.loadHibernatedProjects(), isEmpty);
    },
  );
}

class _FakeWidgetHibernationService implements DeveloperCacheService {
  _FakeWidgetHibernationService(this.repo);

  final GitRepoInfo repo;
  final List<HibernatedProjectRecord> _records = <HibernatedProjectRecord>[];
  final List<String> executedCommands = <String>[];

  @override
  Future<List<ProjectArtifact>> scanProjectArtifacts(
    List<GitRepoInfo> repos,
  ) async {
    return <ProjectArtifact>[
      ProjectArtifact(
        id: '${repo.path}/build',
        repoPath: repo.path,
        repoName: repo.name,
        projectType: repo.projectType,
        dirName: 'build',
        path: '${repo.path}/build',
        kind: DeveloperArtifactKind.projectBuild,
        sizeBytes: 1024,
        lastActivity: repo.lastCommitDate,
        rebuildCommand: 'flutter build linux --debug',
        isGitClean: false,
      ),
    ];
  }

  @override
  Future<List<GlobalCacheItem>> scanGlobalCaches() async =>
      const <GlobalCacheItem>[];

  @override
  Future<DockerSummary> inspectDocker() async =>
      const DockerSummary.notInspected();

  @override
  StaleProjectCleanPlan planStaleProjectCleanup({
    required List<GitRepoInfo> repos,
    required List<ProjectArtifact> artifacts,
    required int notTouchedInDays,
    bool includeDirtyWithConfirmation = false,
    bool dryRun = true,
    DateTime? now,
  }) {
    return StaleProjectCleanPlan(
      daysThreshold: notTouchedInDays,
      dryRun: dryRun,
      eligibleItems: artifacts,
      skippedDirtyItems: const <ProjectArtifact>[],
      staleRepoCount: repos.length,
    );
  }

  @override
  Future<DeveloperCleanResult> cleanProjectArtifacts(
    List<ProjectArtifact> items, {
    bool confirmedDirtyRepos = false,
  }) async =>
      const DeveloperCleanResult(
        cleanedCount: 0,
        freedBytes: 0,
        trashedEntries: [],
        failures: [],
      );

  @override
  Future<DeveloperCleanResult> cleanGlobalCaches(
    List<GlobalCacheItem> items,
  ) async =>
      const DeveloperCleanResult(
        cleanedCount: 0,
        freedBytes: 0,
        trashedEntries: [],
        failures: [],
      );

  @override
  Future<DeveloperCleanResult> executeDockerCleanup(
    List<GlobalCacheItem> dockerItems,
  ) async =>
      const DeveloperCleanResult(
        cleanedCount: 0,
        freedBytes: 0,
        trashedEntries: [],
        failures: [],
      );

  @override
  Future<int> getDevArtifactRetentionDays() async => 7;

  @override
  Future<void> setDevArtifactRetentionDays(int days) async {}

  @override
  Future<TrashUndoResult> undoLastTrash() async =>
      const TrashUndoResult.nothingToUndo();

  @override
  List<HibernationProjectSummary> buildProjectSummaries({
    required List<GitRepoInfo> repos,
    required List<ProjectArtifact> artifacts,
    List<HibernatedProjectRecord> hibernatedRecords =
        const <HibernatedProjectRecord>[],
  }) {
    return repos
        .map(
          (r) => HibernationProjectSummary(
            repo: r,
            artifacts: artifacts.where((a) => a.repoPath == r.path).toList(),
            lastActivity: r.lastCommitDate,
            totalSizeBytes: r.sizeBytes,
            recoverableBytes: artifacts
                .where((a) => a.repoPath == r.path)
                .fold<int>(0, (sum, a) => sum + a.sizeBytes),
            hasUncommittedChanges: r.hasUncommittedChanges,
            gitStatusWarnings: r.uncommittedCount > 0
                ? <String>['${r.uncommittedCount} uncommitted change']
                : const <String>[],
            restorationCommands: const <RestorationCommand>[
              RestorationCommand(
                id: 'flutter_build_debug',
                displayCommand: 'flutter build linux --debug',
                description: 'Rebuilds Flutter Linux debug output.',
                executable: 'flutter',
                args: <String>['build', 'linux', '--debug'],
              ),
            ],
          ),
        )
        .toList();
  }

  @override
  Future<DeveloperCleanResult> hibernateProjects(
    List<HibernationProjectSummary> projects, {
    bool confirmedUncommitted = false,
  }) async {
    final record = HibernatedProjectRecord(
      repoPath: repo.path,
      repoName: repo.name,
      projectType: repo.projectType,
      hibernatedAt: DateTime(2026, 12, 22),
      freedBytes: 1024,
      removedDirNames: const <String>['build'],
      restorationCommands: const <RestorationCommand>[
        RestorationCommand(
          id: 'flutter_build_debug',
          displayCommand: 'flutter build linux --debug',
          description: 'Rebuilds Flutter Linux debug output.',
          executable: 'flutter',
          args: <String>['build', 'linux', '--debug'],
        ),
      ],
    );
    _records
      ..clear()
      ..add(record);
    return DeveloperCleanResult(
      cleanedCount: 1,
      freedBytes: 1024,
      trashedEntries: const [],
      failures: const [],
      retentionDaysUsed: 7,
      hibernatedProjects: <HibernatedProjectRecord>[record],
    );
  }

  @override
  Future<List<HibernatedProjectRecord>> loadHibernatedProjects() async =>
      List<HibernatedProjectRecord>.from(_records);

  @override
  Future<void> dismissHibernatedProject(String repoPath) async {
    _records.removeWhere((r) => r.repoPath == repoPath);
  }

  @override
  Future<HibernationPlan> prepareHibernationPlan(
    List<HibernationProjectSummary> projects, {
    bool confirmedUncommitted = false,
  }) async {
    return HibernationPlan(
      projects: projects,
      includedArtifacts: projects.expand((p) => p.artifacts).toList(),
      blockedProjects: const <HibernationProjectSummary>[],
      protectedCategories: const <String>[],
      totalRecoverableBytes: projects.fold<int>(
        0,
        (s, p) => s + p.recoverableBytes,
      ),
      retentionDays: 7,
    );
  }

  @override
  Future<DeveloperCleanResult> executeHibernationPlan(
    HibernationPlan plan, {
    bool confirmedUncommitted = false,
  }) =>
      hibernateProjects(
        plan.projects,
        confirmedUncommitted: confirmedUncommitted,
      );

  @override
  Future<WakeProjectPlan> buildWakeProjectPlan(
    HibernatedProjectRecord manifest,
  ) async {
    return WakeProjectPlan(
      manifest: manifest,
      steps: manifest.effectiveSteps,
      supportedCommands: manifest.restorationCommands
          .where((c) => c.isSupported)
          .toList(growable: false),
      manualSteps: const <RestorationCommand>[],
      canUndoFromRecovery: manifest.operationId != null,
    );
  }

  @override
  Future<WakeProjectResult> executeWakeProject(
    WakeProjectPlan plan, {
    required bool approved,
    Set<String>? selectedCommandIds,
  }) async {
    final results = <RestorationRunResult>[];
    for (final cmd in plan.supportedCommands) {
      if (selectedCommandIds == null || selectedCommandIds.contains(cmd.id)) {
        results.add(await runRestorationCommand(plan.manifest.repoPath, cmd));
      }
    }
    _records.removeWhere((r) => r.repoPath == plan.manifest.repoPath);
    return WakeProjectResult(
      manifest: plan.manifest.copyWith(state: ProjectHibernationState.active),
      commandResults: results,
      updatedState: ProjectHibernationState.active,
    );
  }

  @override
  Future<OperationUndoResult> undoHibernation(
    HibernatedProjectRecord manifest,
  ) async {
    _records.removeWhere((r) => r.repoPath == manifest.repoPath);
    return const OperationUndoResult(
      operationId: 'fake',
      supported: true,
      revertedCount: 1,
      skippedCount: 0,
      failedCount: 0,
      indexUpdated: false,
    );
  }

  @override
  Future<RestorationRunResult> runRestorationCommand(
    String projectPath,
    RestorationCommand command,
  ) async {
    executedCommands.add(command.displayCommand);
    return RestorationRunResult(
      projectPath: projectPath,
      command: command,
      exitCode: 0,
      stdout: 'Restored.',
      stderr: '',
    );
  }
}
