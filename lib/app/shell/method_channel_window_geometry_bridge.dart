import 'dart:async';

import 'package:flutter/services.dart';
import 'package:storage_keeper/core/services/window_geometry_bridge.dart';
import 'package:storage_keeper/core/services/workspace_preferences_service.dart';

/// [WindowGeometryBridge] bridged to the Linux GTK runner via
/// `storage_keeper/window_geometry`.
class MethodChannelWindowGeometryBridge implements WindowGeometryBridge {
  /// Creates a [MethodChannelWindowGeometryBridge].
  MethodChannelWindowGeometryBridge({
    MethodChannel? channel,
    this.debounceDuration = const Duration(milliseconds: 350),
  }) : _channel =
            channel ?? const MethodChannel('storage_keeper/window_geometry');

  final MethodChannel _channel;

  /// Debounce duration before persisting window resize notifications.
  final Duration debounceDuration;
  void Function(WindowGeometry geometry)? _onGeometryChanged;
  Timer? _debounceTimer;
  WindowGeometry? _pendingGeometry;

  @override
  Future<void> initialize({
    required WindowGeometry initialGeometry,
    required void Function(WindowGeometry geometry) onGeometryChanged,
  }) async {
    _onGeometryChanged = onGeometryChanged;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onWindowGeometryChanged' && call.arguments is Map) {
        final args = call.arguments as Map;
        final width = (args['width'] as num?)?.toInt();
        final height = (args['height'] as num?)?.toInt();
        final maximized = args['maximized'] as bool? ?? false;
        if (width != null && height != null) {
          final geometry = WindowGeometry(
            width: width,
            height: height,
            isMaximized: maximized,
          ).clamped();
          _scheduleNotify(geometry);
        }
      }
      return null;
    });

    await applyGeometry(initialGeometry);
  }

  void _scheduleNotify(WindowGeometry geometry) {
    _pendingGeometry = geometry;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () {
      final latest = _pendingGeometry;
      if (latest != null) {
        _onGeometryChanged?.call(latest);
      }
    });
  }

  @override
  Future<void> applyGeometry(WindowGeometry geometry) async {
    final clamped = geometry.clamped();
    try {
      await _channel.invokeMethod<void>('setWindowGeometry', <String, Object?>{
        'width': clamped.width,
        'height': clamped.height,
        'maximized': clamped.isMaximized,
      });
    } on MissingPluginException {
      // Ignored in headless/widget tests without a native Linux runner.
    }
  }

  /// Disposes any pending debounce timer.
  void dispose() {
    _debounceTimer?.cancel();
  }
}
