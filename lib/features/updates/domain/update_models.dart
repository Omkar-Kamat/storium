/// Source package manager for a pending update.
enum UpdateSource {
  /// System APT packages (`apt`).
  system,

  /// Snap packages (`snap`).
  snap,

  /// Flatpak applications and runtimes (`flatpak`).
  flatpak,

  /// Developer toolchains and global CLI tools (`flutter`, `nvm`, `rustup`, `npm -g`, `pipx`).
  developer,
}

/// Availability and check outcome for a package manager source.
enum PackageManagerStatus {
  /// The package manager was found and checked successfully.
  available,

  /// The package manager executable was not found on this system.
  missing,

  /// The package manager is installed, but checking for updates failed.
  error,
}

/// Check status for an individual package manager [source].
class SourceCheckStatus {
  /// Creates a [SourceCheckStatus].
  const SourceCheckStatus({
    required this.source,
    required this.status,
    this.updateCount = 0,
    this.message,
  });

  /// Deserializes a [SourceCheckStatus] from a JSON map.
  factory SourceCheckStatus.fromJson(Map<String, Object?> json) {
    return SourceCheckStatus(
      source: UpdateSource.values.byName(json['source']! as String),
      status: PackageManagerStatus.values.byName(json['status']! as String),
      updateCount: (json['updateCount'] as num?)?.toInt() ?? 0,
      message: json['message'] as String?,
    );
  }

  /// Package manager source.
  final UpdateSource source;

  /// Outcome of checking this source.
  final PackageManagerStatus status;

  /// Number of pending updates reported by this source.
  final int updateCount;

  /// Optional human-readable status or error message.
  final String? message;

  /// Serializes this status to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
        'source': source.name,
        'status': status.name,
        'updateCount': updateCount,
        'message': message,
      };
}

/// Read-only description of a single pending system or app update.
class PendingUpdate {
  /// Creates a [PendingUpdate].
  const PendingUpdate({
    required this.id,
    required this.name,
    required this.packageName,
    required this.source,
    required this.currentVersion,
    required this.newVersion,
    this.sizeBytes,
    this.isSecurity = false,
    this.requiresRestart = false,
    this.notes,
    this.releaseNotes,
    this.releaseNotesUrl,
    this.rollbackNote,
  });

  /// Deserializes a [PendingUpdate] from a JSON map.
  factory PendingUpdate.fromJson(Map<String, Object?> json) {
    return PendingUpdate(
      id: json['id']! as String,
      name: json['name']! as String,
      packageName: json['packageName']! as String,
      source: UpdateSource.values.byName(json['source']! as String),
      currentVersion: json['currentVersion']! as String,
      newVersion: json['newVersion']! as String,
      sizeBytes: (json['sizeBytes'] as num?)?.toInt(),
      isSecurity: json['isSecurity'] as bool? ?? false,
      requiresRestart: json['requiresRestart'] as bool? ?? false,
      notes: json['notes'] as String?,
      releaseNotes: json['releaseNotes'] as String?,
      releaseNotesUrl: json['releaseNotesUrl'] as String?,
      rollbackNote: json['rollbackNote'] as String?,
    );
  }

  /// Unique identifier (`<source>:<packageName>`).
  final String id;

  /// Human-friendly display name.
  final String name;

  /// Underlying package or application identifier.
  final String packageName;

  /// Package manager providing this update.
  final UpdateSource source;

  /// Currently installed version, or `Unknown` if unavailable.
  final String currentVersion;

  /// Available target version.
  final String newVersion;

  /// Download size in bytes, or `null` if unknown.
  final int? sizeBytes;

  /// Whether this update comes from a security channel or security advisory.
  final bool isSecurity;

  /// Whether applying this update typically requires a system restart.
  final bool requiresRestart;

  /// Optional extra details (e.g., repository suite, branch, or publisher).
  final String? notes;

  /// Human-readable release notes summary for this update, when available.
  final String? releaseNotes;

  /// Official release notes or changelog URL for this update, when available.
  final String? releaseNotesUrl;

  /// Safe rollback instructions or command for reverting this update.
  final String? rollbackNote;

