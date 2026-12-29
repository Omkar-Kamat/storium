import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';

/// Category of an item surfaced in the command palette or universal search.
enum FastNavigationCategory {
  /// Quick action (e.g., Clean now, Start quick review, Check updates).
  action(label: 'Actions'),

  /// Top-level screen or sub-view destination.
  screen(label: 'Screens'),

  /// Specific setting section inside Settings.
  setting(label: 'Settings'),

  /// Active recommendation from the local Attention Feed.
  recommendation(label: 'Recommendations'),

  /// User's favourite folders with numbered shortcuts.
  favourite(label: 'Favourites'),

  /// Local folder discovered in scanned storage.
  folder(label: 'Folders'),

  /// Local file discovered in scanned storage.
  file(label: 'Files');

  const FastNavigationCategory({required this.label});

  /// Plain-language label shown in group headers and filter chips.
  final String label;
}

/// Built-in quick actions runnable from the command palette.
enum FastNavigationActionKind {
  /// Open Smart Cleanup (or V1 Cleanup) to clean clutter.
  cleanNow,

  /// Open Organise / File Inbox and launch Quick Review (Swipe Review 2.0).
  startQuickReview,

  /// Open Maintain (Updates) and trigger a fresh update check.
  checkUpdates,

  /// Trigger a storage scan from the current shell.
  scanStorage,

  /// Jump to the Recovery center in Storage.
  openRecovery,

  /// Jump to the Storage Timeline ("Where space went").
  openTimeline,

  /// Jump to Auto Care settings.
  openAutoCare,

  /// Toggle navigation sidebar collapsed/expanded.
  toggleSidebar,

  /// Refresh the current destination.
  refreshCurrent,

  /// Open Activity & Operation Centre.
  openActivity,

  /// Open Settings.
  openSettings,

  /// Open Favourite & Protected Folders.
  openPlaces,
}

/// Destination screen targets addressable by fast navigation.
enum FastNavigationScreenTarget {
  /// V2 Home (or V1 Dashboard).
  home,

  /// V2 Storage Explorer (or V1 Cleanup).
  storage,

  /// V2 Smart Cleanup view inside Storage.
  smartCleanup,

  /// V2 Storage Timeline ("Where space went").
  timeline,

  /// V2 Recovery center inside Storage.
  recovery,

  /// V2 Project Hibernation inside Storage.
  hibernation,

  /// V2 Organise / File Inbox (or V1 Media Review).
  organise,

  /// V2 Maintain / System Updates.
  maintain,

  /// Activity & recent history.
  activity,

  /// Settings screen.
  settings,

  /// Places screen (favourite folders and protected locations).
  places,

  /// Auto Care (V1 Automation / V2 Settings Auto Care).
  autoCare,

  /// Hidden Labs & Experimental Tools.
  labs,
}

/// Scrollable sections inside the Settings screen.
enum SettingsSection {
  /// Desktop Notifications card.
  notifications,

  /// System Tray & Startup card.
  trayAndStartup,

  /// Safe Trash / Recovery retention card.
  recoveryRetention,

  /// Optional Auto Care switches card.
  autoCare,

  /// Learned Filing Preferences card.
  learnedPreferences,

  /// Places card (Favourite folders and Protected locations).
  places,

  /// Development Folders card (enables Project Hibernation).
  developmentFolders,

  /// Labs & Experimental Tools card.
  labs,
}

/// Semantic icon hint for a [FastNavigationItem] without coupling domain to Flutter.
enum FastNavigationIcon {
  /// Cleaning / broom action.
  clean,

  /// Quick review / swipe action.
  review,

  /// Updates / refresh check.
  updates,

  /// Storage / scan / drive.
  storage,

  /// Home screen.
  home,

  /// Organise / inbox.
  organise,

  /// Activity / history.
  activity,

  /// Settings gear.
  settings,

  /// Recommendation / attention item.
  recommendation,

  /// Folder entry.
  folder,

  /// File entry.
  file,

  /// Recovery / restore.
  recovery,

  /// Timeline / chart.
  timeline,

  /// Auto Care / schedule.
  autoCare,

  /// Labs / science.
  labs,

  /// Favourite folder star.
  favourite,
}

/// Single searchable entry in the command palette and universal search.
class FastNavigationItem {
  /// Creates a [FastNavigationItem].
  const FastNavigationItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.category,
    required this.icon,
    this.keywords = const <String>[],
    this.shortcutHint,
    this.shortcutNumber,
    this.actionKind,
    this.screenTarget,
    this.settingsSection,
    this.recommendationAction,
    this.path,
    this.parentFolderPath,
    this.sizeBytes,
  });

  /// Stable identifier for selection and testing.
  final String id;

  /// Primary plain-language title.
  final String title;

  /// Secondary plain-language description or location.
  final String subtitle;

  /// Category used for grouping and filtering.
  final FastNavigationCategory category;

  /// Semantic icon hint rendered by the UI.
  final FastNavigationIcon icon;

  /// Additional search terms matched against user queries.
  final List<String> keywords;

  /// Optional keyboard shortcut hint shown on the trailing edge.
  final String? shortcutHint;

  /// Optional 1–9 shortcut number for favourite folders.
  final int? shortcutNumber;

  /// Action to execute when [category] is [FastNavigationCategory.action].
  final FastNavigationActionKind? actionKind;

  /// Screen to navigate to when [category] is [FastNavigationCategory.screen].
  final FastNavigationScreenTarget? screenTarget;

  /// Settings section to scroll to when [category] is [FastNavigationCategory.setting].
  final SettingsSection? settingsSection;

  /// Recommendation action when [category] is [FastNavigationCategory.recommendation].
  final RecommendationAction? recommendationAction;

  /// Filesystem path when [category] is [FastNavigationCategory.file] or [FastNavigationCategory.folder].
  final String? path;

  /// Parent folder path for a file result so Storage Explorer can open it directly.
  final String? parentFolderPath;

  /// File size in bytes when applicable.
  final int? sizeBytes;
}

/// Results returned by [FastNavigationService.search].
class FastNavigationSearchResults {
  /// Creates a [FastNavigationSearchResults].
  const FastNavigationSearchResults({
    required this.query,
    required this.items,
  });

  /// Query string that produced [items].
  final String query;

  /// Ranked list of matching items across all enabled categories.
  final List<FastNavigationItem> items;
}
