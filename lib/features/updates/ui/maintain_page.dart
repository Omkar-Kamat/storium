import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/features/applications/ui/applications_controller.dart';
import 'package:storage_keeper/features/applications/ui/applications_view.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';
import 'package:storage_keeper/features/updates/ui/updates_page.dart';

/// Active section inside the Maintain destination (`APP-01`–`APP-10`).
enum MaintainSection {
  /// System, Snap, and Flatpak updates.
  updates,

  /// Installed APT, Snap, Flatpak, and AppImage inventory and removal.
  applications,
}

/// Unified Maintain destination combining Updates and Applications (`APP-06`).
class MaintainPage extends StatefulWidget {
  /// Creates a [MaintainPage].
  const MaintainPage({
    this.updatesController,
    this.applicationsController,
    this.initialSection = MaintainSection.updates,
    super.key,
  });

  /// Controller for system and app updates.
  final UpdatesController? updatesController;

  /// Controller for installed applications inventory and removal.
  final ApplicationsController? applicationsController;

  /// Initial section to display.
  final MaintainSection initialSection;

  @override
  State<MaintainPage> createState() => _MaintainPageState();
}

class _MaintainPageState extends State<MaintainPage> {
  late MaintainSection _section = widget.initialSection;

  @override
  Widget build(BuildContext context) {
    final appsController = widget.applicationsController;
    if (appsController == null) {
      return UpdatesPage(
        controller: widget.updatesController,
        isMaintainMode: true,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            AppSpacing.lg,
            AppSpacing.xl,
            0,
          ),
          child: Row(
            children: [
              SegmentedButton<MaintainSection>(
                segments: const <ButtonSegment<MaintainSection>>[
                  ButtonSegment<MaintainSection>(
                    value: MaintainSection.updates,
                    icon: Icon(Icons.system_update_alt_outlined, size: 18),
                    label: Text('Updates'),
                  ),
                  ButtonSegment<MaintainSection>(
                    value: MaintainSection.applications,
                    icon: Icon(Icons.apps_outlined, size: 18),
                    label: Text('Applications'),
                  ),
                ],
                selected: <MaintainSection>{_section},
                onSelectionChanged: (selection) {
                  if (selection.isEmpty) {
                    return;
                  }
                  setState(() => _section = selection.first);
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: switch (_section) {
            MaintainSection.updates => UpdatesPage(
                controller: widget.updatesController,
                isMaintainMode: true,
              ),
            MaintainSection.applications => ApplicationsView(
                controller: appsController,
              ),
          },
        ),
      ],
    );
  }
}
