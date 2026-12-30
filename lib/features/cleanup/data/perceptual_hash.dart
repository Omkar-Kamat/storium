import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Decoded image dimensions and multi-orientation perceptual difference hashes.
class DecodedImageHash {
  /// Creates a [DecodedImageHash].
  const DecodedImageHash({
    required this.width,
    required this.height,
    required this.dHash,
    this.dHashVertical = 0,
    this.colorSignature,
    this.rotatedDHashes,
    this.rotatedDHashVerticals,
  });

  /// Original image width in pixels.
  final int width;

  /// Original image height in pixels.
  final int height;

  /// 64-bit horizontal difference hash computed on a 9x8 grayscale grid.
  final int dHash;

  /// 64-bit vertical difference hash computed on an 8x9 grayscale grid.
  final int dHashVertical;

  /// Optional 4x4 RGB color signature (48 bytes).
  final Uint8List? colorSignature;

  /// Optional 64-bit horizontal difference hashes for 90°, 180°, and 270° CW
  /// rotations (length 3 when populated).
  final List<int>? rotatedDHashes;

  /// Optional 64-bit vertical difference hashes for 90°, 180°, and 270° CW
  /// rotations (length 3 when populated).
  final List<int>? rotatedDHashVerticals;
}

/// Computes perceptual fingerprints (`dHash`) and similarity scores for images.
class PerceptualHasher {
  static const List<int> _pngSignature = <int>[
    137,
    80,
    78,
    71,
    13,
    10,
    26,
    10,
  ];

  /// Computes the Hamming distance (`0..64`) between two 64-bit hashes.
  static int hammingDistance(int hashA, int hashB) {
    var diff = hashA ^ hashB;
    var count = 0;
    while (diff != 0) {
      diff &= diff - 1;
      count++;
    }
    return count;
  }

  /// Converts a 64-bit Hamming [distance] into a percentage (`0..100`).
  static int similarityFromDistance(int distance) {
    final clamped = distance.clamp(0, 64);
    return (((64 - clamped) / 64) * 100).round();
  }

  /// Encodes [hash] into a compact `v2:` string for persistent caching in
  /// `index_entry_analysis.perceptual_hash`.
  static String encodeFingerprint(DecodedImageHash hash) {
    final rH = hash.rotatedDHashes;
    final rV = hash.rotatedDHashVerticals;
    final h90 = (rH != null && rH.length >= 3) ? rH[0] : hash.dHash;
    final h180 = (rH != null && rH.length >= 3) ? rH[1] : hash.dHash;
    final h270 = (rH != null && rH.length >= 3) ? rH[2] : hash.dHash;
    final v90 = (rV != null && rV.length >= 3) ? rV[0] : hash.dHashVertical;
    final v180 = (rV != null && rV.length >= 3) ? rV[1] : hash.dHashVertical;
    final v270 = (rV != null && rV.length >= 3) ? rV[2] : hash.dHashVertical;

    final buf = StringBuffer('v2:')
      ..write(_hex64(hash.dHash))
      ..write(':')
      ..write(_hex64(hash.dHashVertical))
      ..write(':')
      ..write(_hex64(h90))
      ..write(':')
      ..write(_hex64(v90))
      ..write(':')
      ..write(_hex64(h180))
      ..write(':')
      ..write(_hex64(v180))
      ..write(':')
      ..write(_hex64(h270))
      ..write(':')
      ..write(_hex64(v270));

    final color = hash.colorSignature;
    if (color != null && color.length == 48) {
      buf.write(':');
      for (var i = 0; i < 48; i++) {
        buf.write(color[i].toRadixString(16).padLeft(2, '0'));
      }
    }
    return buf.toString();
  }

