import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/models/favourite_folder_entry.dart';
import 'package:storage_keeper/core/database/models/filing_preference_entry.dart';
import 'package:storage_keeper/core/preview/domain/quick_look_models.dart';
import 'package:storage_keeper/core/preview/domain/quick_look_service.dart';
import 'package:storage_keeper/core/preview/ui/quick_look_service_scope.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_models.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_models.dart';
import 'package:storage_keeper/features/file_inbox/domain/inbox_swipe_review_models.dart';
import 'package:storage_keeper/features/file_inbox/domain/inbox_swipe_review_service.dart';
import 'package:storage_keeper/features/file_inbox/domain/review_item_grouper.dart';
import 'package:storage_keeper/features/file_inbox/ui/inbox_swipe_review_controller.dart';
import 'package:storage_keeper/features/file_inbox/ui/inbox_swipe_review_page.dart';
import 'package:storage_keeper/features/media_review/data/local_smart_session_service.dart';
import 'package:storage_keeper/features/media_review/domain/smart_session_models.dart';

class _FakeQuickLookService implements QuickLookService {
  @override
  QuickLookMediaKind classify(QuickLookItem item) => QuickLookMediaKind.text;

  @override
  void clearCache() {}

  @override
  Uint8List? getCachedThumbnail(
    String path, {
    int? sizeBytes,
    DateTime? modifiedAt,
  }) =>
      null;

  @override
  Future<List<QuickLookOpenWithApp>> listOpenWithApps(String path) async =>
      const <QuickLookOpenWithApp>[];

  @override
  Future<QuickLookPreviewPayload> loadPreview(QuickLookItem item) async {
    return QuickLookPreviewPayload(
      path: item.path,
      kind: QuickLookMediaKind.text,
      textContent: 'Full preview text for ${item.displayName}',
    );
  }

  @override
  Future<Uint8List?> loadThumbnailBytes(QuickLookItem item) async => null;

  @override
  Future<bool> openDefault(String path) async => true;

  @override
  Future<bool> openWithApp(String path, QuickLookOpenWithApp app) async => true;

  @override
  Future<bool> showInFolder(String path) async => true;
}

class _FakeInboxSwipeReviewService implements InboxSwipeReviewService {
  _FakeInboxSwipeReviewService({
    List<FavouriteFolderEntry>? initialFolders,
  }) : folders = List<FavouriteFolderEntry>.from(
         initialFolders ?? const <FavouriteFolderEntry>[],
       );

  final List<FavouriteFolderEntry> folders;
  final List<String> keptPaths = <String>[];
  final List<String> trashedPaths = <String>[];
  final List<String> filedPaths = <String>[];
  InboxSwipeSessionState? savedSession;
  String? pickedFolderResult;
  FilingPreferenceOffer? nextOffer;
  FilingDestinationSuggestion? nextSuggestion;
  final List<FilingPreferenceOffer> acceptedOffers = <FilingPreferenceOffer>[];
  final List<FilingPreferenceOffer> dismissedOffers = <FilingPreferenceOffer>[];

  @override
  Future<List<FavouriteFolderEntry>> getFavouriteFolders() async =>
      List<FavouriteFolderEntry>.from(folders);

  @override
  Future<FavouriteFolderEntry> addFavouriteFolder({
    required String path,
    String? label,
  }) async {
    final entry = FavouriteFolderEntry(
      path: path,
      label: label ?? path.split('/').last,
      sortOrder: folders.length,
      createdAt: DateTime.utc(2026),
    );
    folders.add(entry);
    return entry;
  }

  @override
  Future<FavouriteFolderEntry> createAndAddFavouriteFolder({
    required String parentPath,
    required String folderName,
  }) async {
    return addFavouriteFolder(
      path: '$parentPath/$folderName',
      label: folderName,
    );
  }

  @override
  Future<void> removeFavouriteFolder(String path) async {
    folders.removeWhere((f) => f.path == path);
  }

  @override
  Future<String?> pickFolder({String? initialPath}) async => pickedFolderResult;

  @override
  Future<InboxFileMoveResult> fileItemsToFolder(
    List<FileInboxItem> items, {
    required FavouriteFolderEntry target,
  }) async {
    final moved = <InboxFiledRecord>[];
    for (final item in items) {
      filedPaths.add(item.path);
      moved.add(
        InboxFiledRecord(
          item: item,
          destinationFolder: target.path,
          moveRecord: SafeMoveRecord(
            originalPath: item.path,
            destinationPath: '${target.path}/${item.name}',
            sizeBytes: item.sizeBytes,
            actionLogId: moved.length + 1,
          ),
        ),
      );
    }
    final offer = nextOffer;
    nextOffer = null;
    return InboxFileMoveResult(moved: moved, preferenceOffer: offer);
  }

