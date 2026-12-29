import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/services/workspace_preferences_service.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

void main() {
  group('SelectionController (UI-03)', () {
    test('supports selectOnly, toggle, selectRange, selectAll, and clear', () {
      final items = <String>['a', 'b', 'c', 'd', 'e'];
      final controller = SelectionController<String>();

      controller.selectOnly('b', index: 1);
      expect(controller.selected, {'b'});
      expect(controller.anchorIndex, 1);

      controller.selectRange(items, 3);
      expect(controller.selected, {'b', 'c', 'd'});

      controller.toggle('a', index: 0);
      expect(controller.selected, {'a', 'b', 'c', 'd'});

      controller.toggle('b', index: 1);
      expect(controller.selected, {'a', 'c', 'd'});

      controller.selectAll(items);
      expect(controller.count, 5);

      controller.retainWhere({'a', 'e'});
      expect(controller.selected, {'a', 'e'});

      controller.clear();
      expect(controller.hasSelection, isFalse);
    });
  });

  group('Shared UI-02 / UI-03 / UI-08 widgets', () {
    testWidgets('ResizableSplitPane resizes on drag and resets on double-tap', (
      tester,
    ) async {
      double? lastRatio;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 600,
              child: ResizableSplitPane(
                primary: const Text('Primary Pane'),
                secondary: const Text('Secondary Pane'),
                minPrimaryWidth: 300,
                minSecondaryWidth: 200,
                onRatioChangeEnd: (ratio) => lastRatio = ratio,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Primary Pane'), findsOneWidget);
      expect(find.text('Secondary Pane'), findsOneWidget);

      final divider = find.bySemanticsLabel('Resize detail panel');
      await tester.drag(divider, const Offset(-100, 0));
      await tester.pumpAndSettle();

      expect(lastRatio, isNotNull);
      expect(lastRatio!, greaterThan(0.35));

      await tester.tap(divider);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(divider);
      await tester.pumpAndSettle();

      expect(lastRatio, closeTo(0.30, 0.01));
    });

    testWidgets('AppToolbar toggles layout mode and opens overflow actions', (
      tester,
    ) async {
      var mode = WorkspaceViewLayoutMode.list;
      var overflowTriggered = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => AppToolbar(
                title: 'Downloads',
                subtitle: '12 items',
                layoutMode: mode,
                onLayoutModeChanged: (next) => setState(() => mode = next),
                actions: [
                  FilledButton(onPressed: () {}, child: const Text('Scan')),
                ],
                overflowActions: [
                  AppContextMenuItem(
                    label: 'Export list',
                    icon: Icons.download_outlined,
                    onSelected: () => overflowTriggered = true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('Downloads'), findsOneWidget);
      await tester.tap(find.byTooltip('Grid view'));
      await tester.pumpAndSettle();
      expect(mode, WorkspaceViewLayoutMode.grid);

      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export list'));
      await tester.pumpAndSettle();
      expect(overflowTriggered, isTrue);
    });

    testWidgets('SelectableCollectionView switches between list and grid and renders FileGridTile', (
      tester,
    ) async {
      var mode = WorkspaceViewLayoutMode.list;
      final selected = <String>{'photo.png'};

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SelectableCollectionView<String>(
                items: const ['photo.png', 'report.pdf'],
                selectedItems: selected,
                layoutMode: mode,
                onLayoutModeChanged: (next) => setState(() => mode = next),
                onSelectAll: () {},
                onClearSelection: selected.clear,
                itemBuilder: (context, item, isSelected) => FileRow(
                  title: item,
                  isSelected: isSelected,
                  showCheckbox: true,
                ),
                gridItemBuilder: (context, item, isSelected) => FileGridTile(
                  title: item,
                  sizeText: '2.4 MB',
                  isSelected: isSelected,
                  showCheckbox: true,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(FileRow), findsNWidgets(2));
      expect(find.byType(FileGridTile), findsNothing);

      await tester.tap(find.byTooltip('Grid view'));
      await tester.pumpAndSettle();

      expect(find.byType(FileGridTile), findsNWidgets(2));
      expect(find.byType(FileRow), findsNothing);
    });

    testWidgets('DisclosureSection collapses advanced content by default and expands on tap', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DisclosureSection(
              title: 'Advanced options',
              badgeText: '2',
              child: Text('Hidden advanced control'),
            ),
          ),
        ),
      );

      final crossFade = tester.widget<AnimatedCrossFade>(
        find.byType(AnimatedCrossFade),
      );
      expect(crossFade.crossFadeState, CrossFadeState.showFirst);

      await tester.tap(find.text('Advanced options'));
      await tester.pumpAndSettle();

      final expandedCrossFade = tester.widget<AnimatedCrossFade>(
        find.byType(AnimatedCrossFade),
      );
      expect(expandedCrossFade.crossFadeState, CrossFadeState.showSecond);
    });
  });
}
