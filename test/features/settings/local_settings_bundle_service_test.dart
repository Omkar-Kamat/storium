import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/features/settings/data/local_settings_bundle_service.dart';
import 'package:storage_keeper/features/settings/domain/settings_bundle_models.dart';

void main() {
  group('LocalSettingsBundleService', () {
    late AppDatabase sourceDb;
    late AppDatabase targetDb;
    late Directory tempDir;

    setUp(() {
      sourceDb = AppDatabase.openInMemory();
      targetDb = AppDatabase.openInMemory();
      tempDir = Directory.systemTemp.createTempSync('storium_bundle_test_');
    });

    tearDown(() {
      sourceDb.close();
      targetDb.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('exports and restores protected locations, favourites, learned preferences, and Auto Care choices', () async {
      final now = DateTime.utc(2026, 12, 22, 12);
      final sourceProtected = SqliteProtectedLocationsRepository(sourceDb);
      final sourceFavourites = SqliteFavouriteFoldersRepository(sourceDb);
      final sourceLearned = SqliteFilingPreferencesRepository(sourceDb);
      final sourceAutoCare = SqliteAutoCareSettingsRepository(sourceDb);

      await sourceProtected.upsert(
        ProtectedLocationEntry(
          path: '/home/rythm/Projects',
          label: 'Projects',
          reason: 'Keep source code safe',
          createdAt: now,
        ),
      );
      await sourceFavourites.upsert(
        FavouriteFolderEntry(
          path: tempDir.path,
          label: 'Archive',
          dateSubfolderMode: 'year_month',
          createdAt: now,
        ),
      );
      await sourceLearned.recordUsage(
        FilingPreferenceEntry(
          pattern: 'receipt',
          destinationPath: '/home/rythm/Finance',
          usageCount: 4,
          lastUsedAt: now,
          createdAt: now,
        ),
      );
      await sourceAutoCare.upsert(
        AutoCareSettingEntry(
          key: 'auto_care_enabled',
          isEnabled: true,
          schedule: 'when_idle',
          configJson: '{"scan":true}',
          updatedAt: now,
        ),
      );

      final sourceService = LocalSettingsBundleService(
        protectedLocationsRepository: sourceProtected,
        favouriteFoldersRepository: sourceFavourites,
        filingPreferencesRepository: sourceLearned,
        autoCareSettingsRepository: sourceAutoCare,
      );

      final bundlePath = '${tempDir.path}/settings-backup.json';
      final exportSummary = await sourceService.exportToFile(bundlePath);
      expect(exportSummary.protectedLocationsCount, 1);
      expect(exportSummary.favouriteFoldersCount, 1);
      expect(exportSummary.learnedPreferencesCount, 1);
      expect(exportSummary.autoCareChoicesCount, 1);

      final targetProtected = SqliteProtectedLocationsRepository(targetDb);
      final targetFavourites = SqliteFavouriteFoldersRepository(targetDb);
      final targetLearned = SqliteFilingPreferencesRepository(targetDb);
      final targetAutoCare = SqliteAutoCareSettingsRepository(targetDb);

      final targetService = LocalSettingsBundleService(
        protectedLocationsRepository: targetProtected,
        favouriteFoldersRepository: targetFavourites,
        filingPreferencesRepository: targetLearned,
        autoCareSettingsRepository: targetAutoCare,
        directoryExists: (p) => p == tempDir.path,
      );

      final importSummary = await targetService.importFromFile(bundlePath);
      expect(importSummary.protectedLocationsCount, 1);
      expect(importSummary.favouriteFoldersCount, 1);
      expect(importSummary.learnedPreferencesCount, 1);
      expect(importSummary.autoCareChoicesCount, 1);
      expect(importSummary.warnings, hasLength(1));
      expect(importSummary.warnings.first, contains('/home/rythm/Projects'));

      final restoredProtected = await targetProtected.getAll();
      expect(restoredProtected.single.path, '/home/rythm/Projects');
      expect(restoredProtected.single.label, 'Projects');

      final restoredFavourites = await targetFavourites.getAll();
      expect(restoredFavourites.single.label, 'Archive');
      expect(restoredFavourites.single.dateSubfolderMode, 'year_month');

      final restoredLearned = await targetLearned.getAll();
      expect(restoredLearned.single.pattern, 'receipt');
      expect(restoredLearned.single.destinationPath, '/home/rythm/Finance');

      final restoredAutoCare = await targetAutoCare.getAll();
      expect(restoredAutoCare.single.key, 'auto_care_enabled');
      expect(restoredAutoCare.single.isEnabled, isTrue);
      expect(restoredAutoCare.single.schedule, 'when_idle');
    });

    test('throws SettingsBundleException on invalid JSON or unsupported version', () async {
      final service = LocalSettingsBundleService(
        protectedLocationsRepository: SqliteProtectedLocationsRepository(targetDb),
        favouriteFoldersRepository: SqliteFavouriteFoldersRepository(targetDb),
        filingPreferencesRepository: SqliteFilingPreferencesRepository(targetDb),
        autoCareSettingsRepository: SqliteAutoCareSettingsRepository(targetDb),
      );

      await expectLater(
        () => service.importFromJson('not-json'),
        throwsA(isA<SettingsBundleException>()),
      );
      await expectLater(
        () => service.importFromJson('{"schemaVersion": 99}'),
        throwsA(isA<SettingsBundleException>()),
      );
    });
  });
}
