import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_service.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/services/system_tray_service.dart';
import 'package:storage_keeper/features/settings/ui/settings_controller.dart';
import 'package:storage_keeper/features/settings/ui/settings_page.dart';

class _FakeNotificationService implements DesktopNotificationService {
  NotificationPreferences prefs = const NotificationPreferences();
  int testNotificationCalls = 0;

  @override
  Future<NotificationPreferences> loadPreferences() async => prefs;

  @override
  Future<void> setEnabled(NotificationType type, {required bool enabled}) async {
    prefs = prefs.withType(type, enabled: enabled);
  }

  @override
  Future<bool> notify({
    required NotificationType type,
    required String title,
    required String body,
    Duration? cooldown,
    bool ignoreCooldown = false,
  }) async {
    return prefs.isEnabled(type);
  }

  @override
  Future<bool> notifyWeeklyReview({
    required int newPhotoCount,
    required int estimatedMinutes,
    bool ignoreCooldown = false,
  }) async {
    testNotificationCalls++;
    return prefs.weeklyReview;
  }

  @override
  Future<bool> notifyUpdatesReady({
    required int updateCount,
    int securityCount = 0,
    bool ignoreCooldown = false,
  }) async =>
      prefs.updatesReady;

  @override
  Future<bool> notifyLowSpace({
    required String freeSpaceLabel,
    bool ignoreCooldown = false,
  }) async =>
      prefs.lowSpace;

  @override
  Future<bool> notifyAutomaticRunSummary({
    required String taskTitle,
    required String summary,
    bool ignoreCooldown = false,
  }) async =>
      prefs.automaticRunSummary;

  @override
  Future<bool> notifySecurityAdvisories({
    required int projectCount,
    bool ignoreCooldown = false,
  }) async =>
      prefs.developerAlerts;

  @override
  Future<bool> notifyUnpushedCommits({
    required int repoCount,
    bool ignoreCooldown = false,
  }) async =>
      prefs.developerAlerts;
}

void main() {
  testWidgets('controls all 4 notification types, tray, and start minimised', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final db = AppDatabase.openInMemory();
    addTearDown(db.close);
    final settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    final trayService = NoopSystemTrayService(settingsService: settingsService);
    final notificationService = _FakeNotificationService();
    final controller = SettingsController(
      notificationService: notificationService,
      trayService: trayService,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsPage(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    for (final type in NotificationType.values) {
      expect(find.text(type.label), findsOneWidget);
    }
    expect(find.text('Show system tray icon'), findsOneWidget);
    expect(find.text('Start minimised'), findsOneWidget);

    await tester.tap(find.text(NotificationType.lowSpace.label));
    await tester.pumpAndSettle();
    expect(notificationService.prefs.lowSpace, isFalse);

    await tester.tap(find.text('Start minimised'));
    await tester.pumpAndSettle();
    expect(await trayService.getStartMinimized(), isTrue);

    await tester.tap(find.text('Test Notification'));
    await tester.pumpAndSettle();
    expect(notificationService.testNotificationCalls, 1);
    expect(find.text('Test notification sent.'), findsOneWidget);
  });

  testWidgets('views, edits, and deletes learned filing preferences in Settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final db = AppDatabase.openInMemory();
    addTearDown(db.close);
    final settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    final prefsRepo = SqliteFilingPreferencesRepository(db);
    await prefsRepo.recordUsage(
      FilingPreferenceEntry(
        pattern: 'screenshot',
        destinationPath: '/home/user/Pictures/Screenshots',
        usageCount: 12,
        lastUsedAt: DateTime.utc(2026, 12, 22),
        createdAt: DateTime.utc(2026, 12, 22),
      ),
    );

    final learnedService = LocalLearnedFilingPreferencesService(
      preferencesRepository: prefsRepo,
      settingsService: settingsService,
    );
    final controller = SettingsController(
      notificationService: _FakeNotificationService(),
      trayService: NoopSystemTrayService(settingsService: settingsService),
      learnedPreferencesService: learnedService,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsPage(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Learned Filing Preferences'), findsOneWidget);
    expect(find.text('screenshots'), findsOneWidget);
    expect(
      find.text('Suggest: /home/user/Pictures/Screenshots'),
      findsOneWidget,
    );

    // Edit preference destination.
    await tester.scrollUntilVisible(
      find.byTooltip('Edit preference'),
      200,
    );
    await tester.tap(find.byTooltip('Edit preference'));
    await tester.pumpAndSettle();
    expect(find.text('Edit Learned Preference'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Destination folder'),
      '/home/user/Pictures/Captures',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Suggest: /home/user/Pictures/Captures'), findsOneWidget);

    // Delete preference.
    await tester.tap(find.byTooltip('Delete preference'));
    await tester.pumpAndSettle();
    expect(find.text('No learned preferences yet'), findsOneWidget);
  });
}
