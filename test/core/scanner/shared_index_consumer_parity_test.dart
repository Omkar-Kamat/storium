import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/inbox_items_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_scan_session_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/reviewed_markers_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_cache_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_snapshots_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/scanner/index_scan_coordinator.dart';
import 'package:storage_keeper/core/scanner/lazy_analysis_service.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_duplicate_service.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/data/isolate_storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/data/shared_index_storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/developer/data/local_developer_cache_service.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/external_drives/data/linux_external_drive_service.dart';
import 'package:storage_keeper/features/fast_navigation/data/local_fast_navigation_service.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_models.dart';
import 'package:storage_keeper/features/file_inbox/data/local_file_inbox_service.dart';
import 'package:storage_keeper/features/storage/data/local_smart_cleanup_service.dart';
import 'package:storage_keeper/features/storage/data/local_storage_explorer_service.dart';
import 'package:storage_keeper/features/storage/data/local_storage_timeline_service.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_models.dart';
import 'package:storage_keeper/features/storage/domain/storage_timeline_models.dart';

class _FakeDiskSpaceProvider implements DiskSpaceProvider {
  const _FakeDiskSpaceProvider(this.rootPath);
  final String rootPath;

  @override
  Future<DiskVolumeStats> getVolumeStats(String path) async {
    return DiskVolumeStats(
      totalBytes: 100 * 1024 * 1024,
      usedBytes: 40 * 1024 * 1024,
      freeBytes: 60 * 1024 * 1024,
      mountPath: rootPath,
    );
  }
}

