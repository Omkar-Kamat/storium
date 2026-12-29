import 'dart:typed_data';

import 'quick_look_models.dart';

/// Shared pure-Dart preview service for Universal Quick Look (`QLK-01` to `QLK-08`).
abstract class QuickLookService {
  /// Classifies [item] into a [QuickLookMediaKind] without executing content.
  QuickLookMediaKind classify(QuickLookItem item);

  /// Lazily loads preview data, metadata, and native Open With apps for [item].
  Future<QuickLookPreviewPayload> loadPreview(QuickLookItem item);

  /// Lazily loads or generates thumbnail bytes using the shared cache.
  Future<Uint8List?> loadThumbnailBytes(QuickLookItem item);

  /// Returns cached thumbnail bytes synchronously if already in memory.
  Uint8List? getCachedThumbnail(
    String path, {
    int? sizeBytes,
    DateTime? modifiedAt,
  });

  /// Clears in-memory cached thumbnails.
  void clearCache();

  /// Lists native desktop applications that can open [path].
  Future<List<QuickLookOpenWithApp>> listOpenWithApps(String path);

  /// Opens [path] with the system default application.
  Future<bool> openDefault(String path);

  /// Opens [path] with a specific [app].
  Future<bool> openWithApp(String path, QuickLookOpenWithApp app);

  /// Reveals [path] in the system file manager.
  Future<bool> showInFolder(String path);
}
