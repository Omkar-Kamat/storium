import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/dashboard/data/providers/downloads_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/data/providers/updates_recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/media_review/domain/downloads_inbox_models.dart';
import 'package:storage_keeper/features/media_review/domain/downloads_inbox_service.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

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

void main() {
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
}
