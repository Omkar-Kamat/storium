import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/app.dart';
import 'package:storage_keeper/app/shell/app_shell.dart';
import 'package:storage_keeper/app/shell/app_sidebar.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/services/feature_flag_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

void main() {
  group('V2 Navigation Shell', () {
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

    Future<void> pumpApp(
      WidgetTester tester, {
      Size size = const Size(1280, 800),
      bool initialV2NavigationEnabled = false,
      bool initialLabsEnabled = false,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        StorageKeeperApp(
          featureFlagService: flagService,
          settingsService: settingsService,
          initialV2NavigationEnabled: initialV2NavigationEnabled,
          initialLabsEnabled: initialLabsEnabled,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('keeps V1 eight-destination navigation when flag is false', (
      tester,
    ) async {
      await pumpApp(tester);

      expect(find.text('Dashboard'), findsWidgets);
      expect(find.text('Cleanup'), findsWidgets);
      expect(find.text('Media Review'), findsWidgets);
      expect(find.text('Updates'), findsWidgets);
      expect(find.text('Automation'), findsWidgets);
      expect(find.text('Activity'), findsWidgets);
      expect(find.text('Developer'), findsWidgets);
      expect(find.text('Settings'), findsWidgets);
      expect(find.text('Organise'), findsNothing);
    });

    testWidgets(
      'renders V2 primary & footer destinations and temporarily maps to old screens',
      (tester) async {
        await flagService.setEnabled(V2FeatureFlag.newNavigation, enabled: true);
        await pumpApp(tester);

        final expectedDestinations = [
          ('Home', 'Storage Overview'),
          ('Storage', 'Ready to scan for safe cleanup items'),
          ('Organise', 'Media index not configured'),
          ('Maintain', 'Update service not wired'),
          ('Activity', 'Activity log unavailable'),
          ('Settings', 'Preferences unavailable'),
        ];

        for (final (label, _) in expectedDestinations) {
          expect(
            find.descendant(
              of: find.byType(V2Sidebar),
              matching: find.text(label),
            ),
            findsOneWidget,
          );
        }
        expect(
          find.descendant(
            of: find.byType(V2Sidebar),
            matching: find.text('Dashboard'),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(V2Sidebar),
            matching: find.text('Labs'),
          ),
          findsNothing,
        );

        for (final (label, expectedBodyText) in expectedDestinations) {
          await tester.tap(find.text(label).first);
          await tester.pumpAndSettle();
          expect(find.text(expectedBodyText), findsOneWidget);
        }
      },
    );

    testWidgets(
      'exposes Developer, Automation, and Feature Flags in hidden Labs area',
      (tester) async {
        await flagService.setEnabled(V2FeatureFlag.newNavigation, enabled: true);
        await pumpApp(tester);

        await tester.tap(find.text('Settings').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open Labs'));
        await tester.pumpAndSettle();

        expect(find.text('Developer service unavailable'), findsOneWidget);

        await tester.tap(find.text('Automation'));
        await tester.pumpAndSettle();
        expect(find.text('No automation rules active'), findsOneWidget);

        await tester.tap(find.text('Feature Flags'));
        await tester.pumpAndSettle();
        expect(find.text('Show Labs in Sidebar'), findsOneWidget);

        await tester.ensureVisible(find.text('Show Labs in Sidebar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Show Labs in Sidebar'));
        await tester.pumpAndSettle();
        expect(await flagService.isEnabled(V2FeatureFlag.labs), isTrue);
        expect(find.text('Labs'), findsWidgets);
      },
    );

    testWidgets('supports Alt+1..6 and Alt+Shift+L keyboard shortcuts', (
      tester,
    ) async {
      await flagService.setEnabled(V2FeatureFlag.newNavigation, enabled: true);
      await pumpApp(tester);

      Future<void> pressAltDigit(LogicalKeyboardKey digit) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyDownEvent(digit);
        await tester.sendKeyUpEvent(digit);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();
      }

      await pressAltDigit(LogicalKeyboardKey.digit2);
      expect(
        find.text('Ready to scan for safe cleanup items'),
        findsOneWidget,
      );

      await pressAltDigit(LogicalKeyboardKey.digit3);
      expect(find.text('Media index not configured'), findsOneWidget);

      await pressAltDigit(LogicalKeyboardKey.digit4);
      expect(find.text('Update service not wired'), findsOneWidget);

      await pressAltDigit(LogicalKeyboardKey.digit5);
      expect(find.text('Activity log unavailable'), findsOneWidget);

      await pressAltDigit(LogicalKeyboardKey.digit6);
      expect(find.text('Preferences unavailable'), findsOneWidget);

      await pressAltDigit(LogicalKeyboardKey.digit1);
      expect(find.text('Storage Overview'), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(find.text('Developer service unavailable'), findsOneWidget);
    });

    testWidgets('remembers and restores the last visited V2 destination', (
      tester,
    ) async {
      await flagService.setEnabled(V2FeatureFlag.newNavigation, enabled: true);
      await pumpApp(tester);

      await tester.tap(find.text('Organise').first);
      await tester.pumpAndSettle();

      expect(
        await settingsService.getString(AppShell.lastVisitedV2DestinationKey),
        'organise',
      );

      // Re-mount a fresh app instance with the same settings & flag services.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await pumpApp(tester);

      expect(find.text('Media index not configured'), findsOneWidget);
    });

    testWidgets('falls back to Home if last visited was Labs while hidden', (
      tester,
    ) async {
      await flagService.setEnabled(V2FeatureFlag.newNavigation, enabled: true);
      await settingsService.setString(
        AppShell.lastVisitedV2DestinationKey,
        'labs',
      );
      await pumpApp(tester);

      expect(find.text('Storage Overview'), findsOneWidget);
    });

    testWidgets('renders V2 shell without overflow at 2.0x text scale', (
      tester,
    ) async {
      await flagService.setEnabled(V2FeatureFlag.newNavigation, enabled: true);
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: StorageKeeperApp(
            featureFlagService: flagService,
            settingsService: settingsService,
            initialV2NavigationEnabled: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
