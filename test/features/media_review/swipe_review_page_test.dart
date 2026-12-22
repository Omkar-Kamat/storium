import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/features/media_review/domain/media_models.dart';
import 'package:storage_keeper/features/media_review/domain/swipe_review_models.dart';
import 'package:storage_keeper/features/media_review/domain/swipe_review_service.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_media_player.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_review_controller.dart';
import 'package:storage_keeper/features/media_review/ui/swipe_review_page.dart';

void main() {
  final validPngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );

  MediaItem buildItem(
    String name, {
    MediaType type = MediaType.photo,
    int sizeBytes = 1024 * 1024,
    int? durationMs,
  }) {
    final now = DateTime.utc(2026, 2);
    return MediaItem(
      path: '/sandbox/$name',
      name: name,
      folder: '/sandbox',
      type: type,
      sizeBytes: sizeBytes,
      modifiedAt: now,
      dateTaken: now,
      indexedAt: now,
      durationMs: durationMs,
    );
  }

  testWidgets(
      'drag left/right/down shows coloured labels, stages to Review Tray, '
      'and keyboard shortcuts + Z undo work', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final service = _FakeSwipeReviewService(validPngBytes);
    final items = <MediaItem>[
      buildItem('photo_1.png'),
      buildItem('photo_2.png', sizeBytes: 2 * 1024 * 1024),
      buildItem('photo_3.png', sizeBytes: 3 * 1024 * 1024),
      buildItem('photo_4.png', sizeBytes: 4 * 1024 * 1024),
    ];

    final controller = SwipeReviewController(
      items: items,
      service: service,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SwipeReviewPage(
          controller: controller,
          playerFactory: _FakeSwipeMediaPlayer.new,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('0 / 4'), findsOneWidget);
    expect(find.text('Moved to Recovery: 0 B'), findsOneWidget);
    expect(find.text('photo_1.png'), findsOneWidget);

    // Drag left partway to verify DELETE coloured label appears
    final topCardFinder = find.byKey(const ValueKey<String>('/sandbox/photo_1.png'));
    final dragLeft = await tester.startGesture(tester.getCenter(topCardFinder));
    await dragLeft.moveBy(const Offset(-90, 0));
    await tester.pump();
    expect(find.text('DELETE'), findsOneWidget);

    // Complete left drag -> staged in Review Tray, NOT deleted yet
    await dragLeft.moveBy(const Offset(-80, 0));
    await dragLeft.up();
    await tester.pumpAndSettle();

    expect(find.text('1 / 4'), findsOneWidget);
    expect(find.text('Review Tray (1)'), findsOneWidget);
    expect(find.text('Moved to Recovery: 1.0 MB'), findsOneWidget);
    expect(service.confirmedBatches, isEmpty);

    // Keyboard ArrowRight -> Keep photo_2
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    expect(controller.keptCount, 1);

    // Keyboard ArrowDown -> Decide later photo_3
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('3 / 4'), findsOneWidget);
    expect(controller.laterItems, hasLength(1));

    // Keyboard Z -> One-step undo restores photo_3
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    expect(find.text('photo_3.png'), findsOneWidget);

    // Click Confirm delete all -> invokes Safe Trash service
    await tester.tap(find.text('Confirm delete all'));
    await tester.pumpAndSettle();

    expect(service.confirmedBatches, hasLength(1));
    expect(service.confirmedBatches.first, equals(<String>['/sandbox/photo_1.png']));
    expect(find.text('Review Tray (0)'), findsOneWidget);
    expect(
      find.textContaining('Moved 1 item(s) (1.0 MB) to Safe Trash.'),
      findsOneWidget,
    );
  });

  testWidgets('video card autoplays muted with tap to unmute & scrubber, '
      'and audio card shows small player', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final createdPlayers = <_FakeSwipeMediaPlayer>[];
    final service = _FakeSwipeReviewService(validPngBytes);
    final items = <MediaItem>[
      buildItem(
        'clip.mp4',
        type: MediaType.video,
        durationMs: 12000,
      ),
      buildItem(
        'voice.mp3',
        type: MediaType.audio,
        durationMs: 30000,
      ),
    ];

    final controller = SwipeReviewController(
      items: items,
      service: service,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SwipeReviewPage(
          controller: controller,
          playerFactory: () {
            final p = _FakeSwipeMediaPlayer();
            createdPlayers.add(p);
            return p;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Video autoplays muted
    expect(createdPlayers, hasLength(1));
    expect(createdPlayers.first.isMuted, isTrue);
    expect(createdPlayers.first.isPlaying, isTrue);
    expect(find.text('Muted · Tap to unmute'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);

    // Tap to unmute
    await tester.tap(find.text('Muted · Tap to unmute'));
    await tester.pump();
    expect(createdPlayers.first.isMuted, isFalse);
    expect(find.text('Sound on'), findsOneWidget);

    // Advance to audio card
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();

    expect(createdPlayers, hasLength(2));
    expect(createdPlayers.last.isMuted, isFalse);
    expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
  });
}

class _FakeSwipeReviewService implements SwipeReviewService {
  _FakeSwipeReviewService(this.imageBytes);

  final Uint8List imageBytes;
  final List<List<String>> confirmedBatches = <List<String>>[];

  @override
  Future<Uint8List?> loadFullImageBytes(MediaItem item) async => imageBytes;

  @override
  Future<Uint8List?> loadThumbnailBytes(MediaItem item) async =>
      item.type == MediaType.audio ? null : imageBytes;

  @override
  Future<SwipeTrashResult> confirmDeleteAll(List<MediaItem> items) async {
    final paths = items.map((e) => e.path).toList(growable: false);
    confirmedBatches.add(paths);
    final total = items.fold<int>(0, (sum, item) => sum + item.sizeBytes);
    return SwipeTrashResult(
      trashedPaths: paths,
      failedPaths: const <String>[],
      bytesMovedToTrash: total,
    );
  }
}

class _FakeSwipeMediaPlayer extends SwipeMediaPlayer {
  bool _isMuted = true;
  bool _isPlaying = false;
  bool _isReady = false;
  Duration _position = const Duration(seconds: 2);
  final Duration _duration = const Duration(seconds: 12);

  @override
  bool get isMuted => _isMuted;

  @override
  bool get isPlaying => _isPlaying;

  @override
  Duration get position => _position;

  @override
  Duration get duration => _duration;

  @override
  bool get isReady => _isReady;

  @override
  Future<void> open(
    String path, {
    required bool muted,
    bool loop = true,
  }) async {
    _isMuted = muted;
    _isPlaying = true;
    _isReady = true;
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
  Future<void> seek(Duration position) async {
    _position = position;
    notifyListeners();
  }

  @override
  Future<void> setMuted(bool muted) async {
    _isMuted = muted;
    notifyListeners();
  }

  @override
  Future<void> toggleMute() => setMuted(!_isMuted);

  @override
  Future<void> togglePlayPause() => _isPlaying ? pause() : play();

  @override
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain}) {
    return const ColoredBox(color: Colors.black54);
  }
}
