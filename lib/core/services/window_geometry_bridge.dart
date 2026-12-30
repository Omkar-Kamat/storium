import 'package:storage_keeper/core/services/workspace_preferences_service.dart';

/// Pure-Dart bridge for restoring and observing native desktop window geometry.
abstract interface class WindowGeometryBridge {
  /// Registers [onGeometryChanged] and applies initial [geometry] if supported.
  Future<void> initialize({
    required WindowGeometry initialGeometry,
    required void Function(WindowGeometry geometry) onGeometryChanged,
  });

  /// Applies [geometry] to the native desktop window.
  Future<void> applyGeometry(WindowGeometry geometry);
}
