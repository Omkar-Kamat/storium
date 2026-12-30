/// Kinds of filesystem entries tracked in the unified index.
enum IndexEntryKind {
  /// A regular file.
  file('file'),

  /// A directory.
  directory('directory'),

  /// A symbolic link.
  symlink('symlink'),

  /// Any other special entry (FIFO, socket, device node).
  other('other');

  const IndexEntryKind(this.dbValue);

  /// Persisted SQLite string representation.
  final String dbValue;

  /// Parses [value] into an [IndexEntryKind], defaulting to [other].
  static IndexEntryKind fromDbValue(String value) {
    for (final kind in values) {
      if (kind.dbValue == value) {
        return kind;
      }
    }
    return IndexEntryKind.other;
  }
}

/// Freshness state of an indexed entry relative to recent scans.
enum IndexFreshnessState {
  /// Observed in the latest completed scan or event update.
  fresh('fresh'),

  /// Not yet re-verified in the current/latest scan generation.
  stale('stale'),

  /// Belongs to a disconnected/offline volume; preserved, not deleted.
  offline('offline'),

  /// Not seen in an incomplete scan; awaiting confirmation before pruning.
  missingPending('missing_pending');

  const IndexFreshnessState(this.dbValue);

  /// Persisted SQLite string representation.
  final String dbValue;

  /// Parses [value] into an [IndexFreshnessState], defaulting to [stale].
  static IndexFreshnessState fromDbValue(String value) {
    for (final state in values) {
      if (state.dbValue == value) {
        return state;
      }
    }
    return IndexFreshnessState.stale;
  }
}

/// Type of scan recorded by a scan session.
enum ScanKind {
  /// Full enumeration of a root path.
  full('full'),

  /// Incremental update of changed directories/files.
  incremental('incremental'),

  /// Watcher overflow or reconnect reconciliation pass.
  reconcile('reconcile');

  const ScanKind(this.dbValue);

  /// Persisted SQLite string representation.
  final String dbValue;

  /// Parses [value] into a [ScanKind], defaulting to [full].
  static ScanKind fromDbValue(String value) {
    for (final kind in values) {
      if (kind.dbValue == value) {
        return kind;
      }
    }
    return ScanKind.full;
  }
}

/// Lifecycle status of a scan session.
enum ScanSessionStatus {
  /// Scan is currently executing.
  running('running'),

  /// Scan was paused at a durable checkpoint.
  paused('paused'),

  /// Scan finished all reachable entries.
  completed('completed'),

  /// Scan was cancelled by user or scheduler.
  cancelled('cancelled'),

  /// Scan terminated due to an unrecoverable error.
  failed('failed'),

  /// Scan was interrupted (e.g. crash/power loss) and left incomplete.
  incomplete('incomplete');

  const ScanSessionStatus(this.dbValue);

  /// Persisted SQLite string representation.
  final String dbValue;

  /// Parses [value] into a [ScanSessionStatus], defaulting to [incomplete].
  static ScanSessionStatus fromDbValue(String value) {
    for (final status in values) {
      if (status.dbValue == value) {
        return status;
      }
    }
    return ScanSessionStatus.incomplete;
  }
}

/// Supported sort orders for keyset-paginated index queries.
enum IndexSortField {
  /// Alphabetical by entry name ascending, tie-broken by ID ascending.
  nameAsc,

  /// Logical size descending, tie-broken by ID ascending.
  logicalSizeDesc,

  /// Allocated disk size descending, tie-broken by ID ascending.
  allocatedSizeDesc,

  /// Modification timestamp descending, tie-broken by ID ascending.
  modifiedAtDesc,
}

/// Persistent volume/drive profile tracked by the unified index (IDX-02, IDX-10).
class IndexVolume {
  /// Creates an [IndexVolume].
  const IndexVolume({
    required this.volumeKey,
    required this.mountPath,
    required this.lastSeenAt,
    required this.createdAt,
    required this.updatedAt,
    this.id,
    this.deviceId,
    this.label = '',
    this.filesystemType = '',
    this.isRemovable = false,
    this.isOnline = true,
    this.totalBytes,
    this.availableBytes,
    this.supportsHardLinks = true,
    this.supportsAllocatedSize = true,
    this.lastScannedAt,
  });

  /// Surrogate primary key assigned by SQLite.
  final int? id;

  /// Stable volume identifier (e.g. filesystem UUID or deterministic root key).
  final String volumeKey;

  /// Current OS device ID (`st_dev`) when mounted, or `null` when offline.
  final int? deviceId;

