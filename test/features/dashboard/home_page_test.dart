import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/app.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/auto_care_setting_entry.dart';
import 'package:storage_keeper/core/database/repositories/auto_care_settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/ignored_items_repository.dart';
import 'package:storage_keeper/core/database/repositories/recommendations_repository.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/cleanup/ui/cleanup_page.dart';
import 'package:storage_keeper/features/dashboard/data/default_attention_feed_engine.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/ui/home_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/home_page.dart';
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

  final UpdateCheckSnapshot? cachedSnapshot;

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
  String destination = 'storage',
  RecommendationUrgency urgency = RecommendationUrgency.medium,
  int sizeBytes = 250000000,
}) {
  return RecommendationCandidate(
    key: key,
    source: RecommendationSource.cleanup,
    title: 'Clean $key',
    explanation: 'Free up space by removing $key.',
    urgency: urgency,
    sizeBytes: sizeBytes,
    itemCount: 3,
    action: RecommendationAction(
      id: 'open_$key',
      label: 'Review',
      destination: destination,
    ),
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

  testWidgets(
    'renders greeting, summary stats, up to 4 cards, actions, and quiet footer',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await autoCareRepo.upsert(
        AutoCareSettingEntry(
          key: 'safe_junk_cleanup',
          isEnabled: true,
          schedule: 'daily',
          updatedAt: DateTime.utc(2026, 12, 22),
        ),
      );

      final engine = DefaultAttentionFeedEngine(
        providers: [
          _FakeProvider(RecommendationSource.cleanup, () async {
            return [
              _makeCandidate('caches', urgency: RecommendationUrgency.critical),
              _makeCandidate('logs', urgency: RecommendationUrgency.high),
              _makeCandidate('thumbs'),
              _makeCandidate('trash', urgency: RecommendationUrgency.low),
              _makeCandidate('extra', urgency: RecommendationUrgency.low),
            ];
          }),
        ],
        recommendationsRepository: recommendationsRepo,
        ignoredItemsRepository: ignoredRepo,
      );

      final controller = HomeController(
        attentionFeedEngine: engine,
        storageScanner: _FakeStorageScanner(
          StorageScanSnapshot(
            rootPath: '/home/tester',
            scannedAt: DateTime.utc(2026, 12, 22, 9),
            volumeStats: const DiskVolumeStats(
              totalBytes: 500000000000,
              usedBytes: 350000000000,
              freeBytes: 150000000000,
              mountPath: '/',
            ),
            categories: const [],
            biggestFolders: const [],
            totalFiles: 50,
            totalScannedBytes: 350000000000,
            isFromCache: true,
          ),
        ),
        updateService: _FakeUpdateService(
          UpdateCheckSnapshot(
            updates: const [],
            sourceStatuses: const [],
            checkedAt: DateTime.utc(2026, 12, 22, 9),
          ),
        ),
        autoCareSettingsRepository: autoCareRepo,
        clock: () => DateTime(2026, 12, 22, 9),
      );

      RecommendationAction? openedAction;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: HomePage(
              controller: controller,
              onOpenRecommendation: (action) => openedAction = action,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Good morning'), findsOneWidget);
      expect(find.text('Available storage'), findsOneWidget);
      expect(find.text('Could be recovered'), findsOneWidget);
      expect(find.text('Held in Recovery'), findsOneWidget);
      expect(find.text('Actually freed'), findsOneWidget);
      expect(find.text('Updates'), findsOneWidget);
      expect(find.text('Up to date'), findsOneWidget);
      expect(find.text('Attention Feed'), findsOneWidget);
      expect(find.byType(RecommendationCard), findsNWidgets(4));
      expect(
        find.text('Auto Care is active · Personal files are protected'),
        findsOneWidget,
      );

      // Snooze the first card via overflow menu -> Remind me later.
      await tester.tap(find.byIcon(Icons.more_horiz).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remind me later'));
      await tester.pumpAndSettle();
      expect(find.text('Clean caches'), findsNothing);

      // Ignore the next card via overflow menu -> Ignore this.
      await tester.tap(find.byIcon(Icons.more_horiz).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ignore this'));
      await tester.pumpAndSettle();
      expect(find.text('Clean logs'), findsNothing);

      // Review the next card.
      await tester.tap(find.widgetWithText(FilledButton, 'Review').first);
      await tester.pumpAndSettle();
      expect(openedAction?.destination, 'storage');

      controller.dispose();
    },
  );

  testWidgets('renders friendly empty state when nothing needs attention', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final engine = DefaultAttentionFeedEngine(
      providers: [
        _FakeProvider(RecommendationSource.cleanup, () async => const []),
      ],
      recommendationsRepository: recommendationsRepo,
      ignoredItemsRepository: ignoredRepo,
    );

    final controller = HomeController(
      attentionFeedEngine: engine,
      clock: () => DateTime(2026, 12, 22, 15),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Good afternoon'), findsOneWidget);
    expect(find.text('Nothing needs your attention'), findsOneWidget);
    expect(find.byType(EmptyState), findsOneWidget);
    expect(
      find.text('Auto Care is paused · Personal files are protected'),
      findsOneWidget,
    );

    controller.dispose();
  });

  testWidgets(
    'background refresh keeps existing cards visible without jumping',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final refreshCompleter = Completer<List<RecommendationCandidate>>();
      var calls = 0;

      final engine = DefaultAttentionFeedEngine(
        providers: [
          _FakeProvider(RecommendationSource.cleanup, () {
            calls++;
            if (calls <= 2) {
              return Future.value([_makeCandidate('cached-item')]);
            }
            return refreshCompleter.future;
          }),
        ],
        recommendationsRepository: recommendationsRepo,
        ignoredItemsRepository: ignoredRepo,
      );

      final controller = HomeController(
        attentionFeedEngine: engine,
        clock: () => DateTime(2026, 12, 22, 10),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: HomePage(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final headerTopBefore =
          tester.getTopLeft(find.text('Attention Feed')).dy;
      expect(find.text('Clean cached-item'), findsOneWidget);

      unawaited(controller.refreshInBackground());
      await tester.pump();

      // Existing card stays visible and header does not jump during refresh.
      expect(find.text('Clean cached-item'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Attention Feed')).dy,
        headerTopBefore,
      );

      refreshCompleter.complete([
        _makeCandidate('cached-item'),
        _makeCandidate('new-item'),
      ]);
      await tester.pumpAndSettle();

      expect(find.text('Clean new-item'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Attention Feed')).dy,
        headerTopBefore,
      );

      controller.dispose();
    },
  );

  testWidgets(
    'AppShell routes Home Review action to existing V1 Storage screen',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final engine = DefaultAttentionFeedEngine(
        providers: [
          _FakeProvider(RecommendationSource.cleanup, () async {
          return [_makeCandidate('junk')];
        }),
        ],
        recommendationsRepository: recommendationsRepo,
        ignoredItemsRepository: ignoredRepo,
      );

      final homeController = HomeController(
        attentionFeedEngine: engine,
        clock: () => DateTime(2026, 12, 22, 10),
      );

      await tester.pumpWidget(
        StorageKeeperApp(
          initialV2NavigationEnabled: true,
          initialV2HomeEnabled: true,
          initialV2Destination: V2Destination.home,
          homeController: homeController,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HomePage), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Review'));
      await tester.pumpAndSettle();

      expect(find.byType(CleanupPage), findsOneWidget);

      homeController.dispose();
    },
  );
}
