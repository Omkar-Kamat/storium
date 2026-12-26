import 'package:storage_keeper/core/database/database.dart';

/// Expected ground-truth totals for the deterministic reference index fixture.
class IndexReferenceExpectedTotals {
  /// Creates an [IndexReferenceExpectedTotals].
  const IndexReferenceExpectedTotals({
    required this.primaryEntryCount,
    required this.primaryUniqueInodeCount,
    required this.primaryLogicalBytes,
    required this.primaryAllocatedBytes,
    required this.docsSubtreeEntryCount,
    required this.docsSubtreeUniqueInodeCount,
    required this.docsSubtreeLogicalBytes,
    required this.docsSubtreeAllocatedBytes,
    required this.offlineEntryCount,
    required this.offlineLogicalBytes,
    required this.offlineAllocatedBytes,
  });

  /// Total file entries on the primary volume.
  final int primaryEntryCount;

  /// Distinct `(device_id, inode)` count on the primary volume.
  final int primaryUniqueInodeCount;

  /// Sum of logical file sizes on the primary volume.
  final int primaryLogicalBytes;

  /// Hard-link-deduplicated physical allocated bytes on the primary volume.
  final int primaryAllocatedBytes;

  /// File entries under `/home/tester/Documents` (including hard-linked siblings).
  final int docsSubtreeEntryCount;

  /// Distinct inodes under `/home/tester/Documents`.
  final int docsSubtreeUniqueInodeCount;

  /// Sum of logical file sizes under `/home/tester/Documents`.
  final int docsSubtreeLogicalBytes;

  /// Hard-link-deduplicated allocated bytes under `/home/tester/Documents`.
  final int docsSubtreeAllocatedBytes;

  /// File entries on the secondary (removable) volume.
  final int offlineEntryCount;

  /// Logical bytes on the secondary volume.
  final int offlineLogicalBytes;

  /// Allocated bytes on the secondary volume.
  final int offlineAllocatedBytes;
}

/// Seeded reference dataset populated into [AppDatabase] for testing IDX-01 to
/// IDX-10 against known ground-truth values.
class IndexReferenceSeedResult {
  /// Creates an [IndexReferenceSeedResult].
  const IndexReferenceSeedResult({
    required this.primaryVolume,
    required this.externalVolume,
    required this.sessionPrimaryGen1,
    required this.rootDir,
    required this.docsDir,
    required this.archiveSubdir,
    required this.photosDir,
    required this.expected,
  });

  /// Primary internal `ext4` volume.
  final IndexVolume primaryVolume;

  /// Secondary removable `btrfs` volume.
  final IndexVolume externalVolume;

  /// Completed generation-1 scan session on [primaryVolume].
  final IndexScanSession sessionPrimaryGen1;

  /// Root directory `/home/tester`.
  final IndexEntry rootDir;

  /// Subdirectory `/home/tester/Documents`.
  final IndexEntry docsDir;

  /// Nested subdirectory `/home/tester/Documents/Archive`.
  final IndexEntry archiveSubdir;

  /// Subdirectory `/home/tester/Pictures`.
  final IndexEntry photosDir;

  /// Known ground-truth accounting expectations.
  final IndexReferenceExpectedTotals expected;
}

