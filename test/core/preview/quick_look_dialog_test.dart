import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/preview/domain/quick_look_models.dart';
import 'package:storage_keeper/core/preview/domain/quick_look_service.dart';
import 'package:storage_keeper/core/preview/ui/quick_look_dialog.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_media_player.dart';

void main() {
  testWidgets('supports keyboard navigation, metadata, and Open With (QLK-03, QLK-04)',
      (tester) async {
    final service = _FakeQuickLookService();
    var closed = false;
    int? lastIndex;

    const items = <QuickLookItem>[
      QuickLookItem(
        path: '/tmp/notes.txt',
        displayName: 'notes.txt',
        sizeBytes: 120,
        extension: 'txt',
        categoryLabel: 'Documents',
      ),
      QuickLookItem(
        path: '/tmp/offline.jpg',
        displayName: 'offline.jpg',
        sizeBytes: 2048,
        extension: 'jpg',
        isOffline: true,
        offlineReason: 'Drive "Backup" is disconnected.',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuickLookDialog(
            items: items,
            service: service,
            onIndexChanged: (idx) => lastIndex = idx,
            onClose: () => closed = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('notes.txt'), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.text('Hello from Quick Look'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Open With'), findsOneWidget);

    await tester.tap(find.text('Open'));
    await tester.pump();
    expect(service.openedDefaultPaths, <String>['/tmp/notes.txt']);

    // Navigate forward with ArrowRight.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();

    expect(lastIndex, 1);
    expect(find.text('offline.jpg'), findsOneWidget);
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.text('File unavailable'), findsOneWidget);
    expect(find.text('Drive "Backup" is disconnected.'), findsOneWidget);

    // Navigate back with ArrowLeft.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('notes.txt'), findsOneWidget);

    // Close with Space.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(closed, isTrue);
  });

  testWidgets('disposes media player on item switch and dialog close (QLK-06)',
      (tester) async {
    final service = _FakeQuickLookService();
    final createdPlayers = <_FakeMediaPlayer>[];

    const items = <QuickLookItem>[
      QuickLookItem(
        path: '/tmp/clip.mp4',
        displayName: 'clip.mp4',
        sizeBytes: 4096,
        extension: 'mp4',
      ),
      QuickLookItem(
        path: '/tmp/readme.md',
        displayName: 'readme.md',
        sizeBytes: 64,
        extension: 'md',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuickLookDialog(
            items: items,
            service: service,
            playerFactory: () {
              final player = _FakeMediaPlayer();
              createdPlayers.add(player);
              return player;
            },
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(createdPlayers.length, 1);
    expect(createdPlayers[0].disposed, isFalse);

    // Switch to text item: previous video player must be disposed.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(createdPlayers[0].disposed, isTrue);

    // Switch back to video item, then unmount dialog: new player must be disposed.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(createdPlayers.length, 2);
    expect(createdPlayers[1].disposed, isFalse);

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();
    expect(createdPlayers[1].disposed, isTrue);
  });
}

class _FakeQuickLookService implements QuickLookService {
  final List<String> openedDefaultPaths = <String>[];

  @override
  QuickLookMediaKind classify(QuickLookItem item) {
    return switch (item.normalizedExtension) {
      'mp4' => QuickLookMediaKind.video,
      'jpg' => QuickLookMediaKind.image,
      'txt' || 'md' => QuickLookMediaKind.text,
      _ => QuickLookMediaKind.unsupported,
    };
  }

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
      const <QuickLookOpenWithApp>[
        QuickLookOpenWithApp(
          id: 'org.gnome.TextEditor.desktop',
          name: 'Text Editor',
          isDefault: true,
        ),
      ];

  @override
  Future<QuickLookPreviewPayload> loadPreview(QuickLookItem item) async {
    final kind = classify(item);
    if (item.isOffline) {
      return QuickLookPreviewPayload(
        path: item.path,
        kind: kind,
        isDisconnected: true,
        errorMessage: item.offlineReason,
      );
    }
    if (kind == QuickLookMediaKind.text) {
      return QuickLookPreviewPayload(
        path: item.path,
        kind: QuickLookMediaKind.text,
        textContent: 'Hello from Quick Look',
        openWithApps: await listOpenWithApps(item.path),
      );
    }
    return QuickLookPreviewPayload(
      path: item.path,
      kind: kind,
      openWithApps: await listOpenWithApps(item.path),
    );
  }

  @override
  Future<Uint8List?> loadThumbnailBytes(QuickLookItem item) async => null;

  @override
  Future<bool> openDefault(String path) async {
    openedDefaultPaths.add(path);
    return true;
  }

  @override
  Future<bool> openWithApp(String path, QuickLookOpenWithApp app) async => true;

  @override
  Future<bool> showInFolder(String path) async => true;
}

class _FakeMediaPlayer extends SwipeMediaPlayer {
  bool disposed = false;

  @override
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain}) =>
      const SizedBox.expand();

  @override
  Duration get duration => const Duration(seconds: 10);

  @override
  bool get isMuted => false;

  @override
  bool get isPlaying => true;

  @override
  bool get isReady => true;

  @override
  Future<void> open(
    String path, {
    required bool muted,
    bool loop = true,
  }) async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> play() async {}

  @override
  Duration get position => Duration.zero;

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setMuted(bool muted) async {}

  @override
  Future<void> toggleMute() async {}

  @override
  Future<void> togglePlayPause() async {}

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}
