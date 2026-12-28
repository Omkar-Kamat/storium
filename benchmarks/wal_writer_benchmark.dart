import 'dart:convert';
import 'dart:io';

import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/index_scan_session_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';
import 'package:storage_keeper/core/scanner/batched_index_writer.dart';
import 'package:storage_keeper/core/scanner/enumeration_models.dart';

import 'bench_stats.dart';

/// Measures SQLite WAL PRAGMAs and batch sizes for [BatchedIndexWriter]
/// (SCN-13, SCN-14, SCN-16).
Future<void> main(List<String> args) async {
  var fileCount = 100000;
  var batchSizes = <int>[1000, 2500, 5000];
  var winningOnly = false;
  String? outPath;

  for (final arg in args) {
    if (arg.startsWith('--files=')) {
      fileCount = int.parse(arg.substring('--files='.length));
    } else if (arg.startsWith('--out=')) {
      outPath = arg.substring('--out='.length);
    } else if (arg == '--winning-only') {
      winningOnly = true;
    } else if (arg.startsWith('--batches=')) {
      batchSizes = arg
          .substring('--batches='.length)
          .split(',')
          .map(int.parse)
          .toList();
    }
  }

  final workDir = Directory('/var/tmp/storium_wal_bench_$pid');
  workDir.createSync(recursive: true);

  try {
    // Generate synthetic directory+file entries in memory once (or stream in batches)
    // to isolate SQLite WAL & writer throughput.
    final configs = winningOnly
        ? <_WalProfile>[
            const _WalProfile(
              name: 'wal_sync_normal_4k_16m',
              synchronous: 'NORMAL',
              walAutoCheckpoint: 4000,
              cacheSizeKb: -16384,
              tempStore: 'MEMORY',
            ),
          ]
        : <_WalProfile>[
      const _WalProfile(
        name: 'wal_sync_full_default',
        synchronous: 'FULL',
        walAutoCheckpoint: 1000,
        cacheSizeKb: -2000,
        tempStore: 'DEFAULT',
      ),
      const _WalProfile(
        name: 'wal_sync_normal_4k_16m',
        synchronous: 'NORMAL',
        walAutoCheckpoint: 4000,
        cacheSizeKb: -16384,
        tempStore: 'MEMORY',
      ),
      const _WalProfile(
        name: 'wal_sync_normal_8k_32m',
        synchronous: 'NORMAL',
        walAutoCheckpoint: 8000,
        cacheSizeKb: -32768,
        tempStore: 'MEMORY',
      ),
    ];

    final results = <Map<String, dynamic>>[];

    for (final profile in configs) {
      for (final batchSize in batchSizes) {
        final dbPath = '${workDir.path}/${profile.name}_$batchSize.db';
        final db = AppDatabase.openAtPath(dbPath);
        try {
          db.raw.execute('PRAGMA synchronous = ${profile.synchronous}');
          db.raw.execute(
            'PRAGMA wal_autocheckpoint = ${profile.walAutoCheckpoint}',
          );
          db.raw.execute('PRAGMA cache_size = ${profile.cacheSizeKb}');
          db.raw.execute('PRAGMA temp_store = ${profile.tempStore}');
          db.raw.execute('PRAGMA busy_timeout = 5000');

          final volRepo = SqliteIndexVolumeRepository(db);
          final sessionRepo = SqliteIndexScanSessionRepository(db);
          final now = DateTime.now().millisecondsSinceEpoch;
          final vol = await volRepo.upsertVolume(
            IndexVolume(
              volumeKey: 'bench-vol',
              mountPath: '/bench',
              lastSeenAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
          final session = await sessionRepo.startSession(
            volumeId: vol.id!,
            rootPath: '/bench',
          );

          final writer = BatchedIndexWriter(
            database: db,
            session: session,
            config: BatchedIndexWriterConfig(
              batchSize: batchSize,
              maxQueuedEntries: batchSize * 4,
              lowWaterEntries: batchSize,
            ),
          );

          final sw = Stopwatch()..start();
          _streamSyntheticEntries(
            totalFiles: fileCount,
            batchSize: 1000,
            onBatch: writer.enqueue,
          );
          writer.flush();
          sw.stop();
          writer.close();

          final mem = ProcessMemoryStats.read();
          final elapsedMs = sw.elapsedMilliseconds;
          final rowsPerSec = elapsedMs == 0
              ? 0.0
              : (writer.totalWrittenEntries * 1000.0) / elapsedMs;

          results.add(<String, dynamic>{
            'profile': profile.name,
            'batchSize': batchSize,
            'files': fileCount,
            'writtenEntries': writer.totalWrittenEntries,
            'transactions': writer.totalTransactions,
            'elapsedMs': elapsedMs,
            'entriesPerSec': rowsPerSec.round(),
            'vmHwmKiB': mem.vmHwmKib,
            'vmRssKiB': mem.vmRssKib,
          });
          stderr.writeln(
            '[wal-bench] ${profile.name} batch=$batchSize: '
            '$elapsedMs ms (${rowsPerSec.round()} entries/s), '
            'VmHWM=${(mem.vmHwmKib / 1024).toStringAsFixed(1)} MiB',
          );
        } finally {
          db.raw.close();
        }
      }
    }

    final payload = jsonEncode(<String, dynamic>{
      'fileCount': fileCount,
      'results': results,
    });
    if (outPath != null) {
      File(outPath).writeAsStringSync('$payload\n');
    } else {
      stdout.writeln(payload);
    }
  } finally {
    if (workDir.existsSync()) {
      workDir.deleteSync(recursive: true);
    }
  }
}

void _streamSyntheticEntries({
  required int totalFiles,
  required int batchSize,
  required void Function(List<EnumeratedEntry>) onBatch,
}) {
  const dirsPerLevel = 20;
  const filesPerDir = 50;
  final totalDirs = (totalFiles / filesPerDir).ceil();
  var emittedFiles = 0;
  var batch = <EnumeratedEntry>[];

  void emit(EnumeratedEntry entry) {
    batch.add(entry);
    if (batch.length >= batchSize) {
      onBatch(batch);
      batch = <EnumeratedEntry>[];
    }
  }

  emit(
    const EnumeratedEntry(
      path: '/bench',
      parentPath: '',
      name: 'bench',
      kind: EnumeratedEntryKind.directory,
      modifiedAtMs: 1700000000000,
      deviceId: 1,
      inode: 1,
      categoryKey: 'folder',
    ),
  );

  for (var d = 0; d < totalDirs && emittedFiles < totalFiles; d++) {
    final top = d ~/ dirsPerLevel;
    final topPath = '/bench/top_$top';
    if (d % dirsPerLevel == 0) {
      emit(
        EnumeratedEntry(
          path: topPath,
          parentPath: '/bench',
          name: 'top_$top',
          kind: EnumeratedEntryKind.directory,
          modifiedAtMs: 1700000000000,
          deviceId: 1,
          inode: 10 + top,
          categoryKey: 'folder',
        ),
      );
    }
    final dirPath = '$topPath/sub_$d';
    emit(
      EnumeratedEntry(
        path: dirPath,
        parentPath: topPath,
        name: 'sub_$d',
        kind: EnumeratedEntryKind.directory,
        modifiedAtMs: 1700000000000,
        deviceId: 1,
        inode: 10000 + d,
        categoryKey: 'folder',
      ),
    );
    for (var f = 0; f < filesPerDir && emittedFiles < totalFiles; f++) {
      emittedFiles++;
      emit(
        EnumeratedEntry(
          path: '$dirPath/file_$emittedFiles.jpg',
          parentPath: dirPath,
          name: 'file_$emittedFiles.jpg',
          kind: EnumeratedEntryKind.file,
          logicalSizeBytes: 4096 + (emittedFiles % 1024),
          allocatedSizeBytes: 8192,
          modifiedAtMs: 1700000000000,
          deviceId: 1,
          inode: 1000000 + emittedFiles,
          categoryKey: 'photos',
        ),
      );
    }
  }

  if (batch.isNotEmpty) {
    onBatch(batch);
  }
}

class _WalProfile {
  const _WalProfile({
    required this.name,
    required this.synchronous,
    required this.walAutoCheckpoint,
    required this.cacheSizeKb,
    required this.tempStore,
  });

  final String name;
  final String synchronous;
  final int walAutoCheckpoint;
  final int cacheSizeKb;
  final String tempStore;
}
