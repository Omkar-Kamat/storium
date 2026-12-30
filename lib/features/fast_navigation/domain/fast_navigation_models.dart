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

  /// Discovered local developer project / Git repository.
  project(label: 'Projects'),

  /// Locally installed desktop application.
  app(label: 'Apps'),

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

  /// Developer project / repository.
  project,

  /// Installed desktop application.
  app,

  /// Disconnected / offline drive result.
  offlineDrive,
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
    this.modifiedAtMs,
    this.isOfflineDrive = false,
    this.driveLabel,
    this.appDesktopId,
    this.appExec,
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

  /// Last modified timestamp in epoch milliseconds when known.
  final int? modifiedAtMs;

  /// Whether this item belongs to a currently disconnected/offline drive (`SRC-08`).
  final bool isOfflineDrive;

  /// Optional human-readable drive/volume label.
  final String? driveLabel;

  /// Desktop entry ID when [category] is [FastNavigationCategory.app].
  final String? appDesktopId;

  /// Optional executable/command hint for an installed app.
  final String? appExec;
}

/// Known drive/volume option available for structured filtering (`SRC-04`, `SRC-08`).
class SearchDriveOption {
  /// Creates a [SearchDriveOption].
  const SearchDriveOption({
    required this.volumeId,
    required this.label,
    required this.mountPath,
    required this.isOnline,
  });

  /// Surrogate volume ID in the unified index.
  final int volumeId;

  /// Human-readable drive label (or mount path fallback).
  final String label;

  /// Mount point path.
  final String mountPath;

  /// Whether the drive is currently connected.
  final bool isOnline;
}

/// Structured search filters across size, date, type, location, and drive (`SRC-04`).
class SearchFilters {
  /// Creates a [SearchFilters].
  const SearchFilters({
    this.minSizeBytes,
    this.maxSizeBytes,
    this.minModifiedAtMs,
    this.maxModifiedAtMs,
    this.fileCategory,
    this.extensionFilter,
    this.locationPrefix,
    this.locationLabel,
    this.volumeId,
    this.driveLabel,
    this.onlineOnly,
    this.approximationNotes = const <String>[],
  });

  /// Empty filter set.
  static const SearchFilters empty = SearchFilters();

  /// Minimum logical file size in bytes.
  final int? minSizeBytes;

  /// Maximum logical file size in bytes.
  final int? maxSizeBytes;

  /// Minimum modification timestamp in epoch milliseconds.
  final int? minModifiedAtMs;

  /// Maximum modification timestamp in epoch milliseconds.
  final int? maxModifiedAtMs;

  /// Semantic file category (`video`, `image`, `audio`, `document`, `archive`, `code`, `other`).
  final String? fileCategory;

  /// Optional file extension filter (e.g. `.pdf`).
  final String? extensionFilter;

  /// Normalized folder path prefix (e.g. `/home/user/Downloads`).
  final String? locationPrefix;

  /// Friendly label for [locationPrefix] (e.g. `Downloads`).
  final String? locationLabel;

  /// Specific volume ID to filter by.
  final int? volumeId;

  /// Friendly drive label for [volumeId] or drive filter.
  final String? driveLabel;

  /// `true` for online drives only, `false` for offline drives only, `null` for both.
  final bool? onlineOnly;

  /// Explicit notes explaining any approximation (e.g. "downloaded" -> Downloads + modified date).
  final List<String> approximationNotes;

  /// Whether any structured filter is active.
  bool get isEmpty =>
      minSizeBytes == null &&
      maxSizeBytes == null &&
      minModifiedAtMs == null &&
      maxModifiedAtMs == null &&
      fileCategory == null &&
      extensionFilter == null &&
      locationPrefix == null &&
      volumeId == null &&
      onlineOnly == null;

  /// Whether at least one structured filter is active.
  bool get isNotEmpty => !isEmpty;

  /// Returns a copy with selectively updated or cleared fields.
  SearchFilters copyWith({
    int? minSizeBytes,
    bool clearMinSize = false,
    int? maxSizeBytes,
    bool clearMaxSize = false,
    int? minModifiedAtMs,
    bool clearMinModifiedAt = false,
    int? maxModifiedAtMs,
    bool clearMaxModifiedAt = false,
    String? fileCategory,
    bool clearFileCategory = false,
    String? extensionFilter,
    bool clearExtensionFilter = false,
    String? locationPrefix,
    bool clearLocationPrefix = false,
    String? locationLabel,
    bool clearLocationLabel = false,
    int? volumeId,
    bool clearVolumeId = false,
    String? driveLabel,
    bool clearDriveLabel = false,
    bool? onlineOnly,
    bool clearOnlineOnly = false,
    List<String>? approximationNotes,
  }) {
    return SearchFilters(
      minSizeBytes: clearMinSize ? null : (minSizeBytes ?? this.minSizeBytes),
      maxSizeBytes: clearMaxSize ? null : (maxSizeBytes ?? this.maxSizeBytes),
      minModifiedAtMs: clearMinModifiedAt
          ? null
          : (minModifiedAtMs ?? this.minModifiedAtMs),
      maxModifiedAtMs: clearMaxModifiedAt
          ? null
          : (maxModifiedAtMs ?? this.maxModifiedAtMs),
      fileCategory:
          clearFileCategory ? null : (fileCategory ?? this.fileCategory),
      extensionFilter: clearExtensionFilter
          ? null
          : (extensionFilter ?? this.extensionFilter),
      locationPrefix: clearLocationPrefix
          ? null
          : (locationPrefix ?? this.locationPrefix),
      locationLabel:
          clearLocationLabel ? null : (locationLabel ?? this.locationLabel),
      volumeId: clearVolumeId ? null : (volumeId ?? this.volumeId),
      driveLabel: clearDriveLabel ? null : (driveLabel ?? this.driveLabel),
      onlineOnly: clearOnlineOnly ? null : (onlineOnly ?? this.onlineOnly),
      approximationNotes: approximationNotes ?? this.approximationNotes,
    );
  }

