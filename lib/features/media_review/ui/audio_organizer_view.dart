import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../domain/audio_organizer_models.dart';
import 'audio_organizer_controller.dart';
import 'swipe_media_player.dart';

/// Audio Organizer view: group by artist/album/podcasts/voice notes,
/// flag duplicates & low-quality copies, play before deciding, and file or
/// move to Safe Trash.
class AudioOrganizerView extends StatefulWidget {
  /// Creates an [AudioOrganizerView].
  const AudioOrganizerView({
    required this.controller,
    required this.playerFactory,
    this.onPickDestinationFolder,
    super.key,
  });

  /// Controller managing audio scan and actions.
  final AudioOrganizerController controller;

  /// Player factory for inline playback before deciding.
  final SwipeMediaPlayerFactory playerFactory;

  /// Optional callback to pick a destination folder when filing tracks.
  final Future<String?> Function()? onPickDestinationFolder;

  @override
  State<AudioOrganizerView> createState() => _AudioOrganizerViewState();
}

class _AudioOrganizerViewState extends State<AudioOrganizerView> {
  SwipeMediaPlayer? _player;
  AudioTrackItem? _playingTrack;

  @override
  void initState() {
    super.initState();
    if (!widget.controller.isInitialized) {
      widget.controller.initialize();
    }
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  Future<void> _playTrack(AudioTrackItem track) async {
    _player ??= widget.playerFactory();
    final player = _player!;
    if (_playingTrack?.path == track.path && player.isPlaying) {
      await player.pause();
      return;
    }
    setState(() {
      _playingTrack = track;
    });
    widget.controller.setActivePlayingPath(track.path);
    await player.open(track.path, muted: false, loop: false);
    await player.play();
  }

  Future<void> _confirmDelete(List<AudioTrackItem> items) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Move Audio to Safe Trash?'),
        content: Text(
          items.length == 1
              ? 'Move "${items.first.name}" to Safe Trash? You can restore it anytime within the retention window.'
              : 'Move ${items.length} audio files to Safe Trash? You can restore them anytime.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Move to Safe Trash'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.controller.moveToTrash(items);
    }
  }

