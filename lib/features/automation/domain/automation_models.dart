/// Named background tasks supported by Automation and headless CLI mode.
enum AutomationTaskKind {
  /// Cleans safe temporary caches, thumbnails, and desktop trash via Safe Trash.
  safeJunkCleanup(
    cliName: 'safe-junk-cleanup',
    unitName: 'safe-junk-cleanup',
    title: 'Safe Junk Cleanup',
    description:
        'Automatically moves temporary app caches, thumbnails, and desktop trash to Safe Trash. '
        'Personal photos, videos, and documents are never touched.',
    isOptional: false,
  ),

  /// Permanently purges items from Safe Trash whose retention period has expired.
  purgeExpiredTrash(
    cliName: 'purge-expired-trash',
    unitName: 'purge-expired-trash',
    title: 'Purge Expired Safe Trash',
    description:
        'Permanently removes items from Safe Trash only after their retention period expires.',
    isOptional: false,
  ),

  /// Checks APT, Snap, and Flatpak for available updates (read-only).
  updateChecks(
    cliName: 'check-updates',
    unitName: 'check-updates',
    title: 'Automatic Update Checks',
    description:
        'Checks APT, Snap, and Flatpak in the background so you know when updates are ready.',
    isOptional: false,
  ),

  /// Optionally installs non-interactive updates automatically.
  installUpdates(
    cliName: 'install-updates',
    unitName: 'install-updates',
    title: 'Automatic Update Installation (Optional)',
    description:
        'Automatically installs non-interactive updates (such as Flatpak). '
        'System updates needing your password wait for your approval.',
    isOptional: true,
  ),

  /// Fetches remotes for all discovered Git repositories (never pulls into a dirty tree).
  devFetchRepos(
    cliName: 'dev-fetch-repos',
    unitName: 'dev-fetch-repos',
    title: 'Fetch All Repositories (Optional)',
    description:
        'Fetches remotes for all discovered Git repositories and notifies about unpushed commits. '
        'Never pulls into a dirty tree.',
    isOptional: true,
    isDeveloperTask: true,
    defaultSchedule: AutomationSchedule.weekly,
  ),

  /// Checks discovered projects for outdated packages and security advisories.
  devCheckDependencies(
    cliName: 'dev-check-dependencies',
    unitName: 'dev-check-dependencies',
    title: 'Check Outdated & Vulnerable Dependencies (Optional)',
    description:
        'Checks developer projects for outdated dependencies and security advisories. '
        'Never updates dependencies automatically.',
    isOptional: true,
    isDeveloperTask: true,
    defaultSchedule: AutomationSchedule.weekly,
  ),

  /// Scans for stale build output and suggests cleanup for user review.
  devStaleBuildSuggestion(
    cliName: 'dev-stale-build-suggestion',
    unitName: 'dev-stale-build-suggestion',
    title: 'Stale Build Output Suggestion (Optional)',
    description:
        'Scans repositories for stale build and cache folders and suggests cleanup for your review. '
        'Never deletes anything from a repository without your review.',
    isOptional: true,
    isDeveloperTask: true,
    defaultSchedule: AutomationSchedule.monthly,
  );

  const AutomationTaskKind({
    required this.cliName,
    required this.unitName,
    required this.title,
    required this.description,
    required this.isOptional,
    this.isDeveloperTask = false,
    this.defaultSchedule = AutomationSchedule.daily,
  });

  /// Canonical CLI flag name for `--task=<cliName>`.
  final String cliName;

  /// Suffix used for systemd user unit filenames.
  final String unitName;

  /// Human-readable title shown in the Automation UI.
  final String title;

  /// Plain-language explanation shown in the Automation UI.
  final String description;

  /// Whether this task is opt-in / optional.
  final bool isOptional;

  /// Whether this task belongs to the Developer automation section.
  final bool isDeveloperTask;

  /// Default schedule cadence when the job is first initialized.
  final AutomationSchedule defaultSchedule;

  /// Parses a CLI task name (supports both kebab-case and snake_case).
  static AutomationTaskKind? fromCliName(String raw) {
    final normalized = raw.trim().toLowerCase().replaceAll('_', '-');
    for (final value in AutomationTaskKind.values) {
      if (value.cliName == normalized) {
        return value;
      }
    }
    return null;
  }
}

/// Schedule cadence options for user-level automated jobs.
enum AutomationSchedule {
  /// Run once per day.
  daily(
    storageValue: 'daily',
    label: 'Daily',
    description: 'Runs once a day',
  ),

  /// Run once per week.
  weekly(
    storageValue: 'weekly',
    label: 'Weekly',
    description: 'Runs once a week',
  ),

  /// Run once per month.
  monthly(
    storageValue: 'monthly',
    label: 'Monthly',
    description: 'Runs once a month',
  ),

  /// Run when the system is idle / low-priority background window.
  whenIdle(
    storageValue: 'when_idle',
    label: 'When idle',
    description: 'Runs in the background when the system is idle',
  );

  const AutomationSchedule({
    required this.storageValue,
    required this.label,
    required this.description,
  });

  /// Stable string persisted in settings.
  final String storageValue;

  /// Short label shown in the UI.
  final String label;

  /// Plain-language description of the cadence.
  final String description;

  /// Parses a persisted schedule string, defaulting to [daily].
  static AutomationSchedule fromStorage(String? raw) {
    for (final value in AutomationSchedule.values) {
      if (value.storageValue == raw) {
        return value;
      }
    }
    return AutomationSchedule.daily;
  }
}

