import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:storage_keeper/features/dashboard/data/protected_location_filter.dart';

/// Supported benchmark dataset scales (PRF-02).
enum FixtureScale {
  /// 10,000 files.
  k10('10k', 10000),

  /// 100,000 files.
  k100('100k', 100000),

  /// 1,000,000 files.
  m1('1m', 1000000);

  const FixtureScale(this.label, this.fileCount);

  /// Short CLI label.
  final String label;

  /// Target total on-disk file count.
  final int fileCount;

  /// Parses a CLI scale label (`10k`, `100k`, `1m`).
  static FixtureScale parse(String value) {
    final normalized = value.trim().toLowerCase();
    for (final scale in values) {
      if (scale.label == normalized) {
        return scale;
      }
    }
    throw ArgumentError('Unsupported scale "$value". Use 10k, 100k, or 1m.');
  }
}

/// Known ground-truth manifest for a generated fixture dataset.
class FixtureManifest {
  /// Creates a [FixtureManifest].
  const FixtureManifest({
    required this.rootPath,
    required this.totalOnDiskFiles,
    required this.totalDirectories,
    required this.expectedScannedFiles,
    required this.expectedScannedBytes,
    required this.profileFileCounts,
    required this.searchTargets,
    required this.generationElapsedMs,
  });

  /// Deserializes a [FixtureManifest] from JSON.
  factory FixtureManifest.fromJson(Map<String, dynamic> json) {
    final rawProfiles = json['profileFileCounts'] as Map<String, dynamic>;
    final rawTargets = json['searchTargets'] as List<dynamic>;
    return FixtureManifest(
      rootPath: json['rootPath'] as String,
      totalOnDiskFiles: json['totalOnDiskFiles'] as int,
      totalDirectories: json['totalDirectories'] as int,
      expectedScannedFiles: json['expectedScannedFiles'] as int,
      expectedScannedBytes: json['expectedScannedBytes'] as int,
      profileFileCounts: rawProfiles.map(
        (key, value) => MapEntry(key, value as int),
      ),
      searchTargets: rawTargets.cast<String>(),
      generationElapsedMs: json['generationElapsedMs'] as int,
    );
  }

  /// Root directory of the generated fixture.
  final String rootPath;

  /// Total regular files created on disk (including protected `.git` files).
  final int totalOnDiskFiles;

  /// Total directories created on disk.
  final int totalDirectories;

  /// Expected number of files visible to V2's scanner (excluding protected paths).
  final int expectedScannedFiles;

  /// Expected total bytes visible to V2's scanner.
  final int expectedScannedBytes;

  /// On-disk file count per workload profile.
  final Map<String, int> profileFileCounts;

  /// Sample filenames/subpaths guaranteed to exist for search benchmarks.
  final List<String> searchTargets;

  /// Time taken to generate the dataset in milliseconds.
  final int generationElapsedMs;

  /// Serializes this manifest to JSON.
  Map<String, dynamic> toJson() => <String, dynamic>{
        'rootPath': rootPath,
        'totalOnDiskFiles': totalOnDiskFiles,
        'totalDirectories': totalDirectories,
        'expectedScannedFiles': expectedScannedFiles,
        'expectedScannedBytes': expectedScannedBytes,
        'profileFileCounts': profileFileCounts,
        'searchTargets': searchTargets,
        'generationElapsedMs': generationElapsedMs,
      };
}

class _ProfileResult {
  const _ProfileResult({
    required this.profileName,
    required this.onDiskFiles,
    required this.directories,
    required this.scannableFiles,
    required this.scannableBytes,
    required this.samplePaths,
  });

  final String profileName;
  final int onDiskFiles;
  final int directories;
  final int scannableFiles;
  final int scannableBytes;
  final List<String> samplePaths;
}

/// Generates deterministic benchmark datasets covering deep trees, flat
/// directories, mixed media, and development projects (PRF-02, PRF-03).
class FixtureGenerator {
  /// Creates a [FixtureGenerator].
  const FixtureGenerator();

  static const String manifestFileName = '.storium_ground_truth.json';

