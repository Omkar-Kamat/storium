import 'settings_service.dart';

/// Quick actions triggered from the desktop system tray icon or menu.
enum TrayAction {
  /// Show and focus the main Storage Keeper window.
  open('open'),

  /// Open the Cleanup screen for a quick clean.
  quickClean('quick_clean'),

  /// Open the Updates screen and check for updates.
  checkUpdates('check_updates'),

  /// Open the Media Review screen for swipe review.
  swipeReview('swipe_review'),

  /// Quit the application completely.
  quit('quit');

  const TrayAction(this.wireValue);

  /// Wire identifier sent across the native window/tray channel.
  final String wireValue;

  /// Parses a [TrayAction] from its [wireValue], defaulting to [open].
  static TrayAction fromWire(String? value) {
    for (final action in values) {
      if (action.wireValue == value) {
        return action;
      }
    }
    return TrayAction.open;
  }
}

/// Abstract contract for controlling the Linux system tray and window state.
abstract interface class SystemTrayService {
  /// Settings key for whether the app should start minimised to the tray.
  static const String startMinimizedKey = 'start_minimized';

  /// Settings key for whether the system tray icon is enabled.
  static const String trayEnabledKey = 'system_tray_enabled';

  /// Initializes the tray bridge and registers [onAction] for tray events.
  Future<void> initialize({
    required void Function(TrayAction action) onAction,
  });

  /// Returns whether the app is configured to start minimised.
  Future<bool> getStartMinimized();

  /// Persists and applies the [startMinimized] preference.
  Future<void> setStartMinimized({required bool startMinimized});

  /// Returns whether the system tray icon is enabled.
  Future<bool> getTrayEnabled();

  /// Persists and applies whether the system tray icon is [enabled].
  Future<void> setTrayEnabled({required bool enabled});

  /// Shows and focuses the main application window.
  Future<void> showWindow();

  /// Hides the main application window to the system tray.
  Future<void> hideWindow();

  /// Quits the application.
  Future<void> quit();
}

/// No-op [SystemTrayService] used in unit/widget tests without a native runner.
class NoopSystemTrayService implements SystemTrayService {
  /// Creates a [NoopSystemTrayService] backed by optional [settingsService].
  NoopSystemTrayService({this._settingsService});

  final SettingsService? _settingsService;
  bool _startMinimized = false;
  bool _trayEnabled = true;

  @override
  Future<void> initialize({
    required void Function(TrayAction action) onAction,
  }) async {}

  @override
  Future<bool> getStartMinimized() async {
    return await _settingsService?.getBool(SystemTrayService.startMinimizedKey) ??
        _startMinimized;
  }

  @override
  Future<void> setStartMinimized({required bool startMinimized}) async {
    _startMinimized = startMinimized;
    await _settingsService?.setBool(
      SystemTrayService.startMinimizedKey,
      value: startMinimized,
    );
  }

  @override
  Future<bool> getTrayEnabled() async {
    return await _settingsService?.getBool(SystemTrayService.trayEnabledKey) ??
        _trayEnabled;
  }

  @override
  Future<void> setTrayEnabled({required bool enabled}) async {
    _trayEnabled = enabled;
    await _settingsService?.setBool(
      SystemTrayService.trayEnabledKey,
      value: enabled,
    );
  }

  @override
  Future<void> showWindow() async {}

  @override
  Future<void> hideWindow() async {}

  @override
  Future<void> quit() async {}
}