  /// Merges [override] on top of `this`, preferring non-null fields from [override].
  SearchFilters merge(SearchFilters override) {
    return SearchFilters(
      minSizeBytes: override.minSizeBytes ?? minSizeBytes,
      maxSizeBytes: override.maxSizeBytes ?? maxSizeBytes,
      minModifiedAtMs: override.minModifiedAtMs ?? minModifiedAtMs,
      maxModifiedAtMs: override.maxModifiedAtMs ?? maxModifiedAtMs,
      fileCategory: override.fileCategory ?? fileCategory,
      extensionFilter: override.extensionFilter ?? extensionFilter,
      locationPrefix: override.locationPrefix ?? locationPrefix,
      locationLabel: override.locationLabel ?? locationLabel,
      volumeId: override.volumeId ?? volumeId,
      driveLabel: override.driveLabel ?? driveLabel,
      onlineOnly: override.onlineOnly ?? onlineOnly,
      approximationNotes: <String>{
        ...approximationNotes,
        ...override.approximationNotes,
      }.toList(growable: false),
    );
  }
}

/// Identifier of an individual filter field for UI removal/editing.
enum SearchFilterField {
  /// File type / semantic category.
  type,

  /// File extension (e.g. `.pdf`).
  extension,

  /// Size range (`minSizeBytes` / `maxSizeBytes`).
  size,

  /// Date range (`minModifiedAtMs` / `maxModifiedAtMs`).
  date,

  /// Location folder prefix.
  location,

  /// Drive / volume or online/offline state.
  drive,
}

/// Single interpreted filter chip displayed to the user for verification (`SRC-06`).
class InterpretedFilterChip {
  /// Creates an [InterpretedFilterChip].
  const InterpretedFilterChip({
    required this.field,
    required this.label,
    this.isApproximated = false,
  });

  /// Filter field represented by this chip.
  final SearchFilterField field;

  /// Human-readable description (e.g. `Type: Video`, `Size: > 1 GB`).
  final String label;

  /// Whether this filter was approximated (e.g. `downloaded` -> Downloads + modified date).
  final bool isApproximated;
}

/// Output of the deterministic local natural-language search parser (`SRC-05`, `SRC-06`).
class ParsedSearchQuery {
  /// Creates a [ParsedSearchQuery].
  const ParsedSearchQuery({
    required this.originalQuery,
    required this.remainingText,
    required this.filters,
    this.targetCategory,
    this.chips = const <InterpretedFilterChip>[],
    this.hasUnsupportedParts = false,
    this.unsupportedReason,
  });

  /// Raw user query string.
  final String originalQuery;

  /// Remaining filename/path keywords after stripping recognized filter clauses.
  final String remainingText;

  /// Structured filters extracted deterministically from [originalQuery].
  final SearchFilters filters;

  /// Optional top-level category inferred (e.g., `projects`, `apps`, `folders`).
  final FastNavigationCategory? targetCategory;

  /// Human-readable chips describing each interpreted filter.
  final List<InterpretedFilterChip> chips;

  /// True when the query contains natural-language qualifiers that are not
  /// supported locally (no guessing, no document-content search).
  final bool hasUnsupportedParts;

  /// Plain-language explanation when [hasUnsupportedParts] is true.
  final String? unsupportedReason;
}

/// Results returned by [FastNavigationService.search].
class FastNavigationSearchResults {
  /// Creates a [FastNavigationSearchResults].
  const FastNavigationSearchResults({
    required this.query,
    required this.items,
    this.parsedQuery,
    this.appliedFilters = SearchFilters.empty,
    this.hasMore = false,
    this.nextOffset = 0,
    this.availableDrives = const <SearchDriveOption>[],
  });

  /// Query string that produced [items].
  final String query;

  /// Ranked list of matching items across all enabled categories.
  final List<FastNavigationItem> items;

  /// Deterministic natural-language parse result when applicable (`SRC-05`, `SRC-06`).
  final ParsedSearchQuery? parsedQuery;

  /// Effective structured filters applied to produce [items] (`SRC-04`).
  final SearchFilters appliedFilters;

  /// Whether additional indexed results are available (`SRC-07`).
  final bool hasMore;

  /// Offset to pass for the next page of indexed results (`SRC-07`).
  final int nextOffset;

  /// Known volumes/drives available for the Drive filter control (`SRC-04`).
  final List<SearchDriveOption> availableDrives;
}