  /// Decodes a `v2:` cached fingerprint string into a [DecodedImageHash].
  ///
  /// Returns `null` if [encoded] is not a valid `v2:` fingerprint.
  static DecodedImageHash? tryDecodeFingerprint(
    String encoded, {
    int width = 0,
    int height = 0,
  }) {
    if (!encoded.startsWith('v2:')) {
      return null;
    }
    final parts = encoded.split(':');
    if (parts.length != 9 && parts.length != 10) {
      return null;
    }
    final h0 = _parseHex64(parts[1]);
    final v0 = _parseHex64(parts[2]);
    final h90 = _parseHex64(parts[3]);
    final v90 = _parseHex64(parts[4]);
    final h180 = _parseHex64(parts[5]);
    final v180 = _parseHex64(parts[6]);
    final h270 = _parseHex64(parts[7]);
    final v270 = _parseHex64(parts[8]);
    if (h0 == null ||
        v0 == null ||
        h90 == null ||
        v90 == null ||
        h180 == null ||
        v180 == null ||
        h270 == null ||
        v270 == null) {
      return null;
    }

    Uint8List? color;
    if (parts.length == 10 && parts[9].length == 96) {
      final hex = parts[9];
      final bytes = Uint8List(48);
      for (var i = 0; i < 48; i++) {
        final b = int.tryParse(hex.substring(i * 2, i * 2 + 2), radix: 16);
        if (b == null) {
          return null;
        }
        bytes[i] = b;
      }
      color = bytes;
    }

    return DecodedImageHash(
      width: width,
      height: height,
      dHash: h0,
      dHashVertical: v0,
      colorSignature: color,
      rotatedDHashes: <int>[h90, h180, h270],
      rotatedDHashVerticals: <int>[v90, v180, v270],
    );
  }

  /// Computes combined perceptual similarity (`0..100`) using 128-bit
  /// bidirectional `dHash`, optional 90°/180°/270° rotated hashes, and
  /// brightness/contrast-tolerant 4x4 RGB color similarity.
  static int combinedSimilarity({
    required int dHashA,
    required int dHashVA,
    required Uint8List? colorA,
    required int dHashB,
    required int dHashVB,
    required Uint8List? colorB,
    List<int>? rotatedDHashesA,
    List<int>? rotatedDHashVerticalsA,
    int? minThresholdHint,
  }) {
    final hasRotations =
        rotatedDHashesA != null &&
        rotatedDHashesA.length >= 3 &&
        rotatedDHashVerticalsA != null &&
        rotatedDHashVerticalsA.length >= 3;
    final hasColor =
        colorA != null &&
        colorB != null &&
        colorA.length == 48 &&
        colorB.length == 48;

    var bestScore = 0;
    final rotationCount = hasRotations ? 4 : 1;

    for (var rot = 0; rot < rotationCount; rot++) {
      final hA = rot == 0 ? dHashA : rotatedDHashesA![rot - 1];
      final vA = rot == 0 ? dHashVA : rotatedDHashVerticalsA![rot - 1];
      final distH = hammingDistance(hA, dHashB);
      final distV = hammingDistance(vA, dHashVB);
      final hashSim = ((128 - (distH + distV)) / 128.0) * 100.0;

      if (!hasColor) {
        final score = hashSim.round().clamp(0, 100);
        if (score > bestScore) bestScore = score;
        continue;
      }

      // Fast pre-filter: even with 100% color similarity, can this rotation
      // beat both bestScore and minThresholdHint?
      final upperBound = (hashSim * 0.65 + 35.0).round();
      if (upperBound <= bestScore ||
          (minThresholdHint != null && upperBound < minThresholdHint)) {
        continue;
      }

      final colorSim = _colorSimilarity(colorA, colorB, rotationQuarterTurns: rot);
      final int score;
      if (colorSim.patternSim < 75.0 || colorSim.meanSim < 60.0) {
        score = (hashSim * 0.40 + colorSim.combined * 0.60).round().clamp(0, 82);
      } else {
        score = (hashSim * 0.65 + colorSim.combined * 0.35).round().clamp(0, 100);
      }
      if (score > bestScore) {
        bestScore = score;
      }
    }

    return bestScore;
  }

