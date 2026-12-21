/// Source package manager for a pending update.
enum UpdateSource {
  /// System APT packages (`apt`).
  system,

  /// Snap packages (`snap`).
  snap,

  /// Flatpak applications and runtimes (`flatpak`).
  flatpak,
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
