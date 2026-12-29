import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_shell.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/preview/domain/quick_look_models.dart';
import 'package:storage_keeper/core/preview/domain/quick_look_service.dart';
import 'package:storage_keeper/core/preview/ui/quick_look_dialog.dart';
import 'package:storage_keeper/core/preview/ui/quick_look_service_scope.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/storage/domain/storage_explorer_models.dart';
import 'package:storage_keeper/features/storage/domain/storage_explorer_service.dart';
import 'package:storage_keeper/features/storage/ui/explorer_preview_panel.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_page.dart';

class _FakeStorageExplorerService implements StorageExplorerService {
  _FakeStorageExplorerService({List<ExplorerEntry>? customRootEntries})
      : _rootEntries = customRootEntries ?? _defaultRootEntries();

  final List<ExplorerEntry> _rootEntries;
  final Set<String> protectedPaths = <String>{};
  final Set<String> trashedPaths = <String>{};
  final List<String> shownInFolder = <String>[];

  static List<ExplorerEntry> _defaultRootEntries() {
    final now = DateTime.utc(2026, 12, 20);
    return <ExplorerEntry>[
      ExplorerEntry(
        path: '/home/user/Documents',
        name: 'Documents',
        parentPath: '/home/user',
        kind: ExplorerEntryKind.folder,
        sizeBytes: 4096,
        modifiedAt: now,
        category: StorageCategory.documents,
      ),
      ExplorerEntry(
        path: '/home/user/notes.txt',
        name: 'notes.txt',
        parentPath: '/home/user',
        kind: ExplorerEntryKind.file,
        sizeBytes: 1024,
        modifiedAt: now.subtract(const Duration(days: 2)),
        category: StorageCategory.documents,
        extension: 'txt',
        previewKind: ExplorerPreviewKind.text,
      ),
      ExplorerEntry(
        path: '/home/user/photo.png',
        name: 'photo.png',
        parentPath: '/home/user',
        kind: ExplorerEntryKind.file,
        sizeBytes: 2048,
        modifiedAt: now.subtract(const Duration(days: 1)),
        category: StorageCategory.images,
        extension: 'png',
        previewKind: ExplorerPreviewKind.image,
      ),
    ];
  }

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
    final isDocs = current == '/home/user/Documents';
    final source = isDocs
        ? <ExplorerEntry>[
            ExplorerEntry(
              path: '/home/user/Documents/budget.csv',
              name: 'budget.csv',
              parentPath: '/home/user/Documents',
              kind: ExplorerEntryKind.file,
              sizeBytes: 4096,
              modifiedAt: DateTime.utc(2026, 12, 20),
              category: StorageCategory.documents,
              extension: 'csv',
              previewKind: ExplorerPreviewKind.text,
            ),
          ]
        : _rootEntries;

    final filtered = source
        .where((e) => !trashedPaths.contains(e.path))
        .where((e) => categoryFilter == null || e.category == categoryFilter)
        .where((e) => sizeFilter.matches(e.sizeBytes))
        .where((e) => ageFilter.matches(e.modifiedAt))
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
        .map((e) => e.copyWith(isProtected: protectedPaths.contains(e.path)))
        .toList();

    final factor = sortDirection == ExplorerSortDirection.ascending ? 1 : -1;
    filtered.sort((a, b) {
      final cmp = switch (sortField) {
        ExplorerSortField.size => a.sizeBytes.compareTo(b.sizeBytes),
        ExplorerSortField.age => a.modifiedAt.compareTo(b.modifiedAt),
        ExplorerSortField.type => a.category.label.compareTo(b.category.label),
        ExplorerSortField.name => a.name.compareTo(b.name),
      };
      return cmp * factor;
    });

    final totalBytes = filtered.fold<int>(0, (sum, e) => sum + e.sizeBytes);
    final docsBytes = filtered
        .where((e) => e.category == StorageCategory.documents)
        .fold<int>(0, (sum, e) => sum + e.sizeBytes);
    final imgBytes = filtered
        .where((e) => e.category == StorageCategory.images)
        .fold<int>(0, (sum, e) => sum + e.sizeBytes);

