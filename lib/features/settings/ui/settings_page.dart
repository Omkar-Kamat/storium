import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/auth/admin_session_models.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/auto_care/ui/auto_care_card.dart';
import 'package:storage_keeper/features/auto_care/ui/auto_care_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_models.dart';

import 'learned_preferences_card.dart';
import 'settings_controller.dart';

/// Settings screen for desktop notifications, system tray, startup behaviour,
/// and Safe Trash retention.
class SettingsPage extends StatefulWidget {
  /// Creates the [SettingsPage].
  const SettingsPage({
    this.controller,
    this.autoCareController,
    this.developerController,
    this.onOpenPlaces,
    this.onOpenLabs,
    this.initialSection,
    super.key,
  });

  /// Optional controller backing the Settings screen.
  final SettingsController? controller;

  /// Optional controller for optional Auto Care switches.
  final AutoCareController? autoCareController;

  /// Optional controller for choosing development folders (enables Project Hibernation).
  final DeveloperController? developerController;

  /// Optional callback to open the Places screen (favourites & protected locations).
  final VoidCallback? onOpenPlaces;

  /// Optional callback to open the hidden Labs area.
  final VoidCallback? onOpenLabs;

  /// Optional section to scroll into view when opened via fast navigation.
  final SettingsSection? initialSection;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const List<int> _retentionOptions = <int>[7, 14, 30, 60, 90];

  final Map<SettingsSection, GlobalKey> _sectionKeys =
      <SettingsSection, GlobalKey>{
        for (final section in SettingsSection.values) section: GlobalKey(),
      };

