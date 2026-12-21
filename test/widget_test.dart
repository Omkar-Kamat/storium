import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/app.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

void main() {
  testWidgets('StorageKeeperApp renders shell and navigates all 8 destinations', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const StorageKeeperApp());

    final expectedDestinations = [
      ('Dashboard', 'Storage Overview'),
      ('Cleanup', 'Ready to scan for safe cleanup items'),
      ('Media Review', 'Media index not configured'),
      ('Updates', 'Update service not wired'),
      ('Automation', 'No automation rules active'),
      ('Activity', 'Activity log unavailable'),
      ('Developer', 'Developer service unavailable'),
      ('Settings', 'Preferences unavailable'),
    ];

    for (final (label, _) in expectedDestinations) {
      expect(find.text(label), findsWidgets);
    }

    for (final (label, expectedBodyText) in expectedDestinations) {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
      expect(find.text(expectedBodyText), findsOneWidget);
    }
  });

  testWidgets('StorageKeeperApp remains usable at minimum window size 960x640', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(960, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const StorageKeeperApp());
    await tester.pumpAndSettle();

    expect(find.text('Dashboard'), findsWidgets);
    expect(find.text('Storage Overview'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('StorageKeeperApp supports both light and dark themes', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const StorageKeeperApp(themeMode: ThemeMode.light),
    );
    await tester.pumpAndSettle();
    var theme = Theme.of(tester.element(find.text('Storage Overview')));
    expect(theme.brightness, Brightness.light);

    await tester.pumpWidget(
      const StorageKeeperApp(themeMode: ThemeMode.dark),
    );
    await tester.pumpAndSettle();
    theme = Theme.of(tester.element(find.text('Storage Overview')));
    expect(theme.brightness, Brightness.dark);
  });

  testWidgets('Reusable widgets render and handle interactions', (
    WidgetTester tester,
  ) async {
    var pressed = false;
    var emptyActionPressed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                AppCard(
                  title: 'Card Title',
                  subtitle: 'Card Subtitle',
                  child: Column(
                    children: [
                      const StatTile(
                        label: 'Used Space',
                        value: '42 GB',
                        subtitle: '100 GB total',
                        icon: Icons.storage_outlined,
                      ),
                      const AppProgressBar(
                        value: 0.42,
                        label: 'Disk',
                        valueText: '42%',
                      ),
                      PrimaryButton(
                        label: 'Run Action',
                        icon: Icons.play_arrow,
                        onPressed: () => pressed = true,
                      ),
                      const PrimaryButton(
                        label: 'Loading',
                        isLoading: true,
                        onPressed: null,
                      ),
                    ],
                  ),
                ),
                EmptyState(
                  icon: Icons.inbox_outlined,
                  title: 'Nothing here',
                  description: 'Add something to begin.',
                  actionLabel: 'Get Started',
                  onAction: () => emptyActionPressed = true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Card Title'), findsOneWidget);
    expect(find.text('Card Subtitle'), findsOneWidget);
    expect(find.text('Used Space'), findsOneWidget);
    expect(find.text('42 GB'), findsOneWidget);
    expect(find.text('Disk'), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.tap(find.text('Run Action'));
    expect(pressed, isTrue);

    await tester.tap(find.text('Get Started'));
    expect(emptyActionPressed, isTrue);
  });
}
