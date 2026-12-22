import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/database_migration_error_screen.dart';

void main() {
  group('DatabaseMigrationErrorScreen', () {
    testWidgets('shows error details and restores backup on tap', (
      tester,
    ) async {
      var restoreCalled = false;
      var retryCalled = false;

      await tester.pumpWidget(
        DatabaseMigrationErrorApp(
          errorMessage: 'Failed to upgrade from v1 to v3.',
          technicalDetails: 'StateError: Simulated disk error',
          backupLabel: 'storage_keeper.db.v1.1766100000000.bak',
          onRestoreBackup: () async {
            restoreCalled = true;
            return true;
          },
          onRetry: () {
            retryCalled = true;
          },
        ),
      );

      expect(
        find.text("We couldn't update your Storium database"),
        findsOneWidget,
      );
      expect(
        find.textContaining('storage_keeper.db.v1.1766100000000.bak'),
        findsOneWidget,
      );

      await tester.tap(find.text('Restore Backup'));
      await tester.pumpAndSettle();

      expect(restoreCalled, isTrue);
      expect(find.text('Backup Restored'), findsOneWidget);
      expect(
        find.textContaining('Backup restored successfully'),
        findsOneWidget,
      );

      await tester.tap(find.text('Try Again'));
      await tester.pump();
      expect(retryCalled, isTrue);

      await tester.tap(find.text('Technical details'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Simulated disk error'),
        findsOneWidget,
      );
    });

    testWidgets('shows error banner when restore fails', (tester) async {
      await tester.pumpWidget(
        DatabaseMigrationErrorApp(
          errorMessage: 'Failed to upgrade database.',
          backupLabel: 'storage_keeper.db.v1.bak',
          onRestoreBackup: () async => false,
        ),
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Restore Backup'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining("Couldn't restore the backup"),
        findsOneWidget,
      );
    });
  });
}
