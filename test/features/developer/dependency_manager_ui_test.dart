import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/features/developer/domain/dependency_manager_service.dart';
import 'package:storage_keeper/features/developer/domain/dependency_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/ui/dependency_manager_controller.dart';
import 'package:storage_keeper/features/developer/ui/dependency_manager_view.dart';

class _FakeDependencyManagerService implements DependencyManagerService {
  bool revertCalled = false;

  @override
  Future<List<CrossProjectPackageUsage>> buildCrossProjectSummary(
    List<ProjectDependencyReport> reports,
  ) async {
    return const [
      CrossProjectPackageUsage(
        packageName: 'http',
        ecosystem: ProjectType.flutterDart,
        versionsByProject: {'app-a': '0.13.6', 'app-b': '1.2.2'},
        sharedCacheBytes: 2048,
      ),
    ];
  }

  @override
  Future<List<ProjectDependencyReport>> inspectAllProjects(
    List<GitRepoInfo> repos, {
    DependencyScanProgressCallback? onProgress,
  }) async {
    onProgress?.call(1, 1, repos.first.name);
    return [await inspectProject(repos.first)];
  }

  @override
  Future<ProjectDependencyReport> inspectProject(GitRepoInfo repo) async {
    return ProjectDependencyReport(
      repo: repo,
      files: const DependencyFileInfo(
        ecosystem: ProjectType.flutterDart,
        packageManagerLabel: 'flutter pub',
        manifestFile: 'pubspec.yaml',
        lockFile: 'pubspec.lock',
        isFlutterProject: true,
      ),
      dependencies: const [
        ProjectDependency(
          name: 'http',
          currentVersion: '0.13.6',
          wantedVersion: '0.13.6',
          latestVersion: '1.2.2',
          updateSeverity: UpdateSeverity.major,
          license: 'BSD-3-Clause',
          advisories: [
            SecurityAdvisory(
              id: 'GHSA-test-1',
              packageName: 'http',
              title: 'Header injection',
              severity: AdvisorySeverity.high,
            ),
          ],
        ),
      ],
      advisories: const [
        SecurityAdvisory(
          id: 'GHSA-test-1',
          packageName: 'http',
          title: 'Header injection',
          severity: AdvisorySeverity.high,
        ),
      ],
      outdatedToolStatus: ToolExecutionStatus.ok,
      auditToolStatus: ToolExecutionStatus.unsupported,
      licenseToolStatus: ToolExecutionStatus.ok,
      scannedAt: DateTime(2026, 12, 22),
    );
  }

  @override
  Future<DependencyUpdateResult> updateDependencyOnNewBranch({
    required GitRepoInfo repo,
    required ProjectDependency dependency,
    String? targetVersion,
  }) async {
    return DependencyUpdateResult(
      repoPath: repo.path,
      packageName: dependency.name,
      targetVersion: targetVersion,
      succeeded: true,
      branchName: 'chore/update-http-1.2.2',
      previousBranch: 'main',
      updateCommand: 'flutter pub upgrade http',
      testCommand: 'flutter test',
      testsPassed: true,
      testOutput: 'All tests passed!',
      gitDiff: '+ http: 1.2.2',
    );
  }

  @override
  Future<DependencyUpdateResult> revertDependencyUpdate({
    required GitRepoInfo repo,
    required DependencyUpdateResult previousResult,
  }) async {
    revertCalled = true;
    return previousResult.copyWith(reverted: true);
  }
}

void main() {
  testWidgets(
    'DependencyManagerView shows outdated dependencies, advisories, cross-project view, and update/revert dialog',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = _FakeDependencyManagerService();
      final controller = DependencyManagerController(service: service);
      final repo = GitRepoInfo(
        name: 'app-a',
        path: '/tmp/app-a',
        projectType: ProjectType.flutterDart,
        currentBranch: 'main',
        remoteName: 'origin',
        remoteUrl: 'https://example.com/app-a.git',
        lastCommitDate: DateTime(2026, 12, 2),
        uncommittedCount: 0,
        unpushedCommits: 0,
        commitsBehind: 0,
        sizeBytes: 1024,
        regenerableBytes: 0,
        regenerableDirs: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: DependencyManagerView(
                controller: controller,
                repositories: [repo],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Scan Dependencies'));
      await tester.pumpAndSettle();

      expect(find.text('http'), findsOneWidget);
      expect(find.text('Major'), findsAtLeastNWidgets(1));
      expect(find.text('BSD-3-Clause'), findsOneWidget);
      expect(find.textContaining('GHSA-test-1'), findsOneWidget);

      await tester.tap(find.text('Update'));
      await tester.pumpAndSettle();

      expect(find.text('Branch: chore/update-http-1.2.2'), findsOneWidget);
      expect(find.text('Tests Passed'), findsOneWidget);
      expect(find.text('+ http: 1.2.2'), findsOneWidget);

      await tester.tap(find.text('Revert Update'));
      await tester.pumpAndSettle();
      expect(service.revertCalled, isTrue);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cross-Project'));
      await tester.pumpAndSettle();

      expect(find.text('http (Flutter / Dart)'), findsOneWidget);
      expect(find.text('2 versions'), findsOneWidget);
      expect(find.text('2 projects'), findsOneWidget);
    },
  );
}
