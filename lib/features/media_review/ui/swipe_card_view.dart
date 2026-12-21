import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/media_models.dart';
import '../domain/swipe_review_models.dart';
import 'swipe_media_player.dart';

/// Renders a single media card in the Swipe Review stack (photo, video, or audio)
/// with optional drag-decision stamp and inline playback controls.
class SwipeCardView extends StatefulWidget {
  /// Creates a [SwipeCardView].
  const SwipeCardView({
    required this.item,
    required this.isTopCard,
    required this.playerFactory,
    this.preloadedBytes,
    this.isPreloading = false,
    this.dragDecision,
    this.dragIntensity = 0.0,
    super.key,
  });

  /// Media item displayed on this card.
  final MediaItem item;

  /// Whether this card is currently the active top card in the stack.
  final bool isTopCard;

  /// Factory creating [SwipeMediaPlayer] for video and audio cards.
  final SwipeMediaPlayerFactory playerFactory;

  /// Preloaded full-resolution photo bytes or poster/cover thumbnail bytes.
  final Uint8List? preloadedBytes;

  /// Whether [preloadedBytes] is still loading.
  final bool isPreloading;

  /// Active drag decision when the user is dragging the card.
  final SwipeDecision? dragDecision;

  /// Normalized drag progress (`0.0` to `1.0`) controlling stamp opacity.
  final double dragIntensity;

  @override
  State<SwipeCardView> createState() => _SwipeCardViewState();
}

class _SwipeCardViewState extends State<SwipeCardView> {
  SwipeMediaPlayer? _player;
  String? _openedPath;

  bool get _needsPlayer =>
      widget.isTopCard &&
      (widget.item.type == MediaType.video ||
          widget.item.type == MediaType.audio);

  @override
  void initState() {
    super.initState();
    _syncPlayer();
  }

