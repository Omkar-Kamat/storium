import 'dart:isolate';
import 'dart:typed_data';

import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/scanner/lazy_analysis_service.dart';

import 'perceptual_hash.dart';

/// Pure-Dart [LazyMediaAnalysisDelegate] that computes and encodes
/// multi-orientation perceptual fingerprints and image dimensions in an isolate.
class PerceptualMediaAnalysisDelegate implements LazyMediaAnalysisDelegate {
  /// Creates a [PerceptualMediaAnalysisDelegate].
  const PerceptualMediaAnalysisDelegate();

  @override
  Future<LazyMediaMetadata?> analyzeMedia(
    IndexEntry entry, {
    required bool needPerceptualHash,
    required bool needMediaMetadata,
  }) async {
    if (!needPerceptualHash && !needMediaMetadata) {
      return null;
    }
    final path = entry.path;
    final decoded = await Isolate.run(() => PerceptualHasher.hashFile(path));
    if (decoded == null) {
      return null;
    }
    return LazyMediaMetadata(
      perceptualHash: needPerceptualHash
          ? PerceptualHasher.encodeFingerprint(decoded)
          : null,
      width: decoded.width > 0 ? decoded.width : null,
      height: decoded.height > 0 ? decoded.height : null,
    );
  }

  @override
  Future<Uint8List?> generateThumbnail(IndexEntry entry) async {
    return null;
  }
}
