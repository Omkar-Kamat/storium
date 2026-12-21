import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Abstraction for inline video and audio playback inside Swipe Review cards.
abstract class SwipeMediaPlayer extends ChangeNotifier {
  /// Whether playback is currently muted.
  bool get isMuted;

  /// Whether playback is currently active.
  bool get isPlaying;

  /// Current playback position.
  Duration get position;

  /// Total media duration, if known.
  Duration get duration;

  /// Whether the media has finished loading and is ready to display/play.
  bool get isReady;

  /// Opens [path] and begins playback.
  Future<void> open(
    String path, {
    required bool muted,
    bool loop = true,
  });

  /// Starts or resumes playback.
  Future<void> play();

  /// Pauses playback.
  Future<void> pause();

  /// Toggles between playing and paused.
  Future<void> togglePlayPause();

  /// Sets mute state.
  Future<void> setMuted(bool muted);

  /// Toggles mute state.
  Future<void> toggleMute();

  /// Seeks to [position].
  Future<void> seek(Duration position);

  /// Builds the video rendering surface for video items.
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain});
}

/// Factory creating [SwipeMediaPlayer] instances for cards.
typedef SwipeMediaPlayerFactory = SwipeMediaPlayer Function();

/// Default [SwipeMediaPlayerFactory] backed by `media_kit`.
SwipeMediaPlayer defaultSwipeMediaPlayerFactory() => MediaKitSwipeMediaPlayer();

/// `media_kit`-backed [SwipeMediaPlayer] for Linux desktop video and audio.
class MediaKitSwipeMediaPlayer extends SwipeMediaPlayer {
  /// Creates a [MediaKitSwipeMediaPlayer].
  MediaKitSwipeMediaPlayer()
      : _player = Player(),
        _subscriptions = <StreamSubscription<dynamic>>[] {
    _videoController = VideoController(_player);
    _subscriptions.addAll(<StreamSubscription<dynamic>>[
      _player.stream.playing.listen((value) {
        if (_isPlaying != value) {
          _isPlaying = value;
          notifyListeners();
        }
      }),
      _player.stream.position.listen((value) {
        _position = value;
        notifyListeners();
      }),
      _player.stream.duration.listen((value) {
        if (_duration != value) {
          _duration = value;
          notifyListeners();
        }
      }),
      _player.stream.volume.listen((value) {
        final nextMuted = value <= 0.01;
        if (_isMuted != nextMuted) {
          _isMuted = nextMuted;
          notifyListeners();
        }
      }),
    ]);
  }

  final Player _player;
  late final VideoController _videoController;
  final List<StreamSubscription<dynamic>> _subscriptions;

  bool _isMuted = true;
  bool _isPlaying = false;
  bool _isReady = false;
  bool _isDisposed = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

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
    if (_isDisposed) {
      return;
    }
    _isMuted = muted;
    await _player.setVolume(muted ? 0.0 : 100.0);
    await _player.setPlaylistMode(
      loop ? PlaylistMode.single : PlaylistMode.none,
    );
    await _player.open(Media(path));
    if (!_isDisposed) {
      _isReady = true;
      notifyListeners();
    }
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> togglePlayPause() => _player.playOrPause();

  @override
  Future<void> setMuted(bool muted) async {
    _isMuted = muted;
    await _player.setVolume(muted ? 0.0 : 100.0);
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  Future<void> toggleMute() => setMuted(!_isMuted);

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain}) {
    return Video(
      controller: _videoController,
      fit: fit,
      controls: (_) => const SizedBox.shrink(),
    );
  }

  @override
  void dispose() {
    if (_isDisposed) {
      return;
    }
    _isDisposed = true;
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _player.dispose();
    super.dispose();
  }
}
