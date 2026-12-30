import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/models/favourite_folder_entry.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_models.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_models.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_service.dart';
import 'package:storage_keeper/features/file_inbox/domain/inbox_batch_plan_models.dart';
import 'package:storage_keeper/features/file_inbox/domain/inbox_batch_service.dart';
import 'package:storage_keeper/features/file_inbox/ui/file_inbox_controller.dart';
import 'package:storage_keeper/features/file_inbox/ui/file_inbox_page.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_media_player.dart';

class _StubSwipeMediaPlayer extends SwipeMediaPlayer {
  @override
  Duration get duration => Duration.zero;
  @override
  bool get isMuted => false;
  @override
  bool get isPlaying => false;
  @override
  bool get isReady => false;
  @override
  Duration get position => Duration.zero;
  @override
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain}) =>
      const SizedBox.shrink();
  @override
  Future<void> open(String path, {required bool muted, bool loop = true}) async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> setMuted(bool muted) async {}
  @override
  Future<void> toggleMute() async {}
  @override
  Future<void> togglePlayPause() async {}
}

class _FakeInboxService implements FileInboxService {
  _FakeInboxService(this._items);

  final List<FileInboxItem> _items;
  final List<String> _watched = <String>[
    '/home/user/Downloads',
    '/home/user/Desktop',
  ];

  @override
  Future<List<String>> getWatchedFolders() async => _watched;

  @override
  Future<List<String>> setWatchedFolders(List<String> folders) async => _watched;

  @override
  Future<FileInboxSnapshot> loadInbox() async => FileInboxSnapshot(
    items: _items,
    watchedFolders: _watched,
    keptCount: 0,
    scannedAt: DateTime.utc(2026, 12, 29),
  );

  @override
  Future<FileInboxSnapshot> scanInbox() => loadInbox();

  @override
  Future<FileInboxUndoToken> keepInPlace(FileInboxItem item) async =>
      FileInboxUndoToken(kind: FileInboxUndoKind.keep, item: item);

  @override
  Future<FileInboxUndoToken> moveToRecovery(FileInboxItem item) async =>
      FileInboxUndoToken(kind: FileInboxUndoKind.trash, item: item);

  @override
  Future<void> undoAction(FileInboxUndoToken token) async {}

  @override
  Future<int> requestAnotherReview() async => 0;

  @override
  Future<Uint8List?> loadPreviewBytes(FileInboxItem item) async => null;

  @override
  Future<void> openInFolder(String filePath) async {}

  @override
  Future<String?> pickFolder({String? initialPath}) async => null;
}

class _FakeBatchService implements InboxBatchService {
  _FakeBatchService(this._targets);

  final List<FavouriteFolderEntry> _targets;
  InboxBatchPlan? lastExecutedPlan;

  @override
  Future<List<FavouriteFolderEntry>> getFolderTargets() async => _targets;

  @override
  Future<FavouriteFolderEntry> addFolderTarget({
    required String path,
    String? label,
  }) async =>
      FavouriteFolderEntry(
        path: path,
        label: label ?? 'Folder',
        createdAt: DateTime.utc(2026, 12, 29),
      );

  @override
  Future<FavouriteFolderEntry> createFolderTarget({
    required String parentPath,
    required String folderName,
  }) async =>
      addFolderTarget(path: '$parentPath/$folderName', label: folderName);

  @override
  Future<void> removeFolderTarget(String path) async {}

  @override
  Future<InboxBatchPlan> buildBatchPlan(
    List<FileInboxItem> items, {
    FavouriteFolderEntry? forcedTarget,
  }) async {
    return InboxBatchPlan(
      planId: 'plan_1',
      createdAt: DateTime.utc(2026, 12, 29),
      items: items
          .map(
            (item) => InboxBatchPlanItem(
              id: 'step_${item.path}',
              primaryItem: item,
              associatedItems: item.associatedItems,
              action: InboxPlanAction.move,
              suggestedDestinationDir:
                  forcedTarget?.path ?? '/home/user/Pictures',
              destinationDir: forcedTarget?.path ?? '/home/user/Pictures',
              reason: forcedTarget != null
                  ? 'Target "${forcedTarget.label}"'
                  : 'Suggested locally',
              confidence: forcedTarget != null
                  ? InboxSuggestionConfidence.manual
                  : InboxSuggestionConfidence.learned,
              foldersToCreate: const <String>['/home/user/Pictures/2026'],
              resolvedDestinationPaths: <String, String>{
                item.path:
                    '${forcedTarget?.path ?? '/home/user/Pictures'}/${item.name}',
              },
            ),
          )
          .toList(growable: false),
    );
  }

