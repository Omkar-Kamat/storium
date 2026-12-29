import 'dart:convert';

import 'package:storage_keeper/core/services/settings_service.dart';

/// Layout mode for shared collection views (`list` or `grid`).
enum WorkspaceViewLayoutMode {
  /// Compact desktop rows.
  list,

  /// Responsive desktop grid tiles.
  grid,
}

/// Persisted view preferences for a specific workspace or feature view.
class WorkspaceViewPreference {
  /// Creates a [WorkspaceViewPreference].
  const WorkspaceViewPreference({
    this.layoutMode = WorkspaceViewLayoutMode.list,
    this.sortBy = 'name',
    this.sortAscending = true,
    this.showDetails = true,
  });

  /// Deserializes a [WorkspaceViewPreference] from JSON, falling back safely.
  factory WorkspaceViewPreference.fromJson(Map<String, Object?> json) {
    final modeName = json['layoutMode'] as String?;
    final layoutMode = modeName == WorkspaceViewLayoutMode.grid.name
        ? WorkspaceViewLayoutMode.grid
        : WorkspaceViewLayoutMode.list;
    final sortBy = json['sortBy'] as String?;
    return WorkspaceViewPreference(
      layoutMode: layoutMode,
      sortBy: (sortBy != null && sortBy.isNotEmpty) ? sortBy : 'name',
      sortAscending: json['sortAscending'] as bool? ?? true,
      showDetails: json['showDetails'] as bool? ?? true,
    );
  }

  /// Preferred collection layout (`list` or `grid`).
  final WorkspaceViewLayoutMode layoutMode;

  /// Active sort field identifier (e.g., `'name'`, `'size'`, `'modified'`).
  final String sortBy;

  /// Whether sorting is ascending.
  final bool sortAscending;

  /// Whether secondary inspector/detail panes are shown.
  final bool showDetails;

  /// Returns a copy with overridden fields.
  WorkspaceViewPreference copyWith({
    WorkspaceViewLayoutMode? layoutMode,
    String? sortBy,
    bool? sortAscending,
    bool? showDetails,
  }) {
    return WorkspaceViewPreference(
      layoutMode: layoutMode ?? this.layoutMode,
      sortBy: sortBy ?? this.sortBy,
      sortAscending: sortAscending ?? this.sortAscending,
      showDetails: showDetails ?? this.showDetails,
    );
  }

  /// Serializes this preference to a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
        'layoutMode': layoutMode.name,
        'sortBy': sortBy,
        'sortAscending': sortAscending,
        'showDetails': showDetails,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkspaceViewPreference &&
          runtimeType == other.runtimeType &&
          layoutMode == other.layoutMode &&
          sortBy == other.sortBy &&
          sortAscending == other.sortAscending &&
          showDetails == other.showDetails;

  @override
  int get hashCode =>
      Object.hash(layoutMode, sortBy, sortAscending, showDetails);
}

/// Persisted desktop window dimensions and maximized state.
class WindowGeometry {
  /// Creates a [WindowGeometry].
  const WindowGeometry({
    this.width = defaultWidth,
    this.height = defaultHeight,
    this.isMaximized = false,
  });

  /// Minimum supported window width (`960`).
  static const int minWidth = 960;

  /// Minimum supported window height (`640`).
  static const int minHeight = 640;

  /// Default window width (`1280`).
  static const int defaultWidth = 1280;

  /// Default window height (`720`).
  static const int defaultHeight = 720;

  /// Window width in logical pixels.
  final int width;

  /// Window height in logical pixels.
  final int height;

  /// Whether the window is maximized.
  final bool isMaximized;

