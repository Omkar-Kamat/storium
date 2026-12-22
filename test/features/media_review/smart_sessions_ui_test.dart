import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/features/media_review/domain/folder_target_models.dart';
import 'package:storage_keeper/features/media_review/domain/folder_target_service.dart';
import 'package:storage_keeper/features/media_review/domain/media_models.dart';
import 'package:storage_keeper/features/media_review/domain/smart_session_models.dart';
import 'package:storage_keeper/features/media_review/domain/smart_session_service.dart';
import 'package:storage_keeper/features/media_review/domain/swipe_review_models.dart';
import 'package:storage_keeper/features/media_review/domain/swipe_review_service.dart';
import 'package:storage_keeper/features/media_review/ui/folder_targets_controller.dart';
import 'package:storage_keeper/features/media_review/ui/session_picker_dialog.dart';
import 'package:storage_keeper/features/media_review/ui/smart_sessions_controller.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_media_player.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_review_controller.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_review_page.dart';

void main() {
  final pngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );

  MediaItem makePhoto(String name, {int sizeBytes = 1024}) {
    final now = DateTime.utc(2026, 12, 10);
    return MediaItem(
      path: '/sandbox/$name',
      name: name,
      folder: '/sandbox',
      type: MediaType.photo,
      sizeBytes: sizeBytes,
      modifiedAt: now,
      dateTaken: now,
      indexedAt: now,
    );
  }

  testWidgets('SessionPickerDialog shows counts, estimated times, and returns kind', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final sessionsCtrl = SmartSessionsController(
      service: _FakeSmartSessionService(),
    );
    SmartSessionKind? picked;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  picked = await showSessionPickerDialog(
                    context: context,
                    controller: sessionsCtrl,
                    allItems: <MediaItem>[makePhoto('a.png')],
                  );
                },
                child: const Text('Open Picker'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Picker'));
    await tester.pumpAndSettle();

    expect(find.text('Ready-Made Review Sessions'), findsOneWidget);
    expect(find.text('Quick 20'), findsOneWidget);
    expect(find.text('Screenshots'), findsOneWidget);
    expect(find.text('Blurry Photos'), findsOneWidget);
    expect(find.text('Duplicates & Near-Duplicates'), findsOneWidget);
    expect(find.text('Largest Videos'), findsOneWidget);
    expect(find.text("This Month's New Media"), findsOneWidget);
    expect(find.text('~2 min'), findsOneWidget);
    expect(find.text('3 items'), findsOneWidget);

    await tester.tap(find.text('Quick 20'));
    await tester.pumpAndSettle();

    expect(picked, SmartSessionKind.quick20);
  });

  testWidgets(
    'SwipeReviewPage requires explicit confirmation for folder suggestions and shows summary',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final items = <MediaItem>[
        makePhoto('Screenshot_1.png', sizeBytes: 2048),
        makePhoto('photo_2.png', sizeBytes: 4096),
        makePhoto('photo_3.png'),
      ];
      final fakeFolderService = _FakeFolderTargetService();
      final foldersCtrl = FolderTargetsController(service: fakeFolderService);
      await foldersCtrl.initialize();

      final sessionsCtrl = SmartSessionsController(
        service: _FakeSmartSessionService(),
      );
      final swipeCtrl = SwipeReviewController(
        items: items,
        service: _FakeSwipeReviewService(pngBytes),
        sessionTitle: 'Quick 20',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SwipeReviewPage(
            controller: swipeCtrl,
            folderTargetsController: foldersCtrl,
            smartSessionsController: sessionsCtrl,
            playerFactory: _FakeMediaPlayer.new,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Folder suggestion is shown, and no move has occurred yet.
      expect(find.textContaining('Suggested folder:'), findsOneWidget);
      expect(find.text('Confirm Move'), findsOneWidget);
      expect(fakeFolderService.moveCalls, 0);

      // Confirm Move files the first item.
      await tester.tap(find.text('Confirm Move'));
      await tester.pumpAndSettle();
      expect(fakeFolderService.moveCalls, 1);
      expect(swipeCtrl.filedCount, 1);

      // Keep second item, delete third item.
      await tester.tap(find.text('Keep (→)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete (←)'));
      await tester.pumpAndSettle();

      // Summary screen shows Kept, Filed, Deleted, and Space saved.
      expect(find.text('Quick 20 complete'), findsOneWidget);
      expect(find.text('Kept'), findsOneWidget);
      expect(find.text('Filed'), findsOneWidget);
      expect(find.text('Deleted'), findsOneWidget);
      expect(find.text('Moved to Recovery'), findsOneWidget);
      expect(find.text('Confirm delete all (1)'), findsOneWidget);
    },
  );
}

