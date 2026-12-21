import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/rules_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/automation/data/local_sorting_rule_service.dart';
import 'package:storage_keeper/features/automation/domain/sorting_rule_models.dart';
import 'package:storage_keeper/features/media_review/data/local_audio_organizer_service.dart';
import 'package:storage_keeper/features/media_review/data/local_document_organizer_service.dart';
import 'package:storage_keeper/features/media_review/data/local_downloads_inbox_service.dart';
import 'package:storage_keeper/features/media_review/domain/audio_organizer_models.dart';
import 'package:storage_keeper/features/media_review/domain/document_models.dart';
import 'package:storage_keeper/features/media_review/ui/audio_organizer_controller.dart';
import 'package:storage_keeper/features/media_review/ui/audio_organizer_view.dart';
import 'package:storage_keeper/features/media_review/ui/documents_organizer_controller.dart';
import 'package:storage_keeper/features/media_review/ui/documents_organizer_view.dart';
import 'package:storage_keeper/features/media_review/ui/downloads_inbox_controller.dart';
import 'package:storage_keeper/features/media_review/ui/downloads_inbox_view.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_media_player.dart';

class _FakeAudioPlayer extends SwipeMediaPlayer {
  bool _isMuted = false;
  bool _isPlaying = false;
  bool _isReady = false;
  String? openedPath;

  @override
  bool get isMuted => _isMuted;

  @override
  bool get isPlaying => _isPlaying;

  @override
  Duration get position => Duration.zero;

  @override
  Duration get duration => const Duration(seconds: 5);

  @override
  bool get isReady => _isReady;

  @override
  Future<void> open(String path, {required bool muted, bool loop = true}) async {
    openedPath = path;
    _isMuted = muted;
    _isReady = true;
    notifyListeners();
  }

  @override
  Future<void> play() async {
    _isPlaying = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    _isPlaying = false;
    notifyListeners();
  }

  @override
  Future<void> togglePlayPause() async {
    _isPlaying = !_isPlaying;
    notifyListeners();
  }

  @override
  Future<void> setMuted(bool muted) async {
    _isMuted = muted;
    notifyListeners();
  }

  @override
  Future<void> toggleMute() async {
    _isMuted = !_isMuted;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration position) async {}