  /// Returns a clamped [WindowGeometry] respecting desktop minimums.
  WindowGeometry clamped() {
    return WindowGeometry(
      width: width.clamp(minWidth, 7680),
      height: height.clamp(minHeight, 4320),
      isMaximized: isMaximized,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WindowGeometry &&
          runtimeType == other.runtimeType &&
          width == other.width &&
          height == other.height &&
          isMaximized == other.isMaximized;

  @override
  int get hashCode => Object.hash(width, height, isMaximized);
}

/// Snapshot of persisted shell layout and view preferences.
class WorkspaceLayoutPreferences {
  /// Creates a [WorkspaceLayoutPreferences].
  const WorkspaceLayoutPreferences({
    this.sidebarCollapsed = false,
    this.windowGeometry = const WindowGeometry(),
    this.panelRatios = const <String, double>{},
    this.viewPreferences = const <String, WorkspaceViewPreference>{},
  });

  /// Whether the primary sidebar navigation is collapsed to rail mode.
  final bool sidebarCollapsed;

  /// Remembered desktop window dimensions and maximized state.
  final WindowGeometry windowGeometry;

  /// Remembered split-pane ratios keyed by pane identifier.
  final Map<String, double> panelRatios;

  /// Remembered per-screen view preferences keyed by view identifier.
  final Map<String, WorkspaceViewPreference> viewPreferences;

  /// Returns the remembered ratio for [paneId], or [fallback] if unset.
  double panelRatioFor(String paneId, {double fallback = 0.30}) {
    return panelRatios[paneId] ?? fallback;
  }

  /// Returns the remembered [WorkspaceViewPreference] for [viewId].
  WorkspaceViewPreference viewPreferenceFor(String viewId) {
    return viewPreferences[viewId] ?? const WorkspaceViewPreference();
  }
}

/// Pure-Dart service for persisting desktop shell layout, window size,
/// resizable panel ratios, and per-view preferences.
abstract interface class WorkspacePreferencesService {
  /// Loads the current [WorkspaceLayoutPreferences].
  Future<WorkspaceLayoutPreferences> load();

  /// Persists whether the navigation sidebar is collapsed.
  Future<void> setSidebarCollapsed({required bool collapsed});

  /// Persists the desktop [WindowGeometry].
  Future<void> setWindowGeometry(WindowGeometry geometry);

  /// Persists a split-pane ratio (`0.15` to `0.85`) for [paneId].
  Future<void> setPanelRatio(String paneId, double ratio);

  /// Persists [preference] for [viewId].
  Future<void> setViewPreference(
    String viewId,
    WorkspaceViewPreference preference,
  );
}

/// [WorkspacePreferencesService] backed by [SettingsService].
class DefaultWorkspacePreferencesService
    implements WorkspacePreferencesService {
  /// Creates a [DefaultWorkspacePreferencesService].
  const DefaultWorkspacePreferencesService(this._settingsService);

  /// Settings key for sidebar collapse state.
  static const String sidebarCollapsedKey = 'ui_sidebar_collapsed';

  /// Settings key for remembered window width.
  static const String windowWidthKey = 'ui_window_width';

  /// Settings key for remembered window height.
  static const String windowHeightKey = 'ui_window_height';

  /// Settings key for remembered window maximized state.
  static const String windowMaximizedKey = 'ui_window_maximized';

  /// Settings key for JSON-encoded panel ratios.
  static const String panelRatiosKey = 'ui_panel_ratios';

  /// Settings key for JSON-encoded view preferences.
  static const String viewPreferencesKey = 'ui_view_preferences';

  final SettingsService _settingsService;

  @override
  Future<WorkspaceLayoutPreferences> load() async {
    final sidebarCollapsed =
        await _settingsService.getBool(sidebarCollapsedKey) ?? false;
    final width =
        await _settingsService.getInt(windowWidthKey) ??
        WindowGeometry.defaultWidth;
    final height =
        await _settingsService.getInt(windowHeightKey) ??
        WindowGeometry.defaultHeight;
    final isMaximized =
        await _settingsService.getBool(windowMaximizedKey) ?? false;

    final panelRatios = _decodePanelRatios(
      await _settingsService.getString(panelRatiosKey),
    );
    final viewPreferences = _decodeViewPreferences(
      await _settingsService.getString(viewPreferencesKey),
    );

    return WorkspaceLayoutPreferences(
      sidebarCollapsed: sidebarCollapsed,
      windowGeometry: WindowGeometry(
        width: width,
        height: height,
        isMaximized: isMaximized,
      ).clamped(),
      panelRatios: panelRatios,
      viewPreferences: viewPreferences,
    );
  }

  @override
  Future<void> setSidebarCollapsed({required bool collapsed}) {
    return _settingsService.setBool(sidebarCollapsedKey, value: collapsed);
  }

  @override
  Future<void> setWindowGeometry(WindowGeometry geometry) async {
    final clamped = geometry.clamped();
    await _settingsService.setInt(windowWidthKey, clamped.width);
    await _settingsService.setInt(windowHeightKey, clamped.height);
    await _settingsService.setBool(
      windowMaximizedKey,
      value: clamped.isMaximized,
    );
  }

  @override
  Future<void> setPanelRatio(String paneId, double ratio) async {
    final current = _decodePanelRatios(
      await _settingsService.getString(panelRatiosKey),
    );
    final updated = Map<String, double>.from(current);
    updated[paneId] = ratio.clamp(0.15, 0.85);
    await _settingsService.setString(panelRatiosKey, jsonEncode(updated));
  }

  @override
  Future<void> setViewPreference(
    String viewId,
    WorkspaceViewPreference preference,
  ) async {
    final current = _decodeViewPreferences(
      await _settingsService.getString(viewPreferencesKey),
    );
    final updated = Map<String, Object?>.from({
      for (final entry in current.entries) entry.key: entry.value.toJson(),
    });
    updated[viewId] = preference.toJson();
    await _settingsService.setString(viewPreferencesKey, jsonEncode(updated));
  }

  Map<String, double> _decodePanelRatios(String? raw) {
    if (raw == null || raw.isEmpty) {
      return const <String, double>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return const <String, double>{};
      }
      final result = <String, double>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is num) {
          result[key] = value.toDouble().clamp(0.15, 0.85);
        }
      }
      return Map<String, double>.unmodifiable(result);
    } catch (_) {
      return const <String, double>{};
    }
  }

  Map<String, WorkspaceViewPreference> _decodeViewPreferences(String? raw) {
    if (raw == null || raw.isEmpty) {
      return const <String, WorkspaceViewPreference>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return const <String, WorkspaceViewPreference>{};
      }
      final result = <String, WorkspaceViewPreference>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is Map<String, Object?>) {
          result[key] = WorkspaceViewPreference.fromJson(value);
        } else if (key is String && value is Map) {
          result[key] = WorkspaceViewPreference.fromJson(
            value.map((k, v) => MapEntry(k.toString(), v)),
          );
        }
      }
      return Map<String, WorkspaceViewPreference>.unmodifiable(result);
    } catch (_) {
      return const <String, WorkspaceViewPreference>{};
    }
  }
}
