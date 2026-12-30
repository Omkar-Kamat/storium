import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/operations/operation_models.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_service.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_repo_service.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_page.dart';

class _FakeRepoService implements DeveloperRepoService {
  @override
  Future<DeveloperScanResult?> loadCachedResult() async {
    return DeveloperScanResult(
      scanFolders: const <String>['/code'],
      repositories: <GitRepoInfo>[
        GitRepoInfo(
          name: 'stale-app',
          path: '/code/stale-app',
          projectType: ProjectType.flutterDart,
          currentBranch: 'main',
          remoteName: 'origin',
          remoteUrl: 'https://example.com/stale.git',
          lastCommitDate: DateTime(2025),
          uncommittedCount: 0,
          unpushedCommits: 0,
          commitsBehind: 0,
          sizeBytes: 5000000,
          regenerableBytes: 2000000,
          regenerableDirs: const <String>['build'],
        ),
      ],
      scannedAt: DateTime(2026, 12, 21),
    );
  }

  @override
  Future<List<String>> loadScanFolders() async => const <String>['/code'];

  @override
  Future<String?> pickScanFolder() async => null;

  @override
  Future<void> saveScanFolders(List<String> folders) async {}

  @override
  Future<DeveloperScanResult> discoverProjectsFromIndex({
    List<String> folders = const <String>[],
  }) =>
      scanRepositories(folders);

  @override
  Future<DeveloperScanResult> scanRepositories(
    List<String> folders, {
    DeveloperScanProgressCallback? onProgress,
  }) async {
    return (await loadCachedResult())!;
  }
}

class _FakeCacheService implements DeveloperCacheService {
  @override
  Future<List<ProjectArtifact>> scanProjectArtifacts(
    List<GitRepoInfo> repos,
  ) async {
    return <ProjectArtifact>[
      ProjectArtifact(
        id: '/code/stale-app/build',
        repoPath: '/code/stale-app',
        repoName: 'stale-app',
        projectType: ProjectType.flutterDart,
        dirName: 'build',
        path: '/code/stale-app/build',
        kind: DeveloperArtifactKind.projectBuild,
        sizeBytes: 2000000,
        lastActivity: DateTime(2025),
        rebuildCommand: 'flutter build linux --debug',
        isGitClean: true,
      ),
    ];
  }

  @override
  Future<List<GlobalCacheItem>> scanGlobalCaches() async {
    return <GlobalCacheItem>[
      GlobalCacheItem(
        id: 'npm-cache',
        name: 'npm cache',
        categoryLabel: 'Package Manager Caches',
        path: '/home/user/.npm',
        kind: DeveloperArtifactKind.globalPackageCache,
        sizeBytes: 512000,
        lastActivity: DateTime(2026, 10),
        rebuildCommand: 'Re-populated automatically on next `npm install`',
      ),
    ];
  }

  @override
  Future<DockerSummary> inspectDocker() async {
    return const DockerSummary(
      isInstalled: true,
      isDaemonRunning: true,
      items: <GlobalCacheItem>[
        GlobalCacheItem(
          id: 'docker-image-img1',
          name: 'Image: node:20',
          categoryLabel: 'Docker',
          path: 'img1',
          kind: DeveloperArtifactKind.dockerImage,
          sizeBytes: 100000000,
          lastActivity: null,
          rebuildCommand: 'Re-download with `docker pull node:20`',
          dockerCommand: 'docker',
          dockerArgs: <String>['rmi', 'img1'],
        ),
      ],
    );
  }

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
  }) async {
    return const DeveloperCleanResult(
      cleanedCount: 1,
      freedBytes: 2000000,
      trashedEntries: [],
      failures: [],
      retentionDaysUsed: 7,
    );
  }

  @override
  Future<DeveloperCleanResult> cleanGlobalCaches(
    List<GlobalCacheItem> items,
  ) async {
    return const DeveloperCleanResult(
      cleanedCount: 1,
      freedBytes: 512000,
      trashedEntries: [],
      failures: [],
      retentionDaysUsed: 7,
    );
  }

  @override
  Future<DeveloperCleanResult> executeDockerCleanup(
    List<GlobalCacheItem> dockerItems,
  ) async {
    return const DeveloperCleanResult(
      cleanedCount: 1,
      freedBytes: 100000000,
      trashedEntries: [],
      failures: [],
      executedDockerCommands: <String>['docker rmi img1'],
    );
  }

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
          (repo) => HibernationProjectSummary(
            repo: repo,
            artifacts: artifacts.where((a) => a.repoPath == repo.path).toList(),
            lastActivity: repo.lastCommitDate,
            totalSizeBytes: repo.sizeBytes,
            recoverableBytes: artifacts
                .where((a) => a.repoPath == repo.path)
                .fold<int>(0, (sum, a) => sum + a.sizeBytes),
            hasUncommittedChanges: repo.hasUncommittedChanges,
            gitStatusWarnings: repo.uncommittedCount > 0
                ? <String>['${repo.uncommittedCount} uncommitted changes']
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
  Future<DeveloperCleanResult> hibernateProjects(
    List<HibernationProjectSummary> projects, {
    bool confirmedUncommitted = false,
  }) async {
    return const DeveloperCleanResult(
      cleanedCount: 1,
      freedBytes: 2000000,
      trashedEntries: [],
      failures: [],
      retentionDaysUsed: 7,
    );
  }

  @override
  Future<List<HibernatedProjectRecord>> loadHibernatedProjects() async =>
      const <HibernatedProjectRecord>[];

  @override
  Future<void> dismissHibernatedProject(String repoPath) async {}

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
      canUndoFromRecovery: false,
    );
  }

  @override
  Future<WakeProjectResult> executeWakeProject(
    WakeProjectPlan plan, {
    required bool approved,
    Set<String>? selectedCommandIds,
  }) async {
    return WakeProjectResult(
      manifest: plan.manifest,
      commandResults: const <RestorationRunResult>[],
      updatedState: ProjectHibernationState.active,
    );
  }

  @override
  Future<OperationUndoResult> undoHibernation(
    HibernatedProjectRecord manifest,
  ) async {
    return const OperationUndoResult(
      operationId: 'fake',
      supported: true,
      revertedCount: 0,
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
    return RestorationRunResult(
      projectPath: projectPath,
      command: command,
      exitCode: 0,
      stdout: 'Done',
      stderr: '',
    );
  }
}

void main() {
  testWidgets(
      'Project Hibernation tab shows project summaries, global caches, and Docker preview',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final repoController = DeveloperController(service: _FakeRepoService());
    final cacheController = DeveloperCacheController(
      service: _FakeCacheService(),
      clock: () => DateTime(2026, 12, 21),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeveloperPage(
            controller: repoController,
            cacheController: cacheController,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Project Hibernation'));
    await tester.pumpAndSettle();

    expect(find.text('stale-app'), findsOneWidget);
    expect(find.text('Flutter / Dart'), findsOneWidget);
    expect(find.textContaining('Recoverable:'), findsOneWidget);
    expect(find.textContaining('hibernation is not a backup'), findsOneWidget);
    expect(find.textContaining('npm cache'), findsOneWidget);

    // Enable Docker inspection
    await tester.scrollUntilVisible(find.byType(Switch), 300);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.textContaining('Image: node:20'), findsOneWidget);
    expect(find.textContaining('docker rmi img1'), findsOneWidget);
  });
}