  @override
  Future<void> undoFiledMoves(List<InboxFiledRecord> records) async {
    for (final record in records) {
      filedPaths.remove(record.item.path);
    }
  }

  @override
  Future<List<FileInboxUndoToken>> keepItemsInPlace(
    List<FileInboxItem> items,
  ) async {
    final tokens = <FileInboxUndoToken>[];
    for (final item in items) {
      keptPaths.add(item.path);
      tokens.add(FileInboxUndoToken(kind: FileInboxUndoKind.keep, item: item));
    }
    return tokens;
  }

  @override
  Future<void> undoKeepTokens(List<FileInboxUndoToken> tokens) async {
    for (final token in tokens) {
      keptPaths.remove(token.item.path);
    }
  }

  @override
  Future<List<FileInboxUndoToken>> moveTrayToRecovery(
    List<FileInboxItem> items,
  ) async {
    final tokens = <FileInboxUndoToken>[];
    for (final item in items) {
      trashedPaths.add(item.path);
      tokens.add(FileInboxUndoToken(kind: FileInboxUndoKind.trash, item: item));
    }
    return tokens;
  }

  @override
  Future<void> undoRecoveryTokens(List<FileInboxUndoToken> tokens) async {
    for (final token in tokens) {
      trashedPaths.remove(token.item.path);
    }
  }

  @override
  Future<Uint8List?> loadPreviewBytes(FileInboxItem item) async => null;

  @override
  Future<InboxFullPreviewData> loadFullPreview(FileInboxItem item) async {
    return InboxFullPreviewData(
      item: item,
      textPreview: 'Full preview text for ${item.name}',
    );
  }

  @override
  Future<InboxSwipeSessionState?> loadSessionState() async => savedSession;

  @override
  Future<void> saveSessionState(InboxSwipeSessionState state) async {
    savedSession = state;
  }

  @override
  Future<void> clearSessionState() async {
    savedSession = null;
  }

  @override
  Future<void> openInFolder(String filePath) async {}

  @override
  Future<FilingDestinationSuggestion?> suggestDestination(
    FileInboxItem item,
  ) async =>
      nextSuggestion;

  @override
  Future<void> acceptPreferenceOffer(FilingPreferenceOffer offer) async {
    acceptedOffers.add(offer);
  }

  @override
  Future<void> dismissPreferenceOffer(FilingPreferenceOffer offer) async {
    dismissedOffers.add(offer);
  }
}

List<FileInboxItem> _sampleItems() {
  final now = DateTime.utc(2026, 12, 22);
  return <FileInboxItem>[
    FileInboxItem(
      path: '/tmp/Downloads/receipt.txt',
      name: 'receipt.txt',
      folder: '/tmp/Downloads',
      sourceFolderLabel: 'Downloads',
      kind: FileInboxKind.document,
      sizeBytes: 1200,
      modifiedAt: now,
      detectedAt: now,
    ),
    FileInboxItem(
      path: '/tmp/Downloads/holiday.jpg',
      name: 'holiday.jpg',
      folder: '/tmp/Downloads',
      sourceFolderLabel: 'Downloads',
      kind: FileInboxKind.photo,
      sizeBytes: 240000,
      modifiedAt: now,
      detectedAt: now,
    ),
    FileInboxItem(
      path: '/tmp/Downloads/archive.zip',
      name: 'archive.zip',
      folder: '/tmp/Downloads',
      sourceFolderLabel: 'Downloads',
      kind: FileInboxKind.archive,
      sizeBytes: 512000,
      modifiedAt: now,
      detectedAt: now,
    ),
  ];
}

