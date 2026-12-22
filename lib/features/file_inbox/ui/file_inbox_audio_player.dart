import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../media_review/ui/swipe_media_player.dart';

/// Compact inline audio player rendered inside audio rows in the File Inbox.
class FileInboxAudioPlayer extends StatefulWidget {
  /// Creates a [FileInboxAudioPlayer].
  const FileInboxAudioPlayer({
    required this.filePath,
    required this.isActive,
    required this.onActivate,
    required this.onDeactivate,
    this.playerFactory = defaultSwipeMediaPlayerFactory,
    super.key,
  });

  /// Absolute path to the audio file.
  final String filePath;

  /// Whether this row is currently the active audio player.
  final bool isActive;

  /// Called when the user clicks Play on an inactive row.
  final VoidCallback onActivate;

  /// Called when the user pauses/stops playback.
  final VoidCallback onDeactivate;

  /// Factory creating [SwipeMediaPlayer] instances.
  final SwipeMediaPlayerFactory playerFactory;

  @override
  State<FileInboxAudioPlayer> createState() => _FileInboxAudioPlayerState();
}

class _FileInboxAudioPlayerState extends State<FileInboxAudioPlayer> {
  SwipeMediaPlayer? _player;

  @override
  void didUpdateWidget(covariant FileInboxAudioPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _startPlayer();
    } else if (!widget.isActive && oldWidget.isActive) {
      _disposePlayer();
    } else if (widget.isActive && widget.filePath != oldWidget.filePath) {
      _disposePlayer();
      _startPlayer();
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.isActive) {
      _startPlayer();
    }
  }

  @override
  void dispose() {
    _disposePlayer();
    super.dispose();
  }

  void _startPlayer() {
    final player = widget.playerFactory();
    player.addListener(_onPlayerChanged);
    _player = player;
    player.open(widget.filePath, muted: false, loop: false);
  }

  void _disposePlayer() {
    final player = _player;
    if (player != null) {
      player.removeListener(_onPlayerChanged);
      player.dispose();
      _player = null;
    }
  }

  void _onPlayerChanged() {
    if (mounted) {
      setState(() {});
    }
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
    final player = _player;

    if (!widget.isActive || player == null) {
      return OutlinedButton.icon(
        onPressed: widget.onActivate,
        icon: const Icon(Icons.play_arrow_rounded, size: 16),
        label: const Text('Play'),
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.compact,
            vertical: 0,
          ),
        ),
      );
    }

    final totalMs = player.duration.inMilliseconds;
    final posMs = player.position.inMilliseconds.clamp(
      0,
      totalMs > 0 ? totalMs : 1,
    );

    return Container(
      constraints: const BoxConstraints(maxWidth: 260),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: player.isPlaying ? 'Pause' : 'Play',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            onPressed: () {
              if (player.isPlaying) {
                player.pause();
              } else {
                player.play();
              }
            },
            icon: Icon(
              player.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
              ),
              child: Slider(
                value: totalMs > 0 ? posMs / totalMs : 0,
                onChanged: totalMs > 0
                    ? (fraction) {
                        player.seek(
                          Duration(milliseconds: (totalMs * fraction).round()),
                        );
                      }
                    : null,
              ),
            ),
          ),
          Text(
            totalMs > 0
                ? '${_formatDuration(player.position)} / ${_formatDuration(player.duration)}'
                : _formatDuration(player.position),
            style: theme.textTheme.labelSmall?.copyWith(
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          IconButton(
            tooltip: 'Stop',
            iconSize: 16,
            visualDensity: VisualDensity.compact,
            onPressed: widget.onDeactivate,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}
