import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../media_review/ui/swipe_media_player.dart';
import '../domain/file_inbox_models.dart';

/// Inline video/audio playback widget powered by [SwipeMediaPlayer].
class InboxMediaPlayerView extends StatefulWidget {
  /// Creates an [InboxMediaPlayerView].
  const InboxMediaPlayerView({
    required this.item,
    required this.playerFactory,
    this.coverArtBytes,
    this.autoPlay = true,
    this.startMuted = true,
    super.key,
  });

  /// Video or audio item to play.
  final FileInboxItem item;

  /// Factory creating a [SwipeMediaPlayer] instance.
  final SwipeMediaPlayerFactory playerFactory;

  /// Optional embedded cover art or poster frame bytes.
  final Uint8List? coverArtBytes;

  /// Whether playback starts automatically when opened.
  final bool autoPlay;

  /// Whether playback starts muted.
  final bool startMuted;

  @override
  State<InboxMediaPlayerView> createState() => _InboxMediaPlayerViewState();
}

class _InboxMediaPlayerViewState extends State<InboxMediaPlayerView> {
  late SwipeMediaPlayer _player;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  void _initPlayer() {
    _player = widget.playerFactory();
    _player.open(
      widget.item.path,
      muted: widget.startMuted,
      loop: widget.item.kind == FileInboxKind.video,
    );
    if (!widget.autoPlay) {
      _player.pause();
    }
  }

  @override
  void didUpdateWidget(covariant InboxMediaPlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.path != widget.item.path) {
      _player.dispose();
      _initPlayer();
    }
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isVideo = widget.item.kind == FileInboxKind.video;

    return ListenableBuilder(
      listenable: _player,
      builder: (context, _) {
        final durationMs = _player.duration.inMilliseconds;
        final positionMs = _player.position.inMilliseconds.clamp(
          0,
          durationMs > 0 ? durationMs : 1,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: isVideo
                  ? ColoredBox(
                      color: Colors.black,
                      child: _player.buildVideoSurface(),
                    )
                  : Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.coverArtBytes != null &&
                              widget.coverArtBytes!.isNotEmpty)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.memory(
                                widget.coverArtBytes!,
                                width: 140,
                                height: 140,
                                fit: BoxFit.cover,
                              ),
                            )
                          else
                            Container(
                              width: 112,
                              height: 112,
                              decoration: BoxDecoration(
                                color: colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Icon(
                                Icons.audiotrack_rounded,
                                size: 52,
                                color: colorScheme.onPrimaryContainer,
                              ),
                            ),
                          const SizedBox(height: AppSpacing.md),
                          Text(
                            widget.item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ],
                      ),
                    ),
            ),
            Container(
              color: colorScheme.surfaceContainerLow,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: _player.isPlaying ? 'Pause' : 'Play',
                    icon: Icon(
                      _player.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                    ),
                    onPressed: _player.togglePlayPause,
                  ),
                  IconButton(
                    tooltip: _player.isMuted ? 'Unmute' : 'Mute',
                    icon: Icon(
                      _player.isMuted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                    ),
                    onPressed: _player.toggleMute,
                  ),
                  Expanded(
                    child: Slider(
                      value: durationMs > 0 ? positionMs.toDouble() : 0,
                      max: durationMs > 0 ? durationMs.toDouble() : 1,
                      onChanged: durationMs > 0
                          ? (value) => _player.seek(
                              Duration(milliseconds: value.round()),
                            )
                          : null,
                    ),
                  ),
                  Text(
                    '${_formatDuration(_player.position)} / ${_formatDuration(_player.duration)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
