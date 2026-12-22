import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/services/feature_flag_service.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/automation/ui/automation_controller.dart';
import 'package:storage_keeper/features/automation/ui/automation_page.dart';
import 'package:storage_keeper/features/developer/ui/dependency_manager_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_cache_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_controller.dart';
import 'package:storage_keeper/features/developer/ui/developer_page.dart';
import 'package:storage_keeper/features/labs/ui/developer_toolchains_view.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';

/// Sections available inside the hidden [LabsPage].
enum LabsTab {
  /// Legacy Developer tools (Git repos, dev caches, Docker, dependencies, licences).
  developer('Developer'),

  /// Developer toolchain updater (Flutter, Node, Rust, npm globals).
  toolchains('Dev Toolchains'),

  /// Legacy Automation schedules and sorting rules.
  automation('Automation'),

  /// Runtime toggles for V2 feature flags.
  featureFlags('Feature Flags');

  const LabsTab(this.label);

  /// Human-readable label for the tab button.
  final String label;
}

/// Hidden Labs area hosting legacy/experimental screens and V2 feature flags.
class LabsPage extends StatefulWidget {
  /// Creates a [LabsPage].
  const LabsPage({
    this.developerController,
    this.developerCacheController,
    this.dependencyManagerController,
    this.automationController,
    this.updatesController,
    this.featureFlagService,
    this.onFlagsChanged,
    this.initialTab = LabsTab.developer,
    super.key,
  });

  /// Optional controller wired to [DeveloperPage].
  final DeveloperController? developerController;

  /// Optional controller wired to Developer Cache & Build Cleaner.
  final DeveloperCacheController? developerCacheController;

  /// Optional controller wired to Developer Dependency Manager.
  final DependencyManagerController? dependencyManagerController;

  /// Optional controller wired to [AutomationPage].
  final AutomationController? automationController;

  /// Optional controller wired to [DeveloperToolchainsView].
  final UpdatesController? updatesController;

  /// Optional service for reading and toggling [V2FeatureFlag]s.
  final FeatureFlagService? featureFlagService;

  /// Callback invoked after any [V2FeatureFlag] is toggled.
  final VoidCallback? onFlagsChanged;

  /// Initial tab displayed when [LabsPage] opens.
  final LabsTab initialTab;

  @override
  State<LabsPage> createState() => _LabsPageState();
}

class _LabsPageState extends State<LabsPage> {
  late LabsTab _selectedTab;
  Map<V2FeatureFlag, bool> _flags = const <V2FeatureFlag, bool>{};
  bool _loadingFlags = false;

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTab;
    unawaited(_loadFlags());
  }

  Future<void> _loadFlags() async {
    final service = widget.featureFlagService;
    if (service == null) {
      return;
    }
    setState(() {
      _loadingFlags = true;
    });
    final all = await service.getAll();
    if (!mounted) {
      return;
    }
    setState(() {
      _flags = all;
      _loadingFlags = false;
    });
  }

  Future<void> _toggleFlag(V2FeatureFlag flag, bool enabled) async {
    final service = widget.featureFlagService;
    if (service == null) {
      return;
    }
    setState(() {
      _flags = <V2FeatureFlag, bool>{..._flags, flag: enabled};
    });
    await service.setEnabled(flag, enabled: enabled);
    widget.onFlagsChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            AppSpacing.xl,
            AppSpacing.xl,
            AppSpacing.md,
          ),
          child: Wrap(
            spacing: AppSpacing.lg,
            runSpacing: AppSpacing.md,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Labs', style: theme.textTheme.headlineMedium),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Advanced developer tools, legacy automation, and V2 feature flags.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
              SegmentedButton<LabsTab>(
                segments: [
                  for (final tab in LabsTab.values)
                    ButtonSegment<LabsTab>(
                      value: tab,
                      label: Text(tab.label),
                    ),
                ],
                selected: <LabsTab>{_selectedTab},
                onSelectionChanged: (selection) {
                  setState(() {
                    _selectedTab = selection.first;
                  });
                },
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: switch (_selectedTab) {
            LabsTab.developer => DeveloperPage(
              controller: widget.developerController,
              cacheController: widget.developerCacheController,
              dependencyController: widget.dependencyManagerController,
            ),
            LabsTab.toolchains => DeveloperToolchainsView(
              controller: widget.updatesController,
            ),
            LabsTab.automation => AutomationPage(
              controller: widget.automationController,
              showDeveloperTasks: true,
            ),
            LabsTab.featureFlags => _buildFeatureFlagsView(theme),
          },
        ),
      ],
    );
  }

  Widget _buildFeatureFlagsView(ThemeData theme) {
    final service = widget.featureFlagService;
    if (service == null) {
      return const SingleChildScrollView(
        padding: EdgeInsets.all(AppSpacing.xl),
        child: AppCard(
          title: 'Feature Flags',
          subtitle: 'Feature flag service is not connected.',
          child: EmptyState(
            icon: Icons.science_outlined,
            title: 'Feature flags unavailable',
            description:
                'Connect a FeatureFlagService to toggle V2 preview features.',
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: AppCard(
        title: 'V2 Feature Flags',
        subtitle:
            'Toggle Version 2 experiences on or off without losing any data.',
        child: _loadingFlags
            ? const Padding(
                padding: EdgeInsets.all(AppSpacing.lg),
                child: Center(child: CircularProgressIndicator()),
              )
            : Column(
                children: [
                  for (final flag in V2FeatureFlag.values)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(_flagTitle(flag)),
                      subtitle: Text(_flagDescription(flag)),
                      value: _flags[flag] ?? flag.defaultValue,
                      onChanged: (value) => _toggleFlag(flag, value),
                    ),
                ],
              ),
      ),
    );
  }

  String _flagTitle(V2FeatureFlag flag) {
    return switch (flag) {
      V2FeatureFlag.newNavigation => 'V2 Navigation Shell',
      V2FeatureFlag.newHome => 'V2 Home Screen',
      V2FeatureFlag.newStorage => 'V2 Storage & Best Copy',
      V2FeatureFlag.fileInbox => 'V2 File Inbox',
      V2FeatureFlag.recovery => 'V2 Recovery Center',
      V2FeatureFlag.autoCare => 'V2 Auto Care',
      V2FeatureFlag.hibernation => 'V2 Project Hibernation',
      V2FeatureFlag.labs => 'Show Labs in Sidebar',
    };
  }

  String _flagDescription(V2FeatureFlag flag) {
    return switch (flag) {
      V2FeatureFlag.newNavigation =>
        'Use the 4 primary + 2 footer V2 navigation layout.',
      V2FeatureFlag.newHome => 'Enable the unified V2 Home recommendations view.',
      V2FeatureFlag.newStorage => 'Enable the V2 Storage and Best Copy view.',
      V2FeatureFlag.fileInbox => 'Enable the V2 File Inbox triage workflow.',
      V2FeatureFlag.recovery => 'Enable the V2 Recovery center.',
      V2FeatureFlag.autoCare => 'Enable V2 Auto Care scheduling.',
      V2FeatureFlag.hibernation =>
        'Enable V2 Project Hibernation for stale repositories.',
      V2FeatureFlag.labs =>
        'Pin the Labs entry to the sidebar footer for quick access.',
    };
  }
}
