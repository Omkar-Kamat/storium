import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_file_finder_service.dart';
import 'package:storage_keeper/features/cleanup/domain/file_finder_models.dart';

void main() {
  late Directory tempDir;
  late AppDatabase database;
  late DefaultSafeTrashService safeTrashService;
  late LocalFileFinderService service;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('storium_file_finder_test_');
    database = AppDatabase.openInMemory();
    final settingsService = DefaultSettingsService(
      SqliteSettingsRepository(database),
    );
    safeTrashService = DefaultSafeTrashService(
      trashIndexRepository: SqliteTrashIndexRepository(database),
      actionLogRepository: SqliteActionLogRepository(database),
      settingsService: settingsService,
      holdingDirectoryPath: '${tempDir.path}/holding',
    );
    service = LocalFileFinderService(
      safeTrashService: safeTrashService,
      settingsService: settingsService,
    );
  });

  tearDown(() {
    database.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('scans files, detects used installers/archives, and skips holding dir',
      () async {
    final docsDir = Directory('${tempDir.path}/Documents')..createSync();
    final downloadsDir = Directory('${tempDir.path}/Downloads')..createSync();
    final holdingDir = Directory('${tempDir.path}/holding')..createSync();

    // Text file, image file, binary file.
    File('${docsDir.path}/notes.txt').writeAsStringSync('hello world');
    File('${docsDir.path}/photo.png')
        .writeAsBytesSync(<int>[137, 80, 78, 71, 13, 10, 26, 10]);
    File('${docsDir.path}/data.bin').writeAsBytesSync(<int>[1, 2, 3, 4]);

    // Archive with extracted sibling directory -> used archive.
    File('${docsDir.path}/bundle.zip').writeAsBytesSync(<int>[80, 75, 3, 4]);
    Directory('${docsDir.path}/bundle').createSync();

    // Fresh archive with no extracted sibling -> not used.
    File('${docsDir.path}/fresh.zip').writeAsBytesSync(<int>[80, 75, 3, 4]);

    // Old installer in Downloads -> used installer.
    final oldInstaller = File('${downloadsDir.path}/app.deb')
      ..writeAsBytesSync(<int>[1, 2, 3]);
    oldInstaller.setLastModifiedSync(
      DateTime.now().toUtc().subtract(const Duration(days: 30)),
    );

    // File inside holding directory should be ignored.
    File('${holdingDir.path}/staged.txt').writeAsStringSync('ignored');

    final result = await service.scanFiles(rootPath: tempDir.path);
    final byName = {for (final f in result.files) f.name: f};

    expect(byName.containsKey('staged.txt'), isFalse);
    expect(byName['notes.txt']?.previewKind, FilePreviewKind.text);
    expect(byName['photo.png']?.previewKind, FilePreviewKind.image);
    expect(byName['data.bin']?.previewKind, FilePreviewKind.none);
    expect(byName['bundle.zip']?.isUsedInstallerOrArchive, isTrue);
    expect(byName['fresh.zip']?.isUsedInstallerOrArchive, isFalse);
    expect(byName['app.deb']?.isInstaller, isTrue);
    expect(byName['app.deb']?.isUsedInstallerOrArchive, isTrue);

    final textPreview = await service.loadPreview(byName['notes.txt']!);
    expect(textPreview.kind, FilePreviewKind.text);
    expect(textPreview.textSnippet, 'hello world');

    final imagePreview = await service.loadPreview(byName['photo.png']!);
    expect(imagePreview.kind, FilePreviewKind.image);
    expect(imagePreview.imageBytes, isNotEmpty);

    final binaryPreview = await service.loadPreview(byName['data.bin']!);
    expect(binaryPreview.kind, FilePreviewKind.none);
  });

  test('moveToSafeTrash and undoSafeTrash are recoverable and logged',
      () async {
    final file = File('${tempDir.path}/large.bin')
      ..writeAsBytesSync(List<int>.filled(1024, 7));

    final scan = await service.scanFiles(rootPath: tempDir.path);
    expect(scan.files.length, 1);

    final moveResult = await service.moveToSafeTrash(scan.files);
    expect(moveResult.cleanedItemCount, 1);
    expect(moveResult.recoveredBytes, 1024);
    expect(file.existsSync(), isFalse);

    final undoResult = await service.undoSafeTrash(moveResult);
    expect(undoResult.restoredCount, 1);
    expect(undoResult.restoredBytes, 1024);
    expect(file.existsSync(), isTrue);
  });
}