  @override
  void didUpdateWidget(covariant SwipeCardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.path != widget.item.path ||
        oldWidget.isTopCard != widget.isTopCard) {
      _syncPlayer();
    }
  }

  void _syncPlayer() {
    if (!_needsPlayer) {
      if (_player != null) {
        _player!.dispose();
        _player = null;
        _openedPath = null;
      }
      return;
    }

    if (_openedPath == widget.item.path && _player != null) {
      return;
    }

    _player?.dispose();
    final player = widget.playerFactory();
    _player = player;
    _openedPath = widget.item.path;

    // Videos autoplay muted; audio starts unmuted.
    final startMuted = widget.item.type == MediaType.video;
    player.open(
      widget.item.path,
      muted: startMuted,
      loop: widget.item.type == MediaType.video,
    );
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      elevation: widget.isTopCard ? 10 : 3,
      borderRadius: BorderRadius.circular(20),
      color: colorScheme.surface,
      clipBehavior: Clip.antiAlias,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: colorScheme.outlineVariant.withValues(alpha: 0.7),
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildMediaBody(theme, colorScheme),
            if (widget.dragDecision != null && widget.dragIntensity > 0.04)
              _SwipeDecisionStamp(
                decision: widget.dragDecision!,
                opacity: widget.dragIntensity.clamp(0.0, 1.0),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _buildFooter(theme, colorScheme),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMediaBody(ThemeData theme, ColorScheme colorScheme) {
    switch (widget.item.type) {
      case MediaType.photo:
        return _buildPhotoBody(colorScheme);
      case MediaType.video:
        return _buildVideoBody(theme, colorScheme);
      case MediaType.audio:
        return _buildAudioBody(theme, colorScheme);
    }
  }

  Widget _buildPhotoBody(ColorScheme colorScheme) {
    final bytes = widget.preloadedBytes;
    if (bytes != null && bytes.isNotEmpty) {
      return Container(
        color: Colors.black,
        padding: const EdgeInsets.only(bottom: 72),
        child: Image.memory(
          bytes,
          fit: BoxFit.contain,
          gaplessPlayback: true,
        ),
      );
    }

    return Container(
      color: colorScheme.surfaceContainerHighest,
      child: Center(
        child: widget.isPreloading
            ? const CircularProgressIndicator()
            : Icon(
                Icons.photo_outlined,
                size: 72,
                color: colorScheme.onSurfaceVariant,
              ),
      ),
    );
  }

  Widget _buildVideoBody(ThemeData theme, ColorScheme colorScheme) {
    final player = _player;
    final posterBytes = widget.preloadedBytes;

    return Container(
      color: Colors.black,
      padding: const EdgeInsets.only(bottom: 78),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (posterBytes != null && posterBytes.isNotEmpty)
            Image.memory(
              posterBytes,
              fit: BoxFit.contain,
              gaplessPlayback: true,
            ),
          if (player != null)
            ListenableBuilder(
              listenable: player,
              builder: (context, _) {
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: player.toggleMute,
                      child: player.buildVideoSurface(),
                    ),
                    Positioned(
                      top: AppSpacing.md,
                      right: AppSpacing.md,
                      child: _MutePill(
                        isMuted: player.isMuted,
                        onTap: player.toggleMute,
                      ),
                    ),
                    Positioned(
                      left: AppSpacing.md,
                      right: AppSpacing.md,
                      bottom: AppSpacing.sm,
                      child: _PlaybackScrubberBar(player: player),
                    ),
                  ],
                );
              },
            )
          else
            Center(
              child: Icon(
                Icons.videocam_outlined,
                size: 64,
                color: Colors.white.withValues(alpha: 0.7),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAudioBody(ThemeData theme, ColorScheme colorScheme) {
    final player = _player;
    final coverBytes = widget.preloadedBytes;

    return Container(
      color: colorScheme.surfaceContainerLow,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.xl,
        AppSpacing.xl,
        96,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            padding: const EdgeInsets.all(AppSpacing.lg),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: colorScheme.outlineVariant),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 112,
                  height: 112,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: coverBytes != null && coverBytes.isNotEmpty
                      ? Image.memory(
                          coverBytes,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                        )
                      : Icon(
                          Icons.graphic_eq_rounded,
                          size: 56,
                          color: colorScheme.primary,
                        ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  widget.item.name,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  widget.item.durationLabel ?? 'Audio clip',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                if (player != null)
                  ListenableBuilder(
                    listenable: player,
                    builder: (context, _) {
                      return _PlaybackScrubberBar(
                        player: player,
                        showMuteToggle: true,
                        lightSurface: true,
                      );
                    },
                  )
                else
                  Text(
                    'Ready to play',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFooter(ThemeData theme, ColorScheme colorScheme) {
    final details = <String>[
      widget.item.type.singularLabel,
      ByteFormatter.format(widget.item.sizeBytes),
      if (widget.item.dimensionsLabel != null) widget.item.dimensionsLabel!,
      if (widget.item.durationLabel != null) widget.item.durationLabel!,
    ];

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            colorScheme.surface.withValues(alpha: 0.90),
            colorScheme.surface,
          ],
        ),
        border: Border(
          top: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.item.name,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '${details.join(' · ')} · ${widget.item.folder}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MutePill extends StatelessWidget {
  const _MutePill({
    required this.isMuted,
    required this.onTap,
  });

  final bool isMuted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.65),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 6,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                size: 16,
                color: Colors.white,
              ),
              const SizedBox(width: 6),
              Text(
                isMuted ? 'Muted · Tap to unmute' : 'Sound on',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaybackScrubberBar extends StatelessWidget {
  const _PlaybackScrubberBar({
    required this.player,
    this.showMuteToggle = false,
    this.lightSurface = false,
  });

  final SwipeMediaPlayer player;
  final bool showMuteToggle;
  final bool lightSurface;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totalMs = player.duration.inMilliseconds;
    final posMs = player.position.inMilliseconds.clamp(
      0,
      totalMs > 0 ? totalMs : 1,
    );
    final fgColor = lightSurface ? theme.colorScheme.onSurface : Colors.white;
    final bgColor = lightSurface
        ? theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.8)
        : Colors.black.withValues(alpha: 0.62);

    // Absorb horizontal pan gestures on the scrubber so seeking doesn't
    // accidentally swipe the card away.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) {},
      onHorizontalDragUpdate: (_) {},
      onVerticalDragStart: (_) {},
      onVerticalDragUpdate: (_) {},
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: 4,
        ),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: player.isPlaying ? 'Pause' : 'Play',
              onPressed: player.togglePlayPause,
              icon: Icon(
                player.isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
                color: fgColor,
              ),
            ),
            Text(
              _formatDuration(player.position),
              style: TextStyle(
                color: fgColor,
                fontSize: 12,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Expanded(
              child: Slider(
                value: totalMs > 0 ? posMs / totalMs : 0.0,
                onChanged: totalMs > 0
                    ? (fraction) {
                        final targetMs = (fraction * totalMs).round();
                        player.seek(Duration(milliseconds: targetMs));
                      }
                    : null,
              ),
            ),
            Text(
              _formatDuration(player.duration),
              style: TextStyle(
                color: fgColor,
                fontSize: 12,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (showMuteToggle)
              IconButton(
                tooltip: player.isMuted ? 'Unmute' : 'Mute',
                onPressed: player.toggleMute,
                icon: Icon(
                  player.isMuted
                      ? Icons.volume_off_rounded
                      : Icons.volume_up_rounded,
                  color: fgColor,
                  size: 20,
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _formatDuration(Duration d) {
    final totalSeconds = d.inSeconds;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}

class _SwipeDecisionStamp extends StatelessWidget {
  const _SwipeDecisionStamp({
    required this.decision,
    required this.opacity,
  });

  final SwipeDecision decision;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final (label, color, alignment, angle) = switch (decision) {
      SwipeDecision.delete => (
          'DELETE',
          const Color(0xFFDC2626),
          Alignment.topRight,
          0.18,
        ),
      SwipeDecision.keep => (
          'KEEP',
          const Color(0xFF16A34A),
          Alignment.topLeft,
          -0.18,
        ),
      SwipeDecision.later => (
          'DECIDE LATER',
          const Color(0xFFD97706),
          Alignment.topCenter,
          0.0,
        ),
      SwipeDecision.filed => (
          'FILE',
          const Color(0xFF2B6CB0),
          Alignment.topLeft,
          -0.12,
        ),
    };

    return IgnorePointer(
      child: Opacity(
        opacity: opacity,
        child: Align(
          alignment: alignment,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Transform.rotate(
              angle: angle,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: color, width: 3),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.8,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