  /// Generates a dataset of [totalFiles] under [rootPath] and writes
  /// [manifestFileName] with exact ground truth.
  Future<FixtureManifest> generate({
    required String rootPath,
    required int totalFiles,
  }) async {
    final stopwatch = Stopwatch()..start();
    final rootDir = Directory(rootPath);
    if (await rootDir.exists()) {
      await rootDir.delete(recursive: true);
    }
    await rootDir.create(recursive: true);

    final baseCount = totalFiles ~/ 4;
    final remainder = totalFiles % 4;
    final counts = <int>[
      baseCount + (remainder > 0 ? 1 : 0),
      baseCount + (remainder > 1 ? 1 : 0),
      baseCount + (remainder > 2 ? 1 : 0),
      baseCount,
    ];

    final results = await Future.wait<_ProfileResult>(<Future<_ProfileResult>>[
      Isolate.run(() => _generateDeepTrees(rootPath, counts[0])),
      Isolate.run(() => _generateFlatDirs(rootPath, counts[1])),
      Isolate.run(() => _generateMixedMedia(rootPath, counts[2])),
      Isolate.run(() => _generateDevProjects(rootPath, counts[3])),
    ]);

    var totalOnDisk = 0;
    var totalDirs = 1; // rootPath itself
    var expectedFiles = 0;
    var expectedBytes = 0;
    final profileCounts = <String, int>{};
    final searchTargets = <String>[];

    for (final result in results) {
      totalOnDisk += result.onDiskFiles;
      totalDirs += result.directories;
      expectedFiles += result.scannableFiles;
      expectedBytes += result.scannableBytes;
      profileCounts[result.profileName] = result.onDiskFiles;
      searchTargets.addAll(result.samplePaths);
    }

    // Account for the manifest file itself? No, keep manifest outside or in
    // parent directory so it doesn't pollute scan counts!
    stopwatch.stop();
    final manifest = FixtureManifest(
      rootPath: rootPath,
      totalOnDiskFiles: totalOnDisk,
      totalDirectories: totalDirs,
      expectedScannedFiles: expectedFiles,
      expectedScannedBytes: expectedBytes,
      profileFileCounts: profileCounts,
      searchTargets: searchTargets,
      generationElapsedMs: stopwatch.elapsedMilliseconds,
    );

    final manifestFile = File('$rootPath/../${_manifestKey(rootPath)}');
    await manifestFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(manifest.toJson()),
    );
    return manifest;
  }

  /// Applies a deterministic incremental mutation to [rootPath] (0.5% modified,
  /// 0.25% deleted, 0.25% added) and returns the updated [FixtureManifest].
  Future<FixtureManifest> applyIncrementalMutation({
    required String rootPath,
    required FixtureManifest manifest,
    double mutationFraction = 0.01,
  }) async {
    final stopwatch = Stopwatch()..start();
    final targetTotal = (manifest.expectedScannedFiles * mutationFraction)
        .round()
        .clamp(4, 10000);
    final modifyTarget = (targetTotal * 0.5).round().clamp(1, targetTotal);
    final deleteTarget = (targetTotal * 0.25).round().clamp(1, targetTotal);
    final addTarget = (targetTotal - modifyTarget - deleteTarget).clamp(1, targetTotal);

    final protectedFilter = ProtectedLocationFilter(const <String>[]);
    final scannableFiles = <File>[];
    final queue = <Directory>[Directory(rootPath)];
    final needed = modifyTarget + deleteTarget;

    while (queue.isNotEmpty && scannableFiles.length < needed) {
      final dir = queue.removeLast();
      if (protectedFilter.isProtected(dir.path)) {
        continue;
      }
      await for (final entity in dir.list(followLinks: false)) {
        if (protectedFilter.isProtected(entity.path)) {
          continue;
        }
        if (entity is Directory) {
          queue.add(entity);
        } else if (entity is File) {
          scannableFiles.add(entity);
          if (scannableFiles.length >= needed) {
            break;
          }
        }
      }
    }

    var deltaFiles = 0;
    var deltaBytes = 0;

    // Modify files (append 16 bytes + touch mtime).
    final extraBytes = Uint8List(16)..fillRange(0, 16, 0x42);
    final modifyCount = modifyTarget.clamp(0, scannableFiles.length);
    for (var i = 0; i < modifyCount; i++) {
      final file = scannableFiles[i];
      final raf = file.openSync(mode: FileMode.append);
      try {
        raf.writeFromSync(extraBytes);
      } finally {
        raf.closeSync();
      }
      deltaBytes += extraBytes.length;
    }

    // Delete files.
    final deleteEnd = (modifyCount + deleteTarget).clamp(
      modifyCount,
      scannableFiles.length,
    );
    for (var i = modifyCount; i < deleteEnd; i++) {
      final file = scannableFiles[i];
      final len = file.lengthSync();
      file.deleteSync();
      deltaFiles--;
      deltaBytes -= len;
    }

    // Add new files under flat_dirs/incremental_added.
    final addDir = Directory('$rootPath/flat_dirs/incremental_added');
    if (!addDir.existsSync()) {
      addDir.createSync(recursive: true);
    }
    final addPayload = Uint8List(128)..fillRange(0, 128, 0x55);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    for (var i = 0; i < addTarget; i++) {
      final file = File('${addDir.path}/inc_${stamp}_$i.txt');
      _writeBytesFast(file, addPayload);
      deltaFiles++;
      deltaBytes += addPayload.length;
    }

    stopwatch.stop();
    return FixtureManifest(
      rootPath: manifest.rootPath,
      totalOnDiskFiles: manifest.totalOnDiskFiles + deltaFiles,
      totalDirectories: manifest.totalDirectories + 1,
      expectedScannedFiles: manifest.expectedScannedFiles + deltaFiles,
      expectedScannedBytes: manifest.expectedScannedBytes + deltaBytes,
      profileFileCounts: manifest.profileFileCounts,
      searchTargets: manifest.searchTargets,
      generationElapsedMs: stopwatch.elapsedMilliseconds,
    );
  }

  static String _manifestKey(String rootPath) {
    final sanitized = rootPath.replaceAll('/', '_');
    return 'manifest_$sanitized.json';
  }
}

