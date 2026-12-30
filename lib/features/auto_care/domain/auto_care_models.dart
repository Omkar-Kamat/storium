/// The five plain switches supported by Auto Care.
enum AutoCareSwitchKind {
  /// Weekly recommendations for caches, duplicates, and old files.
  scanForClutter(
    key: 'scan_for_clutter',
    title: 'Scan for clutter',
    description:
        'Weekly recommendations for caches, duplicates, and old files.',
    defaultEnabled: true,
    isHeavy: true,
  ),

  /// Background check for system, Snap, and Flatpak updates.
  checkForUpdates(
    key: 'check_for_updates',
    title: 'Check for updates',
    description:
        'Checks system, Snap, and Flatpak updates in the background.',
    defaultEnabled: true,
    isHeavy: false,
  ),

  /// Moves approved low-risk temporary caches to Recovery.
  cleanTempFiles(
    key: 'clean_temp_files',
    title: 'Clean verified temporary files',
    description:
        'Moves approved low-risk categories to Recovery; never removes personal files or source code.',
    defaultEnabled: false,
    isHeavy: true,
  ),

  /// Scans chosen folders so the File Inbox is ready when opened.
  prepareFileInbox(
    key: 'prepare_file_inbox',
    title: 'Prepare the File Inbox',
    description:
        'Scans chosen folders so new photos, videos, and files are ready to sort.',
    defaultEnabled: true,
    isHeavy: false,
  ),

  /// Installs security updates using Ubuntu's native update mechanisms.
  installSecurityUpdates(
    key: 'install_security_updates',
    title: 'Install security updates',
    description:
        'Applies security updates using Ubuntu’s native update mechanisms.',
    defaultEnabled: false,
    isHeavy: true,
  );

  const AutoCareSwitchKind({
    required this.key,
    required this.title,
    required this.description,
    required this.defaultEnabled,
    required this.isHeavy,
  });

  /// Persistence key in `auto_care_settings`.
  final String key;

  /// Plain-language switch label.
  final String title;

  /// One-line description shown under the switch.
  final String description;

  /// Sensible default state when Auto Care is first configured.
  final bool defaultEnabled;

  /// Whether this task is heavy and should be skipped on battery or high load.
  final bool isHeavy;
}

/// User preferences, limits, maintenance windows, and temporary pause for
/// unified Auto Care (`AUT-02`, `AUT-04`, `AUT-06`, `AUT-07`).
class AutoCarePreferences {
  /// Creates [AutoCarePreferences] with conservative defaults (`AUT-04`).
  const AutoCarePreferences({
    this.allowOnBattery = false,
    this.requireIdle = true,
    this.maxLoadRatio = 0.75,
    this.maintenanceWindowEnabled = false,
    this.maintenanceWindowStartHour = 2,
    this.maintenanceWindowEndHour = 5,
    this.pausedUntil,
    this.maxCleanupItemsPerRun = 200,
    this.maxCleanupBytesPerRun = 512 * 1024 * 1024,
    this.minIntervalMinutes = 60,
  });

  /// Deserializes from a JSON map.
  factory AutoCarePreferences.fromJson(Map<String, Object?> json) {
    final pausedRaw = json['pausedUntil'] as String?;
    return AutoCarePreferences(
      allowOnBattery: json['allowOnBattery'] as bool? ?? false,
      requireIdle: json['requireIdle'] as bool? ?? true,
      maxLoadRatio: (json['maxLoadRatio'] as num?)?.toDouble() ?? 0.75,
      maintenanceWindowEnabled:
          json['maintenanceWindowEnabled'] as bool? ?? false,
      maintenanceWindowStartHour:
          (json['maintenanceWindowStartHour'] as num?)?.toInt() ?? 2,
      maintenanceWindowEndHour:
          (json['maintenanceWindowEndHour'] as num?)?.toInt() ?? 5,
      pausedUntil:
          pausedRaw == null ? null : DateTime.tryParse(pausedRaw)?.toUtc(),
      maxCleanupItemsPerRun:
          (json['maxCleanupItemsPerRun'] as num?)?.toInt() ?? 200,
      maxCleanupBytesPerRun:
          (json['maxCleanupBytesPerRun'] as num?)?.toInt() ??
              (512 * 1024 * 1024),
      minIntervalMinutes:
          (json['minIntervalMinutes'] as num?)?.toInt() ?? 60,
    );
  }

  /// Whether heavy tasks may run while on battery power.
  final bool allowOnBattery;

  /// Whether background runs should wait for the computer to be idle.
  final bool requireIdle;

  /// Maximum allowed 1-minute load average per CPU core (`0.75` default).
  final double maxLoadRatio;

  /// Whether background runs are restricted to a local-time maintenance window.
  final bool maintenanceWindowEnabled;

