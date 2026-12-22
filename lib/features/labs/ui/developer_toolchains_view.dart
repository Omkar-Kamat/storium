import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/updates/ui/update_install_progress_card.dart';
import 'package:storage_keeper/features/updates/ui/update_list_tile.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';

/// Labs view for checking and updating developer toolchains
/// (`UpdateSource.developer`, such as Flutter, Node, Rust, and npm globals).
class DeveloperToolchainsView extends StatefulWidget {
  /// Creates a [DeveloperToolchainsView].
  const DeveloperToolchainsView({this.controller, super.key});

  /// Optional updates controller backing toolchain checks and installs.
  final UpdatesController? controller;

  @override
  State<DeveloperToolchainsView> createState() =>
      _DeveloperToolchainsViewState();
}

class _DeveloperToolchainsViewState extends State<DeveloperToolchainsView> {
  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    if (controller != null) {
      unawaited(controller.initialize());
    }
  }

  @override
  void didUpdateWidget(covariant DeveloperToolchainsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller &&
        widget.controller != null) {
      unawaited(widget.controller!.initialize());
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller == null) {
      return const SingleChildScrollView(
        padding: EdgeInsets.all(AppSpacing.xl),
        child: AppCard(
          title: 'Developer Toolchain Updater',
          subtitle: 'Updates service is not connected.',
          child: EmptyState(
            icon: Icons.code_outlined,
            title: 'Toolchain updater unavailable',
            description:
                'Connect an UpdatesController to check and update developer toolchains.',
          ),
        ),
      );
    }

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final devUpdates = controller.developerUpdates;
        final selectedDev = devUpdates
            .where((u) => controller.selectedIds.contains(u.id))
            .toList(growable: false);
        final busy = controller.isInstalling || controller.isRunningCleanup;

        return SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppCard(
                title: 'Developer Toolchain Updater',
                subtitle:
                    'Check and update Flutter, Node.js, Rust, and global npm packages via their native toolchain commands.',
                trailing: Wrap(
                  spacing: AppSpacing.sm,
                  children: [
                    OutlinedButton.icon(
                      onPressed: controller.isChecking || busy
                          ? null
                          : () => unawaited(controller.checkNow()),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: Text(
                        controller.isChecking ? 'Checking...' : 'Check Now',
                      ),
                    ),
                    if (selectedDev.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: busy
                            ? null
                            : () => unawaited(controller.installSelected()),
                        icon: const Icon(Icons.download_outlined, size: 18),
                        label: Text('Update Selected (${selectedDev.length})'),
                      ),
                    FilledButton.icon(
                      onPressed: busy || devUpdates.isEmpty
                          ? null
                          : () => unawaited(
                              controller.installDeveloperToolchains(),
                            ),
                      icon: const Icon(Icons.system_update_alt, size: 18),
                      label: const Text('Update All Toolchains'),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (controller.isChecking) ...[
                      const LinearProgressIndicator(minHeight: 4),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    if (busy || controller.lastInstallResult != null) ...[
                      UpdateInstallProgressCard(
                        isRunning: busy,
                        progress: controller.installProgress,
                        logs: controller.liveLogs,
                        installResult: controller.lastInstallResult,
                        cleanupResult: controller.lastCleanupResult,
                        canRetry: controller.canRetryInstall,
                        onRetry: () =>
                            unawaited(controller.retryLastInstall()),
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    if (devUpdates.isEmpty)
                      const EmptyState(
                        icon: Icons.check_circle_outline,
                        title: 'No developer toolchain updates pending',
                        description:
                            'Run Check Now to inspect Flutter, Node.js, Rust, and global npm packages.',
                      )
                    else
                      for (var i = 0; i < devUpdates.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        UpdateListTile(
                          update: devUpdates[i],
                          isSelected: controller.selectedIds.contains(
                            devUpdates[i].id,
                          ),
                          enabled: !busy,
                          onToggleSelected: () =>
                              controller.toggleSelection(devUpdates[i].id),
                        ),
                      ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
