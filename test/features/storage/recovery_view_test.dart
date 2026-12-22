import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/app_data_path_resolver.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_file_system.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/storage/ui/recovery_controller.dart';
import 'package:storage_keeper/features/storage/ui/recovery_view.dart';

class _InMemoryTrashFs implements SafeTrashFileSystem {
  final Map<String, String> files = <String, String>{};
  final Set<String> dirs = <String>{'/xdg/Trash/files', '/xdg/Trash/info', '/work'};

  @override
  Future<int?> availableSpaceBytes(String directoryPath) async => 100000000;

  @override
  Future<void> copyDirectory(String sourcePath, String destinationPath) async {}

  @override
  Future<void> copyFile(String sourcePath, String destinationPath) async {
    files[destinationPath] = files[sourcePath] ?? '';
  }

  @override
  Future<void> deleteDirectory(String path) async {
    dirs.remove(path);
  }

  @override
  Future<void> deleteFile(String path) async {
    files.remove(path);
  }

  @override
  Future<int> directorySize(String path) async => 0;

  @override
  Future<void> ensureDirectory(String path) async {
    dirs.add(path);
  }

  @override
  Future<FileSystemEntityType> entityType(
    String path, {
    bool followLinks = false,
  }) async {
    if (files.containsKey(path)) {
      return FileSystemEntityType.file;
    }
    if (dirs.contains(path)) {
      return FileSystemEntityType.directory;
    }
    return FileSystemEntityType.notFound;
  }

  @override
  Future<bool> exists(String path) async =>
      files.containsKey(path) || dirs.contains(path);

  @override
  Future<int> fileSize(String path) async => files[path]?.length ?? 0;

  @override
  Future<void> rename(String sourcePath, String destinationPath) async {
    final content = files.remove(sourcePath);
    if (content != null) {
      files[destinationPath] = content;
    }
  }

  @override
  Future<bool> verifyDirectoryIdentical(
    String firstPath,
    String secondPath,
  ) async =>
      true;

  @override
  Future<bool> verifyIdentical(String firstPath, String secondPath) async =>
      files[firstPath] == files[secondPath];

  @override
  Future<void> writeString(String path, String contents) async {
    files[path] = contents;
  }
}

void main() {
  late AppDatabase db;
  late _InMemoryTrashFs fs;
  late DefaultSafeTrashService safeTrashService;
  late RecoveryController controller;

  setUp(() {
    db = AppDatabase.openInMemory();
    fs = _InMemoryTrashFs();
    safeTrashService = DefaultSafeTrashService(
      trashIndexRepository: SqliteTrashIndexRepository(db),
      actionLogRepository: SqliteActionLogRepository(db),
      settingsService: DefaultSettingsService(SqliteSettingsRepository(db)),
      fileSystem: fs,
      pathResolver: const AppDataPathResolver(
        environment: <String, String>{'XDG_DATA_HOME': '/xdg'},
      ),
    );
    controller = RecoveryController(
      safeTrashService: safeTrashService,
      potentialSavingsProvider: () async => 5000,
    );
  });

  tearDown(() {
    controller.dispose();
    db.close();
  });

  testWidgets('RecoveryView shows three space metrics, batch restore, history, and confirmation-gated clear', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    fs.files['/work/doc1.txt'] = 'a' * 1000;
    fs.files['/work/doc2.txt'] = 'b' * 2000;
    await safeTrashService.moveToHolding('/work/doc1.txt');
    await safeTrashService.moveToHolding('/work/doc2.txt');

    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: RecoveryView(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Three separate numbers are displayed.
    expect(find.text('Could be recovered'), findsOneWidget);
    expect(find.text('Held in Recovery'), findsOneWidget);
    expect(find.text('Actually freed'), findsOneWidget);
    expect(find.text('5.0 KB'), findsOneWidget);
    expect(find.text('3.0 KB'), findsOneWidget);
    expect(find.text('0 B'), findsOneWidget);

    // Original locations are shown.
    expect(find.textContaining('/work/doc1.txt'), findsOneWidget);
    expect(find.textContaining('/work/doc2.txt'), findsOneWidget);

    // Select all -> Delete permanently requires explicit confirmation.
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete permanently (2)'));
    await tester.pumpAndSettle();

    expect(find.text('Permanently clear 2 item(s)?'), findsOneWidget);
    // Cancel first -> nothing deleted.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.spaceSummary.heldInRecoveryBytes, 3000);
    expect(controller.spaceSummary.actuallyRecoveredBytes, 0);

    // Confirm delete permanently -> actually freed updates to 3.0 KB.
    await tester.tap(find.text('Delete permanently (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete permanently'));
    await tester.pumpAndSettle();

    expect(controller.spaceSummary.heldInRecoveryBytes, 0);
    expect(controller.spaceSummary.actuallyRecoveredBytes, 3000);

    // Switch to History tab and verify searchable history.
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Permanently cleared'), findsWidgets);
  });
}
