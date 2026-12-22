import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/favourite_folders_repository.dart';
import 'package:storage_keeper/core/database/repositories/inbox_items_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/reviewed_markers_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/file_inbox/data/local_file_inbox_service.dart';
import 'package:storage_keeper/features/file_inbox/data/local_inbox_swipe_review_service.dart';
import 'package:storage_keeper/features/file_inbox/domain/inbox_swipe_review_models.dart';
import 'package:storage_keeper/features/media_review/data/media_thumbnail_generator.dart';

void main() {
  late Directory tempDir;
  late Directory downloadsDir;
  late Directory archiveParentDir;
  late AppDatabase db;
  late LocalFileInboxService inboxService;
  late LocalInboxSwipeReviewService swipeService;
  late SqliteInboxItemsRepository inboxRepo;
  late DefaultSafeTrashService safeTrash;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('inbox_swipe_test_');
    downloadsDir = Directory('${tempDir.path}/Downloads')..createSync();
    archiveParentDir = Directory('${tempDir.path}/Filed')..createSync();

    db = AppDatabase.openInMemory();
    inboxRepo = SqliteInboxItemsRepository(db);
    final markersRepo = SqliteReviewedMarkersRepository(db);
    final protectedRepo = SqliteProtectedLocationsRepository(db);
    final favRepo = SqliteFavouriteFoldersRepository(db);
    final actionLogRepo = SqliteActionLogRepository(db);
    final settingsService = DefaultSettingsService(
      SqliteSettingsRepository(db),
    );
    safeTrash = DefaultSafeTrashService(
      trashIndexRepository: SqliteTrashIndexRepository(db),
      actionLogRepository: actionLogRepo,
      settingsService: settingsService,
      holdingDirectoryPath: '${tempDir.path}/holding',
    );
    final thumbGen = MediaThumbnailGenerator(
      cacheRootPath: '${tempDir.path}/cache',
    );

    inboxService = LocalFileInboxService(
      inboxItemsRepository: inboxRepo,
      reviewedMarkersRepository: markersRepo,
      settingsService: settingsService,
      safeTrashService: safeTrash,
      protectedLocationsRepository: protectedRepo,
      thumbnailGenerator: thumbGen,
      defaultHomeDirectory: tempDir.path,
    );
    await inboxService.setWatchedFolders(<String>[downloadsDir.path]);

    swipeService = LocalInboxSwipeReviewService(
      fileInboxService: inboxService,
      favouriteFoldersRepository: favRepo,
      inboxItemsRepository: inboxRepo,
      reviewedMarkersRepository: markersRepo,
      safeFileMover: SafeFileMover(actionLogRepository: actionLogRepo),
      settingsService: settingsService,
    );
  });

  tearDown(() {
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('creates, lists, and removes favourite folders without deleting disk dir', () async {
    final created = await swipeService.createAndAddFavouriteFolder(
      parentPath: archiveParentDir.path,
      folderName: 'Receipts',
    );
    expect(Directory(created.path).existsSync(), isTrue);
    expect(created.label, 'Receipts');

    final listed = await swipeService.getFavouriteFolders();
    expect(listed.map((e) => e.path), <String>[created.path]);

    await swipeService.removeFavouriteFolder(created.path);
    expect(await swipeService.getFavouriteFolders(), isEmpty);
    expect(Directory(created.path).existsSync(), isTrue);
  });

  test('files items into favourite folder and undoes move cleanly', () async {
    final noteFile = File('${downloadsDir.path}/invoice.txt')
      ..writeAsStringSync('Invoice #123');
    final snapshot = await inboxService.scanInbox();
    final item = snapshot.items.single;

    final target = await swipeService.createAndAddFavouriteFolder(
      parentPath: archiveParentDir.path,
      folderName: 'Finance',
    );

    final moveResult = await swipeService.fileItemsToFolder(
      <dynamic>[item].cast(),
      target: target,
    );
    expect(moveResult.failures, isEmpty);
    expect(moveResult.moved, hasLength(1));
    expect(noteFile.existsSync(), isFalse);
    expect(File('${target.path}/invoice.txt').existsSync(), isTrue);

    final afterFile = await inboxService.scanInbox();
    expect(afterFile.items, isEmpty);

    await swipeService.undoFiledMoves(moveResult.moved);
    expect(noteFile.existsSync(), isTrue);
    expect(File('${target.path}/invoice.txt').existsSync(), isFalse);

    final afterUndo = await inboxService.scanInbox();
    expect(afterUndo.items.map((e) => e.path), <String>[noteFile.path]);
  });

  test('moves confirmed Review Tray items to Recovery and persists session state', () async {
    final a = File('${downloadsDir.path}/a.txt')..writeAsStringSync('alpha');
    final b = File('${downloadsDir.path}/b.txt')..writeAsStringSync('beta');
    final snapshot = await inboxService.scanInbox();
    expect(snapshot.items, hasLength(2));

    final session = InboxSwipeSessionState(
      queuePaths: <String>[a.path, b.path],
      currentIndex: 1,
      reviewTrayPaths: <String>[a.path],
      laterPaths: const <String>[],
      keptCount: 0,
      filedCount: 0,
      trashedCount: 0,
      savedBytes: 0,
      viewMode: InboxReviewMode.grid,
      updatedAt: DateTime.now().toUtc(),
    );
    await swipeService.saveSessionState(session);

    final loaded = await swipeService.loadSessionState();
    expect(loaded, isNotNull);
    expect(loaded!.currentIndex, 1);
    expect(loaded.reviewTrayPaths, <String>[a.path]);
    expect(loaded.viewMode, InboxReviewMode.grid);

    final itemA = snapshot.items.firstWhere((e) => e.path == a.path);
    final tokens = await swipeService.moveTrayToRecovery(<dynamic>[itemA].cast());
    expect(tokens, hasLength(1));
    expect(a.existsSync(), isFalse);

    final activeTrash = await safeTrash.listActive();
    expect(activeTrash, hasLength(1));
    expect(activeTrash.single.originalPath, a.path);

    await swipeService.clearSessionState();
    expect(await swipeService.loadSessionState(), isNull);
  });

  test('loads full-size text and photo previews', () async {
    final doc = File('${downloadsDir.path}/notes.md')
      ..writeAsStringSync('# Hello Storium');
    final png = File('${downloadsDir.path}/pic.png')
      ..writeAsBytesSync(<int>[137, 80, 78, 71, 13, 10, 26, 10]);

    final snapshot = await inboxService.scanInbox();
    final docItem = snapshot.items.firstWhere((e) => e.path == doc.path);
    final pngItem = snapshot.items.firstWhere((e) => e.path == png.path);

    final docPreview = await swipeService.loadFullPreview(docItem);
    expect(docPreview.textPreview, '# Hello Storium');
    expect(docPreview.isTruncated, isFalse);

    final pngPreview = await swipeService.loadFullPreview(pngItem);
    expect(pngPreview.imageBytes, isNotNull);
    expect(pngPreview.imageBytes, hasLength(8));
  });
}