  static ({double patternSim, double meanSim, double combined}) _colorSimilarity(
    Uint8List colorA,
    Uint8List colorB, {
    required int rotationQuarterTurns,
  }) {
    var sumRA = 0.0;
    var sumGA = 0.0;
    var sumBA = 0.0;
    var sumRB = 0.0;
    var sumGB = 0.0;
    var sumBB = 0.0;

    for (var i = 0; i < 48; i += 3) {
      sumRA += colorA[i];
      sumGA += colorA[i + 1];
      sumBA += colorA[i + 2];
      sumRB += colorB[i];
      sumGB += colorB[i + 1];
      sumBB += colorB[i + 2];
    }

    const n = 16.0;
    final meanRA = sumRA / n;
    final meanGA = sumGA / n;
    final meanBA = sumBA / n;
    final meanRB = sumRB / n;
    final meanGB = sumGB / n;
    final meanBB = sumBB / n;

    final meanDiff =
        ((meanRA - meanRB).abs() +
            (meanGA - meanGB).abs() +
            (meanBA - meanBB).abs()) /
        (3.0 * 255.0);
    final meanSim = (100.0 - meanDiff * 100.0).clamp(0.0, 100.0);

    // Zero-mean L1 norms for contrast-invariant spatial color comparison.
    var normA = 0.0;
    var normB = 0.0;
    for (var i = 0; i < 48; i += 3) {
      normA +=
          (colorA[i] - meanRA).abs() +
          (colorA[i + 1] - meanGA).abs() +
          (colorA[i + 2] - meanBA).abs();
      normB +=
          (colorB[i] - meanRB).abs() +
          (colorB[i + 1] - meanGB).abs() +
          (colorB[i + 2] - meanBB).abs();
    }

    // Floor norms at 16*3*8 = 384 so nearly solid images don't amplify noise.
    final scaleA = math.max(normA / 48.0, 8.0);
    final scaleB = math.max(normB / 48.0, 8.0);

    var patternDiffSum = 0.0;
    for (var gy = 0; gy < 4; gy++) {
      for (var gx = 0; gx < 4; gx++) {
        final (srcX, srcY) = switch (rotationQuarterTurns) {
          1 => (gy, 3 - gx),
          2 => (3 - gx, 3 - gy),
          3 => (3 - gy, gx),
          _ => (gx, gy),
        };
        final idxA = (srcY * 4 + srcX) * 3;
        final idxB = (gy * 4 + gx) * 3;

        final dR =
            ((colorA[idxA] - meanRA) / scaleA -
                    (colorB[idxB] - meanRB) / scaleB)
                .abs();
        final dG =
            ((colorA[idxA + 1] - meanGA) / scaleA -
                    (colorB[idxB + 1] - meanGB) / scaleB)
                .abs();
        final dB =
            ((colorA[idxA + 2] - meanBA) / scaleA -
                    (colorB[idxB + 2] - meanBB) / scaleB)
                .abs();
        patternDiffSum += dR + dG + dB;
      }
    }

    // Typical max normalized L1 diff per component is ~2.0.
    final patternSim = (100.0 - (patternDiffSum / (48.0 * 2.0)) * 100.0)
        .clamp(0.0, 100.0);
    final combined = patternSim * 0.70 + meanSim * 0.30;
    return (patternSim: patternSim, meanSim: meanSim, combined: combined);
  }

