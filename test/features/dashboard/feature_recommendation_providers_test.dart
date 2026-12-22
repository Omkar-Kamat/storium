import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_service.dart';
import 'package:storage_keeper/features/cleanup/domain/duplicate_models.dart';
import 'package:storage_keeper/features/cleanup/domain/duplicate_service.dart';
import 'package:storage_keeper/features/dashboard/data/providers/cleanup_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/data/providers/downloads_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/data/providers/duplicates_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/data/providers/projects_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/data/providers/updates_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_repo_service.dart';
import 'package:storage_keeper/features/media_review/domain/downloads_inbox_models.dart';
import 'package:storage_keeper/features/media_review/domain/downloads_inbox_service.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

class _FakeCleanupService implements CleanupService {
  _FakeCleanupService(this.result);
  final CleanupScanResult result;

  @override
  Future<CleanupScanResult> scanCategories() async => result;

  @override
  Future<CleanupExecutionResult> cleanSelected({
    required List<CleanupCategory> categories,
    required bool dryRun,
  }) =>
      throw UnimplementedError();

  @override
  Future<CleanupUndoResult> undoCleanup(CleanupExecutionResult result) =>
      throw UnimplementedError();
}

class _FakeDuplicateService implements DuplicateService {
  @override
  Future<DuplicateScanResult> scanDuplicates({
    String? rootPath,
    int similarityPercent = 92,
  }) =>
      throw UnimplementedError();

  @override
  List<DuplicateGroup> regroupSimilarPhotos({
    required List<PhotoFingerprint> photoFingerprints,
    required Set<String> excludedExactPaths,
    required int similarityPercent,
  }) =>
      throw UnimplementedError();

  @override
  Future<Uint8List?> loadThumbnail(String filePath) =>
      throw UnimplementedError();

  @override
  Future<bool> showInFolder(String filePath) => throw UnimplementedError();

  @override
  Future<CleanupExecutionResult> moveToSafeTrash(List<String> paths) =>
      throw UnimplementedError();

  @override
  Future<CleanupUndoResult> undoSafeTrash(CleanupExecutionResult result) =>
      throw UnimplementedError();
}

class _FakeDownloadsInboxService implements DownloadsInboxService {
  _FakeDownloadsInboxService(this.items);
  final List<DownloadsInboxItem> items;

  @override
  Future<String> getDownloadsFolderPath() async => '/home/user/Downloads';

  @override
  Future<List<DownloadsInboxItem>> loadInboxItems({String? folderPath}) async =>
      items;

  @override
  Future<void> setDownloadsFolderPath(String path) =>
      throw UnimplementedError();

  @override
  Future<DownloadsInboxUndoRecord> fileItem(
    DownloadsInboxItem item, {
    required String destinationDir,
  }) =>
      throw UnimplementedError();

  @override
  Future<DownloadsInboxUndoRecord> deleteItem(DownloadsInboxItem item) =>
      throw UnimplementedError();

  @override
  Future<void> undoAction(DownloadsInboxUndoRecord record) =>
      throw UnimplementedError();

  @override
  Future<String?> pickFolder({String? initialPath}) =>
      throw UnimplementedError();
}

class _FakeUpdateService implements UpdateService {
  _FakeUpdateService(this.snapshot);
  final UpdateCheckSnapshot? snapshot;

  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async => snapshot;

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() => throw UnimplementedError();

  @override
  Future<DateTime?> getLastCheckedAt() => throw UnimplementedError();

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() =>
      throw UnimplementedError();

  @override
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> options, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<UpdateHistoryEntry>> loadHistory() => throw UnimplementedError();

  @override
  Future<void> requestSystemRestart() => throw UnimplementedError();
}

class _FakeDeveloperRepoService implements DeveloperRepoService {
  _FakeDeveloperRepoService(this.result);
  final DeveloperScanResult? result;

  @override
  Future<DeveloperScanResult?> loadCachedResult() async => result;

  @override
  Future<List<String>> loadScanFolders() => throw UnimplementedError();

  @override
  Future<void> saveScanFolders(List<String> folders) =>
      throw UnimplementedError();

  @override
  Future<String?> pickScanFolder() => throw UnimplementedError();

