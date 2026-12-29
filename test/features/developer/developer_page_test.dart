import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_repo_service.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_page.dart';

class _FakeDeveloperRepoService implements DeveloperRepoService {
  _FakeDeveloperRepoService(this._repos);

  final List<GitRepoInfo> _repos;
  List<String> _folders = <String>['/home/dev/code'];

  @override
  Future<List<String>> loadScanFolders() async => _folders;

  @override
  Future<void> saveScanFolders(List<String> folders) async {
    _folders = List<String>.from(folders);
  }

  @override
  Future<String?> pickScanFolder() async => '/home/dev/more';

  @override
  Future<DeveloperScanResult?> loadCachedResult() async => DeveloperScanResult(
        scanFolders: _folders,
        repositories: _repos,
        scannedAt: DateTime(2026, 12, 21),
      );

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
    return DeveloperScanResult(
      scanFolders: folders,
      repositories: _repos,
      scannedAt: DateTime(2026, 12, 21),
    );
  }
}

void main() {
  testWidgets('DeveloperPage lists repos and supports search and quick filters', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repos = <GitRepoInfo>[
      GitRepoInfo(
        name: 'flutter-app',
        path: '/home/dev/code/flutter-app',
        projectType: ProjectType.flutterDart,
        currentBranch: 'main',
        remoteName: 'origin',
        remoteUrl: 'git@github.com:org/flutter-app.git',
        lastCommitDate: DateTime(2026, 12, 20),
        uncommittedCount: 3,
        unpushedCommits: 1,
        commitsBehind: 0,
        sizeBytes: 5 * 1024 * 1024,
        regenerableBytes: 3 * 1024 * 1024,
        regenerableDirs: const ['.dart_tool', 'build'],
      ),
      GitRepoInfo(
        name: 'legacy-rust',
        path: '/home/dev/code/legacy-rust',
        projectType: ProjectType.rust,
        currentBranch: 'master',
        remoteName: null,
        remoteUrl: null,
        lastCommitDate: DateTime(2025, 1, 10),
        uncommittedCount: 0,
        unpushedCommits: 0,
        commitsBehind: 0,
        sizeBytes: 10 * 1024 * 1024,
        regenerableBytes: 8 * 1024 * 1024,
        regenerableDirs: const ['target'],
      ),
    ];

    final controller = DeveloperController(
      service: _FakeDeveloperRepoService(repos),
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

    expect(find.text('flutter-app'), findsOneWidget);
    expect(find.text('legacy-rust'), findsOneWidget);
    expect(find.text('3 uncommitted'), findsOneWidget);
    expect(find.text('1 unpushed'), findsOneWidget);

    // Filter by 'Has uncommitted work'.
    await tester.tap(find.text('Has uncommitted work'));
    await tester.pumpAndSettle();
    expect(find.text('flutter-app'), findsOneWidget);
    expect(find.text('legacy-rust'), findsNothing);

    // Toggle off and filter by 'Not touched in 90 days'.
    await tester.tap(find.text('Has uncommitted work'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not touched in 90 days'));
    await tester.pumpAndSettle();
    expect(find.text('flutter-app'), findsNothing);
    expect(find.text('legacy-rust'), findsOneWidget);

    // Clear filter and test search.
    await tester.tap(find.text('Not touched in 90 days'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'flutter');
    await tester.pumpAndSettle();
    expect(find.text('flutter-app'), findsOneWidget);
    expect(find.text('legacy-rust'), findsNothing);
  });
}
