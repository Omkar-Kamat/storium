import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/protected_location_entry.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/fast_navigation/data/installed_apps_catalog.dart';
import 'package:storage_keeper/features/fast_navigation/data/local_fast_navigation_service.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_models.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fuzzy_matcher.dart';
import 'package:storage_keeper/features/fast_navigation/domain/natural_language_search_parser.dart';

void main() {
  group('NaturalLanguageSearchParser (SRC-05, SRC-06)', () {
    final fixedNow = DateTime(2026, 12, 29, 12);
    final parser = NaturalLanguageSearchParser(
      homeDirectoryPath: '/home/tester',
      clock: () => fixedNow,
    );

    test('parses "videos larger than 1 GB" deterministically', () {
      final parsed = parser.parse('videos larger than 1 GB');

      expect(parsed.filters.fileCategory, 'video');
      expect(parsed.filters.minSizeBytes, 1000000000);
      expect(parsed.remainingText, isEmpty);
      expect(parsed.hasUnsupportedParts, isFalse);
      expect(
        parsed.chips.map((c) => c.label),
        containsAll(<String>['Type: Video', 'Size: > 1.0 GB']),
      );
    });

    test('approximates "PDFs downloaded last month" with explicit note', () {
      final parsed = parser.parse('PDFs downloaded last month');

      expect(parsed.filters.fileCategory, 'document');
      expect(parsed.filters.extensionFilter, '.pdf');
      expect(parsed.filters.locationPrefix, '/home/tester/Downloads');
      expect(parsed.filters.minModifiedAtMs,
          DateTime(2026, 11).millisecondsSinceEpoch);
      expect(parsed.filters.maxModifiedAtMs,
          DateTime(2026, 12).millisecondsSinceEpoch - 1);
      expect(parsed.filters.approximationNotes, isNotEmpty);
      expect(
        parsed.chips.any((c) => c.isApproximated && c.field == SearchFilterField.location),
        isTrue,
      );
    });

    test('parses offline drives and drive name filters', () {
      final parsedOffline = parser.parse('videos on offline drives');
      expect(parsedOffline.filters.fileCategory, 'video');
      expect(parsedOffline.filters.onlineOnly, isFalse);

      final parsedDrive = parser.parse(
        'photos on BackupUSB',
        availableDrives: const <SearchDriveOption>[
          SearchDriveOption(
            volumeId: 7,
            label: 'BackupUSB',
            mountPath: '/media/tester/BackupUSB',
            isOnline: false,
          ),
        ],
      );
      expect(parsedDrive.filters.fileCategory, 'image');
      expect(parsedDrive.filters.volumeId, 7);
      expect(parsedDrive.filters.driveLabel, 'BackupUSB');
    });

    test('flags unsupported natural-language qualifiers without guessing', () {
      final parsed = parser.parse('documents about tax return sent by Alice');

      expect(parsed.hasUnsupportedParts, isTrue);
      expect(parsed.unsupportedReason, isNotNull);
    });
  });

  group('FuzzyMatcher (SRC-02, SRC-03)', () {
    test('ranks exact > prefix > substring > subsequence > typo', () {
      final exact = FuzzyMatcher.score(query: 'report', candidate: 'report');
      final prefix =
          FuzzyMatcher.score(query: 'report', candidate: 'report_2026.pdf');
      final substring =
          FuzzyMatcher.score(query: 'report', candidate: 'annual_report.pdf');
      final subseq =
          FuzzyMatcher.score(query: 'smrt clnp', candidate: 'Smart Cleanup');
      final typo =
          FuzzyMatcher.score(query: 'screnshot', candidate: 'Screenshot_2026.png');
      final unrelated =
          FuzzyMatcher.score(query: 'screnshot', candidate: 'budget.xlsx');

      expect(exact, greaterThan(prefix));
      expect(prefix, greaterThan(substring));
      expect(substring, greaterThan(subseq));
      expect(subseq, greaterThan(0));
      expect(typo, greaterThan(0));
      expect(unrelated, 0);
    });
  });

  group('LinuxInstalledAppsCatalog (SRC-01)', () {
    test('parses visible .desktop entries and ignores NoDisplay/Hidden', () async {
      final tempDir = Directory.systemTemp.createTempSync('storium_apps_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      File('${tempDir.path}/org.gnome.TextEditor.desktop').writeAsStringSync('''
[Desktop Entry]
Type=Application
Name=Text Editor
Comment=Edit text files
Exec=gnome-text-editor %U
Categories=Utility;TextEditor;
''');
      File('${tempDir.path}/hidden.desktop').writeAsStringSync('''
[Desktop Entry]
Type=Application
Name=Hidden Helper
NoDisplay=true
''');

      final catalog = LinuxInstalledAppsCatalog(
        applicationDirs: <String>[tempDir.path],
        homeDirectoryPath: tempDir.path,
      );
      final apps = await catalog.listInstalledApps();

      expect(apps, hasLength(1));
      expect(apps.first.name, 'Text Editor');
      expect(apps.first.desktopId, 'org.gnome.TextEditor.desktop');
      expect(apps.first.comment, 'Edit text files');
    });
  });

  group('LocalFastNavigationService + UnifiedIndex FTS5 (IDX-08, SRC-01..SRC-09)',
      () {
    late AppDatabase db;
    late SqliteUnifiedIndexRepository indexRepo;
    late SqliteIndexVolumeRepository volumeRepo;
    late SqliteProtectedLocationsRepository protectedRepo;
    late DefaultSettingsService settingsService;
    late int onlineVolId;
    late int offlineVolId;

    setUp(() async {
      db = AppDatabase.openInMemory();
      indexRepo = SqliteUnifiedIndexRepository(db);
      volumeRepo = SqliteIndexVolumeRepository(db);
      protectedRepo = SqliteProtectedLocationsRepository(db);
      settingsService = DefaultSettingsService(SqliteSettingsRepository(db));

      final nowMs = DateTime(2026, 12, 29, 10).millisecondsSinceEpoch;
      final onlineVol = await volumeRepo.upsertVolume(
        IndexVolume(
          volumeKey: 'local-root',
          mountPath: '/home/tester',
          label: 'Home Drive',
          lastSeenAt: nowMs,
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      );
      final offlineVol = await volumeRepo.upsertVolume(
        IndexVolume(
          volumeKey: 'usb-backup',
          mountPath: '/media/tester/BackupUSB',
          label: 'Backup USB',
          isRemovable: true,
          isOnline: false,
          lastSeenAt: nowMs - 86400000,
          createdAt: nowMs - 86400000,
          updatedAt: nowMs - 86400000,
        ),
      );
      onlineVolId = onlineVol.id!;
      offlineVolId = offlineVol.id!;

      await indexRepo.upsertBatch(<IndexEntry>[
        IndexEntry(
          volumeId: onlineVolId,
          path: '/home/tester/Videos/vacation_4k.mp4',
          name: 'vacation_4k.mp4',
          entryKind: IndexEntryKind.file,
          category: 'video',
          logicalSizeBytes: 2500000000,
          modifiedAt: nowMs - 3600000,
          indexedAt: nowMs,
        ),
        IndexEntry(
          volumeId: onlineVolId,
          path: '/home/tester/Videos/clip_small.mp4',
          name: 'clip_small.mp4',
          entryKind: IndexEntryKind.file,
          category: 'video',
          logicalSizeBytes: 5000000,
          modifiedAt: nowMs - 3600000,
          indexedAt: nowMs,
        ),
        IndexEntry(
          volumeId: onlineVolId,
          path: '/home/tester/Pictures/Screenshot_2026.png',
          name: 'Screenshot_2026.png',
          entryKind: IndexEntryKind.file,
          category: 'image',
          logicalSizeBytes: 420000,
          modifiedAt: nowMs - 7200000,
          indexedAt: nowMs,
        ),
        IndexEntry(
          volumeId: offlineVolId,
          path: '/media/tester/BackupUSB/archive_video.mkv',
          name: 'archive_video.mkv',
          entryKind: IndexEntryKind.file,
          category: 'video',
          logicalSizeBytes: 4200000000,
          modifiedAt: nowMs - 86400000 * 10,
          freshnessState: IndexFreshnessState.offline,
          indexedAt: nowMs,
        ),
        IndexEntry(
          volumeId: onlineVolId,
          path: '/home/tester/.ssh/id_ed25519',
          name: 'id_ed25519',
          entryKind: IndexEntryKind.file,
          logicalSizeBytes: 512,
          modifiedAt: nowMs,
          indexedAt: nowMs,
        ),
        IndexEntry(
          volumeId: onlineVolId,
          path: '/home/tester/SecretVault/private_video.mp4',
          name: 'private_video.mp4',
          entryKind: IndexEntryKind.file,
          category: 'video',
          logicalSizeBytes: 3000000000,
          modifiedAt: nowMs,
          indexedAt: nowMs,
        ),
        IndexEntry(
          volumeId: onlineVolId,
          path: '/home/tester/ExcludedMedia/ignored_clip.mp4',
          name: 'ignored_clip.mp4',
          entryKind: IndexEntryKind.file,
          category: 'video',
          logicalSizeBytes: 1800000000,
          modifiedAt: nowMs,
          indexedAt: nowMs,
        ),
      ]);

      await protectedRepo.upsert(
        ProtectedLocationEntry(
          path: '/home/tester/SecretVault',
          label: 'SecretVault',
          reason: 'User protected',
          createdAt: DateTime.fromMillisecondsSinceEpoch(nowMs),
        ),
      );
      await settingsService.setString(
        'media_excluded_folders',
        jsonEncode(<String>['/home/tester/ExcludedMedia']),
      );
    });

    tearDown(() {
      db.close();
    });

    test('searches files, projects, apps, and actions via FTS5 and respects exclusions',
        () async {
      final service = LocalFastNavigationService(
        unifiedIndexRepository: indexRepo,
        indexVolumeRepository: volumeRepo,
        protectedLocationsRepository: protectedRepo,
        settingsService: settingsService,
        homeDirectoryPath: '/home/tester',
        projectsLoader: () async => <GitRepoInfo>[
          GitRepoInfo(
            name: 'storium',
            path: '/home/tester/dev/storium',
            projectType: ProjectType.flutterDart,
            currentBranch: 'v3/develop',
            remoteName: 'origin',
            remoteUrl: null,
            lastCommitDate: DateTime(2026, 12, 29),
            uncommittedCount: 0,
            unpushedCommits: 0,
            commitsBehind: 0,
            sizeBytes: 10485760,
            regenerableBytes: 2097152,
            regenerableDirs: const <String>['build'],
          ),
        ],
        installedAppsCatalog: const _FakeAppsCatalog(<InstalledAppEntry>[
          InstalledAppEntry(
            desktopId: 'org.videolan.VLC.desktop',
            name: 'VLC media player',
            comment: 'Play videos and music',
          ),
        ]),
      );

      // Natural language query: videos larger than 1 GB (SRC-05) + offline badge (SRC-08) + exclusions (SRC-09)
      final videoResults = await service.search('videos larger than 1 GB');
      final paths = videoResults.items.map((i) => i.path).toList();
      expect(paths, contains('/home/tester/Videos/vacation_4k.mp4'));
      expect(paths, contains('/media/tester/BackupUSB/archive_video.mkv'));
      expect(paths, isNot(contains('/home/tester/Videos/clip_small.mp4')));
      // Protected & excluded folders must not appear (SRC-09).
      expect(paths, isNot(contains('/home/tester/SecretVault/private_video.mp4')));
      expect(paths, isNot(contains('/home/tester/ExcludedMedia/ignored_clip.mp4')));

      final offlineItem = videoResults.items.firstWhere(
        (i) => i.path == '/media/tester/BackupUSB/archive_video.mkv',
      );
      expect(offlineItem.isOfflineDrive, isTrue);
      expect(offlineItem.driveLabel, 'Backup USB');

      // Protected hidden config file must not appear even when searched directly.
      final sshResults = await service.search('id_ed25519');
      expect(
        sshResults.items.where((i) => i.path == '/home/tester/.ssh/id_ed25519'),
        isEmpty,
      );

      // Typo-tolerant fuzzy match on indexed file (SRC-03).
      final fuzzyResults = await service.search('screnshot');
      expect(
        fuzzyResults.items.map((i) => i.title),
        contains('Screenshot_2026.png'),
      );

      // Projects and Apps (SRC-01).
      final projectResults = await service.search('storium');
      expect(
        projectResults.items.any(
          (i) => i.category == FastNavigationCategory.project && i.title == 'storium',
        ),
        isTrue,
      );

      final appResults = await service.search('VLC');
      expect(
        appResults.items.any(
          (i) =>
              i.category == FastNavigationCategory.app &&
              i.title == 'VLC media player',
        ),
        isTrue,
      );
    });

    test('paginates indexed results without duplicates (SRC-07)', () async {
      final nowMs = DateTime(2026, 12, 29, 10).millisecondsSinceEpoch;
      await indexRepo.upsertBatch(
        List<IndexEntry>.generate(
          5,
          (i) => IndexEntry(
            volumeId: onlineVolId,
            path: '/home/tester/Docs/note_$i.txt',
            name: 'note_$i.txt',
            entryKind: IndexEntryKind.file,
            category: 'document',
            logicalSizeBytes: 1000 + i * 100,
            modifiedAt: nowMs,
            indexedAt: nowMs,
          ),
        ),
      );

      final service = LocalFastNavigationService(
        unifiedIndexRepository: indexRepo,
        indexVolumeRepository: volumeRepo,
        homeDirectoryPath: '/home/tester',
      );

      final page1 = await service.search(
        'note',
        categoryFilter: FastNavigationCategory.file,
        limit: 3,
      );
      expect(page1.items, hasLength(3));
      expect(page1.hasMore, isTrue);

      final page2 = await service.search(
        'note',
        categoryFilter: FastNavigationCategory.file,
        offset: page1.nextOffset,
        limit: 3,
      );
      expect(page2.items, hasLength(2));
      expect(page2.hasMore, isFalse);

      final allIds = <String>{
        ...page1.items.map((e) => e.id),
        ...page2.items.map((e) => e.id),
      };
      expect(allIds, hasLength(5));
    });
  });
}

class _FakeAppsCatalog implements InstalledAppsCatalog {
  const _FakeAppsCatalog(this._apps);

  final List<InstalledAppEntry> _apps;

  @override
  Future<List<InstalledAppEntry>> listInstalledApps() async => _apps;
}
