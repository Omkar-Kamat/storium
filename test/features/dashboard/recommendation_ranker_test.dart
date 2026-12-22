import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/dashboard/data/recommendation_ranker.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';

RecommendationCandidate _candidate({
  required String key,
  RecommendationSource source = RecommendationSource.cleanup,
  RecommendationUrgency urgency = RecommendationUrgency.medium,
  int sizeBytes = 0,
  int itemCount = 0,
}) {
  return RecommendationCandidate(
    key: key,
    source: source,
    title: 'Title $key',
    explanation: 'Explanation $key',
    urgency: urgency,
    sizeBytes: sizeBytes,
    itemCount: itemCount,
    action: RecommendationAction(
      id: 'act_$key',
      label: 'Review',
      destination: 'storage',
    ),
  );
}

void main() {
  const ranker = RecommendationRanker();

  group('RecommendationRanker', () {
    test('ranks higher urgency above lower urgency', () {
      final low = _candidate(
        key: 'low',
        urgency: RecommendationUrgency.low,
        sizeBytes: 500000000,
      );
      final medium = _candidate(
        key: 'medium',
        sizeBytes: 100000000,
      );
      final high = _candidate(
        key: 'high',
        urgency: RecommendationUrgency.high,
        sizeBytes: 50000000,
      );
      final critical = _candidate(
        key: 'critical',
        source: RecommendationSource.updates,
        urgency: RecommendationUrgency.critical,
        itemCount: 2,
      );

      final ranked = ranker.rank(<RecommendationCandidate>[
        low,
        medium,
        critical,
        high,
      ]);

      expect(
        ranked.map((c) => c.key).toList(),
        <String>['critical', 'high', 'medium', 'low'],
      );
    });

    test('ranks larger size benefit higher within the same urgency', () {
      final small = _candidate(
        key: 'small',
        sizeBytes: 20000000, // 20 MB
      );
      final medium = _candidate(
        key: 'medium',
        sizeBytes: 300000000, // 300 MB
      );
      final large = _candidate(
        key: 'large',
        sizeBytes: 4000000000, // 4 GB
      );

      final ranked = ranker.rank(<RecommendationCandidate>[
        small,
        large,
        medium,
      ]);

      expect(
        ranked.map((c) => c.key).toList(),
        <String>['large', 'medium', 'small'],
      );
    });

    test('ranks higher item count higher when size is equal', () {
      final few = _candidate(
        key: 'few',
        source: RecommendationSource.downloads,
        itemCount: 3,
      );
      final many = _candidate(
        key: 'many',
        source: RecommendationSource.downloads,
        itemCount: 25,
      );

      final ranked = ranker.rank(<RecommendationCandidate>[few, many]);

      expect(ranked.map((c) => c.key).toList(), <String>['many', 'few']);
    });

    test('breaks exact ties deterministically by key', () {
      final b = _candidate(key: 'b', urgency: RecommendationUrgency.low);
      final a = _candidate(key: 'a', urgency: RecommendationUrgency.low);

      final ranked = ranker.rank(<RecommendationCandidate>[b, a]);

      expect(ranked.map((c) => c.key).toList(), <String>['a', 'b']);
    });

    test('toPriorityInt converts score to bounded integer', () {
      final critical = _candidate(
        key: 'crit',
        urgency: RecommendationUrgency.critical,
        sizeBytes: 10000000000,
        itemCount: 50,
      );
      final priority = ranker.toPriorityInt(ranker.score(critical));
      expect(priority, greaterThan(500));
      expect(priority, lessThanOrEqualTo(100000));
    });
  });
}
