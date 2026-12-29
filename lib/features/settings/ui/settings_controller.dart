import 'package:flutter/foundation.dart';
import 'package:storage_keeper/core/auth/auth.dart';
import 'package:storage_keeper/core/database/models/filing_preference_entry.dart';
import 'package:storage_keeper/core/services/file_manager_integration_service.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_service.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/system_tray_service.dart';
import 'package:storage_keeper/features/settings/domain/settings_bundle_models.dart';
import 'package:storage_keeper/features/settings/domain/settings_bundle_service.dart';

/// Controller for application preferences on [SettingsPage].
class SettingsController extends ChangeNotifier {
  /// Creates a [SettingsController].
  SettingsController({
    required this._notificationService,
    required this._trayService,
    this._safeTrashService,
    this._learnedPreferencesService,
    this._fileManagerIntegrationService,
    this._settingsBundleService,
    this._adminSessionService,
  });

  final DesktopNotificationService _notificationService;
  final SystemTrayService _trayService;
  final SafeTrashService? _safeTrashService;
  final LearnedFilingPreferencesService? _learnedPreferencesService;
  final FileManagerIntegrationService? _fileManagerIntegrationService;
  final SettingsBundleService? _settingsBundleService;
  final AdminSessionService? _adminSessionService;

  AdminSessionPreferences _adminSessionPreferences =
      const AdminSessionPreferences();

  NotificationPreferences _notifications = const NotificationPreferences();
  bool _trayEnabled = true;
  bool _startMinimized = false;
  int _retentionDays = 30;
  int _devArtifactRetentionDays = 7;
  List<FilingPreferenceEntry> _learnedPreferences =
      const <FilingPreferenceEntry>[];
  FileManagerIntegrationStatus? _fileManagerStatus;
  SettingsBundleSummary? _lastBundleSummary;
  bool _isFileManagerBusy = false;
  bool _isBundleBusy = false;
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

  /// Current status of the Ubuntu file manager integration.
  FileManagerIntegrationStatus? get fileManagerStatus => _fileManagerStatus;

  /// Whether file manager integration controls are available.
  bool get supportsFileManagerIntegration =>
      _fileManagerIntegrationService != null;

  /// Whether a file manager integration install/remove action is running.
  bool get isFileManagerBusy => _isFileManagerBusy;

  /// Whether settings export/import is connected.
  bool get supportsSettingsBundle => _settingsBundleService != null;

  /// Whether administrator session preferences are connected.
  bool get supportsAdminSession => _adminSessionService != null;

  /// Current administrator session preferences.
  AdminSessionPreferences get adminSessionPreferences =>
      _adminSessionPreferences;

  /// Whether a settings export or import is currently in progress.
  bool get isBundleBusy => _isBundleBusy;

  /// Summary of the most recent export or import operation.
  SettingsBundleSummary? get lastBundleSummary => _lastBundleSummary;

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
      if (_fileManagerIntegrationService != null) {
        _fileManagerStatus = await _fileManagerIntegrationService.getStatus();
      }
      if (_adminSessionService != null) {
        _adminSessionPreferences =
            await _adminSessionService.loadPreferences();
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

  /// Updates administrator session preferences and persists them.
  Future<void> updateAdminSessionPreferences(
    AdminSessionPreferences preferences,
  ) async {
    _adminSessionPreferences = preferences;
    notifyListeners();
    await _adminSessionService?.savePreferences(preferences);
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

  /// Installs the "Open in Storage Keeper" action in Ubuntu Files.
  Future<void> installFileManagerIntegration() async {
    final service = _fileManagerIntegrationService;
    if (service == null || _isFileManagerBusy) {
      return;
    }
    _isFileManagerBusy = true;
    notifyListeners();
    try {
      _fileManagerStatus = await service.install();
      _statusMessage = 'Added "Open in Storage Keeper" to Ubuntu Files.';
    } catch (error) {
      _statusMessage = 'Could not install file manager action: $error';
    } finally {
      _isFileManagerBusy = false;
      notifyListeners();
    }
  }

  /// Removes the "Open in Storage Keeper" action from Ubuntu Files.
  Future<void> uninstallFileManagerIntegration() async {
    final service = _fileManagerIntegrationService;
    if (service == null || _isFileManagerBusy) {
      return;
    }
    _isFileManagerBusy = true;
    notifyListeners();
    try {
      _fileManagerStatus = await service.uninstall();
      _statusMessage = 'Removed "Open in Storage Keeper" from Ubuntu Files.';
    } catch (error) {
      _statusMessage = 'Could not remove file manager action: $error';
    } finally {
      _isFileManagerBusy = false;
      notifyListeners();
    }
  }

  /// Exports protected locations, favourites, learned preferences, and
  /// Auto Care choices to a user-chosen file.
  Future<SettingsBundleSummary?> exportSettingsBundle() async {
    final service = _settingsBundleService;
    if (service == null || _isBundleBusy) {
      return null;
    }
    _isBundleBusy = true;
    notifyListeners();
    try {
      final path = await service.pickExportFile();
      if (path == null) {
        return null;
      }
      final summary = await service.exportToFile(path);
      _lastBundleSummary = summary;
      _statusMessage =
          'Exported ${summary.totalItems} settings items to ${summary.filePath}.';
      return summary;
    } catch (error) {
      _statusMessage = 'Could not export settings: $error';
      return null;
    } finally {
      _isBundleBusy = false;
      notifyListeners();
    }
  }

  /// Imports settings from a user-chosen file and refreshes preferences.
  Future<SettingsBundleSummary?> importSettingsBundle({
    Future<void> Function()? onAfterImport,
  }) async {
    final service = _settingsBundleService;
    if (service == null || _isBundleBusy) {
      return null;
    }
    _isBundleBusy = true;
    notifyListeners();
    try {
      final path = await service.pickImportFile();
      if (path == null) {
        return null;
      }
      final summary = await service.importFromFile(path);
      _lastBundleSummary = summary;
      if (_learnedPreferencesService != null) {
        _learnedPreferences =
            await _learnedPreferencesService.listPreferences();
      }
      if (onAfterImport != null) {
        await onAfterImport();
      }
      _statusMessage =
          'Restored ${summary.protectedLocationsCount} protected locations, '
          '${summary.favouriteFoldersCount} favourites, '
          '${summary.learnedPreferencesCount} learned preferences, and '
          '${summary.autoCareChoicesCount} Auto Care choices.';
      return summary;
    } catch (error) {
      _statusMessage = 'Could not import settings: $error';
      return null;
    } finally {
      _isBundleBusy = false;
      notifyListeners();
    }
  }

  /// Clears the transient status message.
  void clearStatus() {
    _statusMessage = null;
    notifyListeners();
  }
}