    return ExplorerViewSnapshot(
      rootPath: '/home/user',
      currentPath: current,
      breadcrumbs: isDocs
          ? const <ExplorerBreadcrumb>[
              ExplorerBreadcrumb(label: 'user', path: '/home/user'),
              ExplorerBreadcrumb(
                label: 'Documents',
                path: '/home/user/Documents',
              ),
            ]
          : const <ExplorerBreadcrumb>[
              ExplorerBreadcrumb(label: 'user', path: '/home/user'),
            ],
      volumeStats: const DiskVolumeStats(
        totalBytes: 1000000,
        usedBytes: 400000,
        freeBytes: 600000,
        mountPath: '/home/user',
      ),
      categories: <CategoryUsage>[
        CategoryUsage(
          category: StorageCategory.documents,
          bytes: docsBytes,
          fileCount: 2,
        ),
        CategoryUsage(
          category: StorageCategory.images,
          bytes: imgBytes,
          fileCount: 1,
        ),
      ],
      entries: filtered,
      totalScannedBytes: totalBytes,
      totalFileCount: filtered.length,
      isSearchActive: searchQuery.trim().isNotEmpty,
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
    if (entry.path == '/home/user/Documents') {
      return <ExplorerEntry>[
        ExplorerEntry(
          path: '/home/user/Documents/budget.csv',
          name: 'budget.csv',
          parentPath: '/home/user/Documents',
          kind: ExplorerEntryKind.file,
          sizeBytes: 4096,
          modifiedAt: DateTime.utc(2026, 12, 20),
          category: StorageCategory.documents,
          extension: 'csv',
          previewKind: ExplorerPreviewKind.text,
        ),
      ];
    }
    return _rootEntries.where((e) => !e.isFolder).take(limit).toList();
  }

  @override
  Future<ExplorerPreviewData> loadPreview(ExplorerEntry entry) async {
    return ExplorerPreviewData(
      path: entry.path,
      kind: ExplorerPreviewKind.text,
      textSnippet: 'Preview content for ${entry.name}',
    );
  }

  @override
  Future<bool> showInFolder(String path) async {
    shownInFolder.add(path);
    return true;
  }

  @override
  Future<void> addToProtectedLocations(String path, {String? label}) async {
    protectedPaths.add(path);
  }

  @override
  Future<void> removeFromProtectedLocations(String path) async {
    protectedPaths.remove(path);
  }

  @override
  Future<TrashIndexEntry> moveToRecovery(String path) async {
    trashedPaths.add(path);
    return TrashIndexEntry(
      id: 1,
      originalPath: path,
      holdingPath: '/tmp/holding/${path.split('/').last}',
      sizeBytes: 1024,
      deletedAt: DateTime.now().toUtc(),
      expiresAt: DateTime.now().toUtc().add(const Duration(days: 30)),
    );
  }

  @override
  Future<TrashRestoreResult> undoMoveToRecovery(TrashIndexEntry entry) async {
    trashedPaths.remove(entry.originalPath);
    return TrashRestoreResult.restored(
      entry: entry,
      restoredPath: entry.originalPath,
    );
  }
}

Widget _wrapTestApp(Widget child) {
  return QuickLookServiceScope(
    service: _FakeQuickLookService(),
    child: MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: child),
    ),
  );
}

class _FakeQuickLookService implements QuickLookService {
  @override
  QuickLookMediaKind classify(QuickLookItem item) => QuickLookMediaKind.text;

  @override
  void clearCache() {}

  @override
  Uint8List? getCachedThumbnail(
    String path, {
    int? sizeBytes,
    DateTime? modifiedAt,
  }) =>
      null;

  @override
  Future<List<QuickLookOpenWithApp>> listOpenWithApps(String path) async =>
      const <QuickLookOpenWithApp>[];

  @override
  Future<QuickLookPreviewPayload> loadPreview(QuickLookItem item) async {
    return QuickLookPreviewPayload(
      path: item.path,
      kind: QuickLookMediaKind.text,
      textContent: 'Preview content for ${item.displayName}',
    );
  }

  @override
  Future<Uint8List?> loadThumbnailBytes(QuickLookItem item) async => null;

  @override
  Future<bool> openDefault(String path) async => true;

  @override
  Future<bool> openWithApp(String path, QuickLookOpenWithApp app) async => true;

