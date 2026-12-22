import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/protected_location_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/inbox_items_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/reviewed_markers_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/file_inbox/data/local_file_inbox_service.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_models.dart';
import 'package:storage_keeper/features/media_review/data/media_thumbnail_generator.dart';

void main() {
  late Directory tempDir;
  late Directory downloadsDir;
  late Directory photosDir;
  late Directory protectedSubDir;
  late AppDatabase db;
  late LocalFileInboxService service;
  late SqliteInboxItemsRepository inboxRepo;
  late SqliteReviewedMarkersRepository markersRepo;
  late SqliteProtectedLocationsRepository protectedRepo;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('file_inbox_test_');
    downloadsDir = Directory('${tempDir.path}/Downloads')..createSync();
    photosDir = Directory('${tempDir.path}/Camera')..createSync();
    protectedSubDir = Directory('${downloadsDir.path}/Secret')..createSync();

    db = AppDatabase.openInMemory();
    inboxRepo = SqliteInboxItemsRepository(db);
    markersRepo = SqliteReviewedMarkersRepository(db);
    protectedRepo = SqliteProtectedLocationsRepository(db);
    final settingsService = DefaultSettingsService(
      SqliteSettingsRepository(db),
    );
    final safeTrash = DefaultSafeTrashService(
      trashIndexRepository: SqliteTrashIndexRepository(db),
      actionLogRepository: SqliteActionLogRepository(db),
      settingsService: settingsService,
      holdingDirectoryPath: '${tempDir.path}/holding',
    );
    final thumbGen = MediaThumbnailGenerator(
      cacheRootPath: '${tempDir.path}/cache',
    );

    service = LocalFileInboxService(
      inboxItemsRepository: inboxRepo,
      reviewedMarkersRepository: markersRepo,
      settingsService: settingsService,
      safeTrashService: safeTrash,
      protectedLocationsRepository: protectedRepo,
      thumbnailGenerator: thumbGen,
      defaultHomeDirectory: tempDir.path,
    );

    await service.setWatchedFolders(<String>[
      downloadsDir.path,
      photosDir.path,
    ]);
  });

  tearDown(() {
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('discovers all 6 kinds across watched folders and skips protected/hidden',
      () async {
    File('${photosDir.path}/beach.jpg').writeAsBytesSync(const <int>[1, 2, 3]);
    File('${downloadsDir.path}/clip.mp4').writeAsBytesSync(const <int>[1, 2]);
    File('${downloadsDir.path}/voice.mp3').writeAsBytesSync(const <int>[1, 2]);
    File('${downloadsDir.path}/invoice.pdf').writeAsStringSync('pdf');
    File('${downloadsDir.path}/bundle.zip').writeAsBytesSync(const <int>[1]);
    File('${downloadsDir.path}/installer.bin').writeAsBytesSync(const <int>[1]);
    File('${downloadsDir.path}/.hidden_note.txt').writeAsStringSync('skip');
    File('${protectedSubDir.path}/private.txt').writeAsStringSync('skip');

    await protectedRepo.upsert(
      ProtectedLocationEntry(
        path: protectedSubDir.path,
        label: 'Secret',
        reason: 'User protected',
        createdAt: DateTime.now().toUtc(),
      ),
    );

    final snapshot = await service.scanInbox();
    final byName = <String, FileInboxItem>{
      for (final item in snapshot.items) item.name: item,
    };

    expect(byName.keys, unorderedEquals(<String>[
      'beach.jpg',
      'clip.mp4',
      'voice.mp3',
      'invoice.pdf',
      'bundle.zip',
      'installer.bin',
    ]));
    expect(byName['beach.jpg']!.kind, FileInboxKind.photo);
    expect(byName['beach.jpg']!.sourceFolderLabel, 'Camera');
    expect(byName['clip.mp4']!.kind, FileInboxKind.video);
    expect(byName['voice.mp3']!.kind, FileInboxKind.audio);
    expect(byName['invoice.pdf']!.kind, FileInboxKind.document);
    expect(byName['bundle.zip']!.kind, FileInboxKind.archive);
    expect(byName['installer.bin']!.kind, FileInboxKind.other);
  });

  test('keepInPlace hides file until it changes or user requests another review',
      () async {
    final note = File('${downloadsDir.path}/notes.txt')
      ..writeAsStringSync('v1');

    final firstScan = await service.scanInbox();
    expect(firstScan.items.map((e) => e.name), <String>['notes.txt']);

    final undoKeep = await service.keepInPlace(firstScan.items.first);

    // Rescanning while unchanged keeps it hidden.
    final secondScan = await service.scanInbox();
    expect(secondScan.items, isEmpty);
    expect(secondScan.keptCount, 1);

    // Modifying file size/content brings it back for review.
    note.writeAsStringSync('v2 updated content');
    final afterChange = await service.scanInbox();
    expect(afterChange.items.map((e) => e.name), <String>['notes.txt']);
    expect(afterChange.keptCount, 0);

    // Keep it again, then test Undo.
    final undoKeep2 = await service.keepInPlace(afterChange.items.first);
    expect((await service.loadInbox()).items, isEmpty);
    await service.undoAction(undoKeep2);
    expect((await service.loadInbox()).items.length, 1);

    // Keep it again, then requestAnotherReview brings it back.
    await service.keepInPlace(afterChange.items.first);
    expect((await service.scanInbox()).items, isEmpty);
    final resetCount = await service.requestAnotherReview();
    expect(resetCount, 1);
    final afterReset = await service.scanInbox();
    expect(afterReset.items.map((e) => e.name), <String>['notes.txt']);

    // Silence unused variable warning.
    expect(undoKeep.kind, FileInboxUndoKind.keep);
  });

  test('moveToRecovery stages file safely and undoAction restores it', () async {
    final doc = File('${downloadsDir.path}/old_receipt.pdf')
      ..writeAsStringSync('receipt data');

    final scan = await service.scanInbox();
    expect(scan.items.length, 1);

    final token = await service.moveToRecovery(scan.items.first);
    expect(doc.existsSync(), isFalse);
    expect((await service.loadInbox()).items, isEmpty);

    await service.undoAction(token);
    expect(doc.existsSync(), isTrue);
    expect((await service.loadInbox()).items.map((e) => e.name),
        <String>['old_receipt.pdf']);
  });
}