/// Configuration and last-run state for a single scheduled automation job.
class AutomationJobConfig {
  /// Creates an [AutomationJobConfig].
  const AutomationJobConfig({
    required this.task,
    required this.isEnabled,
    required this.schedule,
    this.lastRunAt,
    this.lastRunSummary,
  });

  /// Deserializes from a JSON map for [task].
  factory AutomationJobConfig.fromJson(
    AutomationTaskKind task,
    Map<String, Object?> json,
  ) {
    final lastRunRaw = json['lastRunAt'] as String?;
    return AutomationJobConfig(
      task: task,
      isEnabled: json['isEnabled'] as bool? ?? false,
      schedule: AutomationSchedule.fromStorage(json['schedule'] as String?),
      lastRunAt:
          lastRunRaw == null ? null : DateTime.tryParse(lastRunRaw)?.toUtc(),
      lastRunSummary: json['lastRunSummary'] as String?,
    );
  }

  /// Task executed by this job.
  final AutomationTaskKind task;

  /// Whether the user-level scheduled job is enabled.
  final bool isEnabled;

  /// Selected cadence for the job.
  final AutomationSchedule schedule;

  /// UTC timestamp of the last recorded run, if any.
  final DateTime? lastRunAt;

  /// Plain-language summary of the last run, if any.
  final String? lastRunSummary;

  /// Returns a copy with updated fields.
  AutomationJobConfig copyWith({
    bool? isEnabled,
    AutomationSchedule? schedule,
    DateTime? lastRunAt,
    String? lastRunSummary,
  }) {
    return AutomationJobConfig(
      task: task,
      isEnabled: isEnabled ?? this.isEnabled,
      schedule: schedule ?? this.schedule,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      lastRunSummary: lastRunSummary ?? this.lastRunSummary,
    );
  }

  /// Serializes to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'task': task.cliName,
    'isEnabled': isEnabled,
    'schedule': schedule.storageValue,
    'lastRunAt': lastRunAt?.toUtc().toIso8601String(),
    'lastRunSummary': lastRunSummary,
  };
}

/// Complete automation configuration including jobs and never-touch folders.
class AutomationConfig {
  /// Creates an [AutomationConfig].
  const AutomationConfig({
    required this.jobs,
    required this.neverTouchFolders,
    this.schedulerAvailable = true,
  });

  /// Ordered list of all 4 automation jobs.
  final List<AutomationJobConfig> jobs;

  /// Folder paths that automation and cleanup must never touch.
  final List<String> neverTouchFolders;

  /// Whether user-level systemd scheduling is available on this host.
  final bool schedulerAvailable;

  /// Returns the job config for [task].
  AutomationJobConfig jobFor(AutomationTaskKind task) {
    return jobs.firstWhere((j) => j.task == task);
  }
}

/// Result of executing (or dry-running) a single [AutomationTaskKind].
class AutomationTaskRunResult {
  /// Creates an [AutomationTaskRunResult].
  const AutomationTaskRunResult({
    required this.task,
    required this.dryRun,
    required this.success,
    required this.summary,
    required this.ranAt,
    this.itemsAffected = 0,
    this.bytesReclaimed = 0,
    this.queuedForReviewCount = 0,
    this.errorMessage,
  });

  /// Task that ran.
  final AutomationTaskKind task;

  /// Whether this was a simulation (`true`) or live execution (`false`).
  final bool dryRun;

  /// Whether the task completed without fatal errors.
  final bool success;

  /// Plain-language summary of what happened (or would happen in dry-run).
  final String summary;

  /// UTC timestamp of execution.
  final DateTime ranAt;

  /// Number of items cleaned, purged, or updated.
  final int itemsAffected;

  /// Estimated or actual bytes reclaimed.
  final int bytesReclaimed;

  /// Number of personal media/document items queued for review (never deleted).
  final int queuedForReviewCount;

  /// Error detail if [success] is `false`.
  final String? errorMessage;
}

/// Combined dry-run preview across enabled automation tasks.
class AutomationDryRunPreview {
  /// Creates an [AutomationDryRunPreview].
  const AutomationDryRunPreview({
    required this.generatedAt,
    required this.taskResults,
    required this.totalEstimatedBytesReclaimed,
    required this.totalPersonalItemsQueuedForReview,
  });

  /// UTC timestamp when the preview was generated.
  final DateTime generatedAt;

  /// Per-task dry-run results.
  final List<AutomationTaskRunResult> taskResults;

  /// Combined estimated bytes that would be reclaimed.
  final int totalEstimatedBytesReclaimed;

  /// Personal files queued for manual review (always 0 auto-deleted).
  final int totalPersonalItemsQueuedForReview;
}

/// Parsed CLI options for headless execution.
class HeadlessCliOptions {
  /// Creates [HeadlessCliOptions].
  const HeadlessCliOptions({
    required this.isHeadless,
    this.taskKind,
    this.isAutoCareTask = false,
    this.dryRun = false,
    this.readOnly = false,
    this.showHelp = false,
    this.listTasks = false,
    this.errorMessage,
  });

  /// Whether the app was invoked in headless/CLI mode.
  final bool isHeadless;

  /// Named task requested via `--task`.
  final AutomationTaskKind? taskKind;

  /// Whether `--task=auto-care` was requested.
  final bool isAutoCareTask;

  /// Whether `--dry-run` was passed.
  final bool dryRun;

  /// Whether `--read-only` was passed (SAF-14, SAF-15).
  final bool readOnly;

  /// Whether `--help` or `-h` was passed.
  final bool showHelp;

  /// Whether `--list-tasks` was passed.
  final bool listTasks;

  /// Parse/validation error message, if any.
  final String? errorMessage;
}