  static String _hex64(int value) {
    final hi = ((value >> 32) & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
    final lo = (value & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
    return '$hi$lo';
  }

  static int? _parseHex64(String hex) {
    if (hex.length != 16) return null;
    final hi = int.tryParse(hex.substring(0, 8), radix: 16);
    final lo = int.tryParse(hex.substring(8, 16), radix: 16);
    if (hi == null || lo == null) return null;
    return (hi << 32) | lo;
  }

  /// Computes a 64-bit vertical `dHash` from an `8x9` row-major grayscale
  /// buffer (`72` bytes).
  static int dHashVerticalFromGray8x9(Uint8List gray72) {
    if (gray72.length < 72) {
      throw ArgumentError.value(
        gray72.length,
        'gray72.length',
        'Expected at least 72 bytes for an 8x9 grayscale image.',
      );
    }
    var hash = 0;
    var bit = 0;
    for (var y = 0; y < 8; y++) {
      final rowOffset = y * 8;
      final nextRowOffset = (y + 1) * 8;
      for (var x = 0; x < 8; x++) {
        if (gray72[rowOffset + x] > gray72[nextRowOffset + x]) {
          hash |= 1 << bit;
        }
        bit++;
      }
    }
    return hash;
  }

  /// Computes a 64-bit `dHash` from a `9x8` row-major grayscale buffer
  /// (`72` bytes).
  static int dHashFromGray9x8(Uint8List gray72) {
    if (gray72.length < 72) {
      throw ArgumentError.value(
        gray72.length,
        'gray72.length',
        'Expected at least 72 bytes for a 9x8 grayscale image.',
      );
    }
    var hash = 0;
    var bit = 0;
    for (var y = 0; y < 8; y++) {
      final rowOffset = y * 9;
      for (var x = 0; x < 8; x++) {
        if (gray72[rowOffset + x] > gray72[rowOffset + x + 1]) {
          hash |= 1 << bit;
        }
        bit++;
      }
    }
    return hash;
  }

  /// Computes horizontal `dHash`, vertical `dHash`, 90°/180°/270° rotated
  /// hashes, and a 4x4 RGB color signature from raw pixel bytes.
  static DecodedImageHash fingerprintsFromPixels({
    required Uint8List pixels,
    required int width,
    required int height,
    required int channels,
    int? originalWidth,
    int? originalHeight,
  }) {
    final reportedWidth = originalWidth ?? width;
    final reportedHeight = originalHeight ?? height;
    if (width <= 0 || height <= 0 || pixels.isEmpty) {
      return DecodedImageHash(
        width: reportedWidth,
        height: reportedHeight,
        dHash: 0,
      );
    }

    // Single pass area-downsample to 32x32 RGB + grayscale so all 4 rotations
    // and the 4x4 color signature share one fast pixel traversal.
    const grid = 32;
    final gray32 = Uint8List(grid * grid);
    final rgb32 = Uint8List(grid * grid * 3);

    for (var gy = 0; gy < grid; gy++) {
      final yStart = ((gy * height) ~/ grid).clamp(0, height - 1);
      final yEnd = (((gy + 1) * height) ~/ grid).clamp(yStart + 1, height);
      for (var gx = 0; gx < grid; gx++) {
        final xStart = ((gx * width) ~/ grid).clamp(0, width - 1);
        final xEnd = (((gx + 1) * width) ~/ grid).clamp(xStart + 1, width);

        var sumR = 0;
        var sumG = 0;
        var sumB = 0;
        var count = 0;
        for (var y = yStart; y < yEnd; y++) {
          final rowBase = y * width * channels;
          for (var x = xStart; x < xEnd; x++) {
            final idx = rowBase + x * channels;
            if (channels == 1) {
              final v = pixels[idx];
              sumR += v;
              sumG += v;
              sumB += v;
            } else {
              sumR += pixels[idx];
              sumG += pixels[idx + 1];
              sumB += pixels[idx + 2];
            }
            count++;
          }
        }

        final r = count > 0 ? sumR ~/ count : 0;
        final g = count > 0 ? sumG ~/ count : 0;
        final b = count > 0 ? sumB ~/ count : 0;
        final gIdx = gy * grid + gx;
        gray32[gIdx] = (299 * r + 587 * g + 114 * b) ~/ 1000;
        final rgbIdx = gIdx * 3;
        rgb32[rgbIdx] = r;
        rgb32[rgbIdx + 1] = g;
        rgb32[rgbIdx + 2] = b;
      }
    }

    final (h0, v0) = _hashesFromGray32(gray32, rotationQuarterTurns: 0);
    final (h90, v90) = _hashesFromGray32(gray32, rotationQuarterTurns: 1);
    final (h180, v180) = _hashesFromGray32(gray32, rotationQuarterTurns: 2);
    final (h270, v270) = _hashesFromGray32(gray32, rotationQuarterTurns: 3);

    final color4x4 = Uint8List(48);
    for (var gy = 0; gy < 4; gy++) {
      final yStart = gy * 8;
      final yEnd = yStart + 8;
      for (var gx = 0; gx < 4; gx++) {
        final xStart = gx * 8;
        final xEnd = xStart + 8;
        var sumR = 0;
        var sumG = 0;
        var sumB = 0;
        for (var y = yStart; y < yEnd; y++) {
          for (var x = xStart; x < xEnd; x++) {
            final idx = (y * grid + x) * 3;
            sumR += rgb32[idx];
            sumG += rgb32[idx + 1];
            sumB += rgb32[idx + 2];
          }
        }
        final outIdx = (gy * 4 + gx) * 3;
        color4x4[outIdx] = sumR >> 6;
        color4x4[outIdx + 1] = sumG >> 6;
        color4x4[outIdx + 2] = sumB >> 6;
      }
    }

    return DecodedImageHash(
      width: reportedWidth,
      height: reportedHeight,
      dHash: h0,
      dHashVertical: v0,
      colorSignature: color4x4,
      rotatedDHashes: <int>[h90, h180, h270],
      rotatedDHashVerticals: <int>[v90, v180, v270],
    );
  }

  static (int, int) _hashesFromGray32(
    Uint8List gray32, {
    required int rotationQuarterTurns,
  }) {
    int sampleGray(int x, int y) {
      final (sx, sy) = switch (rotationQuarterTurns) {
        1 => (y, 31 - x),
        2 => (31 - x, 31 - y),
        3 => (31 - y, x),
        _ => (x, y),
      };
      return gray32[sy * 32 + sx];
    }

    final gray9x8 = Uint8List(72);
    for (var gy = 0; gy < 8; gy++) {
      final y0 = (gy * 32) ~/ 8;
      final y1 = ((gy + 1) * 32) ~/ 8;
      for (var gx = 0; gx < 9; gx++) {
        final x0 = (gx * 32) ~/ 9;
        final x1 = (((gx + 1) * 32) ~/ 9).clamp(x0 + 1, 32);
        var sum = 0;
        var count = 0;
        for (var y = y0; y < y1; y++) {
          for (var x = x0; x < x1; x++) {
            sum += sampleGray(x, y);
            count++;
          }
        }
        gray9x8[gy * 9 + gx] = count > 0 ? sum ~/ count : 0;
      }
    }

    final gray8x9 = Uint8List(72);
    for (var gy = 0; gy < 9; gy++) {
      final y0 = (gy * 32) ~/ 9;
      final y1 = (((gy + 1) * 32) ~/ 9).clamp(y0 + 1, 32);
      for (var gx = 0; gx < 8; gx++) {
        final x0 = (gx * 32) ~/ 8;
        final x1 = ((gx + 1) * 32) ~/ 8;
        var sum = 0;
        var count = 0;
        for (var y = y0; y < y1; y++) {
          for (var x = x0; x < x1; x++) {
            sum += sampleGray(x, y);
            count++;
          }
        }
        gray8x9[gy * 8 + gx] = count > 0 ? sum ~/ count : 0;
      }
    }

    return (dHashFromGray9x8(gray9x8), dHashVerticalFromGray8x9(gray8x9));
  }

  /// Computes a 64-bit `dHash` from raw RGB or RGBA pixel bytes using box/area
  /// downsampling to `9x8` grayscale.
  static int dHashFromPixels({
    required Uint8List pixels,
    required int width,
    required int height,
    required int channels,
  }) {
    final gray = Uint8List(72);
    for (var gy = 0; gy < 8; gy++) {
      final yStart = (gy * height) ~/ 8;
      final yEnd = (((gy + 1) * height) ~/ 8).clamp(yStart + 1, height);
      for (var gx = 0; gx < 9; gx++) {
        final xStart = (gx * width) ~/ 9;
        final xEnd = (((gx + 1) * width) ~/ 9).clamp(xStart + 1, width);

        var sum = 0;
        var count = 0;
        for (var y = yStart; y < yEnd; y++) {
          final rowBase = y * width * channels;
          for (var x = xStart; x < xEnd; x++) {
            final idx = rowBase + x * channels;
            if (channels == 1) {
              sum += pixels[idx];
            } else {
              // Rec. 601 luminance approximation scaled by 1000.
              final r = pixels[idx];
              final g = pixels[idx + 1];
              final b = pixels[idx + 2];
              sum += (299 * r + 587 * g + 114 * b) ~/ 1000;
            }
            count++;
          }
        }
        gray[gy * 9 + gx] = count > 0 ? (sum ~/ count) : 0;
      }
    }
    return dHashFromGray9x8(gray);
  }

  /// Decodes an image file at [path] and returns its dimensions and `dHash`.
  ///
  /// Uses a fast pure-Dart PNG decoder first and falls back to `ffmpeg` for
  /// JPEG, WebP, BMP, GIF, HEIC, or non-standard PNG variants.
  static Future<DecodedImageHash?> hashFile(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return null;
    }

    try {
      final lower = path.toLowerCase();
      if (lower.endsWith('.png')) {
        final bytes = await file.readAsBytes();
        final pngHash = tryHashPngBytes(bytes);
        if (pngHash != null) {
          return pngHash;
        }
      }
    } catch (_) {
      // Fall back to ffmpeg below.
    }

    return _hashWithFfmpeg(path);
  }

  /// Attempts to decode 8-bit non-interlaced PNG [bytes] in pure Dart and
  /// return its [DecodedImageHash]. Returns `null` for unsupported formats.
  static DecodedImageHash? tryHashPngBytes(Uint8List bytes) {
    final decoded = _decodePngPixels(bytes);
    if (decoded == null) {
      return null;
    }
    return fingerprintsFromPixels(
      pixels: decoded.pixels,
      width: decoded.width,
      height: decoded.height,
      channels: decoded.channels,
    );
  }

  /// Computes a resolution-normalized Laplacian variance sharpness score for
  /// the image at [path] (higher = sharper, lower = blurrier). Returns `null`
  /// if the image cannot be decoded.
  static Future<double?> computeSharpnessScore(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return null;
    }

    try {
      if (path.toLowerCase().endsWith('.png')) {
        final bytes = await file.readAsBytes();
        final decoded = _decodePngPixels(bytes);
        if (decoded != null) {
          return sharpnessFromPixels(
            pixels: decoded.pixels,
            width: decoded.width,
            height: decoded.height,
            channels: decoded.channels,
          );
        }
      }
    } catch (_) {
      // Fall back to ffmpeg below.
    }

    return _sharpnessWithFfmpeg(path);
  }