  /// Returns a copy of this update with overridden fields.
  PendingUpdate copyWith({
    String? id,
    String? name,
    String? packageName,
    UpdateSource? source,
    String? currentVersion,
    String? newVersion,
    int? sizeBytes,
    bool? isSecurity,
    bool? requiresRestart,
    String? notes,
    String? releaseNotes,
    String? releaseNotesUrl,
    String? rollbackNote,
  }) {
    return PendingUpdate(
      id: id ?? this.id,
      name: name ?? this.name,
      packageName: packageName ?? this.packageName,
      source: source ?? this.source,
      currentVersion: currentVersion ?? this.currentVersion,
      newVersion: newVersion ?? this.newVersion,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      isSecurity: isSecurity ?? this.isSecurity,
      requiresRestart: requiresRestart ?? this.requiresRestart,
      notes: notes ?? this.notes,
      releaseNotes: releaseNotes ?? this.releaseNotes,
      releaseNotesUrl: releaseNotesUrl ?? this.releaseNotesUrl,
      rollbackNote: rollbackNote ?? this.rollbackNote,
    );
  }

  /// Serializes this update to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'name': name,
        'packageName': packageName,
        'source': source.name,
        'currentVersion': currentVersion,
        'newVersion': newVersion,
        'sizeBytes': sizeBytes,
        'isSecurity': isSecurity,
        'requiresRestart': requiresRestart,
        'notes': notes,
        'releaseNotes': releaseNotes,
        'releaseNotesUrl': releaseNotesUrl,
        'rollbackNote': rollbackNote,
      };
}

/// Complete snapshot of pending updates across all supported package managers.
class UpdateCheckSnapshot {
  /// Creates an [UpdateCheckSnapshot].
  const UpdateCheckSnapshot({
    required this.updates,
    required this.sourceStatuses,
    required this.checkedAt,
    this.systemRebootRequired = false,
  });

  /// Deserializes an [UpdateCheckSnapshot] from a JSON map.
  factory UpdateCheckSnapshot.fromJson(Map<String, Object?> json) {
    final rawUpdates = (json['updates'] as List<Object?>? ?? const [])
        .whereType<Map<String, Object?>>()
        .map(PendingUpdate.fromJson)
        .toList(growable: false);
    final rawStatuses = (json['sourceStatuses'] as List<Object?>? ?? const [])
        .whereType<Map<String, Object?>>()
        .map(SourceCheckStatus.fromJson)
        .toList(growable: false);
    return UpdateCheckSnapshot(
      updates: rawUpdates,
      sourceStatuses: rawStatuses,
      checkedAt: DateTime.parse(json['checkedAt']! as String).toUtc(),
      systemRebootRequired: json['systemRebootRequired'] as bool? ?? false,
    );
  }

  /// All pending updates sorted by priority and name.
  final List<PendingUpdate> updates;

  /// Per-source check outcomes.
  final List<SourceCheckStatus> sourceStatuses;

  /// Timestamp when this check completed (UTC).
  final DateTime checkedAt;

  /// Whether the OS currently indicates a pending reboot (`/var/run/reboot-required`).
  final bool systemRebootRequired;

  /// Total number of pending updates.
  int get totalCount => updates.length;

  /// Number of security updates.
  int get securityCount => updates.where((u) => u.isSecurity).length;

  /// Number of updates that require a restart.
  int get restartCount => updates.where((u) => u.requiresRestart).length;

  /// Combined known download size in bytes.
  int get totalKnownSizeBytes => updates.fold<int>(
        0,
        (sum, update) => sum + (update.sizeBytes ?? 0),
      );

  /// Serializes this snapshot to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
        'checkedAt': checkedAt.toUtc().toIso8601String(),
        'systemRebootRequired': systemRebootRequired,
        'updates': updates.map((u) => u.toJson()).toList(growable: false),
        'sourceStatuses':
            sourceStatuses.map((s) => s.toJson()).toList(growable: false),
      };
}

/// Lifecycle phase of an update or admin cleanup operation.
enum UpdateInstallPhase {
  /// No operation is currently running.
  idle,

  /// Waiting for the standard Ubuntu administrator authentication prompt.
  authenticating,

  /// Installing updates or running cleanup commands.
  installing,

  /// Operation completed successfully.
  completed,

  /// Operation failed or was interrupted.
  failed,

  /// Administrator authentication was cancelled by the user.
  cancelled,
}

/// Classified failure category for actionable user feedback and retry.
enum UpdateFailureKind {
  /// Another package manager or dpkg/snap lock is currently held.
  lockedPackageSystem,

  /// A package download was interrupted, timed out, or failed checksum/network checks.
  interruptedDownload,

  /// The user dismissed or failed the Ubuntu administrator authentication prompt.
  authenticationCancelled,

  /// A command failed with another non-zero exit code.
  commandFailed,
}