  @override
  Future<InboxBatchPlan> refreshPlanConflicts(InboxBatchPlan plan) async =>
      plan;

  @override
  Future<InboxBatchExecutionResult> executeBatchPlan(
    InboxBatchPlan plan, {
    bool acknowledgeSyncFolders = false,
  }) async {
    lastExecutedPlan = plan;
    return InboxBatchExecutionResult(
      operationId: 'op_1',
      movedCount: plan.activeItems.length,
      supportsBatchUndo: true,
    );
  }

  @override
  Future<bool> undoBatchExecution(String operationId) async => true;

  @override
  Future<void> acceptPreferenceOffer(FilingPreferenceOffer offer) async {}

  @override
  Future<void> dismissPreferenceOffer(FilingPreferenceOffer offer) async {}

  @override
  Future<String?> pickFolder({String? initialPath}) async => null;
}

void main() {
  testWidgets(
    'Smart Inbox supports grouping, multi-select, Folder Targets, keyboard 1, and batch plan review',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime.utc(2026, 12, 29, 10);
      final items = <FileInboxItem>[
        FileInboxItem(
          path: '/home/user/Downloads/Screenshot_1.png',
          name: 'Screenshot_1.png',
          folder: '/home/user/Downloads',
          sourceFolderLabel: 'Downloads',
          kind: FileInboxKind.photo,
          sizeBytes: 2048,
          modifiedAt: now,
          detectedAt: now,
        ),
        FileInboxItem(
          path: '/home/user/Desktop/receipt.pdf',
          name: 'receipt.pdf',
          folder: '/home/user/Desktop',
          sourceFolderLabel: 'Desktop',
          kind: FileInboxKind.document,
          sizeBytes: 4096,
          modifiedAt: now.subtract(const Duration(days: 2)),
          detectedAt: now,
        ),
      ];

      final targets = <FavouriteFolderEntry>[
        FavouriteFolderEntry(
          path: '/home/user/Pictures/Screenshots',
          label: 'Screenshots',
          createdAt: now,
        ),
      ];
      final batchService = _FakeBatchService(targets);
      final controller = FileInboxController(
        service: _FakeInboxService(items),
        batchService: batchService,
        clock: () => now,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: FileInboxPage(
              controller: controller,
              playerFactory: _StubSwipeMediaPlayer.new,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Folder Targets sidebar is visible with shortcut badge `1`.
      expect(find.text('Folder Targets'), findsOneWidget);
      expect(find.text('Screenshots'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);

      // Group by Source (`INB-02`).
      await tester.tap(find.text('Group: None'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Group: Source').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('Downloads · 1'), findsOneWidget);
      expect(find.textContaining('Desktop · 1'), findsOneWidget);

      // Select first item via checkbox (`INB-07`) and press `1` (`INB-06`).
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      expect(
        find.text('1 selected · Press 1–9 or drag to a Folder Target'),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pumpAndSettle();

      // Batch plan review dialog opens (`INB-04`, `INB-05`, `INB-10`).
      expect(find.text('Review Batch Organisation Plan'), findsOneWidget);
      expect(find.text('Creates folder'), findsOneWidget);

      await tester.tap(find.text('Apply plan (1)'));
      await tester.pumpAndSettle();

      expect(batchService.lastExecutedPlan, isNotNull);
      expect(
        batchService.lastExecutedPlan!.activeItems.single.destinationDir,
        '/home/user/Pictures/Screenshots',
      );
    },
  );
}
