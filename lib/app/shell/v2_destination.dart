import 'package:material_ui/material_ui.dart';

/// Placement group for a [V2Destination] in the V2 sidebar.
enum V2DestinationGroup {
  /// Main top-level destinations shown in the primary navigation list.
  primary,

  /// Secondary destinations pinned to the sidebar footer.
  footer,

  /// Hidden destinations only exposed when the corresponding flag is enabled.
  hidden,
}

/// Top-level navigation destinations in the Version 2 Storium shell.
enum V2Destination {
  /// Unified overview of storage health, recommendations, and recent status.
  home(
    label: 'Home',
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
    group: V2DestinationGroup.primary,
  ),

  /// Disk space, safe cleanup, biggest/forgotten files, and best-copy review.
  storage(
    label: 'Storage',
    icon: Icons.storage_outlined,
    selectedIcon: Icons.storage,
    group: V2DestinationGroup.primary,
  ),

  /// Media, audio, documents, and Downloads inbox triage.
  organise(
    label: 'Organise',
    icon: Icons.folder_copy_outlined,
    selectedIcon: Icons.folder_copy,
    group: V2DestinationGroup.primary,
  ),

  /// System & app updates, scheduled auto-care, and system health.
  maintain(
    label: 'Maintain',
    icon: Icons.health_and_safety_outlined,
    selectedIcon: Icons.health_and_safety,
    group: V2DestinationGroup.primary,
  ),

  /// Chronological log of actions, Undo, and weekly summaries.
  activity(
    label: 'Activity',
    icon: Icons.history_outlined,
    selectedIcon: Icons.history,
    group: V2DestinationGroup.footer,
  ),

  /// Application preferences, notifications, and safety defaults.
  settings(
    label: 'Settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
    group: V2DestinationGroup.footer,
  ),

  /// Hidden Labs area for legacy/experimental developer and automation tools.
  labs(
    label: 'Labs',
    icon: Icons.science_outlined,
    selectedIcon: Icons.science,
    group: V2DestinationGroup.hidden,
  );

  const V2Destination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.group,
  });

  /// Display label shown in the side navigation.
  final String label;

  /// Icon shown when this destination is inactive.
  final IconData icon;

  /// Icon shown when this destination is active.
  final IconData selectedIcon;

  /// Sidebar placement group for this destination.
  final V2DestinationGroup group;

  /// Primary navigation destinations (`Home`, `Storage`, `Organise`, `Maintain`).
  static List<V2Destination> get primaryValues => const [
    V2Destination.home,
    V2Destination.storage,
    V2Destination.organise,
    V2Destination.maintain,
  ];

  /// Footer navigation destinations (`Activity`, `Settings`).
  static List<V2Destination> get footerValues => const [
    V2Destination.activity,
    V2Destination.settings,
  ];

  /// Parses a persisted destination [name], returning `null` if unknown.
  static V2Destination? fromName(String? name) {
    if (name == null) {
      return null;
    }
    for (final value in V2Destination.values) {
      if (value.name == name) {
        return value;
      }
    }
    return null;
  }
}
