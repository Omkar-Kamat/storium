import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/app.dart';
import 'package:storage_keeper/app/shell/app_shell.dart';
import 'package:storage_keeper/app/shell/app_sidebar.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/services/feature_flag_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/services/workspace_preferences_service.dart';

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
      bool initialLabsEnabled = false,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        StorageKeeperApp(
          featureFlagService: flagService,
          settingsService: settingsService,
          initialLabsEnabled: initialLabsEnabled,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'renders V2 primary & footer destinations',
      (tester) async {
        await pumpApp(tester);

        final expectedDestinations = [
          ('Home', 'Held in Recovery'),
          ('Storage', 'Storage Explorer unavailable'),
          ('Organise', 'File Inbox unavailable'),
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
      'has strictly six top-level destinations and keeps Labs under Settings',
      (tester) async {
        expect(V2Destination.values, hasLength(6));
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
        expect(find.text('Enable Labs in Search & Shortcuts'), findsOneWidget);

        await tester.ensureVisible(
          find.text('Enable Labs in Search & Shortcuts'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Enable Labs in Search & Shortcuts'));
        await tester.pumpAndSettle();
        expect(await flagService.isEnabled(V2FeatureFlag.labs), isTrue);

        // Navigate back from Labs and verify sidebar still has only 6 destinations.
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(V2Sidebar),
            matching: find.text('Labs'),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'collapses and expands sidebar via button and Ctrl+B and remembers state',
      (tester) async {
        await pumpApp(tester);

        expect(find.text('Ubuntu Storage'), findsOneWidget);
        await tester.tap(find.byTooltip('Collapse navigation (Ctrl+B)'));
        await tester.pumpAndSettle();

        expect(find.text('Ubuntu Storage'), findsNothing);
        final prefs = DefaultWorkspacePreferencesService(settingsService);
        expect((await prefs.load()).sidebarCollapsed, isTrue);

        // Ctrl+B expands again.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyB);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyB);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(find.text('Ubuntu Storage'), findsOneWidget);
        expect((await prefs.load()).sidebarCollapsed, isFalse);
      },
    );

    testWidgets('supports Alt+1..6 and Alt+Shift+L keyboard shortcuts', (
      tester,
    ) async {
      await pumpApp(tester);

      Future<void> pressAltDigit(LogicalKeyboardKey digit) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyDownEvent(digit);
        await tester.sendKeyUpEvent(digit);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();
      }

      await pressAltDigit(LogicalKeyboardKey.digit2);
      expect(find.text('Storage Explorer unavailable'), findsOneWidget);

      await pressAltDigit(LogicalKeyboardKey.digit3);
      expect(find.text('File Inbox unavailable'), findsOneWidget);

      await pressAltDigit(LogicalKeyboardKey.digit4);
      expect(find.text('Update service not wired'), findsOneWidget);

      await pressAltDigit(LogicalKeyboardKey.digit5);
      expect(find.text('Activity log unavailable'), findsOneWidget);

      await pressAltDigit(LogicalKeyboardKey.digit6);
      expect(find.text('Preferences unavailable'), findsOneWidget);

      await pressAltDigit(LogicalKeyboardKey.digit1);
      expect(find.text('Held in Recovery'), findsOneWidget);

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

      expect(find.text('File Inbox unavailable'), findsOneWidget);
    });

    testWidgets('falls back to Home if last visited was Labs while hidden', (
      tester,
    ) async {
      await settingsService.setString(
        AppShell.lastVisitedV2DestinationKey,
        'labs',
      );
      await pumpApp(tester);

      expect(find.text('Held in Recovery'), findsOneWidget);
    });

    testWidgets('renders V2 shell without overflow at 2.0x text scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: StorageKeeperApp(
            featureFlagService: flagService,
            settingsService: settingsService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
