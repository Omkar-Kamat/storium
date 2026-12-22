import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/app.dart';
import 'package:storage_keeper/features/automation/domain/automation_models.dart';
import 'package:storage_keeper/features/automation/domain/automation_service.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/ui/dashboard_controller.dart';

class _FakeStorageScanner implements StorageScanner {
  _FakeStorageScanner({
    this.cachedSnapshot,
    this.freshSnapshot,
  });

  final StorageScanSnapshot? cachedSnapshot;
  final StorageScanSnapshot? freshSnapshot;
  Completer<StorageScanSnapshot>? activeCompleter;
  StreamController<ScanProgress>? activeProgressController;
  bool cancelled = false;

  @override
  Future<StorageScanSnapshot?> loadCachedSnapshot() async => cachedSnapshot;

  @override
  Future<bool> hasInterruptedScan({String? rootPath}) async => false;

  @override
  Future<void> clearInterruptedScan() async {}

  @override
  StorageScanSession startScan({
    String? rootPath,
    bool forceFullRescan = false,
  }) {
    cancelled = false;
    activeCompleter = Completer<StorageScanSnapshot>();
    activeProgressController = StreamController<ScanProgress>.broadcast();
    return _FakeScanSession(this);
  }

  void emitProgress(ScanProgress progress) {
    activeProgressController?.add(progress);
  }

  void completeFresh() {
    final snapshot = freshSnapshot ?? cachedSnapshot!;
    if (!(activeCompleter?.isCompleted ?? true)) {
      activeCompleter!.complete(snapshot);
    }
    activeProgressController?.close();
  }
}

class _FakeScanSession implements StorageScanSession {
  _FakeScanSession(this._scanner);

  final _FakeStorageScanner _scanner;

  @override
  Stream<ScanProgress> get progress => _scanner.activeProgressController!.stream;

  @override
  Future<StorageScanSnapshot> get result => _scanner.activeCompleter!.future;

  @override
  bool get isPaused => false;

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Future<void> cancel() async {
    _scanner.cancelled = true;
    if (!(_scanner.activeCompleter?.isCompleted ?? true)) {
      _scanner.activeCompleter!.completeError(const ScanCancelledException());
    }
    await _scanner.activeProgressController?.close();
  }
}

StorageScanSnapshot _buildSnapshot({required bool isFromCache}) {
  return StorageScanSnapshot(
    volumeStats: const DiskVolumeStats(
      totalBytes: 500000000000,
      usedBytes: 200000000000,
      freeBytes: 300000000000,
      mountPath: '/home',
    ),
    categories: const <CategoryUsage>[
      CategoryUsage(category: StorageCategory.images, bytes: 40000000000, fileCount: 120),
      CategoryUsage(category: StorageCategory.videos, bytes: 80000000000, fileCount: 25),
      CategoryUsage(category: StorageCategory.audio, bytes: 10000000000, fileCount: 40),
      CategoryUsage(category: StorageCategory.documents, bytes: 20000000000, fileCount: 300),
      CategoryUsage(category: StorageCategory.archives, bytes: 15000000000, fileCount: 12),
      CategoryUsage(category: StorageCategory.appsAndCaches, bytes: 25000000000, fileCount: 500),
      CategoryUsage(category: StorageCategory.other, bytes: 10000000000, fileCount: 50),
    ],
    biggestFolders: const <FolderUsage>[
      FolderUsage(
        path: '/home/user/Videos',
        name: 'Videos',
        bytes: 80000000000,
        fileCount: 25,
      ),
      FolderUsage(
        path: '/home/user/Pictures',
        name: 'Pictures',
        bytes: 40000000000,
        fileCount: 120,
      ),
    ],
    totalScannedBytes: 200000000000,
    totalFiles: 1047,
    scannedAt: DateTime.utc(2026, 12, 19),
    isFromCache: isFromCache,
    rootPath: '/home/user',
  );
}

