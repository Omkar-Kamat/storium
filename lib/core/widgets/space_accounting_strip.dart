import 'package:material_ui/material_ui.dart';

import '../theme/app_spacing.dart';
import '../utils/byte_formatter.dart';
import 'stat_tile.dart';

/// Displays Storium's three separate storage accounting numbers (`SAF-13`):
/// potential savings, space held in Recovery, and actual space reclaimed.
class SpaceAccountingStrip extends StatelessWidget {
  /// Creates a [SpaceAccountingStrip].
  const SpaceAccountingStrip({
    required this.potentialSavingsBytes,
    required this.heldInRecoveryBytes,
    required this.actuallyReclaimedBytes,
    this.potentialSubtitle = 'Estimated if cleaned',
    this.heldSubtitle = 'Still on disk until cleared',
    this.reclaimedSubtitle = 'Permanently cleared',
    super.key,
  });

  /// Estimated bytes that could be freed.
  final int potentialSavingsBytes;

  /// Bytes currently held in Recovery (not yet freeing disk space).
  final int heldInRecoveryBytes;

  /// Bytes actually reclaimed on disk after permanent purge.
  final int actuallyReclaimedBytes;

  /// Subtitle for the potential savings tile.
  final String potentialSubtitle;

  /// Subtitle for the held-in-Recovery tile.
  final String heldSubtitle;

  /// Subtitle for the actually-reclaimed tile.
  final String reclaimedSubtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: StatTile(
            label: 'Could be recovered',
            value: ByteFormatter.format(potentialSavingsBytes),
            icon: Icons.savings_outlined,
            subtitle: potentialSubtitle,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: StatTile(
            label: 'Held in Recovery',
            value: ByteFormatter.format(heldInRecoveryBytes),
            icon: Icons.restore_from_trash_outlined,
            subtitle: heldSubtitle,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: StatTile(
            label: 'Actually freed',
            value: ByteFormatter.format(actuallyReclaimedBytes),
            icon: Icons.cleaning_services_outlined,
            subtitle: reclaimedSubtitle,
          ),
        ),
      ],
    );
  }
}