  /// Current or last-known mount point path.
  final String mountPath;

  /// Human-readable volume label.
  final String label;

  /// Filesystem type (e.g. `ext4`, `btrfs`, `ntfs`, `exfat`).
  final String filesystemType;

  /// Whether this volume is removable/external media.
  final bool isRemovable;

  /// Whether the volume is currently mounted and accessible.
  final bool isOnline;

  /// Total capacity in bytes, if known.
  final int? totalBytes;

  /// Available free space in bytes, if known.
  final int? availableBytes;

  /// Whether the filesystem supports POSIX hard links.
  final bool supportsHardLinks;

  /// Whether the filesystem reports allocated block sizes (`st_blocks`).
  final bool supportsAllocatedSize;

  /// Epoch milliseconds when the volume was last observed online.
  final int lastSeenAt;

  /// Epoch milliseconds when the last scan completed on this volume.
  final int? lastScannedAt;

  /// Epoch milliseconds when this volume record was created.
  final int createdAt;

  /// Epoch milliseconds when this volume record was last updated.
  final int updatedAt;

  /// Returns a copy of this volume with the given fields updated.
  IndexVolume copyWith({
    int? id,
    String? volumeKey,
    int? deviceId,
    String? mountPath,
    String? label,
    String? filesystemType,
    bool? isRemovable,
    bool? isOnline,
    int? totalBytes,
    int? availableBytes,
    bool? supportsHardLinks,
    bool? supportsAllocatedSize,
    int? lastSeenAt,
    int? lastScannedAt,
    int? createdAt,
    int? updatedAt,
  }) {
    return IndexVolume(
      id: id ?? this.id,
      volumeKey: volumeKey ?? this.volumeKey,
      deviceId: deviceId ?? this.deviceId,
      mountPath: mountPath ?? this.mountPath,
      label: label ?? this.label,
      filesystemType: filesystemType ?? this.filesystemType,
      isRemovable: isRemovable ?? this.isRemovable,
      isOnline: isOnline ?? this.isOnline,
      totalBytes: totalBytes ?? this.totalBytes,
      availableBytes: availableBytes ?? this.availableBytes,
      supportsHardLinks: supportsHardLinks ?? this.supportsHardLinks,
      supportsAllocatedSize:
          supportsAllocatedSize ?? this.supportsAllocatedSize,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      lastScannedAt: lastScannedAt ?? this.lastScannedAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Persistent scan session and generation record (IDX-09).
class IndexScanSession {
  /// Creates an [IndexScanSession].
  const IndexScanSession({
    required this.volumeId,
    required this.rootPath,
    required this.generation,
    required this.startedAt,
    this.id,
    this.kind = ScanKind.full,
    this.status = ScanSessionStatus.running,
    this.completedAt,
    this.lastCheckpointAt,
    this.checkpointCursor,
    this.filesDiscovered = 0,
    this.dirsDiscovered = 0,
    this.logicalBytes = 0,
    this.allocatedBytes = 0,
    this.errorCount = 0,
    this.skippedCount = 0,
    this.isStale = false,
    this.errorMessage,
  });

  /// Surrogate primary key assigned by SQLite.
  final int? id;

  /// Foreign key referencing [IndexVolume.id].
  final int volumeId;

  /// Root directory scanned in this session.
  final String rootPath;

  /// Monotonically increasing scan generation number for [volumeId].
  final int generation;

  /// Kind of scan performed.
  final ScanKind kind;

  /// Current lifecycle status.
  final ScanSessionStatus status;

  /// Epoch milliseconds when the session started.
  final int startedAt;

  /// Epoch milliseconds when the session finished, if applicable.
  final int? completedAt;

  /// Epoch milliseconds of the last durable checkpoint.
  final int? lastCheckpointAt;

  /// Opaque checkpoint cursor for resuming interrupted enumeration.
  final String? checkpointCursor;

  /// Count of files discovered in this session.
  final int filesDiscovered;

  /// Count of directories discovered in this session.
  final int dirsDiscovered;

  /// Cumulative logical bytes discovered.
  final int logicalBytes;

  /// Cumulative allocated bytes discovered.
  final int allocatedBytes;

  /// Count of filesystem errors encountered.
  final int errorCount;

  /// Count of excluded or inaccessible locations skipped.
  final int skippedCount;

  /// Whether this session's results are known to be stale.
  final bool isStale;

  /// Optional error summary when [status] is [ScanSessionStatus.failed].
  final String? errorMessage;

  /// Returns a copy of this session with the given fields updated.
  IndexScanSession copyWith({
    int? id,
    int? volumeId,
    String? rootPath,
    int? generation,
    ScanKind? kind,
    ScanSessionStatus? status,
    int? startedAt,
    int? completedAt,
    int? lastCheckpointAt,
    String? checkpointCursor,
    int? filesDiscovered,
    int? dirsDiscovered,
    int? logicalBytes,
    int? allocatedBytes,
    int? errorCount,
    int? skippedCount,
    bool? isStale,
    String? errorMessage,
  }) {
    return IndexScanSession(
      id: id ?? this.id,
      volumeId: volumeId ?? this.volumeId,
      rootPath: rootPath ?? this.rootPath,
      generation: generation ?? this.generation,
      kind: kind ?? this.kind,
      status: status ?? this.status,
      startedAt: startedAt ?? this.startedAt,
      completedAt: completedAt ?? this.completedAt,
      lastCheckpointAt: lastCheckpointAt ?? this.lastCheckpointAt,
      checkpointCursor: checkpointCursor ?? this.checkpointCursor,
      filesDiscovered: filesDiscovered ?? this.filesDiscovered,
      dirsDiscovered: dirsDiscovered ?? this.dirsDiscovered,
      logicalBytes: logicalBytes ?? this.logicalBytes,
      allocatedBytes: allocatedBytes ?? this.allocatedBytes,
      errorCount: errorCount ?? this.errorCount,
      skippedCount: skippedCount ?? this.skippedCount,
      isStale: isStale ?? this.isStale,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

/// Authoritative indexed file, directory, or symlink record (IDX-01 to IDX-04).
class IndexEntry {
  /// Creates an [IndexEntry].
  const IndexEntry({
    required this.volumeId,
    required this.path,
    required this.name,
    required this.entryKind,
    required this.modifiedAt,
    required this.indexedAt,
    this.id,
    this.parentId,
    this.category = 'other',
    this.deviceId,
    this.inode,
    this.linkCount = 1,
    this.isHardLinked = false,
    this.logicalSizeBytes = 0,
    this.allocatedSizeBytes = 0,
    this.accessedAt,
    this.changedAt,
    this.createdAtFs,
    this.permissions,
    this.isHidden = false,
    this.scanGeneration = 0,
    this.lastSeenSessionId,
    this.freshnessState = IndexFreshnessState.fresh,
    this.isVolumeOnline = true,
  });

  /// Surrogate primary key assigned by SQLite.
  final int? id;

  /// Foreign key referencing [IndexVolume.id].
  final int volumeId;

  /// Foreign key referencing the parent directory's [IndexEntry.id], or `null`
  /// for root entries.
  final int? parentId;

  /// Normalized absolute filesystem path.
  final String path;

  /// Basename of the entry.
  final String name;

  /// Filesystem entry kind.
  final IndexEntryKind entryKind;

  /// Semantic storage category (e.g. `photos`, `videos`, `documents`, `folder`).
  final String category;

  /// POSIX `st_dev` device identifier.
  final int? deviceId;

  /// POSIX `st_ino` inode identifier.
  final int? inode;

  /// POSIX `st_nlink` hard-link count.
  final int linkCount;

  /// Convenience flag indicating `linkCount > 1`.
  final bool isHardLinked;

  /// Apparent/logical file size in bytes (`st_size`).
  final int logicalSizeBytes;

  /// Physical allocated disk size in bytes (`st_blocks * 512`).
  final int allocatedSizeBytes;

  /// Modification time (`mtime`) in epoch milliseconds.
  final int modifiedAt;

  /// Access time (`atime`) in epoch milliseconds, if recorded.
  final int? accessedAt;

  /// Metadata change time (`ctime`) in epoch milliseconds, if recorded.
  final int? changedAt;

  /// Birth/creation time in epoch milliseconds, if supported and recorded.
  final int? createdAtFs;

  /// POSIX permission mode bits, if recorded.
  final int? permissions;

  /// Whether the entry is hidden (e.g. dotfile).
  final bool isHidden;

  /// Scan generation number in which this entry was last observed.
  final int scanGeneration;

  /// Foreign key referencing [IndexScanSession.id] that last observed this entry.
  final int? lastSeenSessionId;

  /// Freshness state of this entry.
  final IndexFreshnessState freshnessState;

  /// Epoch milliseconds when this entry was written/updated in the index.
  final int indexedAt;

  /// Whether the owning volume is currently online (populated on joined reads).
  final bool isVolumeOnline;

  /// Returns a copy of this entry with the given fields updated.
  IndexEntry copyWith({
    int? id,
    int? volumeId,
    int? parentId,
    String? path,
    String? name,
    IndexEntryKind? entryKind,
    String? category,
    int? deviceId,
    int? inode,
    int? linkCount,
    bool? isHardLinked,
    int? logicalSizeBytes,
    int? allocatedSizeBytes,
    int? modifiedAt,
    int? accessedAt,
    int? changedAt,
    int? createdAtFs,
    int? permissions,
    bool? isHidden,
    int? scanGeneration,
    int? lastSeenSessionId,
    IndexFreshnessState? freshnessState,
    int? indexedAt,
    bool? isVolumeOnline,
  }) {
    return IndexEntry(
      id: id ?? this.id,
      volumeId: volumeId ?? this.volumeId,
      parentId: parentId ?? this.parentId,
      path: path ?? this.path,
      name: name ?? this.name,
      entryKind: entryKind ?? this.entryKind,
      category: category ?? this.category,
      deviceId: deviceId ?? this.deviceId,
      inode: inode ?? this.inode,
      linkCount: linkCount ?? this.linkCount,
      isHardLinked: isHardLinked ?? this.isHardLinked,
      logicalSizeBytes: logicalSizeBytes ?? this.logicalSizeBytes,
      allocatedSizeBytes: allocatedSizeBytes ?? this.allocatedSizeBytes,
      modifiedAt: modifiedAt ?? this.modifiedAt,
      accessedAt: accessedAt ?? this.accessedAt,
      changedAt: changedAt ?? this.changedAt,
      createdAtFs: createdAtFs ?? this.createdAtFs,
      permissions: permissions ?? this.permissions,
      isHidden: isHidden ?? this.isHidden,
      scanGeneration: scanGeneration ?? this.scanGeneration,
      lastSeenSessionId: lastSeenSessionId ?? this.lastSeenSessionId,
      freshnessState: freshnessState ?? this.freshnessState,
      indexedAt: indexedAt ?? this.indexedAt,
      isVolumeOnline: isVolumeOnline ?? this.isVolumeOnline,
    );
  }
}

/// Pre-computed recursive directory totals for navigation and treemaps (IDX-06).
class IndexDirectoryAggregate {
  /// Creates an [IndexDirectoryAggregate].
  const IndexDirectoryAggregate({
    required this.directoryId,
    required this.volumeId,
    required this.computedAt,
    this.directFileCount = 0,
    this.directDirCount = 0,
    this.recursiveFileCount = 0,
    this.recursiveDirCount = 0,
    this.logicalSizeBytes = 0,
    this.allocatedSizeBytes = 0,
    this.uniqueInodeCount = 0,
    this.categoryBreakdownJson = '{}',
    this.scanGeneration = 0,
  });

  /// Foreign key referencing the directory's [IndexEntry.id].
  final int directoryId;

  /// Foreign key referencing [IndexVolume.id].
  final int volumeId;

  /// Number of direct child files.
  final int directFileCount;

  /// Number of direct child directories.
  final int directDirCount;

  /// Total files in the subtree.
  final int recursiveFileCount;

  /// Total subdirectories in the subtree.
  final int recursiveDirCount;

  /// Total logical bytes across all descendant files.
  final int logicalSizeBytes;

  /// Hard-link-deduplicated physical allocated bytes in the subtree.
  final int allocatedSizeBytes;

  /// Count of distinct `(device_id, inode)` pairs in the subtree.
  final int uniqueInodeCount;

  /// JSON-encoded category breakdown map.
  final String categoryBreakdownJson;

  /// Scan generation at which this aggregate was computed.
  final int scanGeneration;

  /// Epoch milliseconds when this aggregate was computed.
  final int computedAt;
}

/// Feature-specific fingerprint and media analysis linked to an [IndexEntry]
/// (IDX-05).
class IndexEntryAnalysis {
  /// Creates an [IndexEntryAnalysis].
  const IndexEntryAnalysis({
    required this.entryId,
    required this.validatedMtime,
    required this.validatedSizeBytes,
    required this.analyzedAt,
    this.partialHash,
    this.sha256,
    this.perceptualHash,
    this.mediaWidth,
    this.mediaHeight,
    this.mediaDurationMs,
    this.validatedInode,
  });

  /// Foreign key referencing [IndexEntry.id].
  final int entryId;

  /// Fast partial content fingerprint (e.g. head/mid/tail FNV-1a).
  final String? partialHash;

  /// Exact SHA-256 digest.
  final String? sha256;

  /// Perceptual image hash (e.g. dHash).
  final String? perceptualHash;

  /// Image/video width in pixels, if applicable.
  final int? mediaWidth;

  /// Image/video height in pixels, if applicable.
  final int? mediaHeight;

  /// Audio/video duration in milliseconds, if applicable.
  final int? mediaDurationMs;

  /// File `mtime` (epoch ms) at the time of analysis, for staleness checks.
  final int validatedMtime;

  /// File logical size (bytes) at the time of analysis.
  final int validatedSizeBytes;

  /// File inode at the time of analysis, guarding against inode reuse.
  final int? validatedInode;

  /// Epoch milliseconds when this analysis was recorded.
  final int analyzedAt;
}

/// Opaque keyset pagination cursor for deterministic `O(log N)` seeking
/// (IDX-07).
class IndexKeysetCursor {
  /// Creates an [IndexKeysetCursor].
  const IndexKeysetCursor({
    required this.lastId,
    required this.lastSortValue,
  });

  /// Row ID of the last returned item (tie-breaker).
  final int lastId;

  /// Value of the primary sort column for the last returned item (`String` or
  /// `int`).
  final Object lastSortValue;
}

/// A keyset-paginated slice of results (IDX-07).
class IndexPage<T> {
  /// Creates an [IndexPage].
  const IndexPage({
    required this.items,
    required this.hasMore,
    this.nextCursor,
  });

  /// Items in this page.
  final List<T> items;

  /// Cursor to pass to the next page request, or `null` if [hasMore] is false.
  final IndexKeysetCursor? nextCursor;

  /// Whether additional items exist beyond this page.
  final bool hasMore;
}

/// Filter and sort specification for indexed entry queries (IDX-07).
class IndexEntryQuery {
  /// Creates an [IndexEntryQuery].
  const IndexEntryQuery({
    this.volumeId,
    this.parentId,
    this.onlineOnly,
    this.category,
    this.entryKind,
    this.minLogicalSizeBytes,
    this.maxLogicalSizeBytes,
    this.minModifiedAt,
    this.maxModifiedAt,
    this.pathPrefix,
    this.nameContains,
    this.nameSuffix,
    this.freshnessState,
    this.sortBy = IndexSortField.logicalSizeDesc,
  });

  /// Restrict to a specific volume.
  final int? volumeId;

  /// Restrict to direct children of a directory.
  final int? parentId;

  /// If `true`, exclude entries on offline volumes; if `false`, only offline;
  /// if `null`, include both online and offline entries.
  final bool? onlineOnly;

  /// Filter by semantic category.
  final String? category;

  /// Filter by entry kind.
  final IndexEntryKind? entryKind;

  /// Minimum logical file size in bytes.
  final int? minLogicalSizeBytes;

  /// Maximum logical file size in bytes.
  final int? maxLogicalSizeBytes;

  /// Minimum modification timestamp in epoch ms.
  final int? minModifiedAt;

  /// Maximum modification timestamp in epoch ms.
  final int? maxModifiedAt;

  /// Restrict to entries at or beneath this normalized path prefix.
  final String? pathPrefix;

  /// Case-insensitive substring match against entry name.
  final String? nameContains;

  /// Case-insensitive suffix match against entry name (e.g. `.pdf`).
  final String? nameSuffix;

  /// Filter by freshness state.
  final IndexFreshnessState? freshnessState;

  /// Sort order for the query and keyset cursor.
  final IndexSortField sortBy;
}

/// Hard-link-aware logical vs. physical storage summary (IDX-03, IDX-04).
class StorageAccountingSummary {
  /// Creates a [StorageAccountingSummary].
  const StorageAccountingSummary({
    required this.entryCount,
    required this.uniqueInodeCount,
    required this.logicalSizeBytes,
    required this.allocatedSizeBytes,
  });

  /// Total file entry count (each hard-link path counted).
  final int entryCount;

  /// Count of distinct `(device_id, inode)` pairs (plus un-inoded entries).
  final int uniqueInodeCount;

  /// Sum of logical file sizes across all entries.
  final int logicalSizeBytes;

  /// Hard-link-deduplicated physical allocated bytes.
  final int allocatedSizeBytes;

  /// Difference between logical and allocated sizes when sparse files or hard
  /// links cause allocated storage to be smaller than logical totals.
  int get logicalMinusAllocatedBytes => logicalSizeBytes - allocatedSizeBytes;
}
