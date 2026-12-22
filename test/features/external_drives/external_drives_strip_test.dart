import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/features/external_drives/domain/external_drive_models.dart';
import 'package:storage_keeper/features/external_drives/ui/external_drives_strip.dart';

void main() {
  testWidgets('ExternalDrivesStrip renders drives, actions, and disconnect banner', (tester) async {
    const usbDrive = ExternalDrive(
      devicePath: '/dev/sdb1',
      mountPath: '/media/rythm/USB',
      label: 'Travel USB',
      fileSystemType: 'exfat',
      totalBytes: 64 * 1024 * 1024 * 1024,
      freeBytes: 32 * 1024 * 1024 * 1024,
    );

    ExternalDrive? analysed;
    ExternalDrive? organised;
    var returnedHome = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ExternalDrivesStrip(
            drives: const <ExternalDrive>[usbDrive],
            activeDrive: usbDrive,
            disconnectedWarning:
                'Travel USB disconnected — operation paused safely.',
            onAnalyseDrive: (d) => analysed = d,
            onOrganiseDrive: (d) => organised = d,
            onReturnHome: () => returnedHome = true,
            onRefresh: () {},
          ),
        ),
      ),
    );

    expect(find.text('External drives (1)'), findsOneWidget);
    expect(find.text('Travel USB'), findsOneWidget);
    expect(
      find.text('Travel USB disconnected — operation paused safely.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Analyse'));
    expect(analysed, usbDrive);

    await tester.tap(find.text('Organise'));
    expect(organised, usbDrive);

    await tester.tap(find.text('Return to Home'));
    expect(returnedHome, isTrue);
  });
}
