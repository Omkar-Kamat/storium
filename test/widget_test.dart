import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/app.dart';

void main() {
  testWidgets('StorageKeeperApp renders a blank scaffold', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const StorageKeeperApp());

    expect(find.byType(Scaffold), findsOneWidget);
  });
}
