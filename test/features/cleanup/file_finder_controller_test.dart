import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/cleanup/domain/file_finder_models.dart';
import 'package:storage_keeper/features/cleanup/ui/file_finder_controller.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';

void main() {
  final now = DateTime.utc(2026, 12, 19);

  ScannedFileItem makeItem({
    required String name,
    String folder = '/home/user/Docs',
    int sizeBytes = 1000,
    int ageDays = 10,
    StorageCategory category = StorageCategory.documents,
    bool isInstaller = false,
    bool isArchive = false,
    bool isUsed = false,
  }) {
    final modified = now.subtract(Duration(days: ageDays));
    return ScannedFileItem(
      path: '$folder/$name',
      name: name,
      folder: folder,
      sizeBytes: sizeBytes,
      modifiedAt: modified,
      accessedAt: modified,
      category: category,
      extension: name.contains('.') ? name.split('.').last : '',
      isInstaller: isInstaller,
      isArchive: isArchive,
      isUsedInstallerOrArchive: isUsed,
      previewKind: FilePreviewKind.none,
    );
  }

  test('filters by type and folder and sorts Biggest Files', () {
    final controller = FileFinderController(clock: () => now);
    controller.setScannedResult(
      FileFinderScanResult(
        rootPath: '/home/user',
        scannedAt: now,
        scannedDirectoryCount: 2,
        files: [
          makeItem(
            name: 'small.txt',
            sizeBytes: 500,
          ),
          makeItem(
            name: 'movie.mp4',
            folder: '/home/user/Videos',
            sizeBytes: 5000000,
            category: StorageCategory.videos,
          ),
          makeItem(
            name: 'photo.png',
            sizeBytes: 250000,
            category: StorageCategory.images,
          ),
        ],
      ),
    );

    expect(
      controller.biggestFiles.map((e) => e.name).toList(),
      ['movie.mp4', 'photo.png', 'small.txt'],
    );

    controller.setCategoryFilter(StorageCategory.images);
    expect(controller.biggestFiles.map((e) => e.name).toList(), ['photo.png']);

    controller.setCategoryFilter(null);
    controller.setFolderFilter('/home/user/Docs');
    expect(
      controller.biggestFiles.map((e) => e.name).toList(),
      ['photo.png', 'small.txt'],
    );

    controller.setSortField(FileSortField.name);
    controller.toggleSortDirection(); // ascending
    expect(
      controller.biggestFiles.map((e) => e.name).toList(),
      ['photo.png', 'small.txt'],
    );
  });

  test('filters Forgotten Files by period and used installers/archives',
      () async {
    final controller = FileFinderController(clock: () => now);
    await controller.setActiveTab(CleanupTab.forgottenFiles);

    controller.setScannedResult(
      FileFinderScanResult(
        rootPath: '/home/user',
        scannedAt: now,
        scannedDirectoryCount: 2,
        files: [
          makeItem(name: 'recent.txt', ageDays: 5),
          makeItem(name: 'stale_45d.txt', ageDays: 45),
          makeItem(name: 'stale_2y.txt', ageDays: 800),
          makeItem(
            name: 'old_app.deb',
            folder: '/home/user/Downloads',
            ageDays: 15,
            category: StorageCategory.appsAndCaches,
            isInstaller: true,
            isUsed: true,
          ),
        ],
      ),
    );

    // Default 6 months (180d): stale_2y.txt (untouched) + old_app.deb (used).
    expect(
      controller.forgottenFiles.map((e) => e.name).toList(),
      ['stale_2y.txt', 'old_app.deb'],
    );

    controller.setForgottenPeriod(ForgottenPeriod.thirtyDays);
    expect(
      controller.forgottenFiles.map((e) => e.name).toList(),
      ['stale_2y.txt', 'stale_45d.txt', 'old_app.deb'],
    );

    controller.setForgottenFilterMode(
      ForgottenFilterMode.usedInstallersAndArchives,
    );
    expect(
      controller.forgottenFiles.map((e) => e.name).toList(),
      ['old_app.deb'],
    );
  });

  test('handles 25,000 rows smoothly for filtering, sorting, and selection',
      () {
    final controller = FileFinderController(clock: () => now);
    final manyFiles = List<ScannedFileItem>.generate(
      25000,
      (i) => makeItem(
        name: 'file_$i.bin',
        folder: '/home/user/Folder${i % 10}',
        sizeBytes: i * 1024,
        ageDays: i % 400,
      ),
    );

    controller.setScannedResult(
      FileFinderScanResult(
        rootPath: '/home/user',
        scannedAt: now,
        scannedDirectoryCount: 10,
        files: manyFiles,
      ),
    );

    expect(controller.biggestFiles.length, 25000);
    expect(controller.biggestFiles.first.name, 'file_24999.bin');

    controller.setFolderFilter('/home/user/Folder0');
    expect(controller.biggestFiles.length, 2500);

    controller.selectAllVisible();
    expect(controller.selectedCount, 2500);
  });
}
