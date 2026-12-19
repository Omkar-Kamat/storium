import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_service.dart';
import 'package:storage_keeper/features/cleanup/ui/cleanup_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/cleanup_page.dart';

class _FakeCleanupService implements CleanupService {
  int cleanCalls = 0;
  int undoCalls = 0;
  bool itemsCleaned = false;

  @override
  Future<CleanupScanResult> scanCategories() async {
    return CleanupScanResult(
      scannedAt: DateTime.utc(2026, 12, 19),
      categories: [
        CleanupCategory(
          id: CleanupCategoryId.userCaches,
          title: 'User caches',
          explanation: 'Temporary app caches in your home folder.',
          requiresAdmin: false,
          items: itemsCleaned
              ? const <CleanupItem>[]
              : const [
                  CleanupItem(
                    path: '/home/user/.cache/demo/file.bin',
                    name: 'demo/file.bin',
                    sizeBytes: 2048,
                  ),
                ],
          totalBytes: itemsCleaned ? 0 : 2048,
        ),
        const CleanupCategory(
          id: CleanupCategoryId.thumbnailsCache,
          title: 'Thumbnails cache',
          explanation: 'Preview thumbnails.',
          requiresAdmin: false,
          items: <CleanupItem>[],
          totalBytes: 0,
        ),
        const CleanupCategory(
          id: CleanupCategoryId.desktopTrash,
          title: 'Desktop trash',
          explanation: 'Desktop trash items.',
          requiresAdmin: false,
          items: <CleanupItem>[],
          totalBytes: 0,
        ),
        const CleanupCategory(
          id: CleanupCategoryId.browserCaches,
          title: 'Browser caches',
          explanation: 'Browser cache files.',
          requiresAdmin: false,
          items: <CleanupItem>[],
          totalBytes: 0,
        ),
        const CleanupCategory(
          id: CleanupCategoryId.oldLogs,
          title: 'Old logs',
          explanation: 'Rotated system logs.',
          requiresAdmin: true,
          adminNotice: 'Handled in the Updates phase',
          items: [
            CleanupItem(
              path: '/var/log/syslog.1',
              name: 'syslog.1',
              sizeBytes: 4096,
            ),
          ],
          totalBytes: 4096,
        ),
        const CleanupCategory(
          id: CleanupCategoryId.packageDownloads,
          title: 'Leftover package downloads',
          explanation: 'Cached .deb files.',
          requiresAdmin: true,
          adminNotice: 'Handled in the Updates phase',
          items: <CleanupItem>[],
          totalBytes: 0,
        ),
        const CleanupCategory(
          id: CleanupCategoryId.crashReports,
          title: 'Old crash reports',
          explanation: 'System crash reports.',
          requiresAdmin: true,
          adminNotice: 'Handled in the Updates phase',
          items: <CleanupItem>[],
          totalBytes: 0,
        ),
      ],
    );
  }

  @override
  Future<CleanupExecutionResult> cleanSelected({
    required List<CleanupCategory> categories,
    required bool dryRun,
  }) async {
    cleanCalls++;
    if (dryRun) {
      return CleanupExecutionResult(
        isDryRun: true,
        recoveredBytes: 2048,
        cleanedItemCount: 1,
        movedEntries: const <TrashIndexEntry>[],
        failures: const <CleanupFailure>[],
        completedAt: DateTime.utc(2026, 12, 19),
      );
    }
    itemsCleaned = true;
    return CleanupExecutionResult(
      isDryRun: false,
      recoveredBytes: 2048,
      cleanedItemCount: 1,
      movedEntries: [
        TrashIndexEntry(
          id: 1,
          originalPath: '/home/user/.cache/demo/file.bin',
          holdingPath: '/home/user/.local/share/storage_keeper/holding/1_file.bin',
          sizeBytes: 2048,
          deletedAt: DateTime.utc(2026, 12, 19),
          expiresAt: DateTime.utc(2027, 1, 18),
        ),
      ],
      failures: const <CleanupFailure>[],
      completedAt: DateTime.utc(2026, 12, 19),
    );
  }

  @override
  Future<CleanupUndoResult> undoCleanup(CleanupExecutionResult result) async {
    undoCalls++;
    itemsCleaned = false;
    return const CleanupUndoResult(
      restoredCount: 1,
      restoredBytes: 2048,
      failures: <CleanupFailure>[],
    );
  }
}

void main() {
  testWidgets(
    'displays all categories, exact preview, dry-run, result card, and undo',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final service = _FakeCleanupService();
      final controller = CleanupController(cleanupService: service);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: CleanupPage(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('User caches'), findsOneWidget);
      expect(find.text('Thumbnails cache'), findsOneWidget);
      expect(find.text('Desktop trash'), findsOneWidget);
      expect(find.text('Browser caches'), findsOneWidget);
      expect(find.text('Old logs'), findsOneWidget);
      expect(find.text('Leftover package downloads'), findsOneWidget);
      expect(find.text('Old crash reports'), findsOneWidget);
      expect(find.text('Handled in the Updates phase'), findsNWidgets(3));
      expect(find.text('/home/user/.cache/demo/file.bin'), findsOneWidget);

      // Enable dry run and execute.
      await tester.ensureVisible(find.byType(Switch));
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Run Dry Run'));
      await tester.tap(find.text('Run Dry Run'));
      await tester.pumpAndSettle();

      expect(service.cleanCalls, 1);
      expect(
        find.text('Dry run complete: 2.0 KB would be recovered'),
        findsOneWidget,
      );
      expect(find.text('Undo'), findsNothing);

      // Disable dry run and clean for real.
      await tester.ensureVisible(find.byType(Switch));
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Clean Selected'));
      await tester.tap(find.text('Clean Selected'));
      await tester.pumpAndSettle();

      expect(service.cleanCalls, 2);
      expect(find.text('Space recovered: 2.0 KB'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);

      // Click Undo.
      await tester.ensureVisible(find.text('Undo'));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(service.undoCalls, 1);
      expect(find.text('Cleanup undone'), findsOneWidget);
    },
  );
}
