import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/auto_care_setting_entry.dart';
import 'package:storage_keeper/core/database/repositories/auto_care_settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/ignored_items_repository.dart';
import 'package:storage_keeper/core/database/repositories/recommendations_repository.dart';
import 'package:storage_keeper/features/dashboard/data/default_attention_feed_engine.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/ui/home_controller.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

class _FakeProvider implements RecommendationProvider {
  _FakeProvider(this.source, this._builder);

  @override
  final RecommendationSource source;
  final Future<List<RecommendationCandidate>> Function() _builder;

  @override
  Future<List<RecommendationCandidate>> getRecommendations() => _builder();
}

class _FakeStorageScanner implements StorageScanner {
  _FakeStorageScanner(this.cachedSnapshot);

  final StorageScanSnapshot? cachedSnapshot;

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
    throw UnimplementedError();
  }
}

class _FakeUpdateService implements UpdateService {
  _FakeUpdateService(this.cachedSnapshot);

  UpdateCheckSnapshot? cachedSnapshot;

  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async => cachedSnapshot;

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async => cachedSnapshot!;

  @override
  Future<DateTime?> getLastCheckedAt() async => cachedSnapshot?.checkedAt;

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<UpdateHistoryEntry>> loadHistory() async => const [];

  @override
  Future<void> requestSystemRestart() async {}

  @override
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> options, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() async =>
      const [];
}

RecommendationCandidate _makeCandidate(
  String key, {
  RecommendationSource source = RecommendationSource.cleanup,
  RecommendationUrgency urgency = RecommendationUrgency.medium,
  int sizeBytes = 100000000,
  int itemCount = 4,
}) {
  return RecommendationCandidate(
    key: key,
    source: source,
    title: 'Suggestion $key',
    explanation: 'Plain explanation for $key.',
    urgency: urgency,
    sizeBytes: sizeBytes,
    itemCount: itemCount,
    action: RecommendationAction(
      id: 'action_$key',
      label: 'Review',
      destination: source.storageKey,
    ),
  );
}

StorageScanSnapshot _makeStorageSnapshot({
  int freeBytes = 128000000000,
  int totalBytes = 512000000000,
}) {
  return StorageScanSnapshot(
    rootPath: '/home/tester',
    scannedAt: DateTime.utc(2026, 12, 22, 9),
    volumeStats: DiskVolumeStats(
      totalBytes: totalBytes,
      usedBytes: totalBytes - freeBytes,
      freeBytes: freeBytes,
      mountPath: '/',
    ),
    categories: const [],
    biggestFolders: const [],
    totalFiles: 100,
    totalScannedBytes: totalBytes - freeBytes,
    isFromCache: true,
  );
}

PendingUpdate _makePendingUpdate(String id, {bool isSecurity = false}) {
  return PendingUpdate(
    id: id,
    name: id,
    packageName: id,
    source: UpdateSource.system,
    currentVersion: '1.0',
    newVersion: '1.1',
    isSecurity: isSecurity,
  );
}