  @override
  Future<DeveloperScanResult> scanRepositories(
    List<String> folders, {
    DeveloperScanProgressCallback? onProgress,
  }) =>
      throw UnimplementedError();
}

void main() {
  test('CleanupRecommendationProvider emits only non-admin cleanable bytes', () async {
    final provider = CleanupRecommendationProvider(
      _FakeCleanupService(
        CleanupScanResult(
          scannedAt: DateTime.utc(2026, 12, 22),
          categories: const <CleanupCategory>[
            CleanupCategory(
              id: CleanupCategoryId.userCaches,
              title: 'App caches',
              explanation: 'Temporary caches',
              requiresAdmin: false,
              totalBytes: 300000000,
              items: <CleanupItem>[
                CleanupItem(path: '/tmp/a', name: 'a', sizeBytes: 300000000),
              ],
            ),
            CleanupCategory(
              id: CleanupCategoryId.oldLogs,
              title: 'System logs',
              explanation: 'Needs admin',
              requiresAdmin: true,
              totalBytes: 900000000,
              items: <CleanupItem>[],
            ),
          ],
        ),
      ),
    );

    final candidates = await provider.getRecommendations();
    expect(candidates, hasLength(1));
    expect(candidates.single.source, RecommendationSource.cleanup);
    expect(candidates.single.sizeBytes, 300000000);
    expect(candidates.single.urgency, RecommendationUrgency.medium);
    expect(candidates.single.action.destination, 'storage');
  });

  test('DuplicatesRecommendationProvider emits exact and similar photo recommendations', () async {
    final modified = DateTime.utc(2026, 12, 22);
    final provider = DuplicatesRecommendationProvider(
      _FakeDuplicateService(),
      cachedResultLoader: () async => DuplicateScanResult(
        rootPath: '/home/user/Pictures',
        scannedFilesCount: 100,
        scannedPhotosCount: 50,
        exactGroups: <DuplicateGroup>[
          DuplicateGroup(
            id: 'g1',
            kind: DuplicateKind.exact,
            suggestedKeepPath: '/a.jpg',
            similarityPercent: 100,
            items: <DuplicateItem>[
              DuplicateItem(
                path: '/a.jpg',
                name: 'a.jpg',
                folderPath: '/',
                sizeBytes: 5000000,
                modifiedAt: modified,
                isImage: true,
                keepReason: 'Best',
              ),
              DuplicateItem(
                path: '/b.jpg',
                name: 'b.jpg',
                folderPath: '/',
                sizeBytes: 5000000,
                modifiedAt: modified,
                isImage: true,
                keepReason: 'Copy',
              ),
            ],
          ),
        ],
        similarPhotoGroups: <DuplicateGroup>[
          DuplicateGroup(
            id: 'g2',
            kind: DuplicateKind.similarPhoto,
            suggestedKeepPath: '/c.jpg',
            similarityPercent: 94,
            items: <DuplicateItem>[
              DuplicateItem(
                path: '/c.jpg',
                name: 'c.jpg',
                folderPath: '/',
                sizeBytes: 4000000,
                modifiedAt: modified,
                isImage: true,
                keepReason: 'Best',
              ),
              DuplicateItem(
                path: '/d.jpg',
                name: 'd.jpg',
                folderPath: '/',
                sizeBytes: 3000000,
                modifiedAt: modified,
                isImage: true,
                similarityToAnchor: 94,
                keepReason: 'Copy',
              ),
            ],
          ),
        ],
        photoFingerprints: const <PhotoFingerprint>[],
        excludedExactPaths: const <String>{},
        similarityPercent: 92,
        scanDuration: const Duration(seconds: 1),
        scannedAt: DateTime.utc(2026, 12, 22),
      ),
    );

    final candidates = await provider.getRecommendations();
    expect(candidates, hasLength(2));
    expect(candidates[0].key, 'duplicates:exact');
    expect(candidates[0].sizeBytes, 5000000);
    expect(candidates[1].key, 'duplicates:similar_photos');
    expect(candidates[1].sizeBytes, 3000000);
  });

  test('DownloadsRecommendationProvider emits when threshold is met', () async {
    final items = List<DownloadsInboxItem>.generate(
      6,
      (i) => DownloadsInboxItem(
        path: '/home/user/Downloads/file_$i.pdf',
        name: 'file_$i.pdf',
        extension: 'pdf',
        sizeBytes: 10000000,
        modifiedAt: DateTime.utc(2026, 12, 22),
        categoryLabel: 'PDF',
      ),
    );
    final provider = DownloadsRecommendationProvider(
      _FakeDownloadsInboxService(items),
    );

    final candidates = await provider.getRecommendations();
    expect(candidates, hasLength(1));
    expect(candidates.single.itemCount, 6);
    expect(candidates.single.sizeBytes, 60000000);
    expect(candidates.single.action.destination, 'organise');
  });

  test('UpdatesRecommendationProvider surfaces reboot and security updates as critical', () async {
    final provider = UpdatesRecommendationProvider(
      _FakeUpdateService(
        UpdateCheckSnapshot(
          checkedAt: DateTime.utc(2026, 12, 22),
          systemRebootRequired: true,
          sourceStatuses: const <SourceCheckStatus>[],
          updates: const <PendingUpdate>[
            PendingUpdate(
              id: 'openssl',
              name: 'OpenSSL',
              packageName: 'openssl',
              source: UpdateSource.system,
              currentVersion: '3.0.1',
              newVersion: '3.0.2',
              isSecurity: true,
              sizeBytes: 2500000,
            ),
          ],
        ),
      ),
    );

    final candidates = await provider.getRecommendations();
    expect(candidates, hasLength(2));
    expect(candidates[0].key, 'updates:reboot_required');
    expect(candidates[0].urgency, RecommendationUrgency.critical);
    expect(candidates[1].key, 'updates:security');
    expect(candidates[1].urgency, RecommendationUrgency.critical);
  });

  test('UpdatesRecommendationProvider excludes developer toolchains from Maintain counts', () async {
    final provider = UpdatesRecommendationProvider(
      _FakeUpdateService(
        UpdateCheckSnapshot(
          checkedAt: DateTime.utc(2026, 12, 22),
          sourceStatuses: const <SourceCheckStatus>[],
          updates: const <PendingUpdate>[
            PendingUpdate(
              id: 'snap:firefox',
              name: 'Firefox',
              packageName: 'firefox',
              source: UpdateSource.snap,
              currentVersion: '132.0',
              newVersion: '133.0',
              sizeBytes: 1000000,
            ),
            PendingUpdate(
              id: 'developer:flutter',
              name: 'Flutter SDK',
              packageName: 'flutter',
              source: UpdateSource.developer,
              currentVersion: '3.49.0',
              newVersion: '3.50.3',
            ),
          ],
        ),
      ),
    );

    final candidates = await provider.getRecommendations();
    expect(candidates, hasLength(1));
    expect(candidates[0].key, 'updates:available');
    expect(candidates[0].itemCount, 1);
    expect(candidates[0].action.destination, 'maintain');
  });

  test('ProjectsRecommendationProvider surfaces stale build files and unpushed commits', () async {
    final now = DateTime.utc(2026, 12, 22);
    final provider = ProjectsRecommendationProvider(
      _FakeDeveloperRepoService(
        DeveloperScanResult(
          scanFolders: const <String>['/home/user/Code'],
          scannedAt: now,
          repositories: <GitRepoInfo>[
            GitRepoInfo(
              name: 'old_app',
              path: '/home/user/Code/old_app',
              projectType: ProjectType.flutterDart,
              currentBranch: 'main',
              remoteName: 'origin',
              remoteUrl: 'git@example.com:old_app.git',
              lastCommitDate: now.subtract(const Duration(days: 60)),
              uncommittedCount: 0,
              unpushedCommits: 2,
              commitsBehind: 0,
              sizeBytes: 500000000,
              regenerableBytes: 400000000,
              regenerableDirs: const <String>['build'],
            ),
          ],
        ),
      ),
      clock: () => now,
    );

    final candidates = await provider.getRecommendations();
    expect(candidates, hasLength(2));
    expect(candidates[0].key, 'projects:unused_build_files');
    expect(candidates[0].sizeBytes, 400000000);
    expect(candidates[1].key, 'projects:unpushed_commits');
    expect(candidates[1].itemCount, 1);
  });
}
