import 'package:material_ui/material_ui.dart';

import '../domain/duplicate_models.dart';
import 'best_copy_group_card.dart';
import 'duplicate_controller.dart';

/// Displays a single [DuplicateGroup] with its copies arranged side by side.
class DuplicateGroupCard extends StatelessWidget {
  /// Creates a [DuplicateGroupCard].
  const DuplicateGroupCard({
    required this.group,
    required this.controller,
    super.key,
  });

  /// Duplicate or similar-photo group to display.
  final DuplicateGroup group;

  /// Controller managing Keep selection, removal toggles, and thumbnails.
  final DuplicateController controller;

  @override
  Widget build(BuildContext context) {
    return BestCopyGroupCard(
      group: group,
      keepPath: controller.keepPathFor(group),
      isSelectedForRemoval: controller.isSelectedForRemoval,
      thumbnailFor: controller.thumbnailFor,
      onSetKeepPath: (path) => controller.setKeepPath(group, path),
      onToggleRemoval: (path, selected) =>
          controller.toggleRemoval(group, path, selected),
      onShowInFolder: controller.showInFolder,
    );
  }
}
