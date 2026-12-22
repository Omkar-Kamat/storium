import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// Summary metric tiles for pending updates.
class UpdateSummaryStrip extends StatelessWidget {
  /// Creates an [UpdateSummaryStrip].
  const UpdateSummaryStrip({
    required this.snapshot,
    this.includeDeveloper = true,
    super.key,
  });

  /// Snapshot used to compute summary counts and download size.
  final UpdateCheckSnapshot? snapshot;

  /// Whether developer toolchain updates are included in the summary counts.
  final bool includeDeveloper;

  @override
  Widget build(BuildContext context) {
    final current = snapshot;
    final updates = current == null
        ? const <PendingUpdate>[]
        : includeDeveloper
            ? current.updates
            : current.updates
                .where((u) => u.source != UpdateSource.developer)
                .toList(growable: false);
    final total = updates.length;
    final security = updates.where((u) => u.isSecurity).length;
    final restart = updates.where((u) => u.requiresRestart).length;
    final knownBytes = updates.fold<int>(
      0,
      (sum, u) => sum + (u.sizeBytes ?? 0),
    );
    final totalSize = current == null
        ? '—'
        : knownBytes > 0
            ? ByteFormatter.format(knownBytes)
            : (total == 0 ? '0 B' : 'Unknown');

    return Row(
      children: [
        Expanded(
          child: StatTile(
            label: 'Pending Updates',
            value: current == null ? '—' : '$total',
            subtitle: includeDeveloper
                ? 'System, Snap, Flatpak & Dev'
                : 'System, Snap & Flatpak',
            icon: Icons.system_update_alt_outlined,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: StatTile(
            label: 'Security Updates',
            value: current == null ? '—' : '$security',
            subtitle: security > 0 ? 'Recommended soon' : 'None flagged',
            icon: Icons.shield_outlined,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: StatTile(
            label: 'Restart Needed',
            value: current == null ? '—' : '$restart',
            subtitle: (current?.systemRebootRequired ?? false)
                ? 'System reboot pending'
                : 'Packages needing restart',
            icon: Icons.restart_alt_outlined,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: StatTile(
            label: 'Download Size',
            value: totalSize,
            subtitle: 'Known package sizes',
            icon: Icons.download_outlined,
          ),
        ),
      ],
    );
  }
}
