import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/activity/data/local_activity_service.dart';
import 'package:storage_keeper/features/activity/domain/activity_models.dart';
import 'package:storage_keeper/features/activity/ui/developer_weekly_report_card.dart';
import 'package:storage_keeper/features/automation/data/local_automation_service.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_repo_service.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

class _FakeDevRepoService implements DeveloperRepoService {
  @override
  Future<DeveloperScanResult?> loadCachedResult() async => DeveloperScanResult(
        scanFolders: const ['/home/dev/projects'],
        repositories: [
          GitRepoInfo(
            name: 'my-app',
            path: '/home/dev/projects/my-app',
            projectType: ProjectType.flutterDart,
            currentBranch: 'main',
            remoteName: 'origin',
            remoteUrl: 'git@github.com:dev/my-app.git',
            lastCommitDate: DateTime.utc(2026, 12, 20),
            uncommittedCount: 1,
            unpushedCommits: 2,
            commitsBehind: 0,
            sizeBytes: 100000,
            regenerableBytes: 50000,
            regenerableDirs: const ['build'],
          ),
        ],
        scannedAt: DateTime.utc(2026, 12, 21),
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
  }) =>
      throw UnimplementedError();
}

class _FakeUpdateService implements UpdateService {
  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async => UpdateCheckSnapshot(
        updates: const [
          PendingUpdate(
            id: 'developer:flutter-sdk',
            name: 'Flutter & Dart SDK (stable)',
            packageName: 'flutter-sdk',
            source: UpdateSource.developer,
            currentVersion: '3.50.3',
            newVersion: '3.51.0',
          ),
        ],
        sourceStatuses: const [],
        checkedAt: DateTime.utc(2026, 12, 21),
      );

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() => throw UnimplementedError();

  @override
  Future<DateTime?> getLastCheckedAt() async => null;

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<UpdateHistoryEntry>> loadHistory() async => const [];

  @override
  Future<void> requestSystemRestart() async {}

  @override
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> options, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() async => const [];
}

void main() {
  test('LocalActivityService computes DeveloperWeeklyReport', () async {
    final db = AppDatabase.openInMemory();
    addTearDown(db.close);
    final actionLog = SqliteActionLogRepository(db);
    final trashRepo = SqliteTrashIndexRepository(db);
    final settings = DefaultSettingsService(SqliteSettingsRepository(db));
    final safeTrash = DefaultSafeTrashService(
      trashIndexRepository: trashRepo,
      actionLogRepository: actionLog,
      settingsService: settings,
    );

    final now = DateTime.utc(2026, 12, 22);
    await actionLog.insert(
      ActionLogEntry(
        actionType: 'purge',
        targetPath: '/home/dev/.local/share/Trash/files/build',
        undoData:
            '{"originalPath":"/home/dev/projects/my-app/build","sizeBytes":1048576}',
        createdAt: now.subtract(const Duration(days: 1)),
      ),
    );
    await settings.setInt(LocalAutomationService.keyDevAdvisoryProjectsCount, 2);
    await settings.setInt(LocalAutomationService.keyDevOutdatedDepsCount, 4);

    final activityService = LocalActivityService(
      actionLogRepository: actionLog,
      trashIndexRepository: trashRepo,
      safeTrashService: safeTrash,
      fileMover: SafeFileMover(actionLogRepository: actionLog),
      settingsService: settings,
      developerRepoService: _FakeDevRepoService(),
      updateService: _FakeUpdateService(),
      clock: () => now,
    );

    final report = await activityService.getWeeklyReport(asOf: now);
    expect(report.developerReport.spaceRecoveredBytes, 1048576);
    expect(report.developerReport.reposNeedingAttentionCount, 3);
    expect(report.developerReport.updatesAvailableCount, 5);
  });

  testWidgets('DeveloperWeeklyReportCard displays all 3 metrics', (tester) async {
    const devReport = DeveloperWeeklyReport(
      spaceRecoveredBytes: 2 * 1024 * 1024,
      reposNeedingAttentionCount: 3,
      updatesAvailableCount: 5,
      unpushedReposCount: 2,
      advisoryProjectsCount: 1,
      toolchainUpdatesCount: 1,
      outdatedDepsCount: 4,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DeveloperWeeklyReportCard(report: devReport),
        ),
      ),
    );

    expect(find.text('Developer Weekly Report'), findsOneWidget);
    expect(find.text('Actually freed'), findsOneWidget);
    expect(find.text('Repos needing attention'), findsOneWidget);
    expect(find.text('Updates available'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
  });
}
