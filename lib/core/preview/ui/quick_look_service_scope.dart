import 'package:material_ui/material_ui.dart';

import '../../../features/media_review/ui/swipe_media_player.dart';
import '../data/local_quick_look_service.dart';
import '../domain/quick_look_service.dart';

/// Provides the shared [QuickLookService] and [SwipeMediaPlayerFactory] down
/// the widget tree (`QLK-01` to `QLK-08`).
class QuickLookServiceScope extends InheritedWidget {
  /// Creates a [QuickLookServiceScope].
  const QuickLookServiceScope({
    required this.service,
    required super.child,
    this.playerFactory = defaultSwipeMediaPlayerFactory,
    super.key,
  });

  /// Shared preview service (with shared thumbnail cache).
  final QuickLookService service;

  /// Factory for video/audio playback in Quick Look.
  final SwipeMediaPlayerFactory playerFactory;

  static QuickLookService? _fallbackService;

  /// Returns the nearest [QuickLookService] or a lazily created shared default.
  static QuickLookService of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<QuickLookServiceScope>();
    if (scope != null) {
      return scope.service;
    }
    return _fallbackService ??= LocalQuickLookService();
  }

  /// Returns the nearest [SwipeMediaPlayerFactory] or the default factory.
  static SwipeMediaPlayerFactory playerFactoryOf(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<QuickLookServiceScope>();
    return scope?.playerFactory ?? defaultSwipeMediaPlayerFactory;
  }

  @override
  bool updateShouldNotify(QuickLookServiceScope oldWidget) {
    return service != oldWidget.service ||
        playerFactory != oldWidget.playerFactory;
  }
}