void main() {
  late AppDatabase db;
  late SqliteRecommendationsRepository recommendationsRepo;
  late SqliteIgnoredItemsRepository ignoredRepo;
  late SqliteAutoCareSettingsRepository autoCareRepo;

  setUp(() {
    db = AppDatabase.openInMemory();
    recommendationsRepo = SqliteRecommendationsRepository(db);
    ignoredRepo = SqliteIgnoredItemsRepository(db);
    autoCareRepo = SqliteAutoCareSettingsRepository(db);
  });

  tearDown(() {
    db.close();
  });

  test('computes calm greeting based on local hour', () {
    final morning = HomeController(clock: () => DateTime(2026, 12, 22, 9));
    final afternoon = HomeController(clock: () => DateTime(2026, 12, 22, 14));
    final evening = HomeController(clock: () => DateTime(2026, 12, 22, 20));

    expect(morning.greeting, 'Good morning');
    expect(afternoon.greeting, 'Good afternoon');
    expect(evening.greeting, 'Good evening');

    morning.dispose();
    afternoon.dispose();
    evening.dispose();
  });

  test('caps feed to 4 items while summing total potential savings', () async {
    final engine = DefaultAttentionFeedEngine(
      providers: [
        _FakeProvider(RecommendationSource.cleanup, () async {
          return [
            _makeCandidate('c1', sizeBytes: 500000000),
            _makeCandidate('c2', sizeBytes: 400000000),
            _makeCandidate('c3', sizeBytes: 300000000),
            _makeCandidate('c4', sizeBytes: 200000000),
            _makeCandidate('c5'),
          ];
        }),
      ],
      recommendationsRepository: recommendationsRepo,
      ignoredItemsRepository: ignoredRepo,
    );

    await autoCareRepo.upsert(
      AutoCareSettingEntry(
        key: 'safe_junk_cleanup',
        isEnabled: true,
        schedule: 'daily',
        updatedAt: DateTime.utc(2026, 12, 22),
      ),
    );

    final controller = HomeController(
      attentionFeedEngine: engine,
      storageScanner: _FakeStorageScanner(_makeStorageSnapshot()),
      updateService: _FakeUpdateService(
        UpdateCheckSnapshot(
          updates: [
            _makePendingUpdate('pkg-a', isSecurity: true),
            _makePendingUpdate('pkg-b'),
          ],
          sourceStatuses: const [],
          checkedAt: DateTime.utc(2026, 12, 22, 9),
        ),
      ),
      autoCareSettingsRepository: autoCareRepo,
    );

    await controller.initialize();

    expect(controller.feedItems, hasLength(4));
    expect(controller.totalActiveCount, 5);
    expect(controller.potentialSavingsBytes, 1500000000);
    expect(controller.availableStorageValue, contains('free'));
    expect(controller.updateStatusValue, '2 updates ready');
    expect(controller.updateStatusSubtitle, '1 security update');
    expect(controller.autoCareActive, isTrue);
    expect(
      controller.footerMessage,
      'Auto Care is active · Personal files are protected',
    );

    controller.dispose();
  });

  test('keeps visible cards intact during background refresh', () async {
    final refreshCompleter = Completer<List<RecommendationCandidate>>();
    var callCount = 0;

    final engine = DefaultAttentionFeedEngine(
      providers: [
        _FakeProvider(RecommendationSource.cleanup, () {
          callCount++;
          if (callCount <= 2) {
            return Future.value([_makeCandidate('initial')]);
          }
          return refreshCompleter.future;
        }),
      ],
      recommendationsRepository: recommendationsRepo,
      ignoredItemsRepository: ignoredRepo,
    );

    final controller = HomeController(attentionFeedEngine: engine);
    await controller.initialize();
    await Future<void>.delayed(Duration.zero);
    expect(controller.feedItems.map((e) => e.key), ['initial']);

    final pendingRefresh = controller.refreshInBackground();
    expect(controller.isRefreshingInBackground, isTrue);
    // Existing card remains visible while refresh runs in background.
    expect(controller.feedItems.map((e) => e.key), ['initial']);

    refreshCompleter.complete([
      _makeCandidate('initial'),
      _makeCandidate('second'),
    ]);
    await pendingRefresh;

    expect(controller.isRefreshingInBackground, isFalse);
    expect(controller.feedItems, hasLength(2));

    controller.dispose();
  });

  test('review, remindLater, and ignore update the feed', () async {
    final engine = DefaultAttentionFeedEngine(
      providers: [
        _FakeProvider(RecommendationSource.cleanup, () async {
          return [
            _makeCandidate('k1', urgency: RecommendationUrgency.critical),
            _makeCandidate('k2', urgency: RecommendationUrgency.high),
            _makeCandidate('k3'),
          ];
        }),
      ],
      recommendationsRepository: recommendationsRepo,
      ignoredItemsRepository: ignoredRepo,
    );

    final controller = HomeController(attentionFeedEngine: engine);
    await controller.initialize();
    expect(controller.feedItems, hasLength(3));

    await controller.remindLater(controller.feedItems.first);
    expect(controller.feedItems.map((e) => e.key), ['k2', 'k3']);

    await controller.ignoreItem(controller.feedItems.first);
    expect(controller.feedItems.map((e) => e.key), ['k3']);

    await controller.reviewItem(controller.feedItems.first);
    expect(controller.feedItems, isEmpty);

    controller.dispose();
  });
}