  Future<void> _fileTrack(AudioTrackItem track) async {
    final picker = widget.onPickDestinationFolder;
    if (picker == null) {
      return;
    }
    final dest = await picker();
    if (dest != null && dest.isNotEmpty) {
      await widget.controller.moveToFolder(
        <AudioTrackItem>[track],
        destinationDir: dest,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable?>[widget.controller, _player]),
      builder: (context, _) {
        final ctrl = widget.controller;
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final groups = ctrl.groupedTracks;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final mode in AudioGroupingMode.values)
                  ChoiceChip(
                    label: Text(
                      mode == AudioGroupingMode.flagged
                          ? '${mode.label} (${ctrl.duplicateCount + ctrl.lowQualityCount})'
                          : mode.label,
                    ),
                    selected: ctrl.groupingMode == mode,
                    onSelected: (_) => ctrl.setGroupingMode(mode),
                  ),
                const SizedBox(width: AppSpacing.sm),
                OutlinedButton.icon(
                  onPressed: ctrl.isScanning ? null : ctrl.scan,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(ctrl.isScanning ? 'Scanning...' : 'Rescan'),
                ),
                if (ctrl.canUndo)
                  TextButton.icon(
                    onPressed: ctrl.undoLastAction,
                    icon: const Icon(Icons.undo, size: 18),
                    label: const Text('Undo'),
                  ),
              ],
            ),
            if (ctrl.errorMessage != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                ctrl.errorMessage!,
                style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ],
            if (ctrl.statusMessage != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                ctrl.statusMessage!,
                style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.primary),
              ),
            ],
            if (_playingTrack != null && _player != null) ...[
              const SizedBox(height: AppSpacing.md),
              _InlineAudioPlayerBar(
                track: _playingTrack!,
                player: _player!,
                onClose: () {
                  _player?.pause();
                  setState(() => _playingTrack = null);
                },
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: ctrl.isScanning
                  ? const Center(child: CircularProgressIndicator())
                  : groups.isEmpty
                      ? const AppCard(
                          child: EmptyState(
                            icon: Icons.audiotrack_outlined,
                            title: 'No audio files in this view',
                            description:
                                'Try another grouping tab or scan folders containing music, podcasts, or voice notes.',
                          ),
                        )
                      : ListView.builder(
                          itemCount: groups.length,
                          itemBuilder: (context, index) {
                            final group = groups[index];
                            return Padding(
                              padding: const EdgeInsets.only(bottom: AppSpacing.md),
                              child: AppCard(
                                title: group.title,
                                subtitle:
                                    '${group.items.length} track(s) · ${ByteFormatter.format(group.totalBytes)}',
                                child: Column(
                                  children: [
                                    for (final track in group.items)
                                      _AudioTrackRow(
                                        track: track,
                                        isPlaying:
                                            _playingTrack?.path == track.path &&
                                                (_player?.isPlaying ?? false),
                                        onPlayPause: () => _playTrack(track),
                                        onFile: widget.onPickDestinationFolder != null
                                            ? () => _fileTrack(track)
                                            : null,
                                        onDelete: () =>
                                            _confirmDelete(<AudioTrackItem>[track]),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        );
      },
    );
  }
}

class _InlineAudioPlayerBar extends StatelessWidget {
  const _InlineAudioPlayerBar({
    required this.track,
    required this.player,
    required this.onClose,
  });

  final AudioTrackItem track;
  final SwipeMediaPlayer player;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final durationMs = player.duration.inMilliseconds;
    final posMs = player.position.inMilliseconds.clamp(
      0,
      durationMs > 0 ? durationMs : 1,
    );

    return AppCard(
      child: Row(
        children: [
          IconButton(
            onPressed: player.togglePlayPause,
            icon: Icon(player.isPlaying ? Icons.pause_circle : Icons.play_circle),
            iconSize: 32,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.displayTitle,
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Slider(
                  value: durationMs > 0 ? posMs.toDouble() : 0,
                  max: durationMs > 0 ? durationMs.toDouble() : 1,
                  onChanged: durationMs > 0
                      ? (v) => player.seek(Duration(milliseconds: v.round()))
                      : null,
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: player.toggleMute,
            icon: Icon(player.isMuted ? Icons.volume_off : Icons.volume_up),
          ),
          IconButton(
            onPressed: onClose,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}

class _AudioTrackRow extends StatelessWidget {
  const _AudioTrackRow({
    required this.track,
    required this.isPlaying,
    required this.onPlayPause,
    required this.onDelete,
    this.onFile,
  });

  final AudioTrackItem track;
  final bool isPlaying;
  final VoidCallback onPlayPause;
  final VoidCallback? onFile;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final details = <String>[
      track.category.label,
      ByteFormatter.format(track.sizeBytes),
      if (track.bitrateKbps != null) '${track.bitrateKbps} kbps',
      if (track.durationMs != null) _formatDuration(track.durationMs!),
    ];

    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: IconButton(
        tooltip: isPlaying ? 'Pause' : 'Play to preview',
        icon: Icon(isPlaying ? Icons.pause_circle_filled : Icons.play_circle_outline),
        onPressed: onPlayPause,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              track.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (track.isDuplicate) ...[
            const SizedBox(width: AppSpacing.xs),
            Chip(
              label: Text(
                track.isSuggestedKeepInDuplicateGroup
                    ? 'Keep Suggested'
                    : 'Duplicate',
              ),
              visualDensity: VisualDensity.compact,
              backgroundColor: track.isSuggestedKeepInDuplicateGroup
                  ? colorScheme.primaryContainer
                  : colorScheme.errorContainer,
            ),
          ],
          if (track.isLowQuality) ...[
            const SizedBox(width: AppSpacing.xs),
            Chip(
              label: Text(track.lowQualityReason ?? 'Low Quality'),
              visualDensity: VisualDensity.compact,
              backgroundColor: colorScheme.tertiaryContainer,
            ),
          ],
        ],
      ),
      subtitle: Text(details.join(' · ')),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onFile != null)
            IconButton(
              tooltip: 'File to folder',
              icon: const Icon(Icons.drive_file_move_outlined),
              onPressed: onFile,
            ),
          IconButton(
            tooltip: 'Move to Safe Trash',
            icon: const Icon(Icons.delete_outline),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }

  static String _formatDuration(int ms) {
    final totalSec = ms ~/ 1000;
    final min = totalSec ~/ 60;
    final sec = totalSec % 60;
    return '$min:${sec.toString().padLeft(2, '0')}';
  }
}
