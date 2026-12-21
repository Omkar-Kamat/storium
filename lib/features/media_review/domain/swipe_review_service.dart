import 'dart:typed_data';

import 'media_models.dart';
import 'swipe_review_models.dart';

/// Pure-Dart service contract powering the Swipe Review screen.
abstract interface class SwipeReviewService {
  /// Loads full-resolution image bytes for [item] when it is a photo.
  Future<Uint8List?> loadFullImageBytes(MediaItem item);

  /// Loads cached thumbnail / poster / cover-art bytes for [item].
  Future<Uint8List?> loadThumbnailBytes(MediaItem item);

  /// Moves all [items] from the Review Tray into Safe Trash and removes them
  /// from the media index.
  Future<SwipeTrashResult> confirmDeleteAll(List<MediaItem> items);
}
