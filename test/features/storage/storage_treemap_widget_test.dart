import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/storage/domain/storage_explorer_models.dart';
import 'package:storage_keeper/features/storage/domain/storage_explorer_service.dart';
import 'package:storage_keeper/features/storage/ui/explorer_preview_panel.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_page.dart';
import 'package:storage_keeper/features/storage/ui/storage_space_accounting_bar.dart';
import 'package:storage_keeper/features/storage/ui/storage_treemap_view.dart';

class _TreemapFakeExplorerService implements StorageExplorerService {
  final now = DateTime.utc(2026, 12, 20);

  @override
  Future<String> resolveRootPath() async => '/home/user';

  @override
  Future<ExplorerViewSnapshot> browse({
    String? rootPath,
    String? folderPath,
    StorageCategory? categoryFilter,
    ExplorerSizeFilter sizeFilter = ExplorerSizeFilter.any,
    ExplorerAgeFilter ageFilter = ExplorerAgeFilter.any,
    String? locationFilter,
    String searchQuery = '',
    ExplorerSortField sortField = ExplorerSortField.size,
    ExplorerSortDirection sortDirection = ExplorerSortDirection.descending,
    bool forceReloadIndex = false,
  }) async {
    final current = folderPath ?? '/home/user';
    final isVideos = current == '/home/user/Videos';
    final raw = isVideos
        ? <ExplorerEntry>[
            ExplorerEntry(
              path: '/home/user/Videos/clip.mp4',
              name: 'clip.mp4',
              parentPath: '/home/user/Videos',
              kind: ExplorerEntryKind.file,
              sizeBytes: 200 * 1024 * 1024,
              modifiedAt: now,
              category: StorageCategory.videos,
              extension: 'mp4',
            ),
          ]
        : <ExplorerEntry>[
            ExplorerEntry(
              path: '/home/user/Videos',
              name: 'Videos',
              parentPath: '/home/user',
              kind: ExplorerEntryKind.folder,
              sizeBytes: 200 * 1024 * 1024,
              modifiedAt: now,
              category: StorageCategory.videos,
              fileCount: 4,
            ),
            ExplorerEntry(
              path: '/home/user/notes.txt',
              name: 'notes.txt',
              parentPath: '/home/user',
              kind: ExplorerEntryKind.file,
              sizeBytes: 50 * 1024 * 1024,
              modifiedAt: now.subtract(const Duration(days: 120)),
              category: StorageCategory.documents,
              extension: 'txt',
              previewKind: ExplorerPreviewKind.text,
            ),
          ];

    final filtered = raw
        .where((e) => categoryFilter == null || e.category == categoryFilter)
        .where((e) => sizeFilter.matches(e.sizeBytes))
        .where((e) => ageFilter.matches(e.modifiedAt, now: now))
        .where(
          (e) =>
              locationFilter == null ||
              e.path == locationFilter ||
              e.path.startsWith('$locationFilter/'),
        )
        .where(
          (e) =>
              searchQuery.trim().isEmpty ||
              e.name.toLowerCase().contains(searchQuery.trim().toLowerCase()),
        )
        .toList();

    return ExplorerViewSnapshot(
      rootPath: '/home/user',
      currentPath: current,
      breadcrumbs: isVideos
          ? const <ExplorerBreadcrumb>[
              ExplorerBreadcrumb(label: 'user', path: '/home/user'),
              ExplorerBreadcrumb(label: 'Videos', path: '/home/user/Videos'),
            ]
          : const <ExplorerBreadcrumb>[
              ExplorerBreadcrumb(label: 'user', path: '/home/user'),
            ],
      volumeStats: const DiskVolumeStats(
        totalBytes: 1000 * 1024 * 1024,
        usedBytes: 600 * 1024 * 1024,
        freeBytes: 400 * 1024 * 1024,
        mountPath: '/home/user',
      ),
      categories: const <CategoryUsage>[
        CategoryUsage(
          category: StorageCategory.videos,
          bytes: 200 * 1024 * 1024,
          fileCount: 4,
        ),
        CategoryUsage(
          category: StorageCategory.documents,
          bytes: 50 * 1024 * 1024,
          fileCount: 1,
        ),
      ],
      entries: filtered,
      totalScannedBytes: 250 * 1024 * 1024,
      totalFileCount: 5,
      spaceBreakdown: const StorageSpaceBreakdown(
        volumeTotalBytes: 1000 * 1024 * 1024,
        volumeUsedBytes: 600 * 1024 * 1024,
        volumeFreeBytes: 400 * 1024 * 1024,
        indexedBytes: 250 * 1024 * 1024,
        volumeIndexedBytes: 250 * 1024 * 1024,
        inaccessibleCount: 3,
        unaccountedBytes: 350 * 1024 * 1024,
      ),
    );
  }