  /// Computes a Laplacian variance sharpness score on a 64x64 downsampled
  /// grayscale grid from raw [pixels].
  static double sharpnessFromPixels({
    required Uint8List pixels,
    required int width,
    required int height,
    required int channels,
  }) {
    if (width < 3 || height < 3 || pixels.isEmpty) {
      return 0;
    }

    const targetW = 64;
    const targetH = 64;
    final sampleW = width < targetW ? width : targetW;
    final sampleH = height < targetH ? height : targetH;
    final gray = Float64List(sampleW * sampleH);

    for (var gy = 0; gy < sampleH; gy++) {
      final y0 = (gy * height) ~/ sampleH;
      final y1 = (((gy + 1) * height) ~/ sampleH).clamp(y0 + 1, height);
      for (var gx = 0; gx < sampleW; gx++) {
        final x0 = (gx * width) ~/ sampleW;
        final x1 = (((gx + 1) * width) ~/ sampleW).clamp(x0 + 1, width);
        var sum = 0.0;
        var count = 0;
        for (var y = y0; y < y1; y++) {
          for (var x = x0; x < x1; x++) {
            final idx = (y * width + x) * channels;
            if (channels == 1) {
              sum += pixels[idx];
            } else {
              sum +=
                  0.299 * pixels[idx] +
                  0.587 * pixels[idx + 1] +
                  0.114 * pixels[idx + 2];
            }
            count++;
          }
        }
        gray[gy * sampleW + gx] = count > 0 ? sum / count : 0.0;
      }
    }

    var sumLap = 0.0;
    var sumLapSq = 0.0;
    var lapCount = 0;
    for (var y = 1; y < sampleH - 1; y++) {
      for (var x = 1; x < sampleW - 1; x++) {
        final idx = y * sampleW + x;
        final lap =
            4.0 * gray[idx] -
            gray[idx - 1] -
            gray[idx + 1] -
            gray[idx - sampleW] -
            gray[idx + sampleW];
        sumLap += lap;
        sumLapSq += lap * lap;
        lapCount++;
      }
    }
    if (lapCount == 0) {
      return 0;
    }
    final mean = sumLap / lapCount;
    return (sumLapSq / lapCount) - (mean * mean);
  }

