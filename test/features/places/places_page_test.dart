import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/favourite_folders_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/features/places/data/local_places_service.dart';
import 'package:storage_keeper/features/places/ui/places_controller.dart';
import 'package:storage_keeper/features/places/ui/places_page.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late LocalPlacesService service;
  late PlacesController controller;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('storium_places_ui_');
    db = AppDatabase.openInMemory();
    service = LocalPlacesService(
      favouriteFoldersRepository: SqliteFavouriteFoldersRepository(db),
      protectedLocationsRepository: SqliteProtectedLocationsRepository(db),
      homeDirectoryPath: tempDir.path,
      folderPicker: ({String? initialPath}) async => null,
    );
    controller = PlacesController(service);
  });

  tearDown(() async {
    controller.dispose();
    db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('PlacesPage manages favourite folders, ordering, and protected locations', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final invoicesDir = Directory('${tempDir.path}/Invoices')..createSync();
    final photosDir = Directory('${tempDir.path}/Photos')..createSync();
    final vaultDir = Directory('${tempDir.path}/Vault')..createSync();

    await tester.runAsync(() async {
      await controller.addFavouriteFolder(path: invoicesDir.path, label: 'Invoices');
      await controller.addFavouriteFolder(path: photosDir.path, label: 'Photos');
      await controller.addProtectedLocation(
        path: vaultDir.path,
        label: 'Vault',
        reason: 'Tax archives',
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: PlacesPage(
          controller: controller,
          showBackButton: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Places'), findsOneWidget);
    expect(find.text('Favourite folders'), findsOneWidget);
    expect(find.text('Invoices'), findsOneWidget);
    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);

    expect(find.text('Protected locations'), findsOneWidget);
    expect(find.text('Vault'), findsOneWidget);
    expect(find.text('System folders'), findsOneWidget);
    expect(find.text('Hidden configuration'), findsOneWidget);
    expect(find.text('Source code'), findsOneWidget);

    // Reorder second favourite folder up -> Photos becomes #1.
    final moveUpButtons = find.byTooltip('Move up');
    await tester.tap(moveUpButtons.at(1));
    await tester.pumpAndSettle();
    expect(controller.favouriteFolders.first.label, 'Photos');

    // Remove favourite shortcut -> directory on disk stays untouched.
    await tester.tap(find.byTooltip('Remove favourite').first);
    await tester.pumpAndSettle();
    expect(controller.favouriteFolders, hasLength(1));
    expect(photosDir.existsSync(), isTrue);

    // Remove user-protected folder.
    await tester.tap(find.byTooltip('Remove protection').first);
    await tester.pumpAndSettle();
    expect(controller.userProtectedLocations, isEmpty);
  });
}