void _writeBytesFast(File file, Uint8List bytes) {
  final raf = file.openSync(mode: FileMode.write);
  try {
    raf.writeFromSync(bytes);
  } finally {
    raf.closeSync();
  }
}

_ProfileResult _generateDeepTrees(String rootPath, int count) {
  final base = Directory('$rootPath/deep_trees')..createSync(recursive: true);
  var dirs = 1;
  var files = 0;
  var bytesTotal = 0;
  final payload = Uint8List(64)..fillRange(0, 64, 0x44);
  final samples = <String>[];

  // Create binary/ternary trees of depth 12.
  const maxDepth = 12;
  var treeIndex = 0;
  while (files < count) {
    var current = Directory('${base.path}/tree_${treeIndex++}');
    current.createSync(recursive: true);
    dirs++;

    for (var depth = 0; depth < maxDepth && files < count; depth++) {
      final branch = Directory('${current.path}/d${depth}_a');
      branch.createSync();
      dirs++;

      // Write 2 files at each level so intermediate and leaf nodes are populated.
      for (var f = 0; f < 2 && files < count; f++) {
        final name = 'deep_${files}_d$depth.txt';
        final file = File('${branch.path}/$name');
        _writeBytesFast(file, payload);
        files++;
        bytesTotal += payload.length;
        if (samples.length < 2 && depth == maxDepth - 1) {
          samples.add(name);
        }
      }
      current = branch;
    }
  }

  return _ProfileResult(
    profileName: 'deep_trees',
    onDiskFiles: files,
    directories: dirs,
    scannableFiles: files,
    scannableBytes: bytesTotal,
    samplePaths: samples,
  );
}

_ProfileResult _generateFlatDirs(String rootPath, int count) {
  final base = Directory('$rootPath/flat_dirs')..createSync(recursive: true);
  var dirs = 1;
  var files = 0;
  var bytesTotal = 0;
  final payload = Uint8List(96)..fillRange(0, 96, 0x46);
  final samples = <String>[];

  const filesPerDir = 5000;
  var dirIndex = 0;
  while (files < count) {
    final bucket = Directory('${base.path}/flat_${dirIndex++}')..createSync();
    dirs++;
    for (var i = 0; i < filesPerDir && files < count; i++) {
      final name = 'flat_item_${dirIndex}_$i.dat';
      _writeBytesFast(File('${bucket.path}/$name'), payload);
      files++;
      bytesTotal += payload.length;
      if (samples.length < 2 && i == filesPerDir ~/ 2) {
        samples.add(name);
      }
    }
  }

  return _ProfileResult(
    profileName: 'flat_dirs',
    onDiskFiles: files,
    directories: dirs,
    scannableFiles: files,
    scannableBytes: bytesTotal,
    samplePaths: samples,
  );
}