/// Outcome of a recorded update or cleanup history entry.
enum UpdateHistoryOutcome {
  /// All targeted items succeeded.
  success,

  /// Some sources or items succeeded while others failed.
  partial,

  /// The operation failed before completing.
  failed,

  /// The user cancelled administrator authentication.
  cancelled,
}

/// Kind of action recorded in update history.
enum UpdateHistoryKind {
  /// Installing system or app updates.
  install,

  /// Cleaning up old package versions or admin-only leftovers.
  cleanup,
}

/// Live progress snapshot emitted while installing updates or running cleanup.
class UpdateInstallProgress {
  /// Creates an [UpdateInstallProgress].
  const UpdateInstallProgress({
    required this.phase,
    required this.stepLabel,
    required this.completedSteps,
    required this.totalSteps,
    this.currentSource,
    this.logLines = const <String>[],
  });

  /// Current lifecycle phase.
  final UpdateInstallPhase phase;

  /// Human-readable description of the active step.
  final String stepLabel;

  /// Number of completed steps.
  final int completedSteps;

  /// Total number of planned steps.
  final int totalSteps;

  /// Active package manager source, if applicable.
  final UpdateSource? currentSource;

  /// Accumulated readable log lines emitted so far.
  final List<String> logLines;

  /// Normalized progress fraction in `[0.0, 1.0]`, or `null` if indeterminate.
  double? get fraction =>
      totalSteps > 0 ? (completedSteps / totalSteps).clamp(0.0, 1.0) : null;
}

/// Result of installing selected or all pending updates.
class UpdateInstallResult {
  /// Creates an [UpdateInstallResult].
  const UpdateInstallResult({
    required this.outcome,
    required this.targetedUpdates,
    required this.succeededIds,
    required this.failedIds,
    required this.logs,
    required this.completedAt,
    this.rebootRequired = false,
    this.failureKind,
    this.errorMessage,
  });

  /// Overall outcome.
  final UpdateHistoryOutcome outcome;

  /// Updates that were requested for installation.
  final List<PendingUpdate> targetedUpdates;

  /// IDs of updates whose source installation succeeded.
  final List<String> succeededIds;

  /// IDs of updates whose source installation failed or was cancelled.
  final List<String> failedIds;

  /// Full readable log output from the installation run.
  final List<String> logs;

  /// UTC timestamp when the operation finished.
  final DateTime completedAt;

  /// Whether a system restart is required after this run.
  final bool rebootRequired;

  /// Classified failure reason, if any.
  final UpdateFailureKind? failureKind;

  /// Clear, user-facing error message suitable for display and retry.
  final String? errorMessage;

  /// Whether the operation succeeded completely.
  bool get isSuccess => outcome == UpdateHistoryOutcome.success;
}

/// Identifier for post-update and deferred admin cleanup actions.
enum PostUpdateCleanupKind {
  /// Unused APT dependencies (`apt-get autoremove --purge -y`).
  autoremoveOldPackages,

  /// Cached `.deb` packages in `/var/cache/apt/archives` (`apt-get clean`),
  /// including the Prompt 14 `Leftover package downloads` category.
  aptPackageCache,

  /// Unused Flatpak runtimes (`flatpak uninstall --unused -y`).
  unusedFlatpakRuntimes,

  /// Disabled older Snap revisions (`snap remove <name> --revision=<rev>`).
  oldSnapRevisions,

  /// Rotated system log archives in `/var/log` (deferred from Prompt 14).
  oldSystemLogs,

  /// System crash dumps in `/var/crash` (deferred from Prompt 14).
  systemCrashReports,
}

/// A selectable post-update or administrator cleanup item.
class PostUpdateCleanupOption {
  /// Creates a [PostUpdateCleanupOption].
  const PostUpdateCleanupOption({
    required this.kind,
    required this.title,
    required this.description,
    required this.estimatedBytes,
    required this.requiresAdmin,
    this.fromPrompt14 = false,
    this.itemCount = 0,
    this.snapRevisions = const <SnapRevisionTarget>[],
  });

  /// Cleanup action kind.
  final PostUpdateCleanupKind kind;

  /// Short user-facing title.
  final String title;

  /// Plain-language explanation of what will be removed.
  final String description;

  /// Estimated bytes that can be reclaimed (`0` if unknown).
  final int estimatedBytes;

  /// Whether this action requires Ubuntu administrator authentication.
  final bool requiresAdmin;

  /// Whether this category was deferred from the Prompt 14 Cleanup screen.
  final bool fromPrompt14;

