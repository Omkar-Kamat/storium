import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

void main() {
  group('AppDataPathResolver & AppDatabase', () {
    test('resolves XDG_DATA_HOME when set', () {
      const resolver = AppDataPathResolver(
        environment: <String, String>{
          'XDG_DATA_HOME': '/tmp/custom-xdg',
          'HOME': '/home/tester',
        },
      );

      final dir = resolver.resolveAppDataDirectory();
      expect(dir.path, '/tmp/custom-xdg/storium');
      expect(
        resolver.resolveDatabasePath(ensureDirectoryExists: false),
        '/tmp/custom-xdg/storium/storium.db',
      );
      expect(
        resolver.resolveLegacyAppDataDirectory().path,
        '/tmp/custom-xdg/storage_keeper',
      );
      expect(
        resolver.resolveLegacyDatabasePath(),
        '/tmp/custom-xdg/storage_keeper/storage_keeper.db',
      );
    });

    test('falls back to HOME/.local/share when XDG_DATA_HOME is empty', () {
      const resolver = AppDataPathResolver(
        environment: <String, String>{
          'XDG_DATA_HOME': '   ',
          'HOME': '/home/tester',
        },
      );

      final dir = resolver.resolveAppDataDirectory();
      expect(dir.path, '/home/tester/.local/share/storium');
    });

    test('creates database file in resolved app data directory', () {
      final tempDir = Directory.systemTemp.createTempSync('storium_db_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final resolver = AppDataPathResolver(
        environment: <String, String>{'XDG_DATA_HOME': tempDir.path},
      );
      final db = AppDatabase.open(pathResolver: resolver);
      addTearDown(db.close);

      expect(db.schemaVersion, AppDatabaseSchema.currentVersion);
      expect(
        File('${tempDir.path}/storium/storium.db').existsSync(),
        isTrue,
      );
    });

    test('initializes all 5 tables in in-memory database', () {
      final db = AppDatabase.openInMemory();
      addTearDown(db.close);

      final rows = db.raw.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name",
      );
      final tableNames = rows.map((row) => row['name'] as String).toSet();

      expect(
        tableNames,
        containsAll(<String>[
          AppDatabaseSchema.actionLogTable,
          AppDatabaseSchema.trashIndexTable,
          AppDatabaseSchema.rulesTable,
          AppDatabaseSchema.settingsTable,
          AppDatabaseSchema.scanCacheTable,
        ]),
      );
    });
  });

  group('SqliteActionLogRepository', () {
    late AppDatabase db;
    late ActionLogRepository repository;

    setUp(() {
      db = AppDatabase.openInMemory();
      repository = SqliteActionLogRepository(db);
    });

    tearDown(() => db.close());

    test('inserts, queries, and marks entries undone', () async {
      final t1 = DateTime.utc(2026, 12, 19, 10);
      final t2 = DateTime.utc(2026, 12, 19, 11);

      final first = await repository.insert(
        ActionLogEntry(
          actionType: 'trash',
          targetPath: '/home/user/Downloads/old.iso',
          destinationPath: '/home/user/.local/share/storage_keeper/trash/1',
          undoData: '{"op":"restore","from":"/trash/1","to":"/old.iso"}',
          createdAt: t1,
        ),
      );
      final second = await repository.insert(
        ActionLogEntry(
          actionType: 'move',
          targetPath: '/home/user/Pictures/a.jpg',
          destinationPath: '/home/user/Pictures/2026/a.jpg',
          undoData: '{"op":"move_back"}',
          status: ActionLogStatus.pending,
          createdAt: t2,
        ),
      );

      expect(first.id, isNotNull);
      expect(second.id, isNotNull);

      final fetched = await repository.getById(first.id!);
      expect(fetched, isNotNull);
      expect(fetched!.actionType, 'trash');
      expect(fetched.status, ActionLogStatus.applied);

      final recentAll = await repository.getRecent();
      expect(recentAll.map((e) => e.id), <int>[second.id!, first.id!]);

      final pendingOnly = await repository.getRecent(
        status: ActionLogStatus.pending,
      );
      expect(pendingOnly.map((e) => e.id), <int>[second.id!]);

      final byPath = await repository.getByTargetPath(
        '/home/user/Downloads/old.iso',
      );
      expect(byPath, hasLength(1));

      final undoneTime = DateTime.utc(2026, 12, 19, 12);
      await repository.markUndone(first.id!, undoneAt: undoneTime);

      final afterUndo = await repository.getById(first.id!);
      expect(afterUndo!.status, ActionLogStatus.undone);
      expect(afterUndo.undoneAt, undoneTime);
    });
  });

  group('SqliteTrashIndexRepository', () {
    late AppDatabase db;
    late ActionLogRepository actionLogRepository;
    late TrashIndexRepository trashRepository;

    setUp(() {
      db = AppDatabase.openInMemory();
      actionLogRepository = SqliteActionLogRepository(db);
      trashRepository = SqliteTrashIndexRepository(db);
    });

    tearDown(() => db.close());

    test('tracks active, expired, restored, and purged items', () async {
      final logEntry = await actionLogRepository.insert(
        ActionLogEntry(
          actionType: 'trash',
          targetPath: '/home/user/docs/note.txt',
          destinationPath: '/trash/note.txt',
          undoData: '{}',
          createdAt: DateTime.utc(2026, 12),
        ),
      );

      final expiredItem = await trashRepository.insert(
        TrashIndexEntry(
          originalPath: '/home/user/docs/note.txt',
          holdingPath: '/trash/note.txt',
          sizeBytes: 1024,
          deletedAt: DateTime.utc(2026, 12),
          expiresAt: DateTime.utc(2026, 12, 10),
          actionLogId: logEntry.id,
        ),
      );
      final activeItem = await trashRepository.insert(
        TrashIndexEntry(
          originalPath: '/home/user/docs/keep.txt',
          holdingPath: '/trash/keep.txt',
          sizeBytes: 2048,
          deletedAt: DateTime.utc(2026, 12, 18),
          expiresAt: DateTime.utc(2027, 1, 17),
        ),
      );

      final byHolding = await trashRepository.getByHoldingPath('/trash/note.txt');
      expect(byHolding?.id, expiredItem.id);
      expect(byHolding?.actionLogId, logEntry.id);

      final active = await trashRepository.getActive();
      expect(active.map((e) => e.id), <int>[activeItem.id!, expiredItem.id!]);

      final expired = await trashRepository.getExpired(
        DateTime.utc(2026, 12, 19),
      );
      expect(expired.map((e) => e.id), <int>[expiredItem.id!]);

      await trashRepository.markRestored(
        expiredItem.id!,
        restoredAt: DateTime.utc(2026, 12, 19, 8),
      );
      final activeAfterRestore = await trashRepository.getActive();
      expect(activeAfterRestore.map((e) => e.id), <int>[activeItem.id!]);
      expect(
        await trashRepository.getExpired(DateTime.utc(2026, 12, 19)),
        isEmpty,
      );

      await trashRepository.deleteById(activeItem.id!);
      expect(await trashRepository.getById(activeItem.id!), isNull);
    });
  });

  group('SqliteRulesRepository', () {
    late AppDatabase db;
    late RulesRepository repository;

    setUp(() {
      db = AppDatabase.openInMemory();
      repository = SqliteRulesRepository(db);
    });

    tearDown(() => db.close());

    test('supports CRUD, priority ordering, and enable/disable', () async {
      final now = DateTime.utc(2026, 12, 19);

      final lowPriority = await repository.insert(
        RuleEntry(
          name: 'Archive ISOs',
          ruleType: 'extension',
          pattern: '*.iso',
          action: 'move',
          destination: '/home/user/Archives',
          priority: 20,
          createdAt: now,
          updatedAt: now,
        ),
      );
      final highPriority = await repository.insert(
        RuleEntry(
          name: 'Stage old logs',
          ruleType: 'age',
          pattern: '>90d',
          action: 'stage',
          priority: 5,
          createdAt: now,
          updatedAt: now,
        ),
      );

      final all = await repository.getAll();
      expect(all.map((r) => r.id), <int>[highPriority.id!, lowPriority.id!]);

      await repository.setEnabled(highPriority.id!, isEnabled: false);
      final enabledOnly = await repository.getAll(onlyEnabled: true);
      expect(enabledOnly.map((r) => r.id), <int>[lowPriority.id!]);

      await repository.update(
        lowPriority.copyWith(
          name: 'Move Disk Images',
          priority: 1,
          updatedAt: DateTime.utc(2026, 12, 19, 15),
        ),
      );
      final updated = await repository.getById(lowPriority.id!);
      expect(updated!.name, 'Move Disk Images');
      expect(updated.priority, 1);

      await repository.deleteById(highPriority.id!);
      expect(await repository.getById(highPriority.id!), isNull);
    });
  });

  group('SqliteSettingsRepository & DefaultSettingsService', () {
    late AppDatabase db;
    late SettingsRepository repository;
    late SettingsService settingsService;

    setUp(() {
      db = AppDatabase.openInMemory();
      repository = SqliteSettingsRepository(db);
      settingsService = DefaultSettingsService(repository);
    });

    tearDown(() => db.close());

    test('stores and retrieves typed values', () async {
      final timestamp = DateTime.utc(2026, 12, 19, 14, 30);

      await settingsService.setBool('auto_scan_enabled', value: true);
      await settingsService.setInt('trash_retention_days', 30);
      await settingsService.setDouble('min_duplicate_mb', 1.5);
      await settingsService.setString('theme_mode', 'system');
      await settingsService.setDateTime('last_scan_at', timestamp);

      expect(await settingsService.getBool('auto_scan_enabled'), isTrue);
      expect(await settingsService.getInt('trash_retention_days'), 30);
      expect(await settingsService.getDouble('min_duplicate_mb'), 1.5);
      expect(await settingsService.getString('theme_mode'), 'system');
      expect(await settingsService.getDateTime('last_scan_at'), timestamp);
      expect(await settingsService.containsKey('theme_mode'), isTrue);

      await settingsService.setInt('trash_retention_days', 14);
      expect(await settingsService.getInt('trash_retention_days'), 14);

      expect(
        () => settingsService.getBool('trash_retention_days'),
        throwsStateError,
      );

      await settingsService.remove('theme_mode');
      expect(await settingsService.containsKey('theme_mode'), isFalse);
      expect(await settingsService.getString('theme_mode'), isNull);
    });
  });

  group('SqliteScanCacheRepository', () {
    late AppDatabase db;
    late ScanCacheRepository repository;

    setUp(() {
      db = AppDatabase.openInMemory();
      repository = SqliteScanCacheRepository(db);
    });

    tearDown(() => db.close());

    test('upserts batches, queries by category/hash, and clears', () async {
      final modified = DateTime.utc(2026, 12, 10);
      final scanned = DateTime.utc(2026, 12, 19);

      await repository.upsertBatch(<ScanCacheEntry>[
        ScanCacheEntry(
          path: '/home/user/Pictures/a.png',
          sizeBytes: 500,
          modifiedAt: modified,
          category: 'photo',
          sha256: 'abc123',
          scannedAt: scanned,
        ),
        ScanCacheEntry(
          path: '/home/user/Pictures/b.png',
          sizeBytes: 500,
          modifiedAt: modified,
          category: 'photo',
          sha256: 'abc123',
          scannedAt: scanned,
        ),
        ScanCacheEntry(
          path: '/home/user/Videos/clip.mp4',
          sizeBytes: 50000,
          modifiedAt: modified,
          category: 'video',
          scannedAt: scanned,
        ),
      ]);

      final photos = await repository.getByCategory('photo');
      expect(photos, hasLength(2));

      final dupes = await repository.getBySha256('abc123');
      expect(
        dupes.map((e) => e.path),
        <String>[
          '/home/user/Pictures/a.png',
          '/home/user/Pictures/b.png',
        ],
      );

      await repository.upsert(
        ScanCacheEntry(
          path: '/home/user/Videos/clip.mp4',
          sizeBytes: 51200,
          modifiedAt: modified,
          category: 'video',
          sha256: 'def456',
          scannedAt: scanned,
        ),
      );
      final updatedVideo = await repository.getByPath(
        '/home/user/Videos/clip.mp4',
      );
      expect(updatedVideo!.sizeBytes, 51200);
      expect(updatedVideo.sha256, 'def456');

      await repository.deleteByPath('/home/user/Pictures/a.png');
      expect(
        await repository.getByPath('/home/user/Pictures/a.png'),
        isNull,
      );

      await repository.clearAll();
      expect(await repository.getByCategory('photo'), isEmpty);
      expect(await repository.getByCategory('video'), isEmpty);
    });
  });
}
