import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/app.dart';
import 'package:storage_keeper/app/shell/app_shell.dart';
import 'package:storage_keeper/app/shell/app_sidebar.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/activity/ui/activity_page.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/ui/home_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/home_page.dart';
import 'package:storage_keeper/features/fast_navigation/data/local_fast_navigation_service.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_models.dart';
import 'package:storage_keeper/features/fast_navigation/ui/command_palette_dialog.dart';
import 'package:storage_keeper/features/settings/ui/settings_page.dart';
import 'package:storage_keeper/features/updates/ui/updates_page.dart';

class _ThrowingStorageScanner implements StorageScanner {
  @override
  Future<void> clearInterruptedScan() async {}

  @override
  Future<bool> hasInterruptedScan({String? rootPath}) async => false;

  @override
  Future<StorageScanSnapshot?> loadCachedSnapshot() async {
    throw StateError('Simulated storage index error');
  }

  @override
  StorageScanSession startScan({
    String? rootPath,
    bool forceFullRescan = false,
  }) {
    throw UnimplementedError();
  }
}

void main() {
  group('Visual & Accessibility Suite (UI-04, UI-06, UI-09)', () {
    testWidgets(
      'renders all 6 destinations in light and dark themes at compact 960x640 without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(960, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final brightness in [Brightness.light, Brightness.dark]) {
          final theme = brightness == Brightness.light
              ? AppTheme.light()
              : AppTheme.dark();

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: const AppShell(),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          for (final key in [
            LogicalKeyboardKey.digit2,
            LogicalKeyboardKey.digit3,
            LogicalKeyboardKey.digit4,
            LogicalKeyboardKey.digit5,
            LogicalKeyboardKey.digit6,
            LogicalKeyboardKey.digit1,
          ]) {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
            await tester.sendKeyDownEvent(key);
            await tester.sendKeyUpEvent(key);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
        }
      },
    );

    testWidgets(
      'supports Ctrl+K shared actions, Ctrl+, Settings, and F5 refresh feedback',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(const StorageKeeperApp());
        await tester.pumpAndSettle();

        // Ctrl+K opens palette and shared action "Toggle navigation sidebar" collapses sidebar.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(find.byType(CommandPaletteDialog), findsOneWidget);

        await tester.enterText(
          find.descendant(
            of: find.byType(CommandPaletteDialog),
            matching: find.byType(TextField),
          ),
          'Toggle navigation sidebar',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        final sidebar = tester.widget<V2Sidebar>(find.byType(V2Sidebar));
        expect(sidebar.isCollapsed, isTrue);

        // Ctrl+, opens Settings.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.comma);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.comma);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(find.byType(SettingsPage), findsOneWidget);

        // F5 triggers non-blocking refresh toast feedback (no modal dialog).
        await tester.sendKeyEvent(LogicalKeyboardKey.f5);
        await tester.pump();
        expect(find.text('Refreshing Settings…'), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
      },
    );

    testWidgets(
      'LocalFastNavigationService surfaces shared shell actions',
      (tester) async {
        final service = LocalFastNavigationService();
        final results = await service.search(
          '',
          categoryFilter: FastNavigationCategory.action,
        );
        final kinds = results.items
            .map((item) => item.actionKind)
            .whereType<FastNavigationActionKind>()
            .toSet();

        expect(
          kinds,
          containsAll(<FastNavigationActionKind>{
            FastNavigationActionKind.cleanNow,
            FastNavigationActionKind.startQuickReview,
            FastNavigationActionKind.checkUpdates,
            FastNavigationActionKind.scanStorage,
            FastNavigationActionKind.openRecovery,
            FastNavigationActionKind.openTimeline,
            FastNavigationActionKind.openAutoCare,
            FastNavigationActionKind.toggleSidebar,
            FastNavigationActionKind.refreshCurrent,
            FastNavigationActionKind.openActivity,
            FastNavigationActionKind.openSettings,
            FastNavigationActionKind.openPlaces,
          }),
        );
      },
    );

    testWidgets(
      'CommandPaletteDialog renders without overflow at 2.0x text scale and exposes semantics',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final semantics = tester.ensureSemantics();
        final service = LocalFastNavigationService();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
              child: Scaffold(
                body: CommandPaletteDialog(service: service),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.bySemanticsLabel(
            RegExp('Command palette and universal search'),
          ),
          findsOneWidget,
        );
        semantics.dispose();
      },
    );

    testWidgets(
      'respects reduced-motion (disableAnimations: true) across shell and shared widgets',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const Scaffold(
                body: Column(
                  children: [
                    Expanded(child: AppShell()),
                    DisclosureSection(
                      title: 'Advanced',
                      child: Text('Details'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final animatedContainer = tester.widget<AnimatedContainer>(
          find.descendant(
            of: find.byType(V2Sidebar),
            matching: find.byType(AnimatedContainer),
          ).first,
        );
        expect(animatedContainer.duration, Duration.zero);

        final animatedSwitcher = tester.widget<AnimatedSwitcher>(
          find.descendant(
            of: find.byType(AppShell),
            matching: find.byType(AnimatedSwitcher),
          ).first,
        );
        expect(animatedSwitcher.duration, Duration.zero);

        final crossFade = tester.widget<AnimatedCrossFade>(
          find.descendant(
            of: find.byType(DisclosureSection),
            matching: find.byType(AnimatedCrossFade),
          ),
        );
        expect(crossFade.duration, Duration.zero);
      },
    );

    testWidgets(
      'EmptyState variants expose screen reader labels for loading, disconnected, and error',
      (tester) async {
        final semantics = tester.ensureSemantics();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Column(
                children: [
                  const EmptyState.loading(
                    title: 'Loading storage…',
                    description: 'Reading local index.',
                  ),
                  const EmptyState.disconnected(
                    title: 'Drive disconnected',
                    description: 'Reconnect the drive to continue.',
                  ),
                  EmptyState.error(
                    title: 'Scan failed',
                    description: 'Permission denied.',
                    onAction: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        expect(
          find.bySemanticsLabel(RegExp('Loading storage…')),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel(RegExp('Drive disconnected')),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel(RegExp('Scan failed')),
          findsOneWidget,
        );
        expect(find.text('Try again'), findsOneWidget);
        semantics.dispose();
      },
    );

    testWidgets(
      'HomePage renders disconnected and error states cleanly',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: const Scaffold(body: HomePage()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Storage services disconnected'), findsOneWidget);

        final failingController = HomeController(
          storageScanner: _ThrowingStorageScanner(),
        );
        addTearDown(failingController.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(body: HomePage(controller: failingController)),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Could not refresh suggestions'), findsOneWidget);
        expect(find.text('Try again'), findsOneWidget);
      },
    );

    testWidgets(
      'unwired destinations show helpful disconnected states',
      (tester) async {
        for (final entry in <(Widget, String)>[
          (const UpdatesPage(), 'Update service not wired'),
          (const ActivityPage(), 'Activity log unavailable'),
          (const SettingsPage(), 'Preferences unavailable'),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(body: entry.$1),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text(entry.$2), findsOneWidget);
        }
      },
    );
  });
}
