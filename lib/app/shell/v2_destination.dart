import 'package:material_ui/material_ui.dart';

/// Placement group for a [V2Destination] in the Storium navigation sidebar.
enum V2DestinationGroup {
  /// Main top-level destinations shown in the primary navigation list.
  primary,

  /// Secondary destinations pinned to the sidebar footer.
  footer,
}

/// Top-level navigation destinations in the Storium shell.
///
/// Strictly six destinations: `Home`, `Storage`, `Organise`, `Maintain`,
/// `Activity`, and `Settings`.
enum V2Destination {
  /// Connected storage overview, Attention Feed, and Quick Care.
  home(
    label: 'Home',
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
    group: V2DestinationGroup.primary,
  ),

  /// Explorer, treemap, timeline, cleanup, Best Copy, and drives.
  storage(
    label: 'Storage',
    icon: Icons.storage_outlined,
    selectedIcon: Icons.storage,
    group: V2DestinationGroup.primary,
  ),

  /// File Inbox, swipe/grid review, bulk rename, Quick Look, and Folder Targets.
  organise(
    label: 'Organise',
    icon: Icons.folder_copy_outlined,
    selectedIcon: Icons.folder_copy,
    group: V2DestinationGroup.primary,
  ),

  /// Applications, updates, projects, and Auto Care.
  maintain(
    label: 'Maintain',
    icon: Icons.health_and_safety_outlined,
    selectedIcon: Icons.health_and_safety,
    group: V2DestinationGroup.primary,
  ),

  /// Active operations, history, undo, and Recovery.
  activity(
    label: 'Activity',
    icon: Icons.history_outlined,
    selectedIcon: Icons.history,
    group: V2DestinationGroup.footer,
  ),

  /// Preferences, privacy, protection, authentication, and Labs.
  settings(
    label: 'Settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
    group: V2DestinationGroup.footer,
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
