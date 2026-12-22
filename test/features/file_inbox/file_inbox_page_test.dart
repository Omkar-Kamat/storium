import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_shell.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_models.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_service.dart';
import 'package:storage_keeper/features/file_inbox/ui/file_inbox_controller.dart';
import 'package:storage_keeper/features/file_inbox/ui/file_inbox_page.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_media_player.dart';

class _FakeSwipeMediaPlayer extends SwipeMediaPlayer {
  bool _isPlaying = false;
  bool _isMuted = false;
  String? openedPath;

  @override
  Duration get duration => const Duration(seconds: 90);

  @override
  bool get isMuted => _isMuted;

  @override
  bool get isPlaying => _isPlaying;

  @override
  bool get isReady => true;

  @override
  Duration get position => const Duration(seconds: 12);

  @override
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain}) =>
      const SizedBox.shrink();

  @override
  Future<void> open(
    String path, {
    required bool muted,
    bool loop = true,
  }) async {
    openedPath = path;
    _isMuted = muted;
    _isPlaying = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    _isPlaying = false;
    notifyListeners();
  }

  @override
  Future<void> play() async {
    _isPlaying = true;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setMuted(bool muted) async {
    _isMuted = muted;
    notifyListeners();
  }

  @override
  Future<void> toggleMute() => setMuted(!_isMuted);

  @override
  Future<void> togglePlayPause() => _isPlaying ? pause() : play();
}

class _FakeFileInboxService implements FileInboxService {
  _FakeFileInboxService({
    required List<FileInboxItem> initialItems,
    List<String> watchedFolders = const <String>[
      '/home/user/Downloads',
      '/home/user/Pictures',
    ],
  })  : _items = List<FileInboxItem>.from(initialItems),
        _watchedFolders = List<String>.from(watchedFolders);

  final List<FileInboxItem> _items;
  final List<FileInboxItem> _kept = <FileInboxItem>[];
  List<String> _watchedFolders;
  int requestAnotherReviewCalls = 0;

  @override
  Future<List<String>> getWatchedFolders() async => _watchedFolders;

  @override
  Future<List<String>> setWatchedFolders(List<String> folders) async {
    _watchedFolders = List<String>.from(folders);
    return _watchedFolders;
  }

  @override
  Future<FileInboxSnapshot> loadInbox() async => _snapshot();

  @override
  Future<FileInboxSnapshot> scanInbox() async => _snapshot();

  FileInboxSnapshot _snapshot() {
    return FileInboxSnapshot(
      items: List<FileInboxItem>.from(_items),
      watchedFolders: List<String>.from(_watchedFolders),
      keptCount: _kept.length,
      scannedAt: DateTime.utc(2026, 12, 22),
    );
  }

  @override
  Future<FileInboxUndoToken> keepInPlace(FileInboxItem item) async {
    _items.removeWhere((e) => e.path == item.path);
    _kept.add(item);
    return FileInboxUndoToken(kind: FileInboxUndoKind.keep, item: item);
  }

  @override
  Future<FileInboxUndoToken> moveToRecovery(FileInboxItem item) async {
    _items.removeWhere((e) => e.path == item.path);
    return FileInboxUndoToken(kind: FileInboxUndoKind.trash, item: item);
  }

  @override
  Future<void> undoAction(FileInboxUndoToken token) async {
    if (token.kind == FileInboxUndoKind.keep) {
      _kept.removeWhere((e) => e.path == token.item.path);
    }
    _items.add(token.item);
  }

  @override
  Future<int> requestAnotherReview() async {
    requestAnotherReviewCalls++;
    final count = _kept.length;
    _items.addAll(_kept);
    _kept.clear();
    return count;
  }

  @override
  Future<Uint8List?> loadPreviewBytes(FileInboxItem item) async => null;

  @override
  Future<void> openInFolder(String filePath) async {}

  @override
  Future<String?> pickFolder({String? initialPath}) async => null;
}