_ProfileResult _generateMixedMedia(String rootPath, int count) {
  final base = Directory('$rootPath/mixed_media')..createSync(recursive: true);
  var dirs = 1;
  var files = 0;
  var bytesTotal = 0;
  final samples = <String>[];

  const extensions = <String>[
    'jpg',
    'png',
    'heic',
    'mp4',
    'mkv',
    'mp3',
    'flac',
    'pdf',
    'md',
    'zip',
  ];
  final payloads = <Uint8List>[
    Uint8List(256)..fillRange(0, 256, 0x11),
    Uint8List(512)..fillRange(0, 512, 0x22),
    Uint8List(1024)..fillRange(0, 1024, 0x33),
  ];

  const albumsCount = 20;
  final albumDirs = List<Directory>.generate(albumsCount, (i) {
    final dir = Directory('${base.path}/album_${2020 + (i % 7)}_${i.toString().padLeft(2, '0')}')
      ..createSync();
    dirs++;
    return dir;
  });

  while (files < count) {
    final album = albumDirs[files % albumsCount];
    final ext = extensions[files % extensions.length];
    final payload = payloads[files % payloads.length];
    final name = 'media_${files.toString().padLeft(7, '0')}.$ext';
    _writeBytesFast(File('${album.path}/$name'), payload);
    files++;
    bytesTotal += payload.length;
    if (samples.length < 2 && ext == 'mp4') {
      samples.add(name);
    }
  }

  return _ProfileResult(
    profileName: 'mixed_media',
    onDiskFiles: files,
    directories: dirs,
    scannableFiles: files,
    scannableBytes: bytesTotal,
    samplePaths: samples,
  );
}

_ProfileResult _generateDevProjects(String rootPath, int count) {
  final base = Directory('$rootPath/dev_projects')..createSync(recursive: true);
  var dirs = 1;
  var onDiskFiles = 0;
  var scannableFiles = 0;
  var scannableBytes = 0;
  final samples = <String>[];

  final srcPayload = Uint8List(192)..fillRange(0, 192, 0x61);
  final lockPayload = Uint8List(512)..fillRange(0, 512, 0x62);
  final gitPayload = Uint8List(128)..fillRange(0, 128, 0x67);

  var projIndex = 0;
  while (onDiskFiles < count) {
    final proj = Directory('${base.path}/project_${projIndex++}')..createSync();
    final srcDir = Directory('${proj.path}/src')..createSync();
    final modulesDir = Directory('${proj.path}/node_modules/pkg_a/lib')
      ..createSync(recursive: true);
    final buildDir = Directory('${proj.path}/build/out')
      ..createSync(recursive: true);
    final gitDir = Directory('${proj.path}/.git/objects/aa')
      ..createSync(recursive: true);
    dirs += 7;

    // Manifest files (scannable)
    if (onDiskFiles < count) {
      final name = 'pubspec_$projIndex.yaml';
      _writeBytesFast(File('${proj.path}/$name'), lockPayload);
      onDiskFiles++;
      scannableFiles++;
      scannableBytes += lockPayload.length;
      if (samples.isEmpty) {
        samples.add(name);
      }
    }

    // Source files (scannable)
    for (var i = 0; i < 8 && onDiskFiles < count; i++) {
      final name = 'module_${projIndex}_$i.dart';
      _writeBytesFast(File('${srcDir.path}/$name'), srcPayload);
      onDiskFiles++;
      scannableFiles++;
      scannableBytes += srcPayload.length;
    }

    // Dependency files (scannable)
    for (var i = 0; i < 8 && onDiskFiles < count; i++) {
      final name = 'dep_${projIndex}_$i.js';
      _writeBytesFast(File('${modulesDir.path}/$name'), srcPayload);
      onDiskFiles++;
      scannableFiles++;
      scannableBytes += srcPayload.length;
    }

    // Build artifacts (scannable)
    for (var i = 0; i < 3 && onDiskFiles < count; i++) {
      final name = 'artifact_${projIndex}_$i.o';
      _writeBytesFast(File('${buildDir.path}/$name'), lockPayload);
      onDiskFiles++;
      scannableFiles++;
      scannableBytes += lockPayload.length;
    }

    // .git objects (on disk, but skipped by ProtectedLocationFilter)
    for (var i = 0; i < 2 && onDiskFiles < count; i++) {
      final name = 'obj_${projIndex}_$i';
      _writeBytesFast(File('${gitDir.path}/$name'), gitPayload);
      onDiskFiles++;
    }
  }

  return _ProfileResult(
    profileName: 'dev_projects',
    onDiskFiles: onDiskFiles,
    directories: dirs,
    scannableFiles: scannableFiles,
    scannableBytes: scannableBytes,
    samplePaths: samples,
  );
}

/// CLI entrypoint for generating a fixture dataset standalone.
Future<void> main(List<String> args) async {
  var scale = FixtureScale.k10;
  String? rootPath;
  for (final arg in args) {
    if (arg.startsWith('--scale=')) {
      scale = FixtureScale.parse(arg.substring('--scale='.length));
    } else if (arg.startsWith('--root=')) {
      rootPath = arg.substring('--root='.length);
    }
  }
  final targetRoot =
      rootPath ?? '/var/tmp/storium_bench_${scale.label}_$pid';
  final manifest = await const FixtureGenerator().generate(
    rootPath: targetRoot,
    totalFiles: scale.fileCount,
  );
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(manifest.toJson()));
}
