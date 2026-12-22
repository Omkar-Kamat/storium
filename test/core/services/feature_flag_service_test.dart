import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/services/feature_flag_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

void main() {
  group('DefaultFeatureFlagService', () {
    late AppDatabase db;
    late SettingsService settingsService;
    late FeatureFlagService flagService;

    setUp(() {
      db = AppDatabase.openInMemory();
      settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
      flagService = DefaultFeatureFlagService(settingsService);
    });

    tearDown(() {
      db.close();
    });

    test('all V2 flags default to false when unset', () async {
      expect(V2FeatureFlag.values, hasLength(8));
      final all = await flagService.getAll();
      expect(all.keys, containsAll(V2FeatureFlag.values));
      for (final flag in V2FeatureFlag.values) {
        expect(all[flag], isFalse, reason: '${flag.name} should default false');
        expect(await flagService.isEnabled(flag), isFalse);
      }
    });

    test('setEnabled persists flag state in SettingsService', () async {
      await flagService.setEnabled(V2FeatureFlag.newHome, enabled: true);
      await flagService.setEnabled(V2FeatureFlag.recovery, enabled: true);
      await flagService.setEnabled(V2FeatureFlag.labs, enabled: false);

      expect(await flagService.isEnabled(V2FeatureFlag.newHome), isTrue);
      expect(await flagService.isEnabled(V2FeatureFlag.recovery), isTrue);
      expect(await flagService.isEnabled(V2FeatureFlag.labs), isFalse);
      expect(
        await settingsService.getBool(V2FeatureFlag.newHome.settingsKey),
        isTrue,
      );
    });

    test('resetAll removes persisted overrides and restores defaults', () async {
      for (final flag in V2FeatureFlag.values) {
        await flagService.setEnabled(flag, enabled: true);
      }
      expect((await flagService.getAll()).values, everyElement(isTrue));

      await flagService.resetAll();

      final afterReset = await flagService.getAll();
      expect(afterReset.values, everyElement(isFalse));
      for (final flag in V2FeatureFlag.values) {
        expect(await settingsService.containsKey(flag.settingsKey), isFalse);
      }
    });
  });
}
