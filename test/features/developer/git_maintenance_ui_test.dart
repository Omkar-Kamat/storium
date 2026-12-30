import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_repo_service.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_models.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_service.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_page.dart';

class _FakeRepoService implements DeveloperRepoService {
  _FakeRepoService(this._repos);

  final List<GitRepoInfo> _repos;

  @override
  Future<DeveloperScanResult?> loadCachedResult() async => DeveloperScanResult(
        scanFolders: const <String>['/home/dev/code'],
        repositories: _repos,
        scannedAt: DateTime(2026, 12, 21),
      );

  @override
  Future<List<String>> loadScanFolders() async => const <String>['/home/dev/code'];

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
  }) async =>
      DeveloperScanResult(
        scanFolders: folders,
        repositories: _repos,
        scannedAt: DateTime(2026, 12, 21),
      );
}

class _FakeMaintenanceService implements GitMaintenanceService {
  bool branchDeleted = false;
  bool branchRecreated = false;

  @override
  Future<GitFetchAllResult> fetchAllRepositories(
    List<GitRepoInfo> repositories, {
    GitFetchProgressCallback? onProgress,
  }) async {
    return GitFetchAllResult(
      results: <GitFetchRepoResult>[
        const GitFetchRepoResult(
          repoPath: '/home/dev/code/app-one',
          repoName: 'app-one',
          success: true,
        ),
        const GitFetchRepoResult(
          repoPath: '/home/dev/code/app-two',
          repoName: 'app-two',
          success: false,
          errorMessage: 'Permission denied (publickey)',
        ),
      ],
      startedAt: DateTime(2026, 12, 21),
      completedAt: DateTime(2026, 12, 21),
    );
  }

  @override
  GitPullEligibility evaluatePullEligibility(GitRepoInfo repo) {
    if (repo.hasUncommittedChanges) {
      return GitPullEligibility.dirtyWorkingTree;
    }
    if (repo.commitsBehind > 0) {
      return GitPullEligibility.eligible;
    }
    return GitPullEligibility.alreadyUpToDate;
  }

  @override
  Future<GitPullResult> pullFastForwardIfClean(GitRepoInfo repo) async {
    return GitPullResult(
      repoPath: repo.path,
      eligibility: GitPullEligibility.eligible,
      success: true,
      message: 'Fast-forward complete.',
    );
  }

  @override
  Future<RepoMaintenanceDetails> inspectRepository(
    GitRepoInfo repo, {
    int staleBranchDays = 90,
    int oldStashDays = 30,
    int largeHistoryThresholdBytes = 100 * 1024 * 1024,
  }) async {
    return RepoMaintenanceDetails(
      repoPath: repo.path,
      defaultBranch: 'main',
      branches: <GitBranchInfo>[
        GitBranchInfo(
          name: 'main',
          commitId: '1111111111111111',
          lastCommitDate: DateTime(2026, 12, 20),
          isMerged: true,
          isStale: false,
          isCurrent: true,
          isDefault: true,
          isProtected: true,
        ),
        if (!branchDeleted || branchRecreated)
          GitBranchInfo(
            name: 'feature/merged-cleanup',
            commitId: 'abcdef1234567890',
            lastCommitDate: DateTime(2026, 8),
            isMerged: true,
            isStale: true,
            isCurrent: false,
            isDefault: false,
            isProtected: false,
          ),
      ],
      stashes: <GitStashInfo>[
        GitStashInfo(
          refName: 'stash@{0}',
          message: 'WIP: old experiment',
          createdAt: DateTime(2026, 10),
          ageDays: 81,
          isOld: true,
        ),
      ],
      historyReport: const GitHistoryReport(
        gitDirBytes: 250 * 1024 * 1024,
        packBytes: 240 * 1024 * 1024,
        looseObjects: 42,
        packCount: 2,
        isUnusuallyLarge: true,
        suggestions: <GitCleanupSuggestion>[
          GitCleanupSuggestion(
            title: 'Prune unreachable loose objects',
            description: 'Safely packs and prunes unreachable objects.',
            command: 'git gc --prune=now',
            rewritesHistory: false,
          ),
        ],
      ),
      unpushedCommitsCount: repo.unpushedCommits,
      uncommittedCount: repo.uncommittedCount,
      inspectedAt: DateTime(2026, 12, 21),
    );
  }

