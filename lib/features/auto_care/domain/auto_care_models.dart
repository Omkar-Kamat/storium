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

  /// Whether this task is heavy and should be skipped on battery power.
  final bool isHeavy;
}

/// Persisted configuration for Auto Care.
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
    this.lastRunAt,
    this.migratedFromV1 = false,
  });

  /// Whether the optional Auto Care feature is turned on.
  final bool isEnabled;

  /// Toggle state for each of the five Auto Care switches.
  final Map<AutoCareSwitchKind, bool> switches;

  /// UTC timestamp of the most recent Auto Care run, if any.
  final DateTime? lastRunAt;

  /// Whether legacy V1 schedules have been migrated.
  final bool migratedFromV1;

  /// Returns whether [kind] is currently enabled.
  bool isSwitchEnabled(AutoCareSwitchKind kind) =>
      switches[kind] ?? kind.defaultEnabled;

  /// Returns a copy with updated fields.
  AutoCareConfig copyWith({
    bool? isEnabled,
    Map<AutoCareSwitchKind, bool>? switches,
    DateTime? lastRunAt,
    bool? migratedFromV1,
  }) {
    return AutoCareConfig(
      isEnabled: isEnabled ?? this.isEnabled,
      switches: switches ?? this.switches,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      migratedFromV1: migratedFromV1 ?? this.migratedFromV1,
    );
  }
}

/// Current power and idle state of the computer.
class AutoCareSystemState {
  /// Creates an [AutoCareSystemState].
  const AutoCareSystemState({
    this.onBattery = false,
    this.isIdle = true,
  });

  /// Whether the computer is currently running on battery power.
  final bool onBattery;

  /// Whether the computer is currently idle.
  final bool isIdle;
}

/// Result of a single Auto Care background or manual run.
class AutoCareRunResult {
  /// Creates an [AutoCareRunResult].
  const AutoCareRunResult({
    required this.ranAt,
    required this.summary,
    this.ranTasks = const <AutoCareSwitchKind>[],
    this.skippedOnBattery = const <AutoCareSwitchKind>[],
    this.attentionItems = const <String>[],
    this.notificationSent = false,
    this.deferredNotIdle = false,
    this.bytesMovedToRecovery = 0,
    this.clutterBytesFound = 0,
    this.updatesAvailableCount = 0,
    this.securityUpdatesInstalled = 0,
    this.inboxItemsReady = 0,
  });

  /// UTC timestamp of the run.
  final DateTime ranAt;

  /// Plain-language summary of what happened.
  final String summary;

  /// Switches that executed during this run.
  final List<AutoCareSwitchKind> ranTasks;

  /// Heavy switches skipped because the computer was on battery.
  final List<AutoCareSwitchKind> skippedOnBattery;

  /// Items that need user attention (combined into one notification if non-empty).
  final List<String> attentionItems;

  /// Whether one combined notification was sent.
  final bool notificationSent;

  /// Whether the run was deferred because the computer was not idle.
  final bool deferredNotIdle;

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
