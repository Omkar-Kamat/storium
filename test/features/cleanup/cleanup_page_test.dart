import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_service.dart';
import 'package:storage_keeper/features/cleanup/domain/file_finder_models.dart';
import 'package:storage_keeper/features/cleanup/domain/file_finder_service.dart';
import 'package:storage_keeper/features/cleanup/ui/cleanup_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/cleanup_page.dart';
import 'package:storage_keeper/features/cleanup/ui/file_finder_controller.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';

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

      await tester.ensureVisible(find.text('Run Preview'));
      await tester.tap(find.text('Run Preview'));
      await tester.pumpAndSettle();

      expect(service.cleanCalls, 1);
      expect(
        find.text('Preview complete: 2.0 KB would move to Recovery'),
        findsOneWidget,
      );
      expect(find.text('Undo'), findsNothing);

      // Disable preview mode and clean for real.
      await tester.ensureVisible(find.byType(Switch));
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Clean Selected'));
      await tester.tap(find.text('Clean Selected'));
      await tester.pumpAndSettle();

      expect(service.cleanCalls, 2);
      expect(
        find.text('Moved to Recovery (still on disk): 2.0 KB'),
        findsOneWidget,
      );
      expect(find.text('Undo'), findsOneWidget);

      // Click Undo.
      await tester.ensureVisible(find.text('Undo'));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(service.undoCalls, 1);
      expect(find.text('Cleanup undone'), findsOneWidget);
    },
  );

  testWidgets(
    'Biggest Files and Forgotten Files support preview, show in folder, confirmation, Safe Trash, and 20k rows',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final fakeFinderService = _FakeFileFinderService();
      final cleanupController = CleanupController();
      final fileFinderController = FileFinderController(
        service: fakeFinderService,
        clock: () => DateTime.utc(2026, 12, 19),
      );
      addTearDown(cleanupController.dispose);
      addTearDown(fileFinderController.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: CleanupPage(
              controller: cleanupController,
              fileFinderController: fileFinderController,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Biggest Files tab.
      await tester.tap(find.text('Biggest Files'));
      await tester.pumpAndSettle();

      expect(find.text('notes.txt'), findsOneWidget);
      expect(find.text('installer.deb'), findsOneWidget);

      // Click notes.txt to inspect inline text preview.
      await tester.tap(find.text('notes.txt'));
      await tester.pumpAndSettle();
      expect(find.text('Sample preview content'), findsOneWidget);

      // Click 'Show in folder' on the preview panel.
      await tester.tap(find.text('Show in folder'));
      await tester.pumpAndSettle();
      expect(fakeFinderService.shownPaths, contains('/home/user/Docs/notes.txt'));

      // Select the first row and click 'Send to Safe Trash'.
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Send to Safe Trash'));
      await tester.pumpAndSettle();

      // Confirmation dialog must appear; cancelling must not move anything.
      expect(find.text('Move selected files to Safe Trash?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(fakeFinderService.moveCalls, 0);

      // Confirm Safe Trash move.
      await tester.tap(find.text('Send to Safe Trash'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to Safe Trash'));
      await tester.pumpAndSettle();

      expect(fakeFinderService.moveCalls, 1);
      expect(find.text('Undo'), findsOneWidget);

      // Switch to Forgotten Files tab and check used installer badge.
      await tester.tap(find.text('Forgotten Files'));
      await tester.pumpAndSettle();
      expect(find.text('Used installer'), findsOneWidget);

      // Seed 20,000 rows and verify virtualized list renders cleanly.
      final largeBatch = List<ScannedFileItem>.generate(
        20000,
        (i) => ScannedFileItem(
          path: '/home/user/Bulk/item_$i.bin',
          name: 'item_$i.bin',
          folder: '/home/user/Bulk',
          sizeBytes: 1024 + i,
          modifiedAt: DateTime(2025),
          accessedAt: DateTime(2025),
          category: StorageCategory.other,
          extension: 'bin',
          isInstaller: false,
          isArchive: false,
          isUsedInstallerOrArchive: false,
          previewKind: FilePreviewKind.none,
        ),
      );
      fileFinderController.setScannedResult(
        FileFinderScanResult(
          files: largeBatch,
          scannedAt: DateTime.utc(2026, 12, 19),
          scannedDirectoryCount: 1,
          rootPath: '/home/user',
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('20000 files shown'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _FakeFileFinderService implements FileFinderService {
  final List<String> shownPaths = <String>[];
  int moveCalls = 0;

  @override
  Future<FileFinderScanResult> scanFiles({String? rootPath}) async {
    return FileFinderScanResult(
      rootPath: '/home/user',
      scannedAt: DateTime.utc(2026, 12, 19),
      scannedDirectoryCount: 2,
      files: [
        ScannedFileItem(
          path: '/home/user/Docs/notes.txt',
          name: 'notes.txt',
          folder: '/home/user/Docs',
          sizeBytes: 4096,
          modifiedAt: DateTime(2026, 12),
          accessedAt: DateTime(2026, 12),
          category: StorageCategory.documents,
          extension: 'txt',
          isInstaller: false,
          isArchive: false,
          isUsedInstallerOrArchive: false,
          previewKind: FilePreviewKind.text,
        ),
        ScannedFileItem(
          path: '/home/user/Downloads/installer.deb',
          name: 'installer.deb',
          folder: '/home/user/Downloads',
          sizeBytes: 2048,
          modifiedAt: DateTime(2025),
          accessedAt: DateTime(2025, 1, 2),
          category: StorageCategory.appsAndCaches,
          extension: 'deb',
          isInstaller: true,
          isArchive: false,
          isUsedInstallerOrArchive: true,
          previewKind: FilePreviewKind.none,
        ),
      ],
    );
  }

  @override
  Future<FilePreviewData> loadPreview(ScannedFileItem item) async {
    return FilePreviewData(
      path: item.path,
      kind: FilePreviewKind.text,
      textSnippet: 'Sample preview content',
    );
  }

  @override
  Future<bool> showInFolder(String filePath) async {
    shownPaths.add(filePath);
    return true;
  }

  @override
  Future<CleanupExecutionResult> moveToSafeTrash(
    List<ScannedFileItem> items,
  ) async {
    moveCalls++;
    return CleanupExecutionResult(
      isDryRun: false,
      recoveredBytes: items.fold<int>(0, (sum, e) => sum + e.sizeBytes),
      cleanedItemCount: items.length,
      movedEntries: [
        for (var i = 0; i < items.length; i++)
          TrashIndexEntry(
            id: i + 1,
            originalPath: items[i].path,
            holdingPath: '/tmp/holding/${items[i].name}',
            sizeBytes: items[i].sizeBytes,
            deletedAt: DateTime.utc(2026, 12, 19),
            expiresAt: DateTime.utc(2027, 1, 18),
            actionLogId: i + 1,
          ),
      ],
      failures: const <CleanupFailure>[],
      completedAt: DateTime.utc(2026, 12, 19),
    );
  }

  @override
  Future<CleanupUndoResult> undoSafeTrash(CleanupExecutionResult result) async {
    return CleanupUndoResult(
      restoredCount: result.movedEntries.length,
      restoredBytes: result.recoveredBytes,
      failures: const <CleanupFailure>[],
    );
  }
}
