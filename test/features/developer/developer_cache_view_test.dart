import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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
}

void main() {
  testWidgets('Cache & Build Cleaner tab shows artifacts, rebuild commands, dry run, and Docker preview',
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

    await tester.tap(find.text('Cache & Build Cleaner'));
    await tester.pumpAndSettle();

    expect(find.textContaining('stale-app / build'), findsOneWidget);
    expect(find.textContaining('flutter build linux --debug'), findsOneWidget);
    expect(find.textContaining('npm cache'), findsOneWidget);

    // Dry Run dialog
    await tester.tap(find.text('Dry Run'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Dry Run: Projects untouched in 90 days'),
        findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Enable Docker inspection
    await tester.scrollUntilVisible(find.byType(Switch), 300);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.textContaining('Image: node:20'), findsOneWidget);
    expect(find.textContaining('docker rmi img1'), findsOneWidget);
  });
}