void main() {
  testWidgets(
    'supports keyboard shortcuts, number-key filing, multi-step undo, and full preview',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final service = _FakeInboxSwipeReviewService(
        initialFolders: <FavouriteFolderEntry>[
          FavouriteFolderEntry(
            path: '/tmp/Finance',
            label: 'Finance',
            createdAt: DateTime.utc(2026),
          ),
        ],
      );
      final items = _sampleItems();
      final controller = InboxSwipeReviewController(
        service: service,
        availableItems: items,
      );

      await tester.pumpWidget(
        QuickLookServiceScope(
          service: _FakeQuickLookService(),
          child: MaterialApp(
            theme: AppTheme.light(),
            home: InboxSwipeReviewPage(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Space opens full-size preview for receipt.txt.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('Full preview text for receipt.txt'), findsOneWidget);

      // Close full-size preview.
      await tester.tap(find.byTooltip('Close (Space / Esc)'));
      await tester.pumpAndSettle();

      // 2. Digit 1 stages receipt.txt for Finance (nothing moved yet!).
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pumpAndSettle();
      expect(controller.stagedFiles, hasLength(1));
      expect(service.filedPaths, isEmpty);

      // 3. ArrowRight stages holiday.jpg as Keep (nothing written yet!).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.stagedKeeps, hasLength(1));
      expect(service.keptPaths, isEmpty);

      // 4. ArrowLeft stages archive.zip in Review Tray (not Recovery yet).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(controller.reviewTray, hasLength(1));
      expect(service.trashedPaths, isEmpty);
      expect(controller.undoCount, 3);

      // 5. Multi-step undo: press Z 3 times to undo all 3 staged actions.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.pumpAndSettle();
      expect(controller.reviewTray, isEmpty);
      expect(controller.currentItem?.path, items[2].path);
      expect(controller.redoCount, 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.pumpAndSettle();
      expect(controller.stagedKeeps, isEmpty);
      expect(controller.currentItem?.path, items[1].path);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.pumpAndSettle();
      expect(controller.stagedFiles, isEmpty);
      expect(controller.currentItem?.path, items[0].path);
      expect(controller.redoCount, 3);

      // 6. Multi-step redo: press Y to re-apply staged file decision.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyY);
      await tester.pumpAndSettle();
      expect(controller.stagedFiles, hasLength(1));
      expect(controller.currentItem?.path, items[1].path);
    },
  );

  testWidgets(
    'switches across Single, Grid, and Filmstrip retaining progress and commits via final summary',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final service = _FakeInboxSwipeReviewService();
      final items = _sampleItems();
      final controller = InboxSwipeReviewController(
        service: service,
        availableItems: items,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: InboxSwipeReviewPage(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // Stage first item as Keep in Single mode.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.currentIndex, 1);

      // Switch to Filmstrip view -> progress (index 1, 1 staged keep) is retained.
      await tester.tap(find.text('Filmstrip'));
      await tester.pumpAndSettle();
      expect(controller.viewMode, InboxReviewMode.filmstrip);
      expect(controller.currentIndex, 1);
      expect(controller.stagedKeeps, hasLength(1));

      // Switch to Grid view -> progress retained; select remaining & stage removal.
      await tester.tap(find.text('Grid'));
      await tester.pumpAndSettle();
      expect(controller.viewMode, InboxReviewMode.grid);
      expect(controller.remainingItems, hasLength(2));

      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove selected'));
      await tester.pumpAndSettle();
      expect(controller.reviewTray, hasLength(2));
      expect(service.trashedPaths, isEmpty);
      expect(service.keptPaths, isEmpty);

      // Open Final Affected-File Summary & Commit.
      await tester.tap(find.text('Review & Commit (3)').first);
      await tester.pumpAndSettle();
      expect(find.text('Review changes before commit'), findsOneWidget);
      expect(find.text('3 affected files'), findsOneWidget);

      await tester.tap(find.text('Commit 3 changes'));
      await tester.pumpAndSettle();
      expect(service.trashedPaths, hasLength(2));
      expect(service.keptPaths, hasLength(1));
      expect(controller.hasStagedChanges, isFalse);
    },
  );

  test('resumes session from exact index, staged decisions, and filmstrip mode', () async {
    final service = _FakeInboxSwipeReviewService(
      initialFolders: <FavouriteFolderEntry>[
        FavouriteFolderEntry(
          path: '/tmp/Finance',
          label: 'Finance',
          createdAt: DateTime.utc(2026),
        ),
      ],
    );
    final items = _sampleItems();

    final firstSession = InboxSwipeReviewController(
      service: service,
      availableItems: items,
    );
    await firstSession.initialize();
    await firstSession.removeCurrentToTray();
    await firstSession.fileCurrentToFolder(service.folders.first);
    firstSession.setViewMode(InboxReviewMode.filmstrip);
    firstSession.setGroupedMode(true);
    await Future<void>.delayed(Duration.zero);

    final loaded = await service.loadSessionState();
    expect(loaded, isNotNull);

    final resumed = InboxSwipeReviewController(
      service: service,
      availableItems: items,
      resumedSession: loaded,
    );
    expect(resumed.currentIndex, 2);
    expect(resumed.currentItem?.path, items[2].path);
    expect(resumed.reviewTray.map((e) => e.path), <String>[items[0].path]);
    expect(
      resumed.stagedFiles.map((e) => e.item.path),
      <String>[items[1].path],
    );
    expect(resumed.viewMode, InboxReviewMode.filmstrip);
    expect(resumed.isGroupedMode, isTrue);
  });

  test('groups related items and supports smart sessions', () async {
    final now = DateTime.utc(2026, 12, 22);
    final items = <FileInboxItem>[
      FileInboxItem(
        path: '/tmp/Pictures/Screenshot_2026.png',
        name: 'Screenshot_2026.png',
        folder: '/tmp/Pictures',
        sourceFolderLabel: 'Pictures',
        kind: FileInboxKind.photo,
        sizeBytes: 120000,
        modifiedAt: now,
        detectedAt: now,
      ),
      FileInboxItem(
        path: '/tmp/Pictures/IMG_1001.jpg',
        name: 'IMG_1001.jpg',
        folder: '/tmp/Pictures',
        sourceFolderLabel: 'Pictures',
        kind: FileInboxKind.photo,
        sizeBytes: 240000,
        modifiedAt: now,
        detectedAt: now,
      ),
      FileInboxItem(
        path: '/tmp/Pictures/IMG_1001_edit.jpg',
        name: 'IMG_1001_edit.jpg',
        folder: '/tmp/Pictures',
        sourceFolderLabel: 'Pictures',
        kind: FileInboxKind.photo,
        sizeBytes: 210000,
        modifiedAt: now,
        detectedAt: now,
      ),
    ];

    final groups = ReviewItemGrouper.groupItems(items);
    final multiGroup = groups.firstWhere((g) => g.isMultiItem);
    expect(multiGroup.items.map((e) => e.name), containsAll(<String>[
      'IMG_1001.jpg',
      'IMG_1001_edit.jpg',
    ]));

    final controller = InboxSwipeReviewController(
      service: _FakeInboxSwipeReviewService(),
      availableItems: items,
      smartSessionService: LocalSmartSessionService(),
    );
    await controller.initialize();
    await controller.loadSmartSessions();
    expect(controller.smartSessions, isNotEmpty);

    await controller.startSmartSession(SmartSessionKind.screenshots);
    expect(controller.activeSmartSession, SmartSessionKind.screenshots);
    expect(controller.queueItems, hasLength(1));
    expect(controller.queueItems.first.name, 'Screenshot_2026.png');

    await controller.resetToAllItems();
    expect(controller.activeSmartSession, isNull);
    expect(controller.queueItems, hasLength(3));
  });

  testWidgets(
    'shows one-time preference offer banner and requires explicit confirmation for suggestions',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final service = _FakeInboxSwipeReviewService(
        initialFolders: <FavouriteFolderEntry>[
          FavouriteFolderEntry(
            path: '/home/user/Pictures/Screenshots',
            label: 'Screenshots',
            createdAt: DateTime.utc(2026),
          ),
        ],
      );
      service.nextOffer = const FilingPreferenceOffer(
        pattern: 'screenshot',
        patternType: 'keyword',
        patternLabel: 'screenshots',
        promptText: 'Remember this destination for future screenshots?',
        destinationPath: '/home/user/Pictures/Screenshots',
        destinationLabel: 'Screenshots',
        matchCount: 12,
      );
      service.nextSuggestion = FilingDestinationSuggestion(
        preference: FilingPreferenceEntry(
          id: 1,
          pattern: 'screenshot',
          destinationPath: '/home/user/Pictures/Screenshots',
          usageCount: 12,
          lastUsedAt: DateTime.utc(2026),
          createdAt: DateTime.utc(2026),
        ),
        destinationPath: '/home/user/Pictures/Screenshots',
        destinationLabel: 'Screenshots',
        reasonLabel: 'Based on your preference for screenshots',
      );

      final items = _sampleItems();
      final controller = InboxSwipeReviewController(
        service: service,
        availableItems: items,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: InboxSwipeReviewPage(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // Suggestion is shown, but file is NOT moved automatically.
      expect(find.text('Suggested: Screenshots'), findsOneWidget);
      expect(find.text('Move to Screenshots'), findsOneWidget);
      expect(service.filedPaths, isEmpty);

      // Confirming the suggestion stages the move; committing executes it and surfaces the offer.
      await tester.tap(find.text('Move to Screenshots'));
      await tester.pumpAndSettle();
      expect(controller.stagedFiles, hasLength(1));
      expect(service.filedPaths, isEmpty);

      await controller.commitStagedDecisions();
      await tester.pumpAndSettle();
      expect(service.filedPaths, <String>[items[0].path]);
      expect(
        find.text('Remember this destination for future screenshots?'),
        findsOneWidget,
      );
      expect(find.text('Remember'), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);

      await tester.tap(find.text('Remember'));
      await tester.pumpAndSettle();
      expect(service.acceptedOffers, hasLength(1));
      expect(
        find.text('Remember this destination for future screenshots?'),
        findsNothing,
      );
    },
  );
}
