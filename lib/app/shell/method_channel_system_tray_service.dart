import 'package:flutter/services.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/services/system_tray_service.dart';

/// [SystemTrayService] implementation bridged to the Linux GTK runner via
/// `storage_keeper/window_tray`.
class MethodChannelSystemTrayService implements SystemTrayService {
  /// Creates a [MethodChannelSystemTrayService].
  MethodChannelSystemTrayService({
    required this._settingsService,
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('storage_keeper/window_tray');

  final SettingsService _settingsService;
  final MethodChannel _channel;
  void Function(TrayAction action)? _onAction;

  @override
  Future<void> initialize({
    required void Function(TrayAction action) onAction,
  }) async {
    _onAction = onAction;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onTrayAction') {
        final action = TrayAction.fromWire(call.arguments as String?);
        _onAction?.call(action);
      }
      return null;
    });

    final trayEnabled = await getTrayEnabled();
    await _invokeSafe('setTrayEnabled', trayEnabled);

    final startMinimized = await getStartMinimized();
    if (startMinimized) {
      await _invokeSafe('setStartMinimized', true);
    }
  }

  @override
  Future<bool> getStartMinimized() async {
    return await _settingsService.getBool(SystemTrayService.startMinimizedKey) ??
        false;
  }

  @override
  Future<void> setStartMinimized({required bool startMinimized}) async {
    await _settingsService.setBool(
      SystemTrayService.startMinimizedKey,
      value: startMinimized,
    );
    await _invokeSafe('setStartMinimized', startMinimized);
  }

  @override
  Future<bool> getTrayEnabled() async {
    return await _settingsService.getBool(SystemTrayService.trayEnabledKey) ??
        true;
  }

  @override
  Future<void> setTrayEnabled({required bool enabled}) async {
    await _settingsService.setBool(
      SystemTrayService.trayEnabledKey,
      value: enabled,
    );
    await _invokeSafe('setTrayEnabled', enabled);
  }

  @override
  Future<void> showWindow() => _invokeSafe('showWindow');

  @override
  Future<void> hideWindow() => _invokeSafe('hideWindow');

  @override
  Future<void> quit() => _invokeSafe('quit');

  Future<void> _invokeSafe(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Ignored in headless/widget tests without a native Linux runner.
    }
  }
}
