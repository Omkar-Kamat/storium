import 'package:material_ui/material_ui.dart';

/// Top-level navigation destinations in the Storage Keeper shell.
enum AppDestination {
  /// Overview of disk usage, pending items, and recent actions.
  dashboard(
    label: 'Dashboard',
    icon: Icons.dashboard_outlined,
    selectedIcon: Icons.dashboard,
  ),

  /// Safe, recoverable cleanup of caches and duplicates.
  cleanup(
    label: 'Cleanup',
    icon: Icons.cleaning_services_outlined,
    selectedIcon: Icons.cleaning_services,
  ),

  /// Swipe and drag-and-drop review for photos, videos, and audio.
  mediaReview(
    label: 'Media Review',
    icon: Icons.photo_library_outlined,
    selectedIcon: Icons.photo_library,
  ),

  /// System and application update management.
  updates(
    label: 'Updates',
    icon: Icons.system_update_alt_outlined,
    selectedIcon: Icons.system_update_alt,
  ),

  /// Scheduled maintenance and safe staging rules.
  automation(
    label: 'Automation',
    icon: Icons.auto_awesome_outlined,
    selectedIcon: Icons.auto_awesome,
  ),

  /// Chronological log of actions with Undo and Weekly Report Card.
  activity(
    label: 'Activity',
    icon: Icons.history_outlined,
    selectedIcon: Icons.history,
  ),

  /// Read-only discovery and status of local Git repositories.
  developer(
    label: 'Developer',
    icon: Icons.code_outlined,
    selectedIcon: Icons.code,
  ),

  /// Application preferences and safety defaults.
  settings(
    label: 'Settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
  );

  const AppDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  /// Display label shown in the side navigation.
  final String label;

  /// Icon shown when this destination is inactive.
  final IconData icon;

  /// Icon shown when this destination is active.
  final IconData selectedIcon;
}
