import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/ignored_items_repository.dart';
import 'package:storage_keeper/core/database/repositories/recommendations_repository.dart';
import 'package:storage_keeper/features/dashboard/data/default_attention_feed_engine.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_provider.dart';

class _FakeProvider implements RecommendationProvider {
  _FakeProvider(this.source, this._builder);

  @override
  final RecommendationSource source;
  final Future<List<RecommendationCandidate>> Function() _builder;

  @override
  Future<List<RecommendationCandidate>> getRecommendations() => _builder();
}

RecommendationCandidate _makeCandidate({
  required String key,
  RecommendationSource source = RecommendationSource.cleanup,
  RecommendationUrgency urgency = RecommendationUrgency.medium,
  int sizeBytes = 100000000,
  int itemCount = 5,
  String? materialSignature,
}) {
  return RecommendationCandidate(
    key: key,
    source: source,
    title: 'Title for $key',
    explanation: 'Plain explanation for $key',
    urgency: urgency,
    sizeBytes: sizeBytes,
    itemCount: itemCount,
    materialSignature: materialSignature,
    action: RecommendationAction(
      id: 'action_$key',
      label: 'Review',
      destination: source.storageKey,
    ),
  );
}

void main() {
  late AppDatabase db;
  late SqliteRecommendationsRepository recommendationsRepo;
  late SqliteIgnoredItemsRepository ignoredRepo;
  late DateTime currentNow;

  setUp(() {
    db = AppDatabase.openInMemory();
    recommendationsRepo = SqliteRecommendationsRepository(db);
    ignoredRepo = SqliteIgnoredItemsRepository(db);
    currentNow = DateTime.utc(2026, 12, 22, 10);
  });

  tearDown(() {
    db.close();
  });

  DefaultAttentionFeedEngine createEngine(
    List<RecommendationProvider> providers,
  ) {
    return DefaultAttentionFeedEngine(
      providers: providers,
      recommendationsRepository: recommendationsRepo,
      ignoredItemsRepository: ignoredRepo,
      clock: () => currentNow,
    );
  }

  group('DefaultAttentionFeedEngine', () {
    test('collects from all providers, ranks by benefit & urgency, and isolates errors', () async {
      final engine = createEngine(<RecommendationProvider>[
        _FakeProvider(
          RecommendationSource.cleanup,
          () async => <RecommendationCandidate>[
            _makeCandidate(
              key: 'cleanup:caches',
              sizeBytes: 500000000,
            ),
          ],
        ),
        _FakeProvider(
          RecommendationSource.updates,
          () async => <RecommendationCandidate>[
            _makeCandidate(
              key: 'updates:security',
              source: RecommendationSource.updates,
              urgency: RecommendationUrgency.critical,
              sizeBytes: 0,
              itemCount: 3,
            ),
          ],
        ),
        _FakeProvider(
          RecommendationSource.duplicates,
          () async => throw StateError('simulated disk error'),
        ),
        _FakeProvider(
          RecommendationSource.projects,
          () async => <RecommendationCandidate>[
            _makeCandidate(
              key: 'projects:builds',
              source: RecommendationSource.projects,
              urgency: RecommendationUrgency.low,
              sizeBytes: 200000000,
            ),
          ],
        ),
      ]);

      final feed = await engine.refresh();

      expect(
        feed.map((item) => item.key).toList(),
        <String>['updates:security', 'cleanup:caches', 'projects:builds'],
      );
    });

    test('review decision returns action and removes item from active feed', () async {
      final engine = createEngine(<RecommendationProvider>[
        _FakeProvider(
          RecommendationSource.downloads,
          () async => <RecommendationCandidate>[
            _makeCandidate(
              key: 'downloads:inbox',
              source: RecommendationSource.downloads,
              itemCount: 15,
            ),
          ],
        ),
      ]);

      final initial = await engine.refresh();
      expect(initial, hasLength(1));

      final result = await engine.decide(
        'downloads:inbox',
        decision: RecommendationDecision.review,
      );

      expect(result.decision, RecommendationDecision.review);
      expect(result.action?.id, 'action_downloads:inbox');
      expect(await engine.getActiveFeed(), isEmpty);

      final persisted = await recommendationsRepo.getAll();
      expect(persisted.single.status, 'completed');
    });

    test('snoozed recommendations stay hidden until chosen time then return', () async {
      final engine = createEngine(<RecommendationProvider>[
        _FakeProvider(
          RecommendationSource.cleanup,
          () async => <RecommendationCandidate>[
            _makeCandidate(key: 'cleanup:caches'),
          ],
        ),
      ]);

      await engine.refresh();
      final result = await engine.decide(
        'cleanup:caches',
        decision: RecommendationDecision.remindLater,
        snoozeDuration: const Duration(hours: 6),
      );

      expect(result.snoozedUntil, DateTime.utc(2026, 12, 22, 16));
      expect(await engine.getActiveFeed(), isEmpty);

      // 5 hours later: still snoozed even after refresh.
      currentNow = currentNow.add(const Duration(hours: 5));
      expect(await engine.getActiveFeed(), isEmpty);
      expect(await engine.refresh(), isEmpty);

      // At exact snooze expiry (6 hours): returns to active feed.
      currentNow = currentNow.add(const Duration(hours: 1));
      final woken = await engine.getActiveFeed();
      expect(woken, hasLength(1));
      expect(woken.single.key, 'cleanup:caches');
      expect(woken.single.status, RecommendationStatus.active);

      // Also remains active on subsequent refresh.
      final afterRefresh = await engine.refresh();
      expect(afterRefresh, hasLength(1));
    });

    test('ignored recommendations never return unless something material changes', () async {
      var cacheSizeBytes = 300000000;
      var signature = 'cleanup:300mb';

      List<RecommendationProvider> buildProviders() => <RecommendationProvider>[
            _FakeProvider(
              RecommendationSource.cleanup,
              () async => <RecommendationCandidate>[
                _makeCandidate(
                  key: 'cleanup:caches',
                  sizeBytes: cacheSizeBytes,
                  materialSignature: signature,
                ),
              ],
            ),
          ];

      final engine = createEngine(buildProviders());
      await engine.refresh();

      await engine.decide(
        'cleanup:caches',
        decision: RecommendationDecision.ignore,
      );
      expect(await engine.getActiveFeed(), isEmpty);

      // Even after a full refresh and a brand-new engine instance (app restart),
      // the ignored recommendation must not return while signature is unchanged.
      expect(await engine.refresh(), isEmpty);
      final restartedEngine = createEngine(buildProviders());
      expect(await restartedEngine.refresh(), isEmpty);

      // Now something material changes (e.g., cache grew to 2 GB).
      cacheSizeBytes = 2000000000;
      signature = 'cleanup:2gb';

      final returned = await restartedEngine.refresh();
      expect(returned, hasLength(1));
      expect(returned.single.key, 'cleanup:caches');
      expect(returned.single.sizeBytes, 2000000000);
      expect(
        await ignoredRepo.isIgnored(
          'cleanup:caches',
          itemType: DefaultAttentionFeedEngine.ignoredItemType,
        ),
        isFalse,
      );
    });

    test('removes stale active rows when provider stops emitting them', () async {
      var hasDownloads = true;
      final engine = createEngine(<RecommendationProvider>[
        _FakeProvider(
          RecommendationSource.downloads,
          () async => hasDownloads
              ? <RecommendationCandidate>[
                  _makeCandidate(
                    key: 'downloads:inbox',
                    source: RecommendationSource.downloads,
                  ),
                ]
              : const <RecommendationCandidate>[],
        ),
      ]);

      expect(await engine.refresh(), hasLength(1));
      expect(await recommendationsRepo.getAll(), hasLength(1));

      hasDownloads = false;
      expect(await engine.refresh(), isEmpty);
      expect(await recommendationsRepo.getAll(), isEmpty);
    });
  });
}
