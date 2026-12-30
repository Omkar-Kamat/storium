import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/scanner/enumeration_models.dart';
import 'package:storage_keeper/core/scanner/linux_storage_inspector.dart';
import 'package:storage_keeper/core/scanner/parallel_directory_enumerator.dart';
import 'package:storage_keeper/core/scanner/posix_lstat.dart';

import '../../../benchmarks/fixture_generator.dart';

void main() {
  group('LinuxStorageInspector & AdaptiveConcurrencyPolicy', () {
    test('parses mountinfo with virtual filesystems and escaped paths', () {
      const sample = '''
28 33 0:25 / /sys rw,nosuid,nodev,noexec,relatime shared:6 - sysfs sysfs rw
29 33 0:26 / /proc rw,nosuid,nodev,noexec,relatime shared:12 - proc proc rw
33 2 259:5 / / rw,relatime shared:1 - ext4 /dev/nvme0n1p5 rw
99 33 8:17 / /media/user/My\\040Drive rw,relatime - ext4 /dev/sdb1 rw
105 33 0:55 / /run/user/1000/gvfs rw,nosuid,nodev - fuse.gvfsd-fuse gvfsd-fuse rw
''';
      final mounts = LinuxStorageInspector.parseMountInfo(sample);
      expect(mounts, hasLength(5));

      final virtuals = LinuxStorageInspector.virtualMountPoints(mounts);
      expect(virtuals, containsAll(<String>['/sys', '/proc', '/run/user/1000/gvfs']));
      expect(virtuals, isNot(contains('/')));
      expect(virtuals, isNot(contains('/media/user/My Drive')));

      final driveMount = LinuxStorageInspector.findMountForPath(
        '/media/user/My Drive/Photos/a.jpg',
        mounts,
      );
      expect(driveMount, isNotNull);
      expect(driveMount!.mountPoint, '/media/user/My Drive');
      expect(driveMount.major, 8);
      expect(driveMount.minor, 17);
    });

    test('adaptive concurrency keeps HDD sequential and scales SSD/NVMe', () {
      expect(
        AdaptiveConcurrencyPolicy.recommendConcurrency(
          StorageMediaClass.hdd,
          profile: ScanPerformanceProfile.maxSpeed,
          cpuCount: 8,
        ),
        1,
      );
      expect(
        AdaptiveConcurrencyPolicy.recommendConcurrency(
          StorageMediaClass.externalDrive,
          cpuCount: 8,
        ),
        2,
      );
      expect(
        AdaptiveConcurrencyPolicy.recommendConcurrency(
          StorageMediaClass.ssd,
          cpuCount: 8,
        ),
        4,
      );
      expect(
        AdaptiveConcurrencyPolicy.recommendConcurrency(
          StorageMediaClass.nvme,
          cpuCount: 8,
        ),
        6,
      );
      expect(
        AdaptiveConcurrencyPolicy.recommendConcurrency(
          StorageMediaClass.nvme,
          profile: ScanPerformanceProfile.maxSpeed,
          cpuCount: 8,
        ),
        8,
      );
    });
  });

  group('PosixLstat', () {
    test('reads dev, inode, linkCount, size, and blocks without following links', () async {
      final tempDir = await Directory.systemTemp.createTemp('storium_lstat_');
      try {
        final file = File('${tempDir.path}/sample.bin');
        await file.writeAsBytes(List<int>.filled(4096, 7));
        final link = Link('${tempDir.path}/sample_link');
        await link.create(file.path);

        final lstat = PosixLstat();
        try {
          final fileStat = lstat.lstat(file.path);
          expect(fileStat, isNotNull);
          expect(fileStat!.kind, EnumeratedEntryKind.file);
          expect(fileStat.logicalSizeBytes, 4096);
          expect(fileStat.linkCount, 1);
          if (Platform.isLinux) {
            expect(fileStat.deviceId, isNotNull);
            expect(fileStat.inode, isNotNull);
            expect(fileStat.allocatedSizeBytes, greaterThan(0));
          }

          final linkStat = lstat.lstat(link.path);
          expect(linkStat, isNotNull);
          expect(linkStat!.kind, EnumeratedEntryKind.symlink);
        } finally {
          lstat.dispose();
        }
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });

  group('ParallelDirectoryEnumerator', () {
    late Directory tempRoot;
    const enumerator = ParallelDirectoryEnumerator();

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('storium_enum_test_');
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('matches 10K fixture ground truth in single and multi-worker modes', () async {
      final fixtureDir = '${tempRoot.path}/fixture_10k';
      final manifest = await const FixtureGenerator().generate(
        rootPath: fixtureDir,
        totalFiles: 10000,
      );

      for (final workers in <int>[1, 4]) {
        final streamedEntries = <EnumeratedEntry>[];
        final session = enumerator.enumerate(
          EnumerationRequest(
            rootPath: fixtureDir,
            concurrencyOverride: workers,
            batchSize: 500,
          ),
        );
        final sub = session.batches.listen((batch) {
          streamedEntries.addAll(batch.entries);
        });
        final result = await session.result;
        await sub.cancel();

        expect(result.coverageStatus, EnumerationCoverageStatus.complete);
        expect(result.errorCount, 0);
        expect(result.workerCount, workers);
        expect(result.filesDiscovered, manifest.expectedScannedFiles);
        expect(result.logicalBytes, manifest.expectedScannedBytes);
        expect(streamedEntries.length, manifest.expectedScannedFiles);
        expect(
          result.skippedByReason[SkippedLocationReason.protectedLocation],
          greaterThan(0),
        );
      }
    });

    test('discoveryOnly stage omits per-file stat metadata (SCN-05, SCN-06)', () async {
      final subDir = Directory('${tempRoot.path}/docs')..createSync();
      await File('${subDir.path}/a.txt').writeAsBytes(List<int>.filled(512, 1));
      await File('${subDir.path}/b.txt').writeAsBytes(List<int>.filled(1024, 2));

      final entries = <EnumeratedEntry>[];
      final session = enumerator.enumerate(
        EnumerationRequest(
          rootPath: tempRoot.path,
          metadataStage: EnumerationMetadataStage.discoveryOnly,
          concurrencyOverride: 2,
        ),
      );
      final sub = session.batches.listen((b) => entries.addAll(b.entries));
      final result = await session.result;
      await sub.cancel();

      expect(result.coverageStatus, EnumerationCoverageStatus.complete);
      expect(result.filesDiscovered, 2);
      expect(result.logicalBytes, 0);
      expect(entries, hasLength(2));
      expect(entries.every((e) => e.deviceId == null && e.logicalSizeBytes == 0), isTrue);
    });

    test('avoids symlink loops and double counting (SCN-20)', () async {
      final dirA = Directory('${tempRoot.path}/a')..createSync();
      final dirB = Directory('${dirA.path}/b')..createSync();
      final realFile = File('${dirB.path}/real.dat');
      await realFile.writeAsBytes(List<int>.filled(2048, 3));

      // Symlink loop back to root, sibling dir symlink, and file symlink.
      await Link('${dirB.path}/loop_to_root').create(tempRoot.path);
      await Link('${tempRoot.path}/alias_a').create(dirA.path);
      await Link('${dirA.path}/alias_file.dat').create(realFile.path);

      final session = enumerator.enumerate(
        EnumerationRequest(
          rootPath: tempRoot.path,
          concurrencyOverride: 2,
        ),
      );
      final result = await session.result;

      expect(result.coverageStatus, EnumerationCoverageStatus.complete);
      expect(result.filesDiscovered, 1);
      expect(result.logicalBytes, 2048);
      expect(result.symlinksDiscovered, 3);
      expect(result.skippedByReason[SkippedLocationReason.symlink], 3);
    });

    test('deduplicates hard-linked physical bytes when st_nlink > 1 (SCN-20)', () async {
      final file1 = File('${tempRoot.path}/orig.bin');
      await file1.writeAsBytes(List<int>.filled(8192, 9));
      final file2Path = '${tempRoot.path}/hardlink.bin';
      final lnResult = Process.runSync('ln', <String>[file1.path, file2Path]);
      expect(lnResult.exitCode, 0);

      final session = enumerator.enumerate(
        EnumerationRequest(
          rootPath: tempRoot.path,
          concurrencyOverride: 1,
        ),
      );
      final result = await session.result;

      expect(result.filesDiscovered, 2);
      expect(result.hardLinkedFiles, 2);
      expect(result.logicalBytes, 16384);
      expect(result.uniquePhysicalBytes, lessThan(result.allocatedBytes));
    });

    test('reports unreadable directory as partial coverage with error sample (SCN-23)', () async {
      final readable = File('${tempRoot.path}/ok.txt');
      await readable.writeAsString('hello');
      final lockedDir = Directory('${tempRoot.path}/locked')..createSync();
      await File('${lockedDir.path}/secret.txt').writeAsString('secret');

      final chmodLock = Process.runSync('chmod', <String>['000', lockedDir.path]);
      expect(chmodLock.exitCode, 0);

      try {
        final session = enumerator.enumerate(
          EnumerationRequest(
            rootPath: tempRoot.path,
            concurrencyOverride: 2,
          ),
        );
        final result = await session.result;

        // If running as non-root, chmod 000 triggers EACCES.
        if (Platform.environment['USER'] != 'root') {
          expect(result.coverageStatus, EnumerationCoverageStatus.partial);
          expect(result.errorCount, greaterThanOrEqualTo(1));
          expect(result.errorSamples.any((e) => e.path == lockedDir.path), isTrue);
        }
        expect(result.filesDiscovered, 1);
      } finally {
        Process.runSync('chmod', <String>['755', lockedDir.path]);
      }
    });

    test('skips virtual filesystem roots safely (SCN-19)', () async {
      final session = enumerator.enumerate(
        const EnumerationRequest(rootPath: '/proc'),
      );
      final result = await session.result;

      expect(result.filesDiscovered, 0);
      expect(result.skippedCount, greaterThanOrEqualTo(1));
    });

    test('supports cooperative cancellation without hanging', () async {
      final fixtureDir = '${tempRoot.path}/fixture_cancel';
      await const FixtureGenerator().generate(
        rootPath: fixtureDir,
        totalFiles: 10000,
      );

      final session = enumerator.enumerate(
        EnumerationRequest(
          rootPath: fixtureDir,
          concurrencyOverride: 4,
        ),
      );
      await session.cancel();
      final result = await session.result;
      expect(result.coverageStatus, EnumerationCoverageStatus.cancelled);
    });
  });
}
