import 'dart:io';
import 'dart:typed_data';

/// Decoded image dimensions and bidirectional perceptual difference hashes.
class DecodedImageHash {
  /// Creates a [DecodedImageHash].
  const DecodedImageHash({
    required this.width,
    required this.height,
    required this.dHash,
    this.dHashVertical = 0,
    this.colorSignature,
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

  /// Computes combined perceptual similarity (`0..100`) using 128-bit
  /// bidirectional `dHash` and (when available) 4x4 RGB color similarity.
  static int combinedSimilarity({
    required int dHashA,
    required int dHashVA,
    required Uint8List? colorA,
    required int dHashB,
    required int dHashVB,
    required Uint8List? colorB,
  }) {
    final distH = hammingDistance(dHashA, dHashB);
    final distV = hammingDistance(dHashVA, dHashVB);
    final hashSim = ((128 - (distH + distV)) / 128) * 100.0;

    if (colorA == null ||
        colorB == null ||
        colorA.length != 48 ||
        colorB.length != 48) {
      return hashSim.round().clamp(0, 100);
    }

    var totalDiff = 0;
    for (var i = 0; i < 48; i++) {
      totalDiff += (colorA[i] - colorB[i]).abs();
    }
    final colorSim = 100.0 - ((totalDiff / (48 * 255)) * 100.0);
    // Reject pairs whose overall color composition is clearly different.
    if (colorSim < 90.0) {
      return (hashSim * 0.4 + colorSim * 0.6).round().clamp(0, 84);
    }
    return (hashSim * 0.55 + colorSim * 0.45).round().clamp(0, 100);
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

  /// Computes horizontal `dHash`, vertical `dHash`, and a 4x4 RGB color
  /// signature from raw pixel bytes.
  static DecodedImageHash fingerprintsFromPixels({
    required Uint8List pixels,
    required int width,
    required int height,
    required int channels,
  }) {
    final dHashH = dHashFromPixels(
      pixels: pixels,
      width: width,
      height: height,
      channels: channels,
    );

    final gray8x9 = Uint8List(72);
    for (var gy = 0; gy < 9; gy++) {
      final yStart = (gy * height) ~/ 9;
      final yEnd = (((gy + 1) * height) ~/ 9).clamp(yStart + 1, height);
      for (var gx = 0; gx < 8; gx++) {
        final xStart = (gx * width) ~/ 8;
        final xEnd = (((gx + 1) * width) ~/ 8).clamp(xStart + 1, width);

        var sum = 0;
        var count = 0;
        for (var y = yStart; y < yEnd; y++) {
          final rowBase = y * width * channels;
          for (var x = xStart; x < xEnd; x++) {
            final idx = rowBase + x * channels;
            if (channels == 1) {
              sum += pixels[idx];
            } else {
              sum +=
                  (299 * pixels[idx] +
                      587 * pixels[idx + 1] +
                      114 * pixels[idx + 2]) ~/
                  1000;
            }
            count++;
          }
        }
        gray8x9[gy * 8 + gx] = count > 0 ? (sum ~/ count) : 0;
      }
    }
    final dHashV = dHashVerticalFromGray8x9(gray8x9);

    final color4x4 = Uint8List(48);
    for (var gy = 0; gy < 4; gy++) {
      final yStart = (gy * height) ~/ 4;
      final yEnd = (((gy + 1) * height) ~/ 4).clamp(yStart + 1, height);
      for (var gx = 0; gx < 4; gx++) {
        final xStart = (gx * width) ~/ 4;
        final xEnd = (((gx + 1) * width) ~/ 4).clamp(xStart + 1, width);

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
        final outIdx = (gy * 4 + gx) * 3;
        if (count > 0) {
          color4x4[outIdx] = sumR ~/ count;
          color4x4[outIdx + 1] = sumG ~/ count;
          color4x4[outIdx + 2] = sumB ~/ count;
        }
      }
    }

    return DecodedImageHash(
      width: width,
      height: height,
      dHash: dHashH,
      dHashVertical: dHashV,
      colorSignature: color4x4,
    );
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
      final probeResult = await Process.run('ffprobe', <String>[
        '-v',
        'error',
        '-select_streams',
        'v:0',
        '-show_entries',
        'stream=width,height',
        '-of',
        'csv=p=0:s=x',
        path,
      ]);

      var width = 0;
      var height = 0;
      if (probeResult.exitCode == 0) {
        final parts = probeResult.stdout.toString().trim().split('x');
        if (parts.length == 2) {
          width = int.tryParse(parts[0]) ?? 0;
          height = int.tryParse(parts[1]) ?? 0;
        }
      }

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
          'scale=9:8:flags=area',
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
      if (stdoutBytes is! List<int> || stdoutBytes.length < 72) {
        return null;
      }
      final gray = Uint8List.fromList(stdoutBytes.sublist(0, 72));
      return DecodedImageHash(
        width: width,
        height: height,
        dHash: dHashFromGray9x8(gray),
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