List<FileInboxItem> _sampleItems() {
  final base = DateTime.utc(2026, 12, 20);
  return <FileInboxItem>[
    FileInboxItem(
      path: '/home/user/Pictures/sunset.jpg',
      name: 'sunset.jpg',
      folder: '/home/user/Pictures',
      sourceFolderLabel: 'Pictures',
      kind: FileInboxKind.photo,
      sizeBytes: 3 * 1024 * 1024,
      modifiedAt: base.add(const Duration(hours: 5)),
      detectedAt: base,
    ),
    FileInboxItem(
      path: '/home/user/Downloads/demo.mp4',
      name: 'demo.mp4',
      folder: '/home/user/Downloads',
      sourceFolderLabel: 'Downloads',
      kind: FileInboxKind.video,
      sizeBytes: 25 * 1024 * 1024,
      modifiedAt: base.add(const Duration(hours: 2)),
      detectedAt: base,
    ),
    FileInboxItem(
      path: '/home/user/Downloads/podcast.mp3',
      name: 'podcast.mp3',
      folder: '/home/user/Downloads',
      sourceFolderLabel: 'Downloads',
      kind: FileInboxKind.audio,
      sizeBytes: 8 * 1024 * 1024,
      modifiedAt: base.add(const Duration(hours: 4)),
      detectedAt: base,
    ),
    FileInboxItem(
      path: '/home/user/Downloads/report.pdf',
      name: 'report.pdf',
      folder: '/home/user/Downloads',
      sourceFolderLabel: 'Downloads',
      kind: FileInboxKind.document,
      sizeBytes: 1 * 1024 * 1024,
      modifiedAt: base.add(const Duration(hours: 1)),
      detectedAt: base,
    ),
    FileInboxItem(
      path: '/home/user/Downloads/backup.zip',
      name: 'backup.zip',
      folder: '/home/user/Downloads',
      sourceFolderLabel: 'Downloads',
      kind: FileInboxKind.archive,
      sizeBytes: 50 * 1024 * 1024,
      modifiedAt: base.add(const Duration(hours: 3)),
      detectedAt: base,
    ),
    FileInboxItem(
      path: '/home/user/Downloads/setup.bin',
      name: 'setup.bin',
      folder: '/home/user/Downloads',
      sourceFolderLabel: 'Downloads',
      kind: FileInboxKind.other,
      sizeBytes: 512 * 1024,
      modifiedAt: base,
      detectedAt: base,
    ),
  ];
}

void main() {
  testWidgets(
      'FileInboxPage shows filter counts, sorts, inline audio player, and Keep/Undo',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final fakeService = _FakeFileInboxService(initialItems: _sampleItems());
    final controller = FileInboxController(service: fakeService);
    final createdPlayers = <_FakeSwipeMediaPlayer>[];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: FileInboxPage(
            controller: controller,
            playerFactory: () {
              final player = _FakeSwipeMediaPlayer();
              createdPlayers.add(player);
              return player;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Filter chips with counts.
    expect(find.text('All (6)'), findsOneWidget);
    expect(find.text('Photos (1)'), findsOneWidget);
    expect(find.text('Videos (1)'), findsOneWidget);
    expect(find.text('Files (4)'), findsOneWidget);

    // Row details: name, source folder, size, and inline audio Play button.
    expect(find.text('sunset.jpg'), findsOneWidget);
    expect(find.text('Pictures'), findsOneWidget);
    expect(find.text('podcast.mp3'), findsOneWidget);
    expect(find.text('Play'), findsOneWidget);

    // Play audio inline (no separate audio library screen).
    await tester.tap(find.text('Play'));
    await tester.pump();
    expect(createdPlayers, hasLength(1));
    expect(createdPlayers.first.openedPath, '/home/user/Downloads/podcast.mp3');

    // Filter by Photos.
    await tester.tap(find.text('Photos (1)'));
    await tester.pumpAndSettle();
    expect(find.text('sunset.jpg'), findsOneWidget);
    expect(find.text('demo.mp4'), findsNothing);

    // Back to All and sort by Largest -> backup.zip (50 MB) is first.
    await tester.tap(find.text('All (6)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sort: Newest'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sort: Largest').last);
    await tester.pumpAndSettle();

    final backupY = tester.getTopLeft(find.text('backup.zip')).dy;
    final demoY = tester.getTopLeft(find.text('demo.mp4')).dy;
    expect(backupY, lessThan(demoY));

    // Keep first item (backup.zip) in place -> hides it and increments kept count.
    await tester.tap(find.text('Keep here').first);
    await tester.pumpAndSettle();
    expect(find.text('backup.zip'), findsNothing);
    expect(find.text('All (5)'), findsOneWidget);
    expect(find.text('Review kept (1)'), findsOneWidget);

    // Tap Review kept (1) -> brings backup.zip back.
    await tester.tap(find.text('Review kept (1)'));
    await tester.pumpAndSettle();
    expect(find.text('backup.zip'), findsOneWidget);
    expect(find.text('All (6)'), findsOneWidget);
  });

  testWidgets('AppShell renders FileInboxPage on V2 Organise when flag is on',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final fakeService = _FakeFileInboxService(initialItems: _sampleItems());
    final controller = FileInboxController(service: fakeService);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AppShell(
          initialV2NavigationEnabled: true,
          initialV2FileInboxEnabled: true,
          initialV2Destination: V2Destination.organise,
          fileInboxController: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(FileInboxPage), findsOneWidget);
    expect(find.text('File Inbox'), findsWidgets);
    // Dedicated Audio / Media Library tabs are retired in V2 File Inbox.
    expect(find.text('Media Library'), findsNothing);
    expect(find.text('Downloads Inbox'), findsNothing);
  });
}
