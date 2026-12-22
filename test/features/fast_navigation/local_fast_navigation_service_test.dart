import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/fast_navigation/data/local_fast_navigation_service.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_models.dart';

void main() {
  group('SqliteScanCacheRepository.searchByPath & LocalFastNavigationService', () {
    late AppDatabase database;
    late SqliteScanCacheRepository scanCacheRepository;

    setUp(() async {
      database = AppDatabase.openInMemory();
      scanCacheRepository = SqliteScanCacheRepository(database);
      await scanCacheRepository.upsertBatch(<ScanCacheEntry>[
        ScanCacheEntry(
          path: '/home/user/Downloads/holiday_video.mp4',
          sizeBytes: 500 * 1024 * 1024,
          modifiedAt: DateTime.utc(2026, 12),
          category: 'videos',
          scannedAt: DateTime.utc(2026, 12, 22),
        ),
        ScanCacheEntry(
          path: '/home/user/Downloads/budget_2026.pdf',
          sizeBytes: 2 * 1024 * 1024,
          modifiedAt: DateTime.utc(2026, 12, 10),
          category: 'documents',
          scannedAt: DateTime.utc(2026, 12, 22),
        ),
        ScanCacheEntry(
          path: '/home/user/Pictures/vacation_100%_raw.png',
          sizeBytes: 12 * 1024 * 1024,
          modifiedAt: DateTime.utc(2026, 12, 5),
          category: 'photos',
          scannedAt: DateTime.utc(2026, 12, 22),
        ),
      ]);
    });

    tearDown(() {
      database.close();
    });

    test('searchByPath is case-insensitive, escapes wildcards, and orders by size', () async {
      final downloads = await scanCacheRepository.searchByPath('downloads');
      expect(downloads.length, 2);
      expect(downloads.first.path, '/home/user/Downloads/holiday_video.mp4');
      expect(downloads.last.path, '/home/user/Downloads/budget_2026.pdf');

      final wildcardMatch = await scanCacheRepository.searchByPath('100%');
      expect(wildcardMatch.length, 1);
      expect(wildcardMatch.first.path, '/home/user/Pictures/vacation_100%_raw.png');

      final empty = await scanCacheRepository.searchByPath('   ');
      expect(empty, isEmpty);
    });

    test('empty query surfaces common actions, screens, settings, and recommendations', () async {
      final service = LocalFastNavigationService(
        scanCacheRepository: scanCacheRepository,
        recommendationsLoader: () async => <RecommendationItem>[
          RecommendationItem(
            candidate: const RecommendationCandidate(
              key: 'rec_downloads',
              source: RecommendationSource.downloads,
              title: 'Organise 12 files in Downloads',
              explanation: 'New files waiting in Downloads',
              urgency: RecommendationUrgency.medium,
              action: RecommendationAction(
                id: 'open_downloads',
                label: 'Review Downloads',
                destination: 'organise',
              ),
            ),
            score: 80,
            status: RecommendationStatus.active,
            createdAt: DateTime.utc(2026, 12, 22),
            updatedAt: DateTime.utc(2026, 12, 22),
          ),
        ],
      );

      final results = await service.search('');
      final titles = results.items.map((item) => item.title).toList();

      expect(titles, containsAll(<String>[
        'Clean now',
        'Start quick review',
        'Check updates',
        'Home',
        'Storage Explorer',
        'Settings',
        'Desktop Notifications',
        'Organise 12 files in Downloads',
      ]));
      expect(
        results.items.where((item) => item.category == FastNavigationCategory.file),
        isEmpty,
      );
    });

    test('universal search finds files, folders, recommendations, and settings in one box', () async {
      final service = LocalFastNavigationService(
        scanCacheRepository: scanCacheRepository,
        recommendationsLoader: () async => <RecommendationItem>[
          RecommendationItem(
            candidate: const RecommendationCandidate(
              key: 'rec_downloads',
              source: RecommendationSource.downloads,
              title: 'Organise Downloads folder',
              explanation: '12 items in Downloads',
              urgency: RecommendationUrgency.medium,
              action: RecommendationAction(
                id: 'open_organise',
                label: 'Open Organise',
                destination: 'organise',
              ),
            ),
            score: 75,
            status: RecommendationStatus.active,
            createdAt: DateTime.utc(2026, 12, 22),
            updatedAt: DateTime.utc(2026, 12, 22),
          ),
        ],
      );

      final downloadsResults = await service.search('downloads');
      final categories = downloadsResults.items.map((e) => e.category).toSet();
      expect(categories, contains(FastNavigationCategory.folder));
      expect(categories, contains(FastNavigationCategory.file));
      expect(categories, contains(FastNavigationCategory.recommendation));
      expect(categories, contains(FastNavigationCategory.screen));

      final settingsResults = await service.search('tray');
      expect(
        settingsResults.items.any(
          (item) =>
              item.category == FastNavigationCategory.setting &&
              item.settingsSection == SettingsSection.trayAndStartup,
        ),
        isTrue,
      );
    });

    test('respects categoryFilter and optional Labs/Hibernation flags', () async {
      final service = LocalFastNavigationService(
        scanCacheRepository: scanCacheRepository,
      );

      final hidden = await service.search(
        'labs',
        categoryFilter: FastNavigationCategory.screen,
      );
      expect(hidden.items, isEmpty);

      final visible = await service.search(
        'labs',
        includeLabs: true,
        categoryFilter: FastNavigationCategory.screen,
      );
      expect(visible.items.length, 1);
      expect(visible.items.first.screenTarget, FastNavigationScreenTarget.labs);
    });

    test('includes favourite folders with numbered shortcuts 1-9', () async {
      final favRepo = SqliteFavouriteFoldersRepository(database);
      await favRepo.upsert(
        FavouriteFolderEntry(
          path: '/home/tester/Invoices',
          label: 'Invoices',
          createdAt: DateTime.utc(2026, 12, 22),
        ),
      );
      await favRepo.upsert(
        FavouriteFolderEntry(
          path: '/home/tester/Photos',
          label: 'Photos',
          sortOrder: 1,
          createdAt: DateTime.utc(2026, 12, 22),
        ),
      );

      final service = LocalFastNavigationService(
        scanCacheRepository: scanCacheRepository,
        favouriteFoldersRepository: favRepo,
      );

      final results = await service.search(
        '',
        categoryFilter: FastNavigationCategory.favourite,
      );
      expect(results.items, hasLength(2));
      expect(results.items[0].title, 'Invoices');
      expect(results.items[0].shortcutNumber, 1);
      expect(results.items[0].shortcutHint, 'Alt+1');
      expect(results.items[1].title, 'Photos');
      expect(results.items[1].shortcutNumber, 2);
      expect(results.items[1].shortcutHint, 'Alt+2');
    });
  });
}