void main() {
  testWidgets(
    'Dashboard shows cached data immediately, supports live progress & cancel, and navigates actions',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final scanner = _FakeStorageScanner(
        cachedSnapshot: _buildSnapshot(isFromCache: true),
        freshSnapshot: _buildSnapshot(isFromCache: false),
      );
      final controller = DashboardController(scanner: scanner);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        StorageKeeperApp(dashboardController: controller),
      );
      await tester.pump();
      await tester.pump();

      // Cached stats render immediately while background scan is active.
      expect(find.text('500 GB'), findsOneWidget);
      expect(find.text('200 GB'), findsWidgets);
      expect(find.text('300 GB'), findsOneWidget);
      expect(find.text('Images'), findsOneWidget);
      expect(find.text('Videos'), findsWidgets);
      expect(find.text('Apps & Caches'), findsOneWidget);
      expect(find.text('Biggest Folders'), findsOneWidget);

      // Live progress updates appear and Cancel button works.
      scanner.emitProgress(
        const ScanProgress(
          scannedFiles: 42,
          scannedBytes: 1048576,
          currentPath: '/home/user/Downloads',
        ),
      );
      await tester.pump();

      expect(find.textContaining('42 files'), findsOneWidget);
      expect(find.text('/home/user/Downloads'), findsOneWidget);

      await tester.tap(find.text('Cancel').first);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      expect(scanner.cancelled, isTrue);
      expect(controller.isScanning, isFalse);
      expect(find.text('Quick Scan'), findsOneWidget);

      // Three large action cards navigate to their respective destinations.
      await tester.tap(find.text('Clean now'));
      await tester.pumpAndSettle();
      expect(find.text('Ready to scan for safe cleanup items'), findsOneWidget);

      await tester.tap(find.text('Dashboard').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Update now'));
      await tester.pumpAndSettle();
      expect(find.text('Update service not wired'), findsOneWidget);

      await tester.tap(find.text('Dashboard').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sort my media'));
      await tester.pumpAndSettle();
      expect(find.text('Media index not configured'), findsOneWidget);
    },
  );

  testWidgets(
    'DashboardPage shows low disk space alert and runs one-click safe cleanup',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final lowDiskSnapshot = StorageScanSnapshot(
        rootPath: '/home',
        volumeStats: const DiskVolumeStats(
          totalBytes: 100000000000,
          usedBytes: 96000000000,
          freeBytes: 4000000000,
          mountPath: '/home',
        ),
        categories: const <CategoryUsage>[],
        biggestFolders: const <FolderUsage>[],
        totalScannedBytes: 0,
        totalFiles: 0,
        scannedAt: DateTime.utc(2026, 12, 21),
        isFromCache: true,
      );
      final scanner = _FakeStorageScanner(
        cachedSnapshot: lowDiskSnapshot,
        freshSnapshot: lowDiskSnapshot,
      );
      final autoService = _FakeLowDiskAutomationService();
      final controller = DashboardController(
        scanner: scanner,
        automationService: autoService,
      );

      await tester.pumpWidget(
        StorageKeeperApp(dashboardController: controller),
      );
      await tester.pump();
      await tester.pump();
      scanner.completeFresh();
      await tester.pumpAndSettle();

      expect(find.textContaining('Low disk space:'), findsOneWidget);
      expect(find.text('Clean Safe Junk Now'), findsOneWidget);

      await tester.tap(find.text('Clean Safe Junk Now'));
      await tester.pump();
      scanner.completeFresh();
      await tester.pumpAndSettle();

      expect(autoService.oneClickCalls, 1);
      expect(
        find.text('Moved 5 safe junk item(s) (120 MB) to Safe Trash.'),
        findsOneWidget,
      );
    },
  );
}

class _FakeLowDiskAutomationService implements AutomationService {
  int oneClickCalls = 0;

  @override
  Future<AutomationTaskRunResult> runOneClickLowDiskCleanup() async {
    oneClickCalls++;
    return AutomationTaskRunResult(
      task: AutomationTaskKind.safeJunkCleanup,
      dryRun: false,
      success: true,
      summary: 'Moved 5 safe junk item(s) (120 MB) to Safe Trash.',
      ranAt: DateTime.utc(2026, 12, 21),
      itemsAffected: 5,
      bytesReclaimed: 120 * 1024 * 1024,
    );
  }

  @override
  Future<AutomationConfig> addNeverTouchFolder(String folderPath) =>
      throw UnimplementedError();

  @override
  Future<AutomationConfig> loadConfig() => throw UnimplementedError();

  @override
  Future<String?> pickNeverTouchFolder() => throw UnimplementedError();

  @override
  Future<AutomationDryRunPreview> previewDryRun() => throw UnimplementedError();

  @override
  Future<AutomationConfig> removeNeverTouchFolder(String folderPath) =>
      throw UnimplementedError();

  @override
  Future<AutomationTaskRunResult> runTask(
    AutomationTaskKind task, {
    bool dryRun = false,
  }) =>
      throw UnimplementedError();

  @override
  Future<AutomationConfig> saveJobConfig(AutomationJobConfig jobConfig) =>
      throw UnimplementedError();
}