  @override
  Future<List<ExplorerEntry>> collectFilesForReview(
    ExplorerEntry entry, {
    int limit = 200,
  }) async {
    if (!entry.isFolder) {
      return <ExplorerEntry>[entry];
    }
    return <ExplorerEntry>[
      ExplorerEntry(
        path: '/home/user/Videos/clip.mp4',
        name: 'clip.mp4',
        parentPath: '/home/user/Videos',
        kind: ExplorerEntryKind.file,
        sizeBytes: 200 * 1024 * 1024,
        modifiedAt: now,
        category: StorageCategory.videos,
        extension: 'mp4',
      ),
    ];
  }

  @override
  Future<ExplorerPreviewData> loadPreview(ExplorerEntry entry) async =>
      ExplorerPreviewData(
        path: entry.path,
        kind: ExplorerPreviewKind.text,
        textSnippet: 'Preview ${entry.name}',
      );

  @override
  Future<bool> showInFolder(String path) async => true;

  @override
  Future<void> addToProtectedLocations(String path, {String? label}) async {}

  @override
  Future<void> removeFromProtectedLocations(String path) async {}

  @override
  Future<TrashIndexEntry> moveToRecovery(String path) async =>
      throw UnimplementedError();

  @override
  Future<TrashRestoreResult> undoMoveToRecovery(TrashIndexEntry entry) async =>
      throw UnimplementedError();
}

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: AppTheme.light(),
    home: Scaffold(body: child),
  );
}

void main() {
  testWidgets(
    'treemap syncs selection with list, drills down on double tap, separates space, and sends to review',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final sentToSwipe = <ExplorerEntry>[];
      final sentToInbox = <ExplorerEntry>[];

      final controller = StorageExplorerController(
        service: _TreemapFakeExplorerService(),
      );

      await tester.pumpWidget(
        _wrap(
          StorageExplorerPage(
            controller: controller,
            onSendToSwipeReview: (entries) async {
              sentToSwipe.addAll(entries);
            },
            onSendToFileInbox: sentToInbox.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // EXP-07: Space accounting bar separates indexed, inaccessible, unaccounted, free.
      expect(find.byType(StorageSpaceAccountingBar), findsOneWidget);
      expect(find.textContaining('3 skipped (unreadable)'), findsOneWidget);

      // EXP-01 & EXP-03: Treemap and ordinary file list both visible in Split mode.
      expect(find.byType(StorageTreemapView), findsOneWidget);
      expect(find.text('Videos'), findsOneWidget);
      expect(find.text('notes.txt'), findsOneWidget);

      // Tap the largest tile (left side of treemap canvas) to select Videos folder.
      final treemapPaint = find.byKey(
        const ValueKey<String>('storage_treemap_canvas'),
      );
      final topLeft = tester.getTopLeft(treemapPaint);
      await tester.tapAt(topLeft + const Offset(24, 24));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      // EXP-03 & EXP-04: Videos is selected and inspector shows counts, sizes, metadata.
      expect(controller.selectedEntry?.name, 'Videos');
      expect(find.byType(ExplorerPreviewPanel), findsOneWidget);
      expect(find.text('4 files'), findsOneWidget);

      // EXP-06: Send selected folder to Swipe Review & File Inbox from inspector.
      await tester.ensureVisible(find.text('Swipe Review'));
      await tester.tap(find.text('Swipe Review'));
      await tester.pumpAndSettle();
      expect(sentToSwipe.map((e) => e.name), ['clip.mp4']);

      await tester.ensureVisible(find.text('File Inbox'));
      await tester.tap(find.text('File Inbox'));
      await tester.pumpAndSettle();
      expect(sentToInbox.map((e) => e.name), ['Videos']);

      // EXP-02: Drill down into Videos from treemap Open action.
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(controller.currentPath, '/home/user/Videos');
      expect(find.text('clip.mp4'), findsOneWidget);

      // Navigate back via breadcrumb.
      await tester.tap(find.text('user'));
      await tester.pumpAndSettle();
      expect(controller.currentPath, '/home/user');

      // EXP-05: Filter by Size >= 100 MB hides notes.txt (50 MB).
      await tester.tap(find.text('Size: Any size'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Size: >= 100 MB').last);
      await tester.pumpAndSettle();

      expect(find.text('Videos'), findsOneWidget);
      expect(find.text('notes.txt'), findsNothing);
    },
  );
}