  static ({Uint8List pixels, int width, int height, int channels})?
  _decodePngPixels(Uint8List bytes) {
    if (bytes.length < 33) {
      return null;
    }
    for (var i = 0; i < _pngSignature.length; i++) {
      if (bytes[i] != _pngSignature[i]) {
        return null;
      }
    }

    var offset = 8;
    int? width;
    int? height;
    int? bitDepth;
    int? colorType;
    int? interlaceMethod;
    Uint8List? palette;
    final idatBuilder = BytesBuilder(copy: false);

    while (offset + 12 <= bytes.length) {
      final length = _readUint32BE(bytes, offset);
      offset += 4;
      final type = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      offset += 4;

      if (offset + length + 4 > bytes.length) {
        return null;
      }
      final dataStart = offset;
      final dataEnd = offset + length;
      offset = dataEnd + 4; // Skip CRC.

      if (type == 'IHDR') {
        if (length < 13) {
          return null;
        }
        width = _readUint32BE(bytes, dataStart);
        height = _readUint32BE(bytes, dataStart + 4);
        bitDepth = bytes[dataStart + 8];
        colorType = bytes[dataStart + 9];
        final compression = bytes[dataStart + 10];
        final filterMethod = bytes[dataStart + 11];
        interlaceMethod = bytes[dataStart + 12];
        if (compression != 0 || filterMethod != 0 || interlaceMethod != 0) {
          return null;
        }
        if (bitDepth != 8 || width <= 0 || height <= 0) {
          return null;
        }
      } else if (type == 'PLTE') {
        palette = Uint8List.sublistView(bytes, dataStart, dataEnd);
      } else if (type == 'IDAT') {
        idatBuilder.add(Uint8List.sublistView(bytes, dataStart, dataEnd));
      } else if (type == 'IEND') {
        break;
      }
    }

    if (width == null || height == null || colorType == null) {
      return null;
    }

    final srcChannels = switch (colorType) {
      0 => 1, // Grayscale
      2 => 3, // RGB
      3 => 1, // Indexed
      4 => 2, // Grayscale + Alpha
      6 => 4, // RGBA
      _ => 0,
    };
    if (srcChannels == 0) {
      return null;
    }
    if (colorType == 3 && palette == null) {
      return null;
    }

    final compressed = idatBuilder.takeBytes();
    if (compressed.isEmpty) {
      return null;
    }

    final raw = Uint8List.fromList(zlib.decode(compressed));
    final stride = width * srcChannels;
    if (raw.length < height * (stride + 1)) {
      return null;
    }

    final unfiltered = Uint8List(height * stride);
    for (var y = 0; y < height; y++) {
      final srcRowStart = y * (stride + 1);
      final filterType = raw[srcRowStart];
      final dstRowStart = y * stride;

      for (var x = 0; x < stride; x++) {
        final rawByte = raw[srcRowStart + 1 + x];
        final a = x >= srcChannels ? unfiltered[dstRowStart + x - srcChannels] : 0;
        final b = y > 0 ? unfiltered[dstRowStart - stride + x] : 0;
        final c = (x >= srcChannels && y > 0)
            ? unfiltered[dstRowStart - stride + x - srcChannels]
            : 0;

        final recon = switch (filterType) {
          0 => rawByte,
          1 => (rawByte + a) & 0xFF,
          2 => (rawByte + b) & 0xFF,
          3 => (rawByte + ((a + b) >> 1)) & 0xFF,
          4 => (rawByte + _paethPredictor(a, b, c)) & 0xFF,
          _ => -1,
        };
        if (recon < 0) {
          return null;
        }
        unfiltered[dstRowStart + x] = recon;
      }
    }

    if (colorType == 3 && palette != null) {
      final rgb = Uint8List(width * height * 3);
      for (var i = 0; i < width * height; i++) {
        final idx = unfiltered[i] * 3;
        if (idx + 2 < palette.length) {
          rgb[i * 3] = palette[idx];
          rgb[i * 3 + 1] = palette[idx + 1];
          rgb[i * 3 + 2] = palette[idx + 2];
        }
      }
      return (
        pixels: rgb,
        width: width,
        height: height,
        channels: 3,
      );
    }

    if (colorType == 4) {
      // Grayscale + Alpha -> extract grayscale channel.
      final gray = Uint8List(width * height);
      for (var i = 0; i < gray.length; i++) {
        gray[i] = unfiltered[i * 2];
      }
      return (
        pixels: gray,
        width: width,
        height: height,
        channels: 1,
      );
    }

    return (
      pixels: unfiltered,
      width: width,
      height: height,
      channels: srcChannels,
    );
  }

