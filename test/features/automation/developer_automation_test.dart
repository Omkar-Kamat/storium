import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/automation/data/local_automation_service.dart';
import 'package:storage_keeper/features/automation/data/systemd_scheduler_service.dart';
import 'package:storage_keeper/features/automation/domain/automation_models.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_service.dart';
import 'package:storage_keeper/features/developer/domain/dependency_manager_service.dart';
import 'package:storage_keeper/features/developer/domain/dependency_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_service.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_repo_service.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_models.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_service.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

class _FakeCleanupService implements CleanupService {
  @override
  Future<CleanupScanResult> scanCategories() async {
    return CleanupScanResult(categories: const [], scannedAt: DateTime.now().toUtc());
  }

  @override
  Future<CleanupExecutionResult> cleanSelected({
    required List<CleanupCategory> categories,
    required bool dryRun,
  }) async {
    return CleanupExecutionResult(
      isDryRun: dryRun,
      cleanedItemCount: 0,
      recoveredBytes: 0,
      movedEntries: const [],
      failures: const [],
      completedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<CleanupUndoResult> undoCleanup(CleanupExecutionResult result) async {
    return const CleanupUndoResult(restoredCount: 0, restoredBytes: 0, failures: []);
  }
}

class _FakeUpdateService implements UpdateService {
  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async {
    return UpdateCheckSnapshot(
      updates: const [],
      sourceStatuses: const [],
      checkedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<DateTime?> getLastCheckedAt() async => null;

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async => null;

  @override
  Future<List<UpdateHistoryEntry>> loadHistory() async => const [];

  @override
  Future<void> requestSystemRestart() async {}

  @override
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> options, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() async => const [];
}

class _FakeDeveloperRepoService implements DeveloperRepoService {
  _FakeDeveloperRepoService(this.repos);
  final List<GitRepoInfo> repos;

  @override
  Future<DeveloperScanResult?> loadCachedResult() async => DeveloperScanResult(
        scanFolders: const ['/home/dev/projects'],
        repositories: repos,
        scannedAt: DateTime.now().toUtc(),
      );

  @override
  Future<List<String>> loadScanFolders() async => const ['/home/dev/projects'];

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
        repositories: repos,
        scannedAt: DateTime.now().toUtc(),
      );
}

class _FakeGitMaintenanceService implements GitMaintenanceService {
  bool fetchCalled = false;
  bool pullCalled = false;
  List<GitRepoInfo> fetchedRepos = const [];

  @override
  Future<GitFetchAllResult> fetchAllRepositories(
    List<GitRepoInfo> repositories, {
    GitFetchProgressCallback? onProgress,
  }) async {
    fetchCalled = true;
    fetchedRepos = repositories;
    return GitFetchAllResult(
      results: repositories
          .map((r) => GitFetchRepoResult(repoPath: r.path, repoName: r.name, success: true))
          .toList(),
      startedAt: DateTime.now().toUtc(),
      completedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<GitPullResult> pullFastForwardIfClean(GitRepoInfo repo) async {
    pullCalled = true;
    throw StateError('Automation must never pull!');
  }

  @override
  GitPullEligibility evaluatePullEligibility(GitRepoInfo repo) => throw UnimplementedError();

  @override
  Future<RepoMaintenanceDetails> inspectRepository(
    GitRepoInfo repo, {
    int staleBranchDays = 90,
    int oldStashDays = 30,
    int largeHistoryThresholdBytes = 100 * 1024 * 1024,
  }) =>
      throw UnimplementedError();

  @override
  Future<BranchDeleteResult> deleteBranch({
    required String repoPath,
    required String branchName,
    required String commitId,
    String? defaultBranch,
    bool force = false,
  }) =>
      throw UnimplementedError();

  @override
  Future<BranchDeleteResult> undoDeleteBranch({
    required int actionLogId,
    required String repoPath,
    required String branchName,
    required String commitId,
  }) =>
      throw UnimplementedError();
}

class _FakeDependencyManagerService implements DependencyManagerService {
  bool updateCalled = false;

  @override
  Future<List<ProjectDependencyReport>> inspectAllProjects(
    List<GitRepoInfo> repos, {
    DependencyScanProgressCallback? onProgress,
  }) async {
    return repos.take(2).map((r) {
      const advisory = SecurityAdvisory(
        id: 'GHSA-1234',
        packageName: 'http',
        title: 'Test advisory',
        severity: AdvisorySeverity.high,
      );
      return ProjectDependencyReport(
        repo: r,
        files: const DependencyFileInfo(
          ecosystem: ProjectType.flutterDart,
          packageManagerLabel: 'flutter pub',
          manifestFile: 'pubspec.yaml',
        ),
        dependencies: const [
          ProjectDependency(
            name: 'http',
            currentVersion: '1.0.0',
            wantedVersion: '1.2.0',
            latestVersion: '1.2.0',
            updateSeverity: UpdateSeverity.minor,
            advisories: [advisory],
          ),
        ],
        advisories: const [advisory],
        outdatedToolStatus: ToolExecutionStatus.ok,
        auditToolStatus: ToolExecutionStatus.ok,
        licenseToolStatus: ToolExecutionStatus.ok,
        scannedAt: DateTime.now().toUtc(),
      );
    }).toList();
  }

  @override
  Future<DependencyUpdateResult> updateDependencyOnNewBranch({
    required GitRepoInfo repo,
    required ProjectDependency dependency,
    String? targetVersion,
  }) async {
    updateCalled = true;
    throw StateError('Automation must never update dependencies!');
  }

  @override
  Future<List<CrossProjectPackageUsage>> buildCrossProjectSummary(
    List<ProjectDependencyReport> reports,
  ) async =>
      const [];

  @override
  Future<ProjectDependencyReport> inspectProject(GitRepoInfo repo) => throw UnimplementedError();

  @override
  Future<DependencyUpdateResult> revertDependencyUpdate({
    required GitRepoInfo repo,
    required DependencyUpdateResult previousResult,
  }) =>
      throw UnimplementedError();
}

class _FakeDeveloperCacheService implements DeveloperCacheService {
  bool cleanCalled = false;

  @override
  Future<List<ProjectArtifact>> scanProjectArtifacts(List<GitRepoInfo> repos) async {
    return repos
        .map(
          (r) => ProjectArtifact(
            id: '${r.path}/build',
            repoName: r.name,
            repoPath: r.path,
            projectType: r.projectType,
            dirName: 'build',
            path: '${r.path}/build',
            kind: DeveloperArtifactKind.projectBuild,
            sizeBytes: r.regenerableBytes,
            lastActivity: r.lastCommitDate ?? DateTime.utc(2026),
            rebuildCommand: 'flutter build',
            isGitClean: !r.hasUncommittedChanges,
          ),
        )
        .toList();
  }

  @override
  Future<DeveloperCleanResult> cleanProjectArtifacts(
    List<ProjectArtifact> items, {
    bool confirmedDirtyRepos = false,
  }) async {
    cleanCalled = true;
    throw StateError('Automation must never delete repository files!');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('SystemdSchedulerService writes monthly timer for dev-stale-build-suggestion', () async {
    final tempDir = await Directory.systemTemp.createTemp('sk_systemd_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    final scheduler = SystemdSchedulerService(
      systemdUserDirectory: tempDir.path,
      executablePath: '/usr/bin/storage_keeper',
      commandRunner: (_, _) async => const SystemdCommandResult(exitCode: 0, stdout: '', stderr: ''),
    );

    await scheduler.syncJobs(const [
      AutomationJobConfig(
        task: AutomationTaskKind.devStaleBuildSuggestion,
        isEnabled: true,
        schedule: AutomationSchedule.monthly,
      ),
    ]);

    final timerFile = File('${tempDir.path}/storage-keeper-dev-stale-build-suggestion.timer');
    expect(timerFile.existsSync(), isTrue);
    expect(timerFile.readAsStringSync(), contains('OnCalendar=monthly'));
  });

  test('Developer automation obeys safety rules and emits expected notifications', () async {
    final db = AppDatabase.openInMemory();
    addTearDown(db.close);
    final settings = DefaultSettingsService(SqliteSettingsRepository(db));
    final actionLog = SqliteActionLogRepository(db);
    final trashRepo = SqliteTrashIndexRepository(db);
    final safeTrash = DefaultSafeTrashService(
      trashIndexRepository: trashRepo,
      actionLogRepository: actionLog,
      settingsService: settings,
    );

    var notificationNow = DateTime.utc(2026, 12, 22);
    final notifications = <String>[];
    final notificationService = LocalDesktopNotificationService(
      settingsService: settings,
      clock: () => notificationNow,
      commandRunner: (exe, args) async {
        notifications.add(args.join(' '));
        return ProcessResult(0, 0, '', '');
      },
    );

    final now = DateTime.utc(2026, 12, 22);
    final oldDate = now.subtract(const Duration(days: 60));
    final repos = [
      GitRepoInfo(
        name: 'app-a',
        path: '/home/dev/projects/app-a',
        projectType: ProjectType.flutterDart,
        currentBranch: 'main',
        remoteName: 'origin',
        remoteUrl: 'git@github.com:dev/app-a.git',
        lastCommitDate: oldDate,
        uncommittedCount: 2,
        unpushedCommits: 1,
        commitsBehind: 0,
        sizeBytes: 500000,
        regenerableBytes: 250000,
        regenerableDirs: const ['build'],
      ),
      GitRepoInfo(
        name: 'app-b',
        path: '/home/dev/projects/app-b',
        projectType: ProjectType.node,
        currentBranch: 'main',
        remoteName: 'origin',
        remoteUrl: 'git@github.com:dev/app-b.git',
        lastCommitDate: oldDate,
        uncommittedCount: 0,
        unpushedCommits: 2,
        commitsBehind: 0,
        sizeBytes: 800000,
        regenerableBytes: 400000,
        regenerableDirs: const ['node_modules'],
      ),
      GitRepoInfo(
        name: 'app-c',
        path: '/home/dev/projects/app-c',
        projectType: ProjectType.rust,
        currentBranch: 'main',
        remoteName: 'origin',
        remoteUrl: 'git@github.com:dev/app-c.git',
        lastCommitDate: now,
        uncommittedCount: 0,
        unpushedCommits: 1,
        commitsBehind: 0,
        sizeBytes: 300000,
        regenerableBytes: 100000,
        regenerableDirs: const ['target'],
      ),
    ];

    final gitMaintenance = _FakeGitMaintenanceService();
    final depManager = _FakeDependencyManagerService();
    final devCache = _FakeDeveloperCacheService();

    final service = LocalAutomationService(
      settingsService: settings,
      cleanupService: _FakeCleanupService(),
      safeTrashService: safeTrash,
      updateService: _FakeUpdateService(),
      schedulerService: SystemdSchedulerService(
        commandRunner: (_, _) async => const SystemdCommandResult(exitCode: 0, stdout: '', stderr: ''),
      ),
      actionLogRepository: actionLog,
      notificationService: notificationService,
      developerRepoService: _FakeDeveloperRepoService(repos),
      gitMaintenanceService: gitMaintenance,
      dependencyManagerService: depManager,
      developerCacheService: devCache,
      clock: () => now,
    );

    final fetchResult = await service.runTask(AutomationTaskKind.devFetchRepos);
    expect(fetchResult.success, isTrue);
    expect(gitMaintenance.fetchCalled, isTrue);
    expect(gitMaintenance.pullCalled, isFalse);
    expect(notifications.any((n) => n.contains('3 repositories have unpushed commits')), isTrue);

    notifications.clear();
    notificationNow = notificationNow.add(const Duration(days: 2));
    final depResult = await service.runTask(AutomationTaskKind.devCheckDependencies);
    expect(depResult.success, isTrue);
    expect(depManager.updateCalled, isFalse);
    expect(notifications.any((n) => n.contains('Security advisory found in 2 projects')), isTrue);

    final staleResult = await service.runTask(AutomationTaskKind.devStaleBuildSuggestion);
    expect(staleResult.success, isTrue);
    expect(staleResult.bytesReclaimed, 0);
    expect(staleResult.queuedForReviewCount, 2);
    expect(devCache.cleanCalled, isFalse);
    expect(staleResult.summary, contains('nothing deleted'));
  });
}