  /// Local start hour (0–23) of the maintenance window.
  final int maintenanceWindowStartHour;

  /// Local end hour (0–23) of the maintenance window.
  final int maintenanceWindowEndHour;

  /// Optional UTC timestamp until which Auto Care is temporarily paused.
  final DateTime? pausedUntil;

  /// Maximum number of temporary cache items moved to Recovery per run.
  final int maxCleanupItemsPerRun;

  /// Maximum bytes moved to Recovery per run.
  final int maxCleanupBytesPerRun;

  /// Minimum interval in minutes between automatic background runs.
  final int minIntervalMinutes;

  /// Returns whether Auto Care is temporarily paused as of [nowUtc].
  bool isPausedAt(DateTime nowUtc) =>
      pausedUntil != null && nowUtc.isBefore(pausedUntil!);

  /// Returns whether [localTime] falls within the configured maintenance window.
  bool isWithinMaintenanceWindow(DateTime localTime) {
    if (!maintenanceWindowEnabled) {
      return true;
    }
    final hour = localTime.hour;
    final start = maintenanceWindowStartHour.clamp(0, 23);
    final end = maintenanceWindowEndHour.clamp(0, 23);
    if (start == end) {
      return true;
    }
    if (start < end) {
      return hour >= start && hour < end;
    }
    // Overnight window, e.g. 22:00 -> 05:00.
    return hour >= start || hour < end;
  }

  /// Returns a copy with updated fields.
  AutoCarePreferences copyWith({
    bool? allowOnBattery,
    bool? requireIdle,
    double? maxLoadRatio,
    bool? maintenanceWindowEnabled,
    int? maintenanceWindowStartHour,
    int? maintenanceWindowEndHour,
    DateTime? pausedUntil,
    bool clearPausedUntil = false,
    int? maxCleanupItemsPerRun,
    int? maxCleanupBytesPerRun,
    int? minIntervalMinutes,
  }) {
    return AutoCarePreferences(
      allowOnBattery: allowOnBattery ?? this.allowOnBattery,
      requireIdle: requireIdle ?? this.requireIdle,
      maxLoadRatio: maxLoadRatio ?? this.maxLoadRatio,
      maintenanceWindowEnabled:
          maintenanceWindowEnabled ?? this.maintenanceWindowEnabled,
      maintenanceWindowStartHour:
          maintenanceWindowStartHour ?? this.maintenanceWindowStartHour,
      maintenanceWindowEndHour:
          maintenanceWindowEndHour ?? this.maintenanceWindowEndHour,
      pausedUntil:
          clearPausedUntil ? null : (pausedUntil ?? this.pausedUntil),
      maxCleanupItemsPerRun:
          maxCleanupItemsPerRun ?? this.maxCleanupItemsPerRun,
      maxCleanupBytesPerRun:
          maxCleanupBytesPerRun ?? this.maxCleanupBytesPerRun,
      minIntervalMinutes: minIntervalMinutes ?? this.minIntervalMinutes,
    );
  }

  /// Serializes to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
        'allowOnBattery': allowOnBattery,
        'requireIdle': requireIdle,
        'maxLoadRatio': maxLoadRatio,
        'maintenanceWindowEnabled': maintenanceWindowEnabled,
        'maintenanceWindowStartHour': maintenanceWindowStartHour,
        'maintenanceWindowEndHour': maintenanceWindowEndHour,
        'pausedUntil': pausedUntil?.toUtc().toIso8601String(),
        'maxCleanupItemsPerRun': maxCleanupItemsPerRun,
        'maxCleanupBytesPerRun': maxCleanupBytesPerRun,
        'minIntervalMinutes': minIntervalMinutes,
      };
}

/// Failure and exponential backoff state for a single Auto Care task (`AUT-06`).
class AutoCareFailureState {
  /// Creates an [AutoCareFailureState].
  const AutoCareFailureState({
    this.consecutiveFailures = 0,
    this.lastFailureAt,
    this.backoffUntil,
    this.lastError,
  });

  /// Deserializes from a JSON map.
  factory AutoCareFailureState.fromJson(Map<String, Object?> json) {
    final lastRaw = json['lastFailureAt'] as String?;
    final backoffRaw = json['backoffUntil'] as String?;
    return AutoCareFailureState(
      consecutiveFailures:
          (json['consecutiveFailures'] as num?)?.toInt() ?? 0,
      lastFailureAt:
          lastRaw == null ? null : DateTime.tryParse(lastRaw)?.toUtc(),
      backoffUntil:
          backoffRaw == null ? null : DateTime.tryParse(backoffRaw)?.toUtc(),
      lastError: json['lastError'] as String?,
    );
  }

  /// Number of consecutive failures since the last success.
  final int consecutiveFailures;

  /// UTC timestamp of the most recent failure.
  final DateTime? lastFailureAt;

