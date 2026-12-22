import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/dashboard/data/providers/smart_cleanup_recommendation_provider.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_models.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_service.dart';

class _FakeSmartCleanupService implements SmartCleanupService {
  _FakeSmartCleanupService(this.result);

  final SmartCleanupScanResult result;

  @override
  Future<SmartCleanupScanResult> scan({
    String? rootPath,
    bool includeDuplicates = true,
    int largeFileThresholdBytes = 100 * 1024 * 1024,
    int oldFileThresholdDays = 90,
  }) async {
    return result;
  }

  @override
  Future<SmartCleanupMoveResult> moveToRecovery(List<SmartCleanupItem> items) {
    throw UnimplementedError();
  }

  @override
  Future<int> undoMove(List<int> trashEntryIds) {
    throw UnimplementedError();
  }

  @override
  Future<void> openContainingFolder(String path) async {}
}

void main() {
  test('feeds Regenerable and Needs review groups into recommendation engine',
      () async {
    final scanResult = SmartCleanupScanResult(
      scannedAt: DateTime.now().toUtc(),
      rootPath: '/home/user',
      items: const [
        SmartCleanupItem(
          path: '/home/user/.cache/thumbnails',
          name: 'thumbnails',
          sizeBytes: 50 * 1024 * 1024,
          group: SmartCleanupGroup.regenerable,
          filters: {SmartCleanupFilter.cachesAndBuildOutput},
          reason: 'Thumbnails cache',
        ),
        SmartCleanupItem(
          path: '/home/user/photo_a.jpg',
          name: 'photo_a.jpg',
          sizeBytes: 20 * 1024 * 1024,
          group: SmartCleanupGroup.needsReview,
          filters: {SmartCleanupFilter.duplicates},
          reason: 'Exact duplicate',
          isSuggestedKeep: true,
        ),
        SmartCleanupItem(
          path: '/home/user/photo_b.jpg',
          name: 'photo_b.jpg',
          sizeBytes: 20 * 1024 * 1024,
          group: SmartCleanupGroup.needsReview,
          filters: {SmartCleanupFilter.duplicates},
          reason: 'Exact duplicate',
        ),
        SmartCleanupItem(
          path: '/home/user/Downloads/big.iso',
          name: 'big.iso',
          sizeBytes: 300 * 1024 * 1024,
          group: SmartCleanupGroup.needsReview,
          filters: {SmartCleanupFilter.largeFiles, SmartCleanupFilter.oldFiles},
          reason: 'Old download · Large file',
        ),
        SmartCleanupItem(
          path: '/home/user/project/main.dart',
          name: 'main.dart',
          sizeBytes: 500 * 1024 * 1024,
          group: SmartCleanupGroup.protected,
          filters: {SmartCleanupFilter.protected},
          reason: 'Source code file',
        ),
      ],
    );

    final provider = SmartCleanupRecommendationProvider(
      _FakeSmartCleanupService(scanResult),
      cachedResultLoader: () async => scanResult,
    );

    final candidates = await provider.getRecommendations();
    expect(candidates.length, 3);
    expect(
      candidates.map((c) => c.key),
      containsAll([
        'smart_cleanup:regenerable',
        'smart_cleanup:duplicates',
        'smart_cleanup:large_and_old',
      ]),
    );

    final regen = candidates.firstWhere((c) => c.key == 'smart_cleanup:regenerable');
    expect(regen.action.destination, 'storage');
    expect(regen.action.parameters['mode'], 'smart_cleanup');
    expect(regen.action.parameters['group'], 'regenerable');

    // Protected items are never recommended.
    expect(
      candidates.any((c) => c.explanation.contains('Source code')),
      isFalse,
    );
  });
}