  /// Number of detected leftover files or revisions, when known.
  final int itemCount;

  /// Specific disabled Snap revisions to remove when [kind] is
  /// [PostUpdateCleanupKind.oldSnapRevisions].
  final List<SnapRevisionTarget> snapRevisions;

  /// Unique string key for selection state.
  String get id => kind.name;
}

/// Identifies a disabled Snap revision safe to remove.
class SnapRevisionTarget {
  /// Creates a [SnapRevisionTarget].
  const SnapRevisionTarget({
    required this.name,
    required this.revision,
  });

  /// Snap package name.
  final String name;

  /// Numeric Snap revision string.
  final String revision;
}

/// Result of running one or more post-update / admin cleanup actions.
class PostUpdateCleanupResult {
  /// Creates a [PostUpdateCleanupResult].
  const PostUpdateCleanupResult({
    required this.outcome,
    required this.completedKinds,
    required this.failedKinds,
    required this.reclaimedBytesEstimate,
    required this.logs,
    required this.completedAt,
    this.failureKind,
    this.errorMessage,
  });

  /// Overall cleanup outcome.
  final UpdateHistoryOutcome outcome;

  /// Cleanup kinds that completed successfully.
  final List<PostUpdateCleanupKind> completedKinds;

  /// Cleanup kinds that failed or were cancelled.
  final List<PostUpdateCleanupKind> failedKinds;

  /// Estimated bytes freed by completed tasks.
  final int reclaimedBytesEstimate;

  /// Full readable log lines.
  final List<String> logs;

  /// UTC timestamp when cleanup finished.
  final DateTime completedAt;

  /// Classified failure kind, if any.
  final UpdateFailureKind? failureKind;

  /// Human-readable error message, if any.
  final String? errorMessage;

  /// Whether all selected cleanup tasks succeeded.
  bool get isSuccess => outcome == UpdateHistoryOutcome.success;
}

/// Persistent history record for an update installation or admin cleanup run.
class UpdateHistoryEntry {
  /// Creates an [UpdateHistoryEntry].
  const UpdateHistoryEntry({
    required this.id,
    required this.timestamp,
    required this.kind,
    required this.summary,
    required this.outcome,
    required this.succeededCount,
    required this.failedCount,
    this.packageNames = const <String>[],
    this.failureMessage,
    this.logExcerpt = const <String>[],
  });

  /// Deserializes an [UpdateHistoryEntry] from JSON.
  factory UpdateHistoryEntry.fromJson(Map<String, Object?> json) {
    return UpdateHistoryEntry(
      id: json['id']! as String,
      timestamp: DateTime.parse(json['timestamp']! as String).toUtc(),
      kind: UpdateHistoryKind.values.byName(
        json['kind'] as String? ?? UpdateHistoryKind.install.name,
      ),
      summary: json['summary']! as String,
      outcome: UpdateHistoryOutcome.values.byName(json['outcome']! as String),
      succeededCount: (json['succeededCount'] as num?)?.toInt() ?? 0,
      failedCount: (json['failedCount'] as num?)?.toInt() ?? 0,
      packageNames: (json['packageNames'] as List<Object?>? ?? const [])
          .whereType<String>()
          .toList(growable: false),
      failureMessage: json['failureMessage'] as String?,
      logExcerpt: (json['logExcerpt'] as List<Object?>? ?? const [])
          .whereType<String>()
          .toList(growable: false),
    );
  }

  /// Unique entry ID.
  final String id;

  /// UTC timestamp of the operation.
  final DateTime timestamp;

  /// Whether this was an update install or a post-update/admin cleanup.
  final UpdateHistoryKind kind;

  /// Short human-readable summary of what ran.
  final String summary;

  /// Final outcome.
  final UpdateHistoryOutcome outcome;

  /// Count of succeeded packages or cleanup tasks.
  final int succeededCount;

  /// Count of failed packages or cleanup tasks.
  final int failedCount;

  /// Targeted package or task names.
  final List<String> packageNames;

  /// Error message if the run failed or was partial/cancelled.
  final String? failureMessage;

  /// Tail of the readable log output for troubleshooting.
  final List<String> logExcerpt;

  /// Serializes this entry to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'timestamp': timestamp.toUtc().toIso8601String(),
        'kind': kind.name,
        'summary': summary,
        'outcome': outcome.name,
        'succeededCount': succeededCount,
        'failedCount': failedCount,
        'packageNames': packageNames,
        'failureMessage': failureMessage,
        'logExcerpt': logExcerpt,
      };
}
