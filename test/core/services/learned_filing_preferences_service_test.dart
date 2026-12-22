import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_models.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

void main() {
  late AppDatabase db;
  late SettingsService settingsService;
  late SqliteFilingPreferencesRepository prefsRepo;
  late LocalLearnedFilingPreferencesService service;

  setUp(() {
    db = AppDatabase.openInMemory();
    settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    prefsRepo = SqliteFilingPreferencesRepository(db);
    service = LocalLearnedFilingPreferencesService(
      preferencesRepository: prefsRepo,
      settingsService: settingsService,
      clock: () => DateTime.utc(2026, 12, 22, 12),
    );
  });

  tearDown(() {
    db.close();
  });

  test(
    'records filing metadata, detects clear pattern, offers once, and suggests destination',
    () async {
      const dest = '/home/user/Pictures/Screenshots';
      FilingPreferenceOffer? offer;

      // Move 5 screenshots to the same folder.
      for (var i = 1; i <= 5; i++) {
        offer = await service.recordFilingDecisions(
          <FilingItemMetadata>[
            FilingItemMetadata(
              filePath: '/home/user/Downloads/Screenshot_2026_$i.png',
              fileName: 'Screenshot_2026_$i.png',
              fileType: 'photo',
              sourceFolderLabel: 'Downloads',
            ),
          ],
          destinationPath: dest,
          destinationLabel: 'Screenshots',
        );
      }

      expect(offer, isNotNull);
      expect(offer!.pattern, 'screenshot');
      expect(offer.patternType, 'keyword');
      expect(
        offer.promptText,
        'Remember this destination for future screenshots?',
      );
      expect(offer.destinationPath, dest);

      // Accept the offer -> saved to filing_preferences.
      await service.acceptOffer(offer);
      final saved = await service.listPreferences();
      expect(saved, hasLength(1));
      expect(saved.first.pattern, 'screenshot');
      expect(saved.first.destinationPath, dest);
      expect(saved.first.usageCount, 5);

      // Subsequent screenshot move should not re-offer, and should reinforce usage.
      final secondOffer = await service.recordFilingDecisions(
        const <FilingItemMetadata>[
          FilingItemMetadata(
            filePath: '/home/user/Downloads/Screenshot_2026_6.png',
            fileName: 'Screenshot_2026_6.png',
            fileType: 'photo',
            sourceFolderLabel: 'Downloads',
          ),
        ],
        destinationPath: dest,
      );
      expect(secondOffer, isNull);
      final reinforced = await service.listPreferences();
      expect(reinforced.first.usageCount, 6);

      // Suggest destination for a new screenshot.
      final suggestion = await service.suggestDestination(
        const FilingItemMetadata(
          filePath: '/home/user/Downloads/Screenshot_2026_7.png',
          fileName: 'Screenshot_2026_7.png',
          fileType: 'photo',
          sourceFolderLabel: 'Downloads',
        ),
      );
      expect(suggestion, isNotNull);
      expect(suggestion!.destinationPath, dest);
      expect(suggestion.destinationLabel, 'Screenshots');
      expect(
        suggestion.reasonLabel,
        'Based on your preference for screenshots',
      );
    },
  );

  test(
    'dismissing offer ("Not now") prevents offering the same pattern again',
    () async {
      const dest = '/home/user/Documents/Receipts';
      FilingPreferenceOffer? offer;

      for (var i = 1; i <= 5; i++) {
        offer = await service.recordFilingDecisions(
          <FilingItemMetadata>[
            FilingItemMetadata(
              filePath: '/home/user/Downloads/receipt_$i.pdf',
              fileName: 'receipt_$i.pdf',
              fileType: 'document',
              sourceFolderLabel: 'Downloads',
            ),
          ],
          destinationPath: dest,
        );
      }

      expect(offer, isNotNull);
      expect(offer!.promptText, 'Remember this destination for future receipts?');

      await service.dismissOffer(offer);
      expect(await service.listPreferences(), isEmpty);

      // Filing more receipts to the same folder should NOT re-offer.
      final nextOffer = await service.recordFilingDecisions(
        const <FilingItemMetadata>[
          FilingItemMetadata(
            filePath: '/home/user/Downloads/receipt_6.pdf',
            fileName: 'receipt_6.pdf',
            fileType: 'document',
            sourceFolderLabel: 'Downloads',
          ),
        ],
        destinationPath: dest,
      );
      expect(nextOffer, isNull);
    },
  );

  test('supports editing and deleting learned preferences', () async {
    final created = await prefsRepo.recordUsage(
      FilingPreferenceEntry(
        pattern: 'invoice',
        destinationPath: '/home/user/Documents/Invoices',
        usageCount: 3,
        lastUsedAt: DateTime.utc(2026, 12, 22),
        createdAt: DateTime.utc(2026, 12, 22),
      ),
    );

    final updated = await service.updatePreference(
      created.copyWith(
        pattern: '.pdf',
        patternType: 'extension',
        destinationPath: '/home/user/Documents/PDFs',
      ),
    );
    expect(updated.pattern, '.pdf');
    expect(updated.patternType, 'extension');
    expect(updated.destinationPath, '/home/user/Documents/PDFs');

    await service.deletePreference(updated.id!);
    expect(await service.listPreferences(), isEmpty);
  });
}
