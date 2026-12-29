import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/features/applications/domain/application_models.dart';
import 'package:storage_keeper/features/applications/domain/application_service.dart';
import 'package:storage_keeper/features/applications/ui/applications_controller.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';
import 'package:storage_keeper/features/updates/ui/maintain_page.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';

void main() {
  testWidgets(
    'MaintainPage switches between Updates and Applications, filters multi-format apps, and previews removal plan',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final updateService = _FakeUpdateService();
      final updatesController = UpdatesController(
        service: updateService,
        enablePeriodicBackgroundChecks: false,
      );
      final appService = _FakeApplicationService();
      final appsController = ApplicationsController(service: appService);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MaintainPage(
              updatesController: updatesController,
              applicationsController: appsController,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Updates tab is preserved (APP-06).
      expect(find.text('Updates'), findsOneWidget);
      expect(find.text('Applications'), findsOneWidget);
      expect(find.text('curl'), findsOneWidget);

      // Switch to Applications tab.
      await tester.tap(find.text('Applications'));
      await tester.pumpAndSettle();

      expect(find.text('Installed applications'), findsOneWidget);
      expect(find.text('firefox'), findsNWidgets(2));
      expect(find.text('Obsidian'), findsOneWidget);
      expect(find.text('Also in Snap'), findsOneWidget);
      expect(find.text('Also in APT'), findsOneWidget);

      // Filter to Multiple formats only (APP-03).
      await tester.tap(find.widgetWithText(FilterChip, 'Multiple formats'));
      await tester.pumpAndSettle();
      expect(find.text('firefox'), findsNWidgets(2));
      expect(find.text('Obsidian'), findsNothing);

      // Clear multi-format filter and open removal preview for APT firefox.
      await tester.tap(find.widgetWithText(FilterChip, 'Multiple formats'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, 'Remove').first);
      await tester.pumpAndSettle();

      // Review dialog shows prerequisites, affected dependencies, and honest rollback notice.
      expect(find.textContaining('Review removal:'), findsOneWidget);
      expect(find.text('Prerequisite checks'), findsOneWidget);
      expect(
        find.textContaining('Affected packages (2): firefox, firefox-locale-en'),
        findsOneWidget,
      );
      expect(
        find.textContaining('cannot be automatically rolled back'),
        findsOneWidget,
      );

      // Approve and execute removal.
      await tester.tap(find.text('Authenticate & remove'));
      await tester.pumpAndSettle();

      expect(appService.removedIds, ['apt:firefox']);
      expect(find.textContaining('Successfully removed 1 application'), findsOneWidget);
    },
  );
}

class _FakeUpdateService implements UpdateService {
  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async => null;

  @override
  Future<DateTime?> getLastCheckedAt() async => null;

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async {
    return UpdateCheckSnapshot(
      updates: const <PendingUpdate>[
        PendingUpdate(
          id: 'apt:curl',
          name: 'curl',
          packageName: 'curl',
          currentVersion: '8.18.0-1',
          newVersion: '8.18.0-2',
          source: UpdateSource.system,
        ),
      ],
      sourceStatuses: const [],
      checkedAt: DateTime.utc(2026, 12, 29),
    );
  }

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    return UpdateInstallResult(
      outcome: UpdateHistoryOutcome.success,
      targetedUpdates: updates,
      succeededIds: const <String>[],
      failedIds: const <String>[],
      logs: const <String>[],
      completedAt: DateTime.utc(2026, 12, 29),
    );
  }

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() async =>
      const <PostUpdateCleanupOption>[];

  @override
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> options, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    return PostUpdateCleanupResult(
      outcome: UpdateHistoryOutcome.success,
      completedKinds: const <PostUpdateCleanupKind>[],
      failedKinds: const <PostUpdateCleanupKind>[],
      reclaimedBytesEstimate: 0,
      logs: const <String>[],
      completedAt: DateTime.utc(2026, 12, 29),
    );
  }

  @override
  Future<List<UpdateHistoryEntry>> loadHistory() async =>
      const <UpdateHistoryEntry>[];

  @override
  Future<void> requestSystemRestart() async {}
}