  @override
  Future<BranchDeleteResult> deleteBranch({
    required String repoPath,
    required String branchName,
    required String commitId,
    String? defaultBranch,
    bool force = false,
  }) async {
    branchDeleted = true;
    return BranchDeleteResult(
      repoPath: repoPath,
      branchName: branchName,
      commitId: commitId,
      actionLogId: 99,
      success: true,
      message: 'Deleted branch "$branchName" (recorded commit abcdef1).',
    );
  }

  @override
  Future<BranchDeleteResult> undoDeleteBranch({
    required int actionLogId,
    required String repoPath,
    required String branchName,
    required String commitId,
  }) async {
    branchRecreated = true;
    return BranchDeleteResult(
      repoPath: repoPath,
      branchName: branchName,
      commitId: commitId,
      actionLogId: actionLogId,
      success: true,
      message: 'Recreated branch "$branchName" at abcdef1.',
    );
  }
}

void main() {
  testWidgets(
      'DeveloperPage supports Fetch All, Pull FF, and Maintain dialog with branch undo',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repos = <GitRepoInfo>[
      GitRepoInfo(
        name: 'app-one',
        path: '/home/dev/code/app-one',
        projectType: ProjectType.flutterDart,
        currentBranch: 'main',
        remoteName: 'origin',
        remoteUrl: 'git@github.com:org/app-one.git',
        lastCommitDate: DateTime(2026, 12, 20),
        uncommittedCount: 0,
        unpushedCommits: 0,
        commitsBehind: 2,
        sizeBytes: 50 * 1024 * 1024,
        regenerableBytes: 0,
        regenerableDirs: const <String>[],
      ),
      GitRepoInfo(
        name: 'app-two',
        path: '/home/dev/code/app-two',
        projectType: ProjectType.node,
        currentBranch: 'main',
        remoteName: 'origin',
        remoteUrl: 'git@github.com:org/app-two.git',
        lastCommitDate: DateTime(2026, 12, 20),
        uncommittedCount: 2,
        unpushedCommits: 1,
        commitsBehind: 1,
        sizeBytes: 300 * 1024 * 1024,
        regenerableBytes: 0,
        regenerableDirs: const <String>[],
      ),
    ];

    final maintenance = _FakeMaintenanceService();
    final controller = DeveloperController(
      service: _FakeRepoService(repos),
      maintenanceService: maintenance,
      clock: () => DateTime(2026, 12, 21),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeveloperPage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Fetch All shows summary and per-repo error.
    await tester.tap(find.text('Fetch All'));
    await tester.pumpAndSettle();
    expect(
      find.text('Fetch complete: 1 succeeded, 1 failed.'),
      findsOneWidget,
    );
    expect(find.textContaining('Permission denied (publickey)'), findsWidgets);

    // Clean behind repo shows 'Pull (FF)', dirty behind repo shows 'Pull blocked'.
    expect(find.text('Pull (FF)'), findsOneWidget);
    expect(find.text('Pull blocked'), findsOneWidget);

    // Open Maintain dialog on app-two (first item, 300 MiB, has unpushed work, large history, old stash, merged branch).
    await tester.tap(find.text('Maintain').first);
    await tester.pumpAndSettle();

    expect(find.textContaining('Unpushed work warning'), findsOneWidget);
    expect(find.text('feature/merged-cleanup'), findsOneWidget);
    expect(find.text('Old stash'), findsOneWidget);
    expect(find.text('Unusually large'), findsOneWidget);
    expect(find.text('git gc --prune=now'), findsOneWidget);

    // Delete branch with confirmation and then Undo.
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete branch "feature/merged-cleanup"?'), findsOneWidget);

    await tester.tap(find.text('Delete Branch'));
    await tester.pumpAndSettle();
    expect(maintenance.branchDeleted, isTrue);
    expect(find.text('Undo'), findsWidgets);

    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Undo'),
      ),
    );
    await tester.pumpAndSettle();
    expect(maintenance.branchRecreated, isTrue);
  });
}
