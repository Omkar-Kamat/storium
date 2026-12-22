import 'package:flutter/foundation.dart';
import 'package:storage_keeper/core/database/models/filing_preference_entry.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_service.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/system_tray_service.dart';

/// Controller for application preferences on [SettingsPage].
class SettingsController extends ChangeNotifier {
  /// Creates a [SettingsController].
  SettingsController({
    required this._notificationService,
    required this._trayService,
    this._safeTrashService,
    this._learnedPreferencesService,
  });

  final DesktopNotificationService _notificationService;
  final SystemTrayService _trayService;
  final SafeTrashService? _safeTrashService;
  final LearnedFilingPreferencesService? _learnedPreferencesService;

  NotificationPreferences _notifications = const NotificationPreferences();
  bool _trayEnabled = true;
  bool _startMinimized = false;
  int _retentionDays = 30;
  int _devArtifactRetentionDays = 7;
  List<FilingPreferenceEntry> _learnedPreferences =
      const <FilingPreferenceEntry>[];
  bool _isLoading = false;
  bool _hasLoaded = false;
  String? _statusMessage;

  /// Current notification preferences for every [NotificationType].
  NotificationPreferences get notifications => _notifications;

  /// Whether the system tray icon is enabled.
  bool get trayEnabled => _trayEnabled;

  /// Whether the app starts minimised to the system tray.
  bool get startMinimized => _startMinimized;

  /// Safe Trash retention period in days.
  int get retentionDays => _retentionDays;

  /// Shorter Safe Trash retention period in days for developer artifacts.
  int get devArtifactRetentionDays => _devArtifactRetentionDays;

  /// Remembered filing preferences shown in Settings.
  List<FilingPreferenceEntry> get learnedPreferences => _learnedPreferences;

  /// Whether learned preferences management is connected.
  bool get supportsLearnedPreferences => _learnedPreferencesService != null;

  /// Whether preferences are currently loading.
  bool get isLoading => _isLoading;

  /// Whether initial load has completed.
  bool get hasLoaded => _hasLoaded;

  /// Transient status feedback message.
  String? get statusMessage => _statusMessage;

  /// Loads preferences if not yet loaded.
  Future<void> initialize() async {
    if (_hasLoaded || _isLoading) {
      return;
    }
    await refresh();
  }

  /// Reloads all preferences from storage.
  Future<void> refresh() async {
    _isLoading = true;
    notifyListeners();
    try {
      _notifications = await _notificationService.loadPreferences();
      _trayEnabled = await _trayService.getTrayEnabled();
      _startMinimized = await _trayService.getStartMinimized();
      if (_safeTrashService != null) {
        _retentionDays = await _safeTrashService.getRetentionDays();
        _devArtifactRetentionDays =
            await _safeTrashService.getDevArtifactRetentionDays();
      }
      if (_learnedPreferencesService != null) {
        _learnedPreferences =
            await _learnedPreferencesService.listPreferences();
      }
      _hasLoaded = true;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Toggles a specific [NotificationType].
  Future<void> setNotificationEnabled(
    NotificationType type, {
    required bool enabled,
  }) async {
    _notifications = _notifications.withType(type, enabled: enabled);
    notifyListeners();
    await _notificationService.setEnabled(type, enabled: enabled);
  }

  /// Toggles the desktop system tray icon.
  Future<void> setTrayEnabled({required bool enabled}) async {
    _trayEnabled = enabled;
    notifyListeners();
    await _trayService.setTrayEnabled(enabled: enabled);
  }

  /// Toggles starting minimised to the system tray.
  Future<void> setStartMinimized({required bool startMinimized}) async {
    _startMinimized = startMinimized;
    notifyListeners();
    await _trayService.setStartMinimized(startMinimized: startMinimized);
  }

  /// Updates the Safe Trash retention period in days.
  Future<void> setRetentionDays(int days) async {
    _retentionDays = days;
    notifyListeners();
    await _safeTrashService?.setRetentionDays(days);
  }

  /// Updates the shorter Safe Trash retention period for developer artifacts.
  Future<void> setDevArtifactRetentionDays(int days) async {
    _devArtifactRetentionDays = days;
    notifyListeners();
    await _safeTrashService?.setDevArtifactRetentionDays(days);
  }

  /// Updates an existing learned filing preference and refreshes the list.
  Future<void> updateLearnedPreference(FilingPreferenceEntry preference) async {
    final service = _learnedPreferencesService;
    if (service == null) {
      return;
    }
    await service.updatePreference(preference);
    _learnedPreferences = await service.listPreferences();
    notifyListeners();
  }

  /// Deletes the learned filing preference with [id] and refreshes the list.
  Future<void> deleteLearnedPreference(int id) async {
    final service = _learnedPreferencesService;
    if (service == null) {
      return;
    }
    await service.deletePreference(id);
    _learnedPreferences = await service.listPreferences();
    notifyListeners();
  }

  /// Opens a folder picker for editing a learned preference destination.
  Future<String?> pickLearnedPreferenceFolder({String? initialPath}) async {
    return _learnedPreferencesService?.pickDestinationFolder(
      initialPath: initialPath,
    );
  }

  /// Dispatches a sample weekly review notification to verify desktop delivery.
  Future<void> sendTestNotification() async {
    final sent = await _notificationService.notifyWeeklyReview(
      newPhotoCount: 85,
      estimatedMinutes: 3,
      ignoreCooldown: true,
    );
    _statusMessage = sent
        ? 'Test notification sent.'
        : 'Notification skipped (disabled in settings or notify-send unavailable).';
    notifyListeners();
  }

  /// Clears the transient status message.
  void clearStatus() {
    _statusMessage = null;
    notifyListeners();
  }
}