  @override
  Future<bool> showInFolder(String path) async => true;
}

void main() {
  testWidgets('renders category overview, drills down, and navigates breadcrumbs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final service = _FakeStorageExplorerService();
    final controller = StorageExplorerController(service: service);

    await tester.pumpWidget(
      _wrapTestApp(StorageExplorerPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Storage by category'), findsOneWidget);
    expect(find.text('Documents'), findsOneWidget);
    expect(find.text('notes.txt'), findsOneWidget);

    // Tap Documents folder to drill down.
    await tester.tap(find.text('Documents').first);
    await tester.pumpAndSettle();

    expect(find.text('budget.csv'), findsOneWidget);
    expect(find.text('notes.txt'), findsNothing);

    // Tap root breadcrumb to go back up.
    await tester.tap(find.text('user'));
    await tester.pumpAndSettle();

    expect(find.text('notes.txt'), findsOneWidget);
  });

  testWidgets('selects file, shows inline preview, and Space opens Quick Look', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final service = _FakeStorageExplorerService();
    final controller = StorageExplorerController(service: service);

    await tester.pumpWidget(
      _wrapTestApp(StorageExplorerPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('notes.txt'));
    await tester.pumpAndSettle();

    expect(find.byType(ExplorerPreviewPanel), findsOneWidget);
    expect(find.text('Preview content for notes.txt'), findsOneWidget);

    // Press Space to open Quick Look.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    expect(find.byType(QuickLookDialog), findsOneWidget);

    // Press Space again to close Quick Look.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    expect(find.byType(QuickLookDialog), findsNothing);
  });

  testWidgets('right-click context menu supports show in folder, protect, and move to Recovery with Undo', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final service = _FakeStorageExplorerService();
    final controller = StorageExplorerController(service: service);

    await tester.pumpWidget(
      _wrapTestApp(StorageExplorerPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    // Right-click notes.txt -> Show in folder.
    await tester.tap(
      find.text('notes.txt'),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();

    expect(find.text('Show in folder'), findsOneWidget);
    expect(find.text('Add to protected locations'), findsOneWidget);
    expect(find.text('Move to Recovery'), findsOneWidget);

    await tester.tap(find.text('Show in folder'));
    await tester.pumpAndSettle();
    expect(service.shownInFolder, contains('/home/user/notes.txt'));

    // Right-click notes.txt -> Add to protected locations.
    await tester.tap(
      find.text('notes.txt'),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to protected locations'));
    await tester.pumpAndSettle();
    expect(service.protectedPaths, contains('/home/user/notes.txt'));

    // Right-click photo.png -> Move to Recovery -> Confirm -> Undo.
    await tester.tap(
      find.text('photo.png'),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to Recovery'));
    await tester.pumpAndSettle();

    expect(find.text('Move to Recovery?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Move to Recovery'));
    await tester.pumpAndSettle();

    expect(service.trashedPaths, contains('/home/user/photo.png'));
    expect(find.text('Undo'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(service.trashedPaths, isNot(contains('/home/user/photo.png')));
  });

  testWidgets('renders 20,000 rows smoothly via virtualized ListView.builder', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.utc(2026, 12, 20);
    final manyEntries = List<ExplorerEntry>.generate(
      20000,
      (i) => ExplorerEntry(
        path: '/home/user/item_$i.txt',
        name: 'item_$i.txt',
        parentPath: '/home/user',
        kind: ExplorerEntryKind.file,
        sizeBytes: 20000 - i,
        modifiedAt: now,
        category: StorageCategory.documents,
        extension: 'txt',
      ),
    );
    final service = _FakeStorageExplorerService(customRootEntries: manyEntries);
    final controller = StorageExplorerController(service: service);

    await tester.pumpWidget(
      _wrapTestApp(StorageExplorerPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.text('item_0.txt'), findsOneWidget);
    expect(find.text('item_19999.txt'), findsNothing);
  });

  testWidgets('AppShell routes V2 Storage destination to StorageExplorerPage when newStorage flag is enabled', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final controller = StorageExplorerController(
      service: _FakeStorageExplorerService(),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AppShell(
          initialV2Destination: V2Destination.storage,
          storageExplorerController: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(StorageExplorerPage), findsOneWidget);
  });
}