  @override
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain}) =>
      const SizedBox.shrink();
}

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late DefaultSafeTrashService safeTrash;
  late LocalAudioOrganizerService audioService;
  late LocalDocumentOrganizerService docService;
  late LocalSortingRuleService ruleService;
  late LocalDownloadsInboxService inboxService;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('storium_phase3_end_');
    db = AppDatabase.openInMemory();
    final actionLogRepo = SqliteActionLogRepository(db);
    final rulesRepo = SqliteRulesRepository(db);
    final settingsRepo = SqliteSettingsRepository(db);
    final trashRepo = SqliteTrashIndexRepository(db);
    final settingsService = DefaultSettingsService(settingsRepo);
    safeTrash = DefaultSafeTrashService(
      trashIndexRepository: trashRepo,
      actionLogRepository: actionLogRepo,
      settingsService: settingsService,
      holdingDirectoryPath: '${tempDir.path}/holding',
    );
    audioService = LocalAudioOrganizerService(
      safeTrashService: safeTrash,
      actionLogRepository: actionLogRepo,
      ffprobeExecutable: '__nonexistent_ffprobe__',
    );
    docService = LocalDocumentOrganizerService(
      safeTrashService: safeTrash,
      actionLogRepository: actionLogRepo,
      pdftotextExecutable: '__nonexistent_pdftotext__',
    );
    ruleService = LocalSortingRuleService(
      rulesRepository: rulesRepo,
      actionLogRepository: actionLogRepo,
      safeTrashService: safeTrash,
    );
    inboxService = LocalDownloadsInboxService(
      safeTrashService: safeTrash,
      settingsService: settingsService,
      actionLogRepository: actionLogRepo,
      sortingRuleService: ruleService,
    );
  });

  tearDown(() {
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('AudioOrganizerService classifies podcasts/voice notes, flags duplicates, and uses Safe Trash', () async {
    final audioDir = Directory('${tempDir.path}/Audio')..createSync();
    final song = File('${audioDir.path}/song_a.wav')
      ..writeAsBytesSync(<int>[1, 2, 3, 4, 5, 6]);
    final dup = File('${audioDir.path}/song_a_copy.wav')
      ..writeAsBytesSync(<int>[1, 2, 3, 4, 5, 6]);
    final podcast = File('${audioDir.path}/podcast_ep1.mp3')
      ..writeAsBytesSync(<int>[9, 8, 7, 6]);
    final voice = File('${audioDir.path}/voice_memo_01.wav')
      ..writeAsBytesSync(<int>[5, 4, 3]);

    final result = await audioService.scanAudio(folders: <String>[audioDir.path]);
    expect(result.tracks.length, 4);
    expect(result.duplicateCount, 2);

    final byName = {for (final t in result.tracks) t.name: t};
    expect(byName['podcast_ep1.mp3']!.category, AudioCategory.podcast);
    expect(byName['voice_memo_01.wav']!.category, AudioCategory.voiceNote);
    expect(byName['song_a.wav']!.isDuplicate, isTrue);
    expect(byName['song_a_copy.wav']!.isDuplicate, isTrue);

    final trashed = await audioService.moveToTrash(
      <AudioTrackItem>[byName[dup.path.split('/').last]!],
    );
    expect(trashed.length, 1);
    expect(dup.existsSync(), isFalse);
    expect(song.existsSync(), isTrue);
    expect(podcast.existsSync(), isTrue);
    expect(voice.existsSync(), isTrue);

    await audioService.undoTrash(trashed);
    expect(dup.existsSync(), isTrue);
  });

  test('DocumentOrganizerService previews PDFs/text, sorts by type/age, and uses Safe Trash', () async {
    final docsDir = Directory('${tempDir.path}/Documents')..createSync();
    final txtFile = File('${docsDir.path}/notes.txt')
      ..writeAsStringSync('Hello Storium text preview!');
    File('${docsDir.path}/budget.csv')
        .writeAsStringSync('item,amount\nrent,1200\n');
    File('${docsDir.path}/report.pdf').writeAsStringSync(
        '%PDF-1.4\nBT /F1 12 Tf (Quarterly Report 2025) Tj ET\n%%EOF\n',
      );
    txtFile.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 500)));

    final scan = await docService.scanDocuments(folders: <String>[docsDir.path]);
    expect(scan.items.length, 3);

    final txtItem = scan.items.firstWhere((d) => d.name == 'notes.txt');
    final csvItem = scan.items.firstWhere((d) => d.name == 'budget.csv');
    final pdfItem = scan.items.firstWhere((d) => d.name == 'report.pdf');

    expect(txtItem.type, DocumentType.textAndNotes);
    expect(txtItem.ageBucket, DocumentAgeBucket.oneToTwoYears);
    expect(csvItem.type, DocumentType.spreadsheet);
    expect(pdfItem.type, DocumentType.pdf);

    final txtPreview = await docService.loadPreview(txtItem);
    expect(txtPreview.textContent, contains('Hello Storium text preview!'));

    final pdfPreview = await docService.loadPreview(pdfItem);
    expect(pdfPreview.isPdf, isTrue);
    expect(pdfPreview.textContent, contains('Quarterly Report 2025'));

    final trashed = await docService.moveToTrash(<DocumentItem>[txtItem]);
    expect(txtFile.existsSync(), isFalse);
    await docService.undoTrash(trashed);
    expect(txtFile.existsSync(), isTrue);
  });

  test('DownloadsInboxService matches rules and supports File, Delete (Safe Trash), and Undo', () async {
    final dlDir = Directory('${tempDir.path}/Downloads')..createSync();
    final financeDir = Directory('${tempDir.path}/Documents/Finance');
    final receipt = File('${dlDir.path}/receipt_april.pdf')
      ..writeAsStringSync('receipt');
    final junk = File('${dlDir.path}/temp_installer.tmp')
      ..writeAsStringSync('tmp');

    final now = DateTime.now().toUtc();
    await ruleService.saveRule(
      SortingRule(
        name: 'Receipts go to Finance',
        conditionField: RuleConditionField.nameContains,
        pattern: 'receipt',
        actionType: RuleActionType.moveToFolder,
        destination: financeDir.path,
        createdAt: now,
        updatedAt: now,
      ),
    );

    final items = await inboxService.loadInboxItems(folderPath: dlDir.path);
    expect(items.length, 2);

    final receiptItem = items.firstWhere((i) => i.name == 'receipt_april.pdf');
    expect(receiptItem.matchedRule?.name, 'Receipts go to Finance');
    expect(receiptItem.suggestedDestination, financeDir.path);

    final fileRecord = await inboxService.fileItem(
      receiptItem,
      destinationDir: financeDir.path,
    );
    expect(receipt.existsSync(), isFalse);
    expect(File('${financeDir.path}/receipt_april.pdf').existsSync(), isTrue);

    await inboxService.undoAction(fileRecord);
    expect(receipt.existsSync(), isTrue);

    final junkItem = items.firstWhere((i) => i.name == 'temp_installer.tmp');
    final deleteRecord = await inboxService.deleteItem(junkItem);
    expect(junk.existsSync(), isFalse);
    await inboxService.undoAction(deleteRecord);
    expect(junk.existsSync(), isTrue);
  });

  testWidgets('AudioOrganizerView plays audio before deciding', (
    WidgetTester tester,
  ) async {
    final audioDir = Directory('${tempDir.path}/AudioUI')..createSync();
    File('${audioDir.path}/voice_memo_99.wav').writeAsBytesSync(<int>[1, 2, 3]);

    final controller = AudioOrganizerController(service: audioService);
    await tester.runAsync(
      () => controller.initialize(folders: <String>[audioDir.path]),
    );

    final fakePlayer = _FakeAudioPlayer();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AudioOrganizerView(
            controller: controller,
            playerFactory: () => fakePlayer,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('voice_memo_99.wav'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.play_circle_outline).first);
    await tester.pumpAndSettle();

    expect(fakePlayer.openedPath, endsWith('voice_memo_99.wav'));
    expect(fakePlayer.isPlaying, isTrue);
  });

  testWidgets('DocumentsOrganizerView renders list and inline preview', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final docsDir = Directory('${tempDir.path}/DocsUI')..createSync();
    File('${docsDir.path}/readme.txt').writeAsStringSync('Document body preview');

    final controller = DocumentsOrganizerController(service: docService);
    await tester.runAsync(
      () => controller.initialize(folders: <String>[docsDir.path]),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DocumentsOrganizerView(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('readme.txt'), findsWidgets);
    expect(find.text('Document body preview'), findsOneWidget);
  });

  testWidgets('DownloadsInboxView triages arrivals one by one with Keep', (
    WidgetTester tester,
  ) async {
    final dlDir = Directory('${tempDir.path}/InboxUI')..createSync();
    File('${dlDir.path}/first_file.txt').writeAsStringSync('1');
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    File('${dlDir.path}/second_file.txt').writeAsStringSync('2');

    final controller = DownloadsInboxController(service: inboxService);
    await tester.runAsync(
      () => controller.initialize(folderPath: dlDir.path),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DownloadsInboxView(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('second_file.txt'), findsOneWidget);
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();

    expect(find.text('first_file.txt'), findsOneWidget);
    expect(find.text('Kept: 1'), findsOneWidget);
  });
}
