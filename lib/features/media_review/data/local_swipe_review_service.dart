import 'dart:io';
import 'dart:typed_data';

import '../../../core/database/repositories/media_index_repository.dart';
import '../../../core/services/safe_trash_service.dart';
import '../domain/media_index_service.dart';
import '../domain/media_models.dart';
import '../domain/swipe_review_models.dart';
import '../domain/swipe_review_service.dart';

/// Local implementation of [SwipeReviewService] backed by [SafeTrashService],
/// [MediaIndexService], and [MediaIndexRepository].
class LocalSwipeReviewService implements SwipeReviewService {
  /// Creates a [LocalSwipeReviewService].
  const LocalSwipeReviewService({
    required this.mediaIndexService,
    required this.mediaIndexRepository,
    required this.safeTrashService,
  });

  /// Media index service used for thumbnail generation and caching.
  final MediaIndexService mediaIndexService;

  /// SQLite repository updated when trashed items leave the library.
  final MediaIndexRepository mediaIndexRepository;

  /// Recoverable Safe Trash service used by Confirm Delete All.
  final SafeTrashService safeTrashService;

  @override
  Future<Uint8List?> loadFullImageBytes(MediaItem item) async {
    if (item.type != MediaType.photo) {
      return loadThumbnailBytes(item);
    }
    try {
      final file = File(item.path);
      if (await file.exists()) {
        return await file.readAsBytes();
      }
    } catch (_) {
      // Fall back to thumbnail if direct read fails.
    }
    return loadThumbnailBytes(item);
  }

  @override
  Future<Uint8List?> loadThumbnailBytes(MediaItem item) {
    return mediaIndexService.loadThumbnailBytes(item);
  }

  @override
  Future<SwipeTrashResult> confirmDeleteAll(List<MediaItem> items) async {
    if (items.isEmpty) {
      return const SwipeTrashResult(
        trashedPaths: <String>[],
        failedPaths: <String>[],
        bytesMovedToTrash: 0,
      );
    }

    final trashedPaths = <String>[];
    final failedPaths = <String>[];
    var bytesMoved = 0;
    String? lastError;

    for (final item in items) {
      try {
        final entry = await safeTrashService.moveToHolding(item.path);
        trashedPaths.add(item.path);
        bytesMoved += entry.sizeBytes > 0 ? entry.sizeBytes : item.sizeBytes;
      } catch (error) {
        failedPaths.add(item.path);
        lastError = error.toString();
      }
    }

    if (trashedPaths.isNotEmpty) {
      await mediaIndexRepository.deleteByPaths(trashedPaths);
    }

    return SwipeTrashResult(
      trashedPaths: trashedPaths,
      failedPaths: failedPaths,
      bytesMovedToTrash: bytesMoved,
      errorMessage: failedPaths.isEmpty
          ? null
          : 'Could not move ${failedPaths.length} item(s) to Safe Trash: $lastError',
    );
  }
}