void main() {
  late Directory tempDir;
  late Directory rootDir;
  late Directory trashDir;
  late AppDatabase legacyDb;
  late AppDatabase sharedDb;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('storium_parity_');
    rootDir = Directory('${tempDir.path}/root')..createSync(recursive: true);
    trashDir = Directory('${tempDir.path}/trash')..createSync(recursive: true);

    // Build a deterministic fixture tree covering docs, photos, duplicates,
    // old files, large files, inbox, hidden files, and a build output folder.
    Directory('${rootDir.path}/Docs').createSync(recursive: true);
    Directory('${rootDir.path}/Photos').createSync(recursive: true);
    Directory('${rootDir.path}/Inbox').createSync(recursive: true);
    Directory('${rootDir.path}/AppProj/build').createSync(recursive: true);

    File('${rootDir.path}/Docs/report_alpha.pdf')
        .writeAsBytesSync(List<int>.filled(4096, 65));
    File('${rootDir.path}/Docs/notes.txt').writeAsStringSync('hello world');

    // Exact duplicate pair.
    final dupBytes = List<int>.generate(2048, (i) => (i * 31) & 0xff);
    File('${rootDir.path}/Photos/vacation_a.jpg').writeAsBytesSync(dupBytes);
    File('${rootDir.path}/Photos/vacation_a_copy.jpg').writeAsBytesSync(dupBytes);

    // Old file (mtime > 120 days ago).
    final oldFile = File('${rootDir.path}/Docs/archive_old.zip')
      ..writeAsBytesSync(List<int>.filled(1024, 9));
    oldFile.setLastModifiedSync(
      DateTime.now().toUtc().subtract(const Duration(days: 120)),
    );

    // Large file (> 10 KB threshold used in test).
    File('${rootDir.path}/Photos/big_raw.bin')
        .writeAsBytesSync(List<int>.filled(20 * 1024, 7));

    // Inbox + hidden file.
    File('${rootDir.path}/Inbox/download_item.txt').writeAsStringSync('inbox');
    File('${rootDir.path}/Inbox/.hidden_ignore.txt').writeAsStringSync('skip');

    // Build output inside project.
    File('${rootDir.path}/AppProj/build/output.o')
        .writeAsBytesSync(List<int>.filled(3072, 3));

    legacyDb = AppDatabase.openInMemory();
    sharedDb = AppDatabase.openInMemory();
  });

  tearDown(() async {
    legacyDb.raw.close();
    sharedDb.raw.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  SafeTrashService createTrash(AppDatabase db) {
    return DefaultSafeTrashService(
      trashIndexRepository: SqliteTrashIndexRepository(db),
      actionLogRepository: SqliteActionLogRepository(db),
      settingsService: DefaultSettingsService(SqliteSettingsRepository(db)),
      holdingDirectoryPath: trashDir.path,
    );
  }

  test(
    'Scanner + History + Explorer + Search parity between legacy and shared index',
    () async {
      final legacyScanCache = SqliteScanCacheRepository(legacyDb);
      final legacySnapshots = SqliteScanSnapshotsRepository(legacyDb);
      final legacyProtected = SqliteProtectedLocationsRepository(legacyDb);
      final legacySettings =
          DefaultSettingsService(SqliteSettingsRepository(legacyDb));
      final legacyScanner = IsolateStorageScanner(
        scanCacheRepository: legacyScanCache,
        settingsService: legacySettings,
        scanSnapshotsRepository: legacySnapshots,
        protectedLocationsRepository: legacyProtected,
        diskSpaceProvider: _FakeDiskSpaceProvider(rootDir.path),
      );
      final legacySession = legacyScanner.startScan(
        rootPath: rootDir.path,
        forceFullRescan: true,
      );
      final legacySnap = await legacySession.result;

      final sharedVolumes = SqliteIndexVolumeRepository(sharedDb);
      final sharedSessions = SqliteIndexScanSessionRepository(sharedDb);
      final sharedIndex = SqliteUnifiedIndexRepository(sharedDb);
      final sharedSnapshots = SqliteScanSnapshotsRepository(sharedDb);
      final sharedProtected = SqliteProtectedLocationsRepository(sharedDb);
      final sharedSettings =
          DefaultSettingsService(SqliteSettingsRepository(sharedDb));
      final coordinator = DefaultIndexScanCoordinator(
        database: sharedDb,
        volumeRepository: sharedVolumes,
        sessionRepository: sharedSessions,
        indexRepository: sharedIndex,
        settingsService: sharedSettings,
      );
      final sharedScanner = SharedIndexStorageScanner(
        unifiedIndexRepository: sharedIndex,
        indexVolumeRepository: sharedVolumes,
        indexScanSessionRepository: sharedSessions,
        coordinator: coordinator,
        settingsService: sharedSettings,
        scanSnapshotsRepository: sharedSnapshots,
        protectedLocationsRepository: sharedProtected,
        diskSpaceProvider: _FakeDiskSpaceProvider(rootDir.path),
      );
      final sharedSession = sharedScanner.startScan(
        rootPath: rootDir.path,
        forceFullRescan: true,
      );
      final sharedSnap = await sharedSession.result;

      // 1. Scanner parity (counts & bytes match).
      expect(sharedSnap.totalFiles, legacySnap.totalFiles);
      expect(sharedSnap.totalScannedBytes, legacySnap.totalScannedBytes);

      final cachedShared = await sharedScanner.loadCachedSnapshot();
      expect(cachedShared, isNotNull);
      expect(cachedShared!.totalFiles, legacySnap.totalFiles);
      expect(cachedShared.totalScannedBytes, legacySnap.totalScannedBytes);

      // 2. History (Timeline) parity.
      final legacyTimeline = LocalStorageTimelineService(
        snapshotsRepository: legacySnapshots,
      );
      final sharedTimeline = LocalStorageTimelineService(
        snapshotsRepository: sharedSnapshots,
      );
      final legacyReport = await legacyTimeline.loadReport(TimelinePeriod.days7);
      final sharedReport = await sharedTimeline.loadReport(TimelinePeriod.days7);
      expect(sharedReport.currentBytes, legacyReport.currentBytes);
      expect(sharedReport.historyStatus, legacyReport.historyStatus);

      // 3. Explorer parity (root, subfolder, and search).
      final legacyExplorer = LocalStorageExplorerService(
        scanCacheRepository: legacyScanCache,
        protectedLocationsRepository: legacyProtected,
        safeTrashService: createTrash(legacyDb),
        settingsService: legacySettings,
        diskSpaceProvider: _FakeDiskSpaceProvider(rootDir.path),
      );
      final sharedExplorer = LocalStorageExplorerService(
        unifiedIndexRepository: sharedIndex,
        protectedLocationsRepository: sharedProtected,
        safeTrashService: createTrash(sharedDb),
        settingsService: sharedSettings,
        diskSpaceProvider: _FakeDiskSpaceProvider(rootDir.path),
      );

      final legacyRootBrowse = await legacyExplorer.browse(
        rootPath: rootDir.path,
      );
      final sharedRootBrowse = await sharedExplorer.browse(
        rootPath: rootDir.path,
      );
      expect(
        sharedRootBrowse.entries.map((e) => e.path).toSet(),
        legacyRootBrowse.entries.map((e) => e.path).toSet(),
      );
      expect(
        sharedRootBrowse.totalScannedBytes,
        legacyRootBrowse.totalScannedBytes,
      );
      expect(
        sharedRootBrowse.totalFileCount,
        legacyRootBrowse.totalFileCount,
      );

      final legacySearchBrowse = await legacyExplorer.browse(
        rootPath: rootDir.path,
        searchQuery: 'report_alpha',
      );
      final sharedSearchBrowse = await sharedExplorer.browse(
        rootPath: rootDir.path,
        searchQuery: 'report_alpha',
      );
      expect(
        sharedSearchBrowse.entries.map((e) => e.path).toList(),
        legacySearchBrowse.entries.map((e) => e.path).toList(),
      );

      // 4. Search (FastNavigation) parity.
      final legacyFastNav = LocalFastNavigationService(
        scanCacheRepository: legacyScanCache,
      );
      final sharedFastNav = LocalFastNavigationService(
        unifiedIndexRepository: sharedIndex,
      );
      final legacyNavRes = await legacyFastNav.search('report_alpha');
      final sharedNavRes = await sharedFastNav.search('report_alpha');
      expect(
        sharedNavRes.items
            .where((i) => i.category == FastNavigationCategory.file)
            .map((i) => i.path)
            .toList(),
        legacyNavRes.items
            .where((i) => i.category == FastNavigationCategory.file)
            .map((i) => i.path)
            .toList(),
      );

      await legacyScanner.dispose();
    },
  );

  test(
    'Cleanup + Duplicates + Inbox + Projects + Drives parity on shared index',
    () async {
      final sharedVolumes = SqliteIndexVolumeRepository(sharedDb);
      final sharedSessions = SqliteIndexScanSessionRepository(sharedDb);
      final sharedIndex = SqliteUnifiedIndexRepository(sharedDb);
      final sharedProtected = SqliteProtectedLocationsRepository(sharedDb);
      final sharedSettings =
          DefaultSettingsService(SqliteSettingsRepository(sharedDb));
      final coordinator = DefaultIndexScanCoordinator(
        database: sharedDb,
        volumeRepository: sharedVolumes,
        sessionRepository: sharedSessions,
        indexRepository: sharedIndex,
        settingsService: sharedSettings,
      );
      final lazyAnalysis = DefaultLazyAnalysisService(
        database: sharedDb,
        indexRepository: sharedIndex,
        coordinator: coordinator,
      );

      // Populate shared index once.
      await coordinator
          .openRoot(IndexScanCoordinatorRequest(rootPath: rootDir.path))
          .drain<void>();

      // 5. Smart Cleanup parity.
      final legacyCleanup = LocalSmartCleanupService(
        safeTrashService: createTrash(legacyDb),
        protectedLocationsRepository:
            SqliteProtectedLocationsRepository(legacyDb),
      );
      final sharedCleanup = LocalSmartCleanupService(
        safeTrashService: createTrash(sharedDb),
        unifiedIndexRepository: sharedIndex,
        indexScanCoordinator: coordinator,
        protectedLocationsRepository: sharedProtected,
      );
      final legacyCleanupRes = await legacyCleanup.scan(
        rootPath: rootDir.path,
        includeDuplicates: false,
        largeFileThresholdBytes: 10 * 1024,
      );
      final sharedCleanupRes = await sharedCleanup.scan(
        rootPath: rootDir.path,
        includeDuplicates: false,
        largeFileThresholdBytes: 10 * 1024,
      );
      expect(
        sharedCleanupRes.items
            .where((i) => i.group != SmartCleanupGroup.protected)
            .map((i) => i.path)
            .toSet(),
        legacyCleanupRes.items
            .where((i) => i.group != SmartCleanupGroup.protected)
            .map((i) => i.path)
            .toSet(),
      );

      // 6. Duplicates parity (with LazyAnalysisService reuse).
      final legacyDup = LocalDuplicateService(
        safeTrashService: createTrash(legacyDb),
      );
      final sharedDup = LocalDuplicateService(
        safeTrashService: createTrash(sharedDb),
        unifiedIndexRepository: sharedIndex,
        indexScanCoordinator: coordinator,
        lazyAnalysisService: lazyAnalysis,
      );
      final legacyDupRes = await legacyDup.scanDuplicates(
        rootPath: rootDir.path,
      );
      final sharedDupRes = await sharedDup.scanDuplicates(
        rootPath: rootDir.path,
      );
      expect(sharedDupRes.exactGroups.length, legacyDupRes.exactGroups.length);
      expect(
        sharedDupRes.exactGroups.first.items.map((e) => e.path).toSet(),
        legacyDupRes.exactGroups.first.items.map((e) => e.path).toSet(),
      );

      // 7. Inbox parity.
      final inboxFolder = '${rootDir.path}/Inbox';
      final legacyInbox = LocalFileInboxService(
        inboxItemsRepository: SqliteInboxItemsRepository(legacyDb),
        reviewedMarkersRepository: SqliteReviewedMarkersRepository(legacyDb),
        settingsService:
            DefaultSettingsService(SqliteSettingsRepository(legacyDb)),
        safeTrashService: createTrash(legacyDb),
      );
      await legacyInbox.setWatchedFolders(<String>[inboxFolder]);
      final sharedInbox = LocalFileInboxService(
        inboxItemsRepository: SqliteInboxItemsRepository(sharedDb),
        reviewedMarkersRepository: SqliteReviewedMarkersRepository(sharedDb),
        settingsService: sharedSettings,
        safeTrashService: createTrash(sharedDb),
        unifiedIndexRepository: sharedIndex,
        indexScanCoordinator: coordinator,
      );
      await sharedInbox.setWatchedFolders(<String>[inboxFolder]);

      final legacyInboxRes = await legacyInbox.scanInbox();
      final sharedInboxRes = await sharedInbox.scanInbox();
      expect(
        sharedInboxRes.items.map((i) => i.path).toList(),
        legacyInboxRes.items.map((i) => i.path).toList(),
      );

      // 8. Projects (DeveloperCacheService) parity.
      final repoInfo = GitRepoInfo(
        name: 'AppProj',
        path: '${rootDir.path}/AppProj',
        projectType: ProjectType.other,
        currentBranch: 'main',
        remoteName: null,
        remoteUrl: null,
        lastCommitDate: null,
        uncommittedCount: 0,
        unpushedCommits: 0,
        commitsBehind: 0,
        sizeBytes: 3072,
        regenerableBytes: 3072,
        regenerableDirs: const <String>['build'],
      );
      final legacyDevCache = LocalDeveloperCacheService(
        safeTrashService: createTrash(legacyDb),
      );
      final sharedDevCache = LocalDeveloperCacheService(
        safeTrashService: createTrash(sharedDb),
        unifiedIndexRepository: sharedIndex,
      );
      final legacyArtifacts = await legacyDevCache.scanProjectArtifacts(
        <GitRepoInfo>[repoInfo],
      );
      final sharedArtifacts = await sharedDevCache.scanProjectArtifacts(
        <GitRepoInfo>[repoInfo],
      );
      expect(sharedArtifacts.length, legacyArtifacts.length);
      expect(sharedArtifacts.first.path, legacyArtifacts.first.path);
      expect(sharedArtifacts.first.sizeBytes, legacyArtifacts.first.sizeBytes);

      // 9. Drives reconciliation (online -> offline preserves indexed entries).
      var mounted = true;
      const usbMount = '/media/test/USB';
      final driveService = LinuxExternalDriveService(
        indexVolumeRepository: sharedVolumes,
        readProcMounts: () async => mounted
            ? '/dev/sdb1 $usbMount ext4 rw,relatime 0 0\n'
            : '',
        runLsblk: () async => mounted
            ? '{"blockdevices":[{"path":"/dev/sdb1","mountpoint":"$usbMount","label":"USB","fstype":"ext4","size":1000000,"fsavail":500000,"rm":true,"ro":false,"tran":"usb"}]}'
            : '{"blockdevices":[]}',
        directoryExists: (p) => mounted && p == usbMount,
      );
      final onlineDrives = await driveService.listConnectedDrives();
      expect(onlineDrives.length, 1);
      final driveKey = onlineDrives.first.volumeKey!;
      final volOnline = await sharedVolumes.getByKey(driveKey);
      expect(volOnline, isNotNull);
      expect(volOnline!.isOnline, isTrue);

      mounted = false;
      final offlineDrives = await driveService.listConnectedDrives();
      expect(offlineDrives, isEmpty);
      final volOffline = await sharedVolumes.getByKey(driveKey);
      expect(volOffline, isNotNull);
      expect(volOffline!.isOnline, isFalse);
    },
  );
}