  @override
  void initState() {
    super.initState();
    widget.controller?.initialize();
    widget.autoCareController?.initialize();
    widget.developerController?.initialize();
    _scheduleScrollToSection(widget.initialSection);
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSection != null &&
        widget.initialSection != oldWidget.initialSection) {
      _scheduleScrollToSection(widget.initialSection);
    }
  }

  void _scheduleScrollToSection(SettingsSection? section) {
    if (section == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final targetContext = _sectionKeys[section]?.currentContext;
      if (targetContext != null) {
        final disableAnimations = MediaQuery.disableAnimationsOf(context);
        Scrollable.ensureVisible(
          targetContext,
          duration: disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: 0.1,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = widget.controller;

    if (controller == null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Settings', style: theme.textTheme.headlineMedium),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Notifications, system tray, staging retention, and local-only privacy preferences.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.lg),
            const AppCard(
              title: 'Settings unavailable',
              subtitle: 'No settings controller is connected.',
              child: EmptyState.disconnected(
                icon: Icons.settings_outlined,
                title: 'Preferences unavailable',
                description: 'Connect a SettingsController to manage preferences.',
              ),
            ),
            if (widget.onOpenLabs != null) ...[
              const SizedBox(height: AppSpacing.lg),
              _buildLabsCard(widget.onOpenLabs!),
            ],
          ],
        ),
      );
    }

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Settings', style: theme.textTheme.headlineMedium),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Control desktop notifications, system tray behaviour, and Safe Trash defaults.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.lg),
              if (controller.statusMessage != null) ...[
                AppCard(
                  title: 'Notification status',
                  child: Row(
                    children: [
                      Expanded(child: Text(controller.statusMessage!)),
                      TextButton(
                        onPressed: controller.clearStatus,
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
              ],
              KeyedSubtree(
                key: _sectionKeys[SettingsSection.notifications],
                child: AppCard(
                  title: 'Desktop Notifications',
                subtitle:
                    'Choose which quiet-companion alerts Storage Keeper sends.',
                trailing: OutlinedButton.icon(
                  onPressed: controller.sendTestNotification,
                  icon: const Icon(Icons.notifications_active_outlined, size: 18),
                  label: const Text('Test Notification'),
                ),
                child: Column(
                  children: [
                    for (final type in NotificationType.values)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(type.label),
                        subtitle: Text(type.description),
                        value: controller.notifications.isEnabled(type),
                        onChanged: (value) => controller.setNotificationEnabled(
                          type,
                          enabled: value,
                        ),
                      ),
                  ],
                ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              KeyedSubtree(
                key: _sectionKeys[SettingsSection.trayAndStartup],
                child: AppCard(
                  title: 'System Tray & Startup',
                subtitle:
                    'Keep Storage Keeper quietly accessible in the desktop tray.',
                child: Column(
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Show system tray icon'),
                      subtitle: const Text(
                        'Adds a tray icon with quick actions and keeps the app running when closed.',
                      ),
                      value: controller.trayEnabled,
                      onChanged: (value) =>
                          controller.setTrayEnabled(enabled: value),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Start minimised'),
                      subtitle: const Text(
                        'Launch hidden in the system tray instead of opening the main window.',
                      ),
                      value: controller.startMinimized,
                      onChanged: (value) =>
                          controller.setStartMinimized(startMinimized: value),
                    ),
                  ],
                ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              if (controller.supportsAdminSession) ...[
                _AdminSessionSettingsCard(
                  preferences: controller.adminSessionPreferences,
                  onChanged: controller.updateAdminSessionPreferences,
                ),
                const SizedBox(height: AppSpacing.lg),
              ],
              KeyedSubtree(
                key: _sectionKeys[SettingsSection.recoveryRetention],
                child: AppCard(
                  title: 'Safe Trash Retention',
                subtitle:
                    'Trashed files are held locally for recovery before automatic expiry.',
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text('Keep trashed items for'),
                        ),
                        DropdownButton<int>(
                          value:
                              _retentionOptions.contains(controller.retentionDays)
                                  ? controller.retentionDays
                                  : 30,
                          onChanged: (value) {
                            if (value != null) {
                              controller.setRetentionDays(value);
                            }
                          },
                          items: [
                            for (final days in _retentionOptions)
                              DropdownMenuItem<int>(
                                value: days,
                                child: Text('$days days'),
                              ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        const Expanded(
                          child: Text('Keep developer artifacts for'),
                        ),
                        DropdownButton<int>(
                          value: const <int>[3, 7, 14, 30]
                                  .contains(controller.devArtifactRetentionDays)
                              ? controller.devArtifactRetentionDays
                              : 7,
                          onChanged: (value) {
                            if (value != null) {
                              controller.setDevArtifactRetentionDays(value);
                            }
                          },
                          items: [
                            for (final days in const <int>[3, 7, 14, 30])
                              DropdownMenuItem<int>(
                                value: days,
                                child: Text('$days days'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
                ),
              ),
              if (widget.autoCareController != null) ...[
                const SizedBox(height: AppSpacing.lg),
                KeyedSubtree(
                  key: _sectionKeys[SettingsSection.autoCare],
                  child: ListenableBuilder(
                    listenable: widget.autoCareController!,
                    builder: (context, _) => AutoCareCard(
                      controller: widget.autoCareController!,
                    ),
                  ),
                ),
              ],
              if (controller.supportsLearnedPreferences) ...[
                const SizedBox(height: AppSpacing.lg),
                KeyedSubtree(
                  key: _sectionKeys[SettingsSection.learnedPreferences],
                  child: LearnedPreferencesCard(controller: controller),
                ),
              ],
              if (widget.onOpenPlaces != null) ...[
                const SizedBox(height: AppSpacing.lg),
                KeyedSubtree(
                  key: _sectionKeys[SettingsSection.places],
                  child: _buildPlacesCard(widget.onOpenPlaces!),
                ),
              ],
              if (controller.supportsFileManagerIntegration) ...[
                const SizedBox(height: AppSpacing.lg),
                _buildFileManagerIntegrationCard(context, controller),
              ],
              if (controller.supportsSettingsBundle) ...[
                const SizedBox(height: AppSpacing.lg),
                _buildExportImportCard(context, controller),
              ],
              if (widget.developerController != null) ...[
                const SizedBox(height: AppSpacing.lg),
                KeyedSubtree(
                  key: _sectionKeys[SettingsSection.developmentFolders],
                  child: _DevelopmentFoldersCard(
                    controller: widget.developerController!,
                  ),
                ),
              ],
              if (widget.onOpenLabs != null) ...[
                const SizedBox(height: AppSpacing.lg),
                KeyedSubtree(
                  key: _sectionKeys[SettingsSection.labs],
                  child: _buildLabsCard(widget.onOpenLabs!),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildPlacesCard(VoidCallback onOpenPlaces) {
    return AppCard(
      title: 'Places',
      subtitle:
          'Manage favourite filing folders (1–9 shortcuts) and protected locations that every feature respects.',
      trailing: FilledButton.tonalIcon(
        onPressed: onOpenPlaces,
        icon: const Icon(Icons.place_outlined, size: 18),
        label: const Text('Manage places'),
      ),
      child: const Text(
        'Favourites appear as filing targets and in the Ctrl+K palette. Protected locations and sensible defaults (system folders, hidden configuration, source code) are never cleaned or moved automatically.',
      ),
    );
  }

  Widget _buildFileManagerIntegrationCard(
    BuildContext context,
    SettingsController controller,
  ) {
    final status = controller.fileManagerStatus;
    final isInstalled = status?.isInstalled ?? false;
    final isSupported = status?.isSupported ?? true;

    return AppCard(
      title: 'File Manager Integration',
      subtitle:
          'Add an "Open in Storage Keeper" action for folders in Ubuntu Files.',
      trailing: isInstalled
          ? OutlinedButton.icon(
              onPressed: controller.isFileManagerBusy
                  ? null
                  : controller.uninstallFileManagerIntegration,
              icon: const Icon(Icons.link_off, size: 18),
              label: const Text('Remove'),
            )
          : FilledButton.tonalIcon(
              onPressed: (!isSupported || controller.isFileManagerBusy)
                  ? null
                  : controller.installFileManagerIntegration,
              icon: const Icon(Icons.folder_open_outlined, size: 18),
              label: const Text('Add to Files'),
            ),
      child: Text(
        status?.statusMessage ??
            'Checking Ubuntu Files (Nautilus) integration status…',
      ),
    );
  }

  Widget _buildExportImportCard(
    BuildContext context,
    SettingsController controller,
  ) {
    final summary = controller.lastBundleSummary;

    return AppCard(
      title: 'Export & Import Settings',
      subtitle:
          'Save protected locations, favourites, learned preferences, and Auto Care choices to one file and restore them on another computer.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              FilledButton.tonalIcon(
                onPressed: controller.isBundleBusy
                    ? null
                    : controller.exportSettingsBundle,
                icon: const Icon(Icons.upload_file_outlined, size: 18),
                label: const Text('Export settings…'),
              ),
              OutlinedButton.icon(
                onPressed: controller.isBundleBusy
                    ? null
                    : () => controller.importSettingsBundle(
                          onAfterImport: () async {
                            await widget.autoCareController?.initialize();
                          },
                        ),
                icon: const Icon(Icons.download_outlined, size: 18),
                label: const Text('Import settings…'),
              ),
            ],
          ),
          if (summary != null && summary.warnings.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            for (final warning in summary.warnings)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '• $warning',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildLabsCard(VoidCallback onOpenLabs) {
    return AppCard(
      title: 'Labs & Experimental Tools',
      subtitle:
          'Access developer tools, legacy automation, and V2 feature flags.',
      trailing: OutlinedButton.icon(
        onPressed: onOpenLabs,
        icon: const Icon(Icons.science_outlined, size: 18),
        label: const Text('Open Labs'),
      ),
      child: const Text(
        'Experimental and legacy tools live in Labs while V2 screens roll out.',
      ),
    );
  }
}

class _DevelopmentFoldersCard extends StatelessWidget {
  const _DevelopmentFoldersCard({required this.controller});

  final DeveloperController controller;

  Future<void> _showAddPathDialog(BuildContext context) async {
    final pathController = TextEditingController();
    final submitted = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Add development folder'),
        content: TextField(
          controller: pathController,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Folder path',
            hintText: '/home/user/StorageKeeperSandbox/Developer',
          ),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(pathController.text),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    pathController.dispose();
    if (submitted != null && submitted.trim().isNotEmpty) {
      await controller.addFolderPath(submitted);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final folders = controller.scanFolders;
        return AppCard(
          title: 'Development Folders & Project Hibernation',
          subtitle:
              'Choose development folders to enable the optional Project '
              'Hibernation module in Storage.',
          trailing: Wrap(
            spacing: AppSpacing.sm,
            children: [
              OutlinedButton.icon(
                onPressed: controller.isScanning
                    ? null
                    : () => _showAddPathDialog(context),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('Add path'),
              ),
              FilledButton.tonalIcon(
                onPressed: controller.isScanning
                    ? null
                    : controller.addFolderFromPicker,
                icon: const Icon(Icons.create_new_folder_outlined, size: 16),
                label: const Text('Choose folder'),
              ),
            ],
          ),
          child: folders.isEmpty
              ? const Text(
                  'No development folders selected. Project Hibernation stays '
                  'hidden until you choose at least one folder.',
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final folder in folders)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.folder_outlined, size: 18),
                        title: Text(folder),
                        trailing: IconButton(
                          tooltip: 'Remove folder',
                          onPressed: controller.isScanning
                              ? null
                              : () => controller.removeFolder(folder),
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _AdminSessionSettingsCard extends StatelessWidget {
  const _AdminSessionSettingsCard({
    required this.preferences,
    required this.onChanged,
  });

  final AdminSessionPreferences preferences;
  final Future<void> Function(AdminSessionPreferences) onChanged;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      title: 'Administrator Session',
      subtitle:
          'Choose how long system maintenance stays unlocked after you enter your password.',
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(child: Text('Authentication mode')),
              DropdownButton<AdminAuthMode>(
                value: preferences.mode,
                onChanged: (value) {
                  if (value != null) {
                    onChanged(preferences.copyWith(mode: value));
                  }
                },
                items: [
                  for (final mode in AdminAuthMode.values)
                    DropdownMenuItem<AdminAuthMode>(
                      value: mode,
                      child: Text(mode.label),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              const Expanded(child: Text('Inactivity timeout')),
              DropdownButton<int>(
                value: preferences.inactivityTimeoutMinutes,
                onChanged: (value) {
                  if (value != null) {
                    onChanged(
                      preferences.copyWith(inactivityTimeoutMinutes: value),
                    );
                  }
                },
                items: [
                  for (final mins
                      in AdminSessionPreferences.allowedTimeoutMinutes)
                    DropdownMenuItem<int>(
                      value: mins,
                      child: Text('$mins minutes'),
                    ),
                ],
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Lock when screen locks'),
            subtitle: const Text(
              'Automatically end any active administrator session when you lock your computer.',
            ),
            value: preferences.lockOnScreenLock,
            onChanged: (value) =>
                onChanged(preferences.copyWith(lockOnScreenLock: value)),
          ),
        ],
      ),
    );
  }
}