class _FakeApplicationService implements ApplicationService {
  final List<String> removedIds = <String>[];

  @override
  Future<ApplicationInventorySnapshot> loadInventory() async {
    return ApplicationInventorySnapshot(
      apps: const <InstalledApplication>[
        InstalledApplication(
          id: 'apt:firefox',
          name: 'firefox',
          packageName: 'firefox',
          version: '134.0-1',
          source: AppPackageSource.apt,
          sourceDetail: 'APT',
          normalizedKey: 'firefox',
          attributableBytes: 250 * 1024 * 1024,
          duplicateFormats: <AppPackageSource>[AppPackageSource.snap],
        ),
        InstalledApplication(
          id: 'snap:firefox',
          name: 'firefox',
          packageName: 'firefox',
          version: '134.0-1',
          source: AppPackageSource.snap,
          sourceDetail: 'Snap',
          normalizedKey: 'firefox',
          attributableBytes: 260 * 1024 * 1024,
          duplicateFormats: <AppPackageSource>[AppPackageSource.apt],
        ),
        InstalledApplication(
          id: 'appimage:/home/user/Obsidian-1.7.7.AppImage',
          name: 'Obsidian',
          packageName: 'Obsidian-1.7.7.AppImage',
          version: '1.7.7',
          source: AppPackageSource.appimage,
          sourceDetail: 'AppImage',
          normalizedKey: 'obsidian',
          attributableBytes: 120 * 1024 * 1024,
          installPath: '/home/user/Obsidian-1.7.7.AppImage',
        ),
      ],
      sourceStatuses: const <AppSourceStatus>[
        AppSourceStatus(
          source: AppPackageSource.apt,
          available: true,
          appCount: 1,
        ),
        AppSourceStatus(
          source: AppPackageSource.snap,
          available: true,
          appCount: 1,
        ),
        AppSourceStatus(
          source: AppPackageSource.flatpak,
          available: true,
          appCount: 0,
        ),
        AppSourceStatus(
          source: AppPackageSource.appimage,
          available: true,
          appCount: 1,
        ),
      ],
      multiFormatGroups: const <MultiFormatAppGroup>[
        MultiFormatAppGroup(
          normalizedKey: 'firefox',
          displayName: 'firefox',
          apps: <InstalledApplication>[],
        ),
      ],
      checkedAt: DateTime.utc(2026, 12, 29),
    );
  }

  @override
  Future<ApplicationRemovalPreview> previewRemoval(
    InstalledApplication app,
  ) async {
    return ApplicationRemovalPreview(
      app: app,
      affectedPackages: const <String>['firefox', 'firefox-locale-en'],
      consequences: const <String>['Removes firefox via APT.'],
      rollbackNotice:
          'Native package removal cannot be automatically rolled back by Storium.',
      estimatedFreedBytes: app.attributableBytes,
    );
  }

  @override
  Future<MaintenancePrerequisiteStatus> checkPrerequisites(
    List<InstalledApplication> apps,
  ) async {
    return const MaintenancePrerequisiteStatus(
      freeRootBytes: 20 * 1024 * 1024 * 1024,
      hasSufficientSpace: true,
      isPackageSystemLocked: false,
      isReadOnlyMode: false,
      helperAvailable: true,
    );
  }

  @override
  Future<ApplicationBatchRemovalResult> removeApplications(
    List<InstalledApplication> apps, {
    void Function(String line)? onLogLine,
    void Function(int completed, int total, InstalledApplication current)?
        onProgress,
  }) async {
    removedIds.addAll(apps.map((a) => a.id));
    return ApplicationBatchRemovalResult(
      outcomes: apps
          .map(
            (a) => ApplicationRemovalOutcome(
              app: a,
              succeeded: true,
              message: 'Removed ${a.name}',
            ),
          )
          .toList(growable: false),
      cancelled: false,
      rebootRequired: false,
      summaryMessage: 'Successfully removed ${apps.length} application(s).',
    );
  }
}