/// Deterministic reference fixture builder for the V3 unified index.
abstract final class IndexReferenceFixtureBuilder {
  /// Populates [db] with a deterministic multi-volume reference tree containing
  /// nested directories, sparse files, hard-linked files across sibling
  /// directories, multiple categories, and an external volume.
  static Future<IndexReferenceSeedResult> seedReferenceTree(
    AppDatabase db, {
    int baseTimestampMs = 1766100000000,
  }) async {
    final volumeRepo = SqliteIndexVolumeRepository(db);
    final sessionRepo = SqliteIndexScanSessionRepository(db);
    final indexRepo = SqliteUnifiedIndexRepository(db);

    final primaryVolume = await volumeRepo.upsertVolume(
      IndexVolume(
        volumeKey: 'uuid:1111-2222-3333',
        deviceId: 2049,
        mountPath: '/home/tester',
        label: 'System Home',
        filesystemType: 'ext4',
        totalBytes: 500 * 1024 * 1024 * 1024,
        availableBytes: 220 * 1024 * 1024 * 1024,
        lastSeenAt: baseTimestampMs,
        lastScannedAt: baseTimestampMs,
        createdAt: baseTimestampMs,
        updatedAt: baseTimestampMs,
      ),
    );

    final externalVolume = await volumeRepo.upsertVolume(
      IndexVolume(
        volumeKey: 'uuid:9999-8888-7777',
        deviceId: 2065,
        mountPath: '/media/tester/BackupDrive',
        label: 'BackupDrive',
        filesystemType: 'btrfs',
        isRemovable: true,
        totalBytes: 1000 * 1024 * 1024 * 1024,
        availableBytes: 600 * 1024 * 1024 * 1024,
        lastSeenAt: baseTimestampMs,
        lastScannedAt: baseTimestampMs,
        createdAt: baseTimestampMs,
        updatedAt: baseTimestampMs,
      ),
    );

    final session1 = await sessionRepo.startSession(
      volumeId: primaryVolume.id!,
      rootPath: '/home/tester',
      startedAt: baseTimestampMs,
    );

    final rootDir = await indexRepo.upsertEntry(
      IndexEntry(
        volumeId: primaryVolume.id!,
        path: '/home/tester',
        name: 'tester',
        entryKind: IndexEntryKind.directory,
        category: 'folder',
        deviceId: 2049,
        inode: 100,
        linkCount: 4,
        modifiedAt: baseTimestampMs,
        scanGeneration: session1.generation,
        lastSeenSessionId: session1.id,
        indexedAt: baseTimestampMs,
      ),
    );

    final docsDir = await indexRepo.upsertEntry(
      IndexEntry(
        volumeId: primaryVolume.id!,
        parentId: rootDir.id,
        path: '/home/tester/Documents',
        name: 'Documents',
        entryKind: IndexEntryKind.directory,
        category: 'folder',
        deviceId: 2049,
        inode: 101,
        linkCount: 3,
        modifiedAt: baseTimestampMs - 1000,
        scanGeneration: session1.generation,
        lastSeenSessionId: session1.id,
        indexedAt: baseTimestampMs,
      ),
    );

    final archiveSubdir = await indexRepo.upsertEntry(
      IndexEntry(
        volumeId: primaryVolume.id!,
        parentId: docsDir.id,
        path: '/home/tester/Documents/Archive',
        name: 'Archive',
        entryKind: IndexEntryKind.directory,
        category: 'folder',
        deviceId: 2049,
        inode: 102,
        linkCount: 2,
        modifiedAt: baseTimestampMs - 2000,
        scanGeneration: session1.generation,
        lastSeenSessionId: session1.id,
        indexedAt: baseTimestampMs,
      ),
    );

    final photosDir = await indexRepo.upsertEntry(
      IndexEntry(
        volumeId: primaryVolume.id!,
        parentId: rootDir.id,
        path: '/home/tester/Pictures',
        name: 'Pictures',
        entryKind: IndexEntryKind.directory,
        category: 'folder',
        deviceId: 2049,
        inode: 103,
        linkCount: 2,
        modifiedAt: baseTimestampMs - 3000,
        scanGeneration: session1.generation,
        lastSeenSessionId: session1.id,
        indexedAt: baseTimestampMs,
      ),
    );

    // Primary volume files:
    // 1. Regular document in Documents: logical=2048, allocated=4096, inode=1001
    // 2. Hard-linked file A in Documents: logical=50000, allocated=53248, inode=1002, nlink=2
    // 3. Hard-linked file B in Documents/Archive: logical=50000, allocated=53248, inode=1002, nlink=2
    // 4. Sparse VM image in Documents: logical=10485760 (10 MiB), allocated=4096 (4 KiB), inode=1003
    // 5. Photo in Pictures: logical=250000, allocated=253952, inode=1004
    await indexRepo.upsertBatch(<IndexEntry>[
      IndexEntry(
        volumeId: primaryVolume.id!,
        parentId: docsDir.id,
        path: '/home/tester/Documents/report.pdf',
        name: 'report.pdf',
        entryKind: IndexEntryKind.file,
        category: 'documents',
        deviceId: 2049,
        inode: 1001,
        logicalSizeBytes: 2048,
        allocatedSizeBytes: 4096,
        modifiedAt: baseTimestampMs - 5000,
        accessedAt: baseTimestampMs - 4000,
        changedAt: baseTimestampMs - 5000,
        scanGeneration: session1.generation,
        lastSeenSessionId: session1.id,
        indexedAt: baseTimestampMs,
      ),
      IndexEntry(
        volumeId: primaryVolume.id!,
        parentId: docsDir.id,
        path: '/home/tester/Documents/dataset.bin',
        name: 'dataset.bin',
        entryKind: IndexEntryKind.file,
        deviceId: 2049,
        inode: 1002,
        linkCount: 2,
        isHardLinked: true,
        logicalSizeBytes: 50000,
        allocatedSizeBytes: 53248,
        modifiedAt: baseTimestampMs - 6000,
        scanGeneration: session1.generation,
        lastSeenSessionId: session1.id,
        indexedAt: baseTimestampMs,
      ),
      IndexEntry(
        volumeId: primaryVolume.id!,
        parentId: archiveSubdir.id,
        path: '/home/tester/Documents/Archive/dataset_hardlink.bin',
        name: 'dataset_hardlink.bin',
        entryKind: IndexEntryKind.file,
        deviceId: 2049,
        inode: 1002,
        linkCount: 2,
        isHardLinked: true,
        logicalSizeBytes: 50000,
        allocatedSizeBytes: 53248,
        modifiedAt: baseTimestampMs - 6000,
        scanGeneration: session1.generation,
        lastSeenSessionId: session1.id,
        indexedAt: baseTimestampMs,
      ),
      IndexEntry(
        volumeId: primaryVolume.id!,
        parentId: docsDir.id,
        path: '/home/tester/Documents/sparse_disk.img',
        name: 'sparse_disk.img',
        entryKind: IndexEntryKind.file,
        category: 'archives',
        deviceId: 2049,
        inode: 1003,
        logicalSizeBytes: 10485760,
        allocatedSizeBytes: 4096,
        modifiedAt: baseTimestampMs - 7000,
        scanGeneration: session1.generation,
        lastSeenSessionId: session1.id,
        indexedAt: baseTimestampMs,
      ),
      IndexEntry(
        volumeId: primaryVolume.id!,
        parentId: photosDir.id,
        path: '/home/tester/Pictures/holiday.jpg',
        name: 'holiday.jpg',
        entryKind: IndexEntryKind.file,
        category: 'photos',
        deviceId: 2049,
        inode: 1004,
        logicalSizeBytes: 250000,
        allocatedSizeBytes: 253952,
        modifiedAt: baseTimestampMs - 8000,
        scanGeneration: session1.generation,
        lastSeenSessionId: session1.id,
        indexedAt: baseTimestampMs,
      ),
    ]);

    await sessionRepo.finishSession(
      session1.id!,
      completedAt: baseTimestampMs + 500,
    );

    // Seed external volume with 1 directory and 2 files.
    final extSession = await sessionRepo.startSession(
      volumeId: externalVolume.id!,
      rootPath: '/media/tester/BackupDrive',
      startedAt: baseTimestampMs,
    );
    final extRoot = await indexRepo.upsertEntry(
      IndexEntry(
        volumeId: externalVolume.id!,
        path: '/media/tester/BackupDrive',
        name: 'BackupDrive',
        entryKind: IndexEntryKind.directory,
        category: 'folder',
        deviceId: 2065,
        inode: 10,
        modifiedAt: baseTimestampMs,
        scanGeneration: extSession.generation,
        lastSeenSessionId: extSession.id,
        indexedAt: baseTimestampMs,
      ),
    );
    await indexRepo.upsertBatch(<IndexEntry>[
      IndexEntry(
        volumeId: externalVolume.id!,
        parentId: extRoot.id,
        path: '/media/tester/BackupDrive/family_video.mp4',
        name: 'family_video.mp4',
        entryKind: IndexEntryKind.file,
        category: 'videos',
        deviceId: 2065,
        inode: 20,
        logicalSizeBytes: 4096000,
        allocatedSizeBytes: 4096000,
        modifiedAt: baseTimestampMs - 9000,
        scanGeneration: extSession.generation,
        lastSeenSessionId: extSession.id,
        indexedAt: baseTimestampMs,
      ),
      IndexEntry(
        volumeId: externalVolume.id!,
        parentId: extRoot.id,
        path: '/media/tester/BackupDrive/backup_notes.txt',
        name: 'backup_notes.txt',
        entryKind: IndexEntryKind.file,
        category: 'documents',
        deviceId: 2065,
        inode: 21,
        logicalSizeBytes: 1024,
        allocatedSizeBytes: 4096,
        modifiedAt: baseTimestampMs - 10000,
        scanGeneration: extSession.generation,
        lastSeenSessionId: extSession.id,
        indexedAt: baseTimestampMs,
      ),
    ]);
    await sessionRepo.finishSession(
      extSession.id!,
      completedAt: baseTimestampMs + 200,
    );

    const expected = IndexReferenceExpectedTotals(
      primaryEntryCount: 5,
      primaryUniqueInodeCount: 4,
      primaryLogicalBytes: 2048 + 50000 + 50000 + 10485760 + 250000,
      primaryAllocatedBytes: 4096 + 53248 + 4096 + 253952,
      docsSubtreeEntryCount: 4,
      docsSubtreeUniqueInodeCount: 3,
      docsSubtreeLogicalBytes: 2048 + 50000 + 50000 + 10485760,
      docsSubtreeAllocatedBytes: 4096 + 53248 + 4096,
      offlineEntryCount: 2,
      offlineLogicalBytes: 4096000 + 1024,
      offlineAllocatedBytes: 4096000 + 4096,
    );

    return IndexReferenceSeedResult(
      primaryVolume: primaryVolume,
      externalVolume: externalVolume,
      sessionPrimaryGen1: (await sessionRepo.getById(session1.id!))!,
      rootDir: rootDir,
      docsDir: docsDir,
      archiveSubdir: archiveSubdir,
      photosDir: photosDir,
      expected: expected,
    );
  }
}