  /// UTC timestamp until which automatic runs of this task are backed off.
  final DateTime? backoffUntil;

  /// Last error message recorded.
  final String? lastError;

  /// Whether the task is currently in backoff at [nowUtc].
  bool isInBackoffAt(DateTime nowUtc) =>
      backoffUntil != null && nowUtc.isBefore(backoffUntil!);

  /// Serializes to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
        'consecutiveFailures': consecutiveFailures,
        'lastFailureAt': lastFailureAt?.toUtc().toIso8601String(),
        'backoffUntil': backoffUntil?.toUtc().toIso8601String(),
        'lastError': lastError,
      };
}

/// A personal-file change queued by Auto Care for explicit user approval
/// (`AUT-05`, `AUT-08`).
class AutoCarePendingApproval {
  /// Creates an [AutoCarePendingApproval].
  const AutoCarePendingApproval({
    required this.id,
    required this.sourcePath,
    required this.suggestedDestination,
    required this.reason,
    required this.createdAt,
    this.ruleId,
    this.isTrashSuggestion = false,
  });

  /// Deserializes from a JSON map.
  factory AutoCarePendingApproval.fromJson(Map<String, Object?> json) {
    return AutoCarePendingApproval(
      id: (json['id'] as String?) ?? '',
      sourcePath: (json['sourcePath'] as String?) ?? '',
      suggestedDestination: (json['suggestedDestination'] as String?) ?? '',
      reason: (json['reason'] as String?) ?? '',
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '')
              ?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      ruleId: (json['ruleId'] as num?)?.toInt(),
      isTrashSuggestion: json['isTrashSuggestion'] as bool? ?? false,
    );
  }

  /// Stable identifier for this queued proposal.
  final String id;

  /// Full path of the personal file awaiting user approval.
  final String sourcePath;

  /// Suggested destination folder path (or `'Recovery'` if trash suggestion).
  final String suggestedDestination;

  /// Plain-language reason (e.g. matching rule name or learned preference).
  final String reason;

  /// UTC timestamp when queued.
  final DateTime createdAt;

  /// Optional matching [SortingRule.id].
  final int? ruleId;

  /// Whether the suggestion is to move to Recovery rather than a folder.
  final bool isTrashSuggestion;

  /// Serializes to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'sourcePath': sourcePath,
        'suggestedDestination': suggestedDestination,
        'reason': reason,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'ruleId': ruleId,
        'isTrashSuggestion': isTrashSuggestion,
      };
}

/// Persisted configuration for unified Auto Care.
class AutoCareConfig {
  /// Creates an [AutoCareConfig].
  const AutoCareConfig({
    this.isEnabled = false,
    this.switches = const <AutoCareSwitchKind, bool>{
      AutoCareSwitchKind.scanForClutter: true,
      AutoCareSwitchKind.checkForUpdates: true,
      AutoCareSwitchKind.cleanTempFiles: false,
      AutoCareSwitchKind.prepareFileInbox: true,
      AutoCareSwitchKind.installSecurityUpdates: false,
    },
    this.preferences = const AutoCarePreferences(),
    this.failureStates = const <AutoCareSwitchKind, AutoCareFailureState>{},
    this.pendingApprovals = const <AutoCarePendingApproval>[],
    this.lastRunAt,
    this.migratedFromV1 = false,
  });

  /// Whether the optional Auto Care feature is turned on.
  final bool isEnabled;

  /// Toggle state for each of the five Auto Care switches.
  final Map<AutoCareSwitchKind, bool> switches;

  /// User preferences, limits, maintenance windows, and temporary pause.
  final AutoCarePreferences preferences;

  /// Per-task failure and backoff state.
  final Map<AutoCareSwitchKind, AutoCareFailureState> failureStates;

  /// Personal-file changes queued for explicit user approval (`AUT-08`).
  final List<AutoCarePendingApproval> pendingApprovals;

  /// UTC timestamp of the most recent Auto Care run, if any.
  final DateTime? lastRunAt;

  /// Whether legacy V1 schedules have been migrated.
  final bool migratedFromV1;

  /// Returns whether [kind] is currently enabled.
  bool isSwitchEnabled(AutoCareSwitchKind kind) =>
      switches[kind] ?? kind.defaultEnabled;

  /// Whether Auto Care is currently temporarily paused.
  bool get isPaused =>
      preferences.pausedUntil != null &&
      DateTime.now().toUtc().isBefore(preferences.pausedUntil!);

