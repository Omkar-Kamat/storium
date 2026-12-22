import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

void main() {
  testWidgets('RecommendationCard renders content, actions, and context menu',
      (tester) async {
    var actionTapped = false;
    var snoozed = false;
    var ignored = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: RecommendationCard(
              title: 'Clean unused build files',
              description: '3 projects have build folders you can regenerate.',
              impactLabel: '1.8 GB',
              actionLabel: 'Review',
              onAction: () => actionTapped = true,
              onSnooze: () => snoozed = true,
              onIgnore: () => ignored = true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Clean unused build files'), findsOneWidget);
    expect(find.text('1.8 GB'), findsOneWidget);

    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(actionTapped, isTrue);

    // Open overflow menu and snooze.
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remind me later'));
    await tester.pumpAndSettle();
    expect(snoozed, isTrue);

    // Right-click opens native-style context menu.
    final cardCenter = tester.getCenter(find.text('Clean unused build files'));
    await tester.tapAt(cardCenter, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ignore this'));
    await tester.pumpAndSettle();
    expect(ignored, isTrue);
  });

  testWidgets('StatRow renders compact horizontal metrics', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: StatRow(
            items: [
              StatRowItem(label: 'Free space', value: '124.5 GB'),
              StatRowItem(label: 'Recovery', value: '1.2 GB'),
              StatRowItem(label: 'Updates', value: '4 ready'),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Free space'), findsOneWidget);
    expect(find.text('124.5 GB'), findsOneWidget);
    expect(find.text('Recovery'), findsOneWidget);
    expect(find.text('4 ready'), findsOneWidget);
  });

  testWidgets('FileRow and SelectableListView handle selection and actions',
      (tester) async {
    final items = <String>['photo_1.jpg', 'photo_2.jpg', 'notes.txt'];
    final selected = <String>{};
    var bulkMoved = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: StatefulBuilder(
          builder: (context, setState) {
            return Scaffold(
              body: SelectableListView<String>(
                items: items,
                selectedItems: selected,
                primaryActionLabel: 'Move to Recovery',
                onPrimaryAction: () => bulkMoved = true,
                onSelectAll: () => setState(() => selected.addAll(items)),
                onClearSelection: () => setState(selected.clear),
                itemBuilder: (context, item, isSelected) {
                  return FileRow(
                    title: item,
                    subtitle: '~/Pictures',
                    sizeText: '2.4 MB',
                    showCheckbox: true,
                    isSelected: isSelected,
                    onSelectedChanged: (value) {
                      setState(() {
                        if (value) {
                          selected.add(item);
                        } else {
                          selected.remove(item);
                        }
                      });
                    },
                  );
                },
              ),
            );
          },
        ),
      ),
    );

    expect(find.text('3 items'), findsOneWidget);

    await tester.tap(find.text('photo_1.jpg'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 3 selected'), findsOneWidget);
    expect(find.text('Move to Recovery'), findsOneWidget);

    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('3 of 3 selected'), findsOneWidget);

    await tester.tap(find.text('Move to Recovery'));
    await tester.pumpAndSettle();
    expect(bulkMoved, isTrue);

    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('3 items'), findsOneWidget);
  });

  testWidgets('AppConfirmDialog and showAppToast work as expected',
      (tester) async {
    var confirmedResult = false;
    var undone = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return Column(
                children: [
                  FilledButton(
                    onPressed: () async {
                      confirmedResult = await showAppConfirmDialog(
                        context: context,
                        title: 'Move to Recovery?',
                        message: 'Move 2 files to Recovery?',
                        detailNote: 'Moved to Recovery (still on disk).',
                        confirmLabel: 'Move',
                      );
                    },
                    child: const Text('Open Dialog'),
                  ),
                  OutlinedButton(
                    onPressed: () {
                      showAppToast(
                        context: context,
                        message: 'Moved 2 files to Recovery.',
                        onUndo: () => undone = true,
                      );
                    },
                    child: const Text('Show Toast'),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Dialog'));
    await tester.pumpAndSettle();
    expect(find.text('Moved to Recovery (still on disk).'), findsOneWidget);

    await tester.tap(find.text('Move'));
    await tester.pumpAndSettle();
    expect(confirmedResult, isTrue);

    await tester.tap(find.text('Show Toast'));
    await tester.pumpAndSettle();
    expect(find.text('Moved 2 files to Recovery.'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(undone, isTrue);
  });
}
