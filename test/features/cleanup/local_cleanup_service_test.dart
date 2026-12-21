import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_cleanup_service.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';

void main() {
  late Directory tempRoot;
  late Directory homeDir;
  late Directory holdingDir;
  late Directory oldLogsDir;
  late Directory packageDownloadsDir;
  late Directory crashReportsDir;
  late AppDatabase database;
  late DefaultSafeTrashService safeTrashService;
  late LocalCleanupService cleanupService;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('cleanup_service_test_');
    homeDir = Directory('${tempRoot.path}/home')..createSync(recursive: true);
    holdingDir = Directory('${tempRoot.path}/holding')
      ..createSync(recursive: true);
    oldLogsDir = Directory('${tempRoot.path}/var_log')
      ..createSync(recursive: true);
    packageDownloadsDir = Directory('${tempRoot.path}/apt_archives')
      ..createSync(recursive: true);
    crashReportsDir = Directory('${tempRoot.path}/var_crash')
      ..createSync(recursive: true);

    database = AppDatabase.openInMemory();
    final trashRepo = SqliteTrashIndexRepository(database);
    final actionLogRepo = SqliteActionLogRepository(database);
    final settingsService = DefaultSettingsService(
      SqliteSettingsRepository(database),
    );

    safeTrashService = DefaultSafeTrashService(
      trashIndexRepository: trashRepo,
      actionLogRepository: actionLogRepo,
      settingsService: settingsService,
      holdingDirectoryPath: holdingDir.path,
    );

    cleanupService = LocalCleanupService(
      safeTrashService: safeTrashService,
      homeDirectoryPath: homeDir.path,
      oldLogsPath: oldLogsDir.path,
      packageDownloadsPath: packageDownloadsDir.path,
      crashReportsPath: crashReportsDir.path,
    );
  });

  tearDown(() {
    database.close();
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  File createSizedFile(String path, int bytes) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(List<int>.filled(bytes, 42));
    return file;
  }

  test('scans all seven categories without double-counting caches', () async {
    createSizedFile('${homeDir.path}/.cache/app/data.bin', 100);
    createSizedFile('${homeDir.path}/.cache/thumbnails/normal/thumb.png', 250);
    createSizedFile(
      '${homeDir.path}/.cache/google-chrome/Default/Cache/entry',
      400,
    );
    createSizedFile('${homeDir.path}/.local/share/Trash/files/old.txt', 150);
    createSizedFile('${oldLogsDir.path}/syslog.1', 300);
    createSizedFile('${oldLogsDir.path}/active.log', 999);
    createSizedFile('${packageDownloadsDir.path}/vim.deb', 500);
    createSizedFile('${crashReportsDir.path}/app.crash', 600);

    final scan = await cleanupService.scanCategories();
    expect(scan.categories, hasLength(7));

    final byId = {for (final c in scan.categories) c.id: c};

    expect(byId[CleanupCategoryId.userCaches]!.totalBytes, 100);
    expect(byId[CleanupCategoryId.userCaches]!.requiresAdmin, isFalse);

    expect(byId[CleanupCategoryId.thumbnailsCache]!.totalBytes, 250);
    expect(byId[CleanupCategoryId.thumbnailsCache]!.requiresAdmin, isFalse);

    expect(byId[CleanupCategoryId.browserCaches]!.totalBytes, 400);
    expect(byId[CleanupCategoryId.browserCaches]!.requiresAdmin, isFalse);

    expect(byId[CleanupCategoryId.desktopTrash]!.totalBytes, 150);
    expect(byId[CleanupCategoryId.desktopTrash]!.requiresAdmin, isFalse);

    expect(byId[CleanupCategoryId.oldLogs]!.totalBytes, 300);
    expect(byId[CleanupCategoryId.oldLogs]!.requiresAdmin, isTrue);
    expect(
      byId[CleanupCategoryId.oldLogs]!.adminNotice,
      'Handled in the Updates phase',
    );

    expect(byId[CleanupCategoryId.packageDownloads]!.totalBytes, 500);
    expect(byId[CleanupCategoryId.packageDownloads]!.requiresAdmin, isTrue);

    expect(byId[CleanupCategoryId.crashReports]!.totalBytes, 600);
    expect(byId[CleanupCategoryId.crashReports]!.requiresAdmin, isTrue);

    expect(scan.cleanableBytes, 100 + 250 + 400 + 150);
  });

  test('dryRun simulates recovery without moving files', () async {
    final cacheFile = createSizedFile('${homeDir.path}/.cache/app/data.bin', 128);
    final scan = await cleanupService.scanCategories();

    final result = await cleanupService.cleanSelected(
      categories: scan.categories,
      dryRun: true,
    );

    expect(result.isDryRun, isTrue);
    expect(result.recoveredBytes, 128);
    expect(result.cleanedItemCount, 1);
    expect(result.movedEntries, isEmpty);
    expect(cacheFile.existsSync(), isTrue);
    expect(await safeTrashService.listActive(), isEmpty);
  });

  test('moves home items through Safe Trash, skips admin items, and supports undo', () async {
    final cacheFile = createSizedFile('${homeDir.path}/.cache/app/data.bin', 128);
    final thumbFile = createSizedFile(
      '${homeDir.path}/.cache/thumbnails/normal/thumb.png',
      256,
    );
    final debFile = createSizedFile('${packageDownloadsDir.path}/pkg.deb', 512);

    final scan = await cleanupService.scanCategories();
    final result = await cleanupService.cleanSelected(
      categories: scan.categories,
      dryRun: false,
    );

    expect(result.isDryRun, isFalse);
    expect(result.cleanedItemCount, 2);
    expect(result.recoveredBytes, 384);
    expect(result.failures, isEmpty);
    expect(cacheFile.existsSync(), isFalse);
    expect(thumbFile.existsSync(), isFalse);
    expect(debFile.existsSync(), isTrue);

    final activeTrash = await safeTrashService.listActive();
    expect(activeTrash, hasLength(2));

    final undoResult = await cleanupService.undoCleanup(result);
    expect(undoResult.restoredCount, 2);
    expect(undoResult.restoredBytes, 384);
    expect(undoResult.failures, isEmpty);
    expect(cacheFile.existsSync(), isTrue);
    expect(thumbFile.existsSync(), isTrue);
    expect(await safeTrashService.listActive(), isEmpty);
  });
}