  static Future<double?> _sharpnessWithFfmpeg(String path) async {
    try {
      final result = await Process.run(
        'ffmpeg',
        <String>[
          '-v',
          'error',
          '-i',
          path,
          '-frames:v',
          '1',
          '-vf',
          'scale=64:64:flags=area',
          '-f',
          'rawvideo',
          '-pix_fmt',
          'gray',
          '-',
        ],
        stdoutEncoding: null,
      );
      if (result.exitCode != 0) {
        return null;
      }
      final stdoutBytes = result.stdout;
      if (stdoutBytes is! List<int> || stdoutBytes.length < 64 * 64) {
        return null;
      }
      return sharpnessFromPixels(
        pixels: Uint8List.fromList(stdoutBytes.sublist(0, 64 * 64)),
        width: 64,
        height: 64,
        channels: 1,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<DecodedImageHash?> _hashWithFfmpeg(String path) async {
    try {
      final results = await Future.wait<ProcessResult>(<Future<ProcessResult>>[
        Process.run('ffprobe', <String>[
          '-v',
          'error',
          '-select_streams',
          'v:0',
          '-show_entries',
          'stream=width,height',
          '-of',
          'csv=p=0:s=x',
          path,
        ]),
        Process.run(
          'ffmpeg',
          <String>[
            '-v',
            'error',
            '-i',
            path,
            '-frames:v',
            '1',
            '-vf',
            'scale=32:32:flags=area',
            '-f',
            'rawvideo',
            '-pix_fmt',
            'rgb24',
            '-',
          ],
          stdoutEncoding: null,
        ),
      ]);

      final probeResult = results[0];
      final result = results[1];

      var width = 0;
      var height = 0;
      if (probeResult.exitCode == 0) {
        final parts = probeResult.stdout.toString().trim().split('x');
        if (parts.length == 2) {
          width = int.tryParse(parts[0]) ?? 0;
          height = int.tryParse(parts[1]) ?? 0;
        }
      }

      if (result.exitCode != 0) {
        return null;
      }
      final stdoutBytes = result.stdout;
      const expectedBytes = 32 * 32 * 3;
      if (stdoutBytes is! List<int> || stdoutBytes.length < expectedBytes) {
        return null;
      }
      final rgb = Uint8List.fromList(stdoutBytes.sublist(0, expectedBytes));
      return fingerprintsFromPixels(
        pixels: rgb,
        width: 32,
        height: 32,
        channels: 3,
        originalWidth: width > 0 ? width : 32,
        originalHeight: height > 0 ? height : 32,
      );
    } catch (_) {
      return null;
    }
  }

  static int _readUint32BE(Uint8List data, int offset) {
    return (data[offset] << 24) |
        (data[offset + 1] << 16) |
        (data[offset + 2] << 8) |
        data[offset + 3];
  }

  static int _paethPredictor(int a, int b, int c) {
    final p = a + b - c;
    final pa = (p - a).abs();
    final pb = (p - b).abs();
    final pc = (p - c).abs();
    if (pa <= pb && pa <= pc) {
      return a;
    }
    if (pb <= pc) {
      return b;
    }
    return c;
  }
}