  /// Returns a copy with updated fields.
  AutoCareConfig copyWith({
    bool? isEnabled,
    Map<AutoCareSwitchKind, bool>? switches,
    AutoCarePreferences? preferences,
    Map<AutoCareSwitchKind, AutoCareFailureState>? failureStates,
    List<AutoCarePendingApproval>? pendingApprovals,
    DateTime? lastRunAt,
    bool? migratedFromV1,
  }) {
    return AutoCareConfig(
      isEnabled: isEnabled ?? this.isEnabled,
      switches: switches ?? this.switches,
      preferences: preferences ?? this.preferences,
      failureStates: failureStates ?? this.failureStates,
      pendingApprovals: pendingApprovals ?? this.pendingApprovals,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      migratedFromV1: migratedFromV1 ?? this.migratedFromV1,
    );
  }
}

/// Current power, idle, and system load state of the computer (`AUT-02`).
class AutoCareSystemState {
  /// Creates an [AutoCareSystemState].
  const AutoCareSystemState({
    this.onBattery = false,
    this.isIdle = true,
    this.loadAverage1m = 0.0,
    this.cpuCount = 1,
  });

  /// Whether the computer is currently running on battery power.
  final bool onBattery;

  /// Whether the computer is currently idle.
  final bool isIdle;

  /// 1-minute system load average from `/proc/loadavg`.
  final double loadAverage1m;

  /// Number of logical CPU cores.
  final int cpuCount;

  /// Normalized load ratio (`loadAverage1m / max(1, cpuCount)`).
  double get loadRatio => loadAverage1m / (cpuCount <= 0 ? 1 : cpuCount);
}

/// Result of a single Auto Care background or manual run.
class AutoCareRunResult {
  /// Creates an [AutoCareRunResult].
  const AutoCareRunResult({
    required this.ranAt,
    required this.summary,
    this.ranTasks = const <AutoCareSwitchKind>[],
    this.skippedOnBattery = const <AutoCareSwitchKind>[],
    this.skippedHighLoad = const <AutoCareSwitchKind>[],
    this.skippedInBackoff = const <AutoCareSwitchKind>[],
    this.failedTasks = const <AutoCareSwitchKind>[],
    this.attentionItems = const <String>[],
    this.notificationSent = false,
    this.deferredNotIdle = false,
    this.deferredMaintenanceWindow = false,
    this.deferredPaused = false,
    this.deferredMinInterval = false,
    this.skippedExpiredAdminAuth = false,
    this.bytesMovedToRecovery = 0,
    this.clutterBytesFound = 0,
    this.updatesAvailableCount = 0,
    this.securityUpdatesInstalled = 0,
    this.inboxItemsReady = 0,
    this.queuedApprovalsCount = 0,
  });

  /// UTC timestamp of the run.
  final DateTime ranAt;

  /// Plain-language summary of what happened.
  final String summary;

  /// Switches that executed during this run.
  final List<AutoCareSwitchKind> ranTasks;

  /// Heavy switches skipped because the computer was on battery.
  final List<AutoCareSwitchKind> skippedOnBattery;

  /// Heavy switches skipped because system load exceeded the threshold.
  final List<AutoCareSwitchKind> skippedHighLoad;

  /// Switches skipped because they are in failure backoff.
  final List<AutoCareSwitchKind> skippedInBackoff;

  /// Switches that failed during this run.
  final List<AutoCareSwitchKind> failedTasks;

  /// Items that need user attention (combined into one notification if non-empty).
  final List<String> attentionItems;

  /// Whether one combined notification was sent.
  final bool notificationSent;

  /// Whether the run was deferred because the computer was not idle.
  final bool deferredNotIdle;

  /// Whether the run was deferred outside the configured maintenance window.
  final bool deferredMaintenanceWindow;

  /// Whether the run was deferred because Auto Care is temporarily paused.
  final bool deferredPaused;

  /// Whether the run was deferred due to minimum interval rate-limiting.
  final bool deferredMinInterval;

  /// Whether privileged updates were skipped due to missing/expired admin auth.
  final bool skippedExpiredAdminAuth;

  /// Bytes of verified temporary files moved to Recovery.
  final int bytesMovedToRecovery;

  /// Clutter bytes discovered for weekly recommendations.
  final int clutterBytesFound;

  /// Pending updates discovered.
  final int updatesAvailableCount;

  /// Security updates installed via native mechanisms.
  final int securityUpdatesInstalled;

  /// Files ready in the File Inbox.
  final int inboxItemsReady;

  /// Number of personal-file changes queued for explicit user approval.
  final int queuedApprovalsCount;
}

/// Short Auto Care history entry displayed in Activity.
class AutoCareHistoryItem {
  /// Creates an [AutoCareHistoryItem].
  const AutoCareHistoryItem({
    required this.id,
    required this.timestamp,
    required this.summary,
    this.skippedOnBattery = false,
  });

  /// Action log row ID.
  final int id;

  /// UTC timestamp of the run.
  final DateTime timestamp;

  /// Plain-language summary of the run.
  final String summary;

  /// Whether heavy work was skipped due to battery power.
  final bool skippedOnBattery;
}