class _FakeSmartSessionService implements SmartSessionService {
  @override
  Future<List<SmartSessionSummary>> buildSessionSummaries(
    List<MediaItem> allItems, {
    bool includeDeepAnalysis = true,
    DateTime? now,
  }) async {
    return const <SmartSessionSummary>[
      SmartSessionSummary(
        kind: SmartSessionKind.quick20,
        itemCount: 20,
        totalBytes: 20480,
        estimatedDuration: Duration(seconds: 120),
      ),
      SmartSessionSummary(
        kind: SmartSessionKind.screenshots,
        itemCount: 3,
        totalBytes: 4096,
        estimatedDuration: Duration(seconds: 18),
      ),
      SmartSessionSummary(
        kind: SmartSessionKind.blurryPhotos,
        itemCount: 2,
        totalBytes: 2048,
        estimatedDuration: Duration(seconds: 12),
      ),
      SmartSessionSummary(
        kind: SmartSessionKind.duplicates,
        itemCount: 4,
        totalBytes: 8192,
        estimatedDuration: Duration(seconds: 24),
      ),
      SmartSessionSummary(
        kind: SmartSessionKind.largestVideos,
        itemCount: 1,
        totalBytes: 102400,
        estimatedDuration: Duration(seconds: 6),
      ),
      SmartSessionSummary(
        kind: SmartSessionKind.thisMonthsMedia,
        itemCount: 5,
        totalBytes: 5120,
        estimatedDuration: Duration(seconds: 30),
      ),
    ];
  }

  @override
  Future<SmartSessionDeck> buildSessionDeck(
    SmartSessionKind kind,
    List<MediaItem> allItems, {
    DateTime? now,
  }) async {
    return SmartSessionDeck(kind: kind, items: allItems);
  }

  @override
  FolderSuggestion? suggestFolderForItem(
    MediaItem item,
    List<FolderTarget> targets,
  ) {
    if (targets.isEmpty) {
      return null;
    }
    return FolderSuggestion(
      target: targets.first,
      suggestedSubfolderLabel: '2026/2026-12',
      reason: 'Photo · Dec 2026',
    );
  }
}

class _FakeFolderTargetService implements FolderTargetService {
  int moveCalls = 0;

  @override
  Future<List<FolderTarget>> loadTargets() async => const <FolderTarget>[
        FolderTarget(
          id: 't1',
          name: 'Photos',
          path: '/sandbox/Photos',
        ),
      ];

  @override
  Future<void> saveTargets(List<FolderTarget> targets) async {}

  @override
  Future<String?> pickFolder({String? initialPath}) async => null;

  @override
  Future<FolderMoveResult> moveItems(
    List<MediaItem> items, {
    required FolderTarget target,
    NameClashPrompt? onNameClash,
  }) async {
    moveCalls++;
    return FolderMoveResult(
      target: target,
      movedItems: <MovedItemRecord>[
        MovedItemRecord(
          actionLogId: 1,
          originalPath: items.first.path,
          destinationPath: '${target.path}/${items.first.name}',
          item: items.first,
        ),
      ],
      skippedPaths: const <String>[],
      failures: const <FolderMoveFailure>[],
    );
  }

  @override
  Future<FolderUndoResult> undoMoves(List<MovedItemRecord> records) async {
    return const FolderUndoResult(
      restoredItems: <MovedItemRecord>[],
      failedMessages: <String>[],
    );
  }
}

class _FakeSwipeReviewService implements SwipeReviewService {
  _FakeSwipeReviewService(List<int> bytes) : bytes = Uint8List.fromList(bytes);

  final Uint8List bytes;

  @override
  Future<Uint8List?> loadFullImageBytes(MediaItem item) async => bytes;

  @override
  Future<Uint8List?> loadThumbnailBytes(MediaItem item) async => bytes;

  @override
  Future<SwipeTrashResult> confirmDeleteAll(List<MediaItem> items) async {
    return SwipeTrashResult(
      trashedPaths: items.map((e) => e.path).toList(growable: false),
      failedPaths: const <String>[],
      bytesMovedToTrash: items.fold<int>(0, (s, e) => s + e.sizeBytes),
    );
  }
}

class _FakeMediaPlayer extends SwipeMediaPlayer {
  @override
  bool get isMuted => true;

  @override
  bool get isPlaying => false;

  @override
  Duration get position => Duration.zero;

  @override
  Duration get duration => Duration.zero;

  @override
  bool get isReady => false;

  @override
  Future<void> open(
    String path, {
    required bool muted,
    bool loop = true,
  }) async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> togglePlayPause() async {}

  @override
  Future<void> setMuted(bool muted) async {}

  @override
  Future<void> toggleMute() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain}) =>
      const SizedBox.shrink();
}
