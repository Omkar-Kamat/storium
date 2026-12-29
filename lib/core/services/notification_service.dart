import 'dart:async';
import 'dart:io';

import 'settings_service.dart';

/// Categories of desktop notifications emitted by Storage Keeper.
enum NotificationType {
  /// Weekly reminder when new photos or media are waiting for review.
  weeklyReview(
    settingsKey: 'notify_weekly_review',
    lastSentKey: 'notify_last_weekly_review_at',
    label: 'Weekly review reminder',
    description:
        'Remind when new photos are ready to sort (e.g. "85 new photos, about 3 minutes").',
    defaultCooldown: Duration(days: 7),
  ),

  /// Notification when system or app updates are ready to install.
  updatesReady(
    settingsKey: 'notify_updates_ready',
    lastSentKey: 'notify_last_updates_ready_at',
    label: 'Updates ready',
    description:
        'Notify when APT, Snap, or Flatpak updates are available.',
    defaultCooldown: Duration(hours: 24),
  ),

  /// Alert when free disk space drops below the low-space threshold.
  lowSpace(
    settingsKey: 'notify_low_space',
    lastSentKey: 'notify_last_low_space_at',
    label: 'Low disk space',
    description:
        'Alert when free disk space falls below 10 GiB or 10%.',
    defaultCooldown: Duration(hours: 12),
  ),

  /// Summary after an automatic or scheduled background run completes.
  automaticRunSummary(
    settingsKey: 'notify_automatic_run_summary',
    lastSentKey: 'notify_last_automatic_run_summary_at',
    label: 'Automatic-run summary',
    description:
        'Show a brief summary when scheduled cleanup or update checks finish.',
    defaultCooldown: Duration.zero,
  ),

  /// Alerts for developer repositories (security advisories, unpushed commits, stale builds).
  developerAlerts(
    settingsKey: 'notify_developer_alerts',
    lastSentKey: 'notify_last_developer_alerts_at',
    label: 'Developer alerts',
    description:
        'Notify about security advisories in projects, unpushed commits, and stale build output.',
    defaultCooldown: Duration(hours: 24),
  );

  const NotificationType({
    required this.settingsKey,
    required this.lastSentKey,
    required this.label,
    required this.description,
    required this.defaultCooldown,
  });

  /// Settings key storing whether this notification type is enabled.
  final String settingsKey;

  /// Settings key storing the UTC timestamp of the last notification sent.
  final String lastSentKey;

  /// Human-readable title shown in Settings.
  final String label;

  /// Plain-language explanation shown in Settings.
  final String description;

  /// Minimum interval between automatic notifications of this type.
  final Duration defaultCooldown;
}

/// Persisted toggle state for every [NotificationType].
class NotificationPreferences {
  /// Creates a [NotificationPreferences] snapshot.
  const NotificationPreferences({
    this.weeklyReview = true,
    this.updatesReady = true,
    this.lowSpace = true,
    this.automaticRunSummary = true,
    this.developerAlerts = true,
  });

  /// Whether weekly review reminders are enabled.
  final bool weeklyReview;

  /// Whether updates-ready notifications are enabled.
  final bool updatesReady;

  /// Whether low-space alerts are enabled.
  final bool lowSpace;

  /// Whether automatic-run summaries are enabled.
  final bool automaticRunSummary;

  /// Whether developer alerts are enabled.
  final bool developerAlerts;

  /// Returns whether [type] is currently enabled.
  bool isEnabled(NotificationType type) {
    return switch (type) {
      NotificationType.weeklyReview => weeklyReview,
      NotificationType.updatesReady => updatesReady,
      NotificationType.lowSpace => lowSpace,
      NotificationType.automaticRunSummary => automaticRunSummary,
      NotificationType.developerAlerts => developerAlerts,
    };
  }

  /// Returns a copy with [type] updated to [enabled].
  NotificationPreferences withType(NotificationType type, {required bool enabled}) {
    return switch (type) {
      NotificationType.weeklyReview => copyWith(weeklyReview: enabled),
      NotificationType.updatesReady => copyWith(updatesReady: enabled),
      NotificationType.lowSpace => copyWith(lowSpace: enabled),
      NotificationType.automaticRunSummary =>
        copyWith(automaticRunSummary: enabled),
      NotificationType.developerAlerts => copyWith(developerAlerts: enabled),
    };
  }

  /// Returns a copy with the provided fields replaced.
  NotificationPreferences copyWith({
    bool? weeklyReview,
    bool? updatesReady,
    bool? lowSpace,
    bool? automaticRunSummary,
    bool? developerAlerts,
  }) {
    return NotificationPreferences(
      weeklyReview: weeklyReview ?? this.weeklyReview,
      updatesReady: updatesReady ?? this.updatesReady,
      lowSpace: lowSpace ?? this.lowSpace,
      automaticRunSummary: automaticRunSummary ?? this.automaticRunSummary,
      developerAlerts: developerAlerts ?? this.developerAlerts,
    );
  }
}

/// Destination opened when the user clicks an actionable notification.
enum NotificationActionTarget {
  /// Open the Activity operation centre.
  openActivity,

  /// Open Recovery inside Activity.
  openRecovery,

  /// Open Maintain (updates & system maintenance).
  openMaintain,

  /// Open Organise (file inbox & swipe review).
  openOrganise,

  /// Open Home dashboard.
  openHome,

  /// Open Developer Labs.
  openDeveloper,
}

/// Consolidated, actionable notification shown in Activity (`OPS-09`).
class ConsolidatedNotification {
  /// Creates a [ConsolidatedNotification].
  const ConsolidatedNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.occurrenceCount,
    required this.createdAt,
    required this.updatedAt,
    required this.actionLabel,
    required this.actionTarget,
  });

  /// Stable identifier for this consolidated notification bucket.
  final String id;

  /// Notification category.
  final NotificationType type;

  /// Short human-readable title.
  final String title;

  /// Plain-language body / latest summary.
  final String body;

  /// Number of events consolidated into this notification.
  final int occurrenceCount;

  /// UTC timestamp when first recorded.
  final DateTime createdAt;

  /// UTC timestamp when most recently updated.
  final DateTime updatedAt;

  /// Action button label (e.g. "Open Maintain", "Review in Organise").
  final String actionLabel;

  /// Target destination for the action button.
  final NotificationActionTarget actionTarget;

  /// Returns a copy with updated fields.
  ConsolidatedNotification copyWith({
    String? title,
    String? body,
    int? occurrenceCount,
    DateTime? updatedAt,
    String? actionLabel,
    NotificationActionTarget? actionTarget,
  }) {
    return ConsolidatedNotification(
      id: id,
      type: type,
      title: title ?? this.title,
      body: body ?? this.body,
      occurrenceCount: occurrenceCount ?? this.occurrenceCount,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      actionLabel: actionLabel ?? this.actionLabel,
      actionTarget: actionTarget ?? this.actionTarget,
    );
  }
}

/// Streamed feed of consolidated, actionable notifications (`OPS-09`).
abstract interface class ConsolidatedNotificationFeed {
  /// Currently active consolidated notifications (newest first).
  List<ConsolidatedNotification> get activeNotifications;

  /// Broadcast stream of active consolidated notifications.
  Stream<List<ConsolidatedNotification>> get notificationsStream;

  /// Records or merges an actionable notification into the consolidated feed.
  void recordActionableNotification({
    required NotificationType type,
    required String title,
    required String body,
    String? actionLabel,
    NotificationActionTarget? actionTarget,
  });

  /// Dismisses the consolidated notification with [id].
  void dismissNotification(String id);

  /// Clears all active consolidated notifications.
  void clearNotifications();
}

/// Abstraction for sending desktop notifications and managing preferences.
abstract interface class DesktopNotificationService {
  /// Loads the current [NotificationPreferences].
  Future<NotificationPreferences> loadPreferences();

  /// Enables or disables [type].
  Future<void> setEnabled(NotificationType type, {required bool enabled});

  /// Sends a desktop notification if [type] is enabled and not in cooldown.
  ///
  /// Returns `true` if a notification was dispatched.
  Future<bool> notify({
    required NotificationType type,
    required String title,
    required String body,
    Duration? cooldown,
    bool ignoreCooldown = false,
  });

  /// Sends the weekly review reminder (e.g. "85 new photos, about 3 minutes").
  Future<bool> notifyWeeklyReview({
    required int newPhotoCount,
    required int estimatedMinutes,
    bool ignoreCooldown = false,
  });

  /// Sends an updates-ready notification.
  Future<bool> notifyUpdatesReady({
    required int updateCount,
    int securityCount = 0,
    bool ignoreCooldown = false,
  });

  /// Sends a low disk space notification.
  Future<bool> notifyLowSpace({
    required String freeSpaceLabel,
    bool ignoreCooldown = false,
  });

  /// Sends a summary notification after an automatic run completes.
  Future<bool> notifyAutomaticRunSummary({
    required String taskTitle,
    required String summary,
    bool ignoreCooldown = false,
  });

  /// Sends a notification when security advisories are found in developer projects.
  Future<bool> notifySecurityAdvisories({
    required int projectCount,
    bool ignoreCooldown = false,
  });

  /// Sends a notification when repositories have unpushed commits.
  Future<bool> notifyUnpushedCommits({
    required int repoCount,
    bool ignoreCooldown = false,
  });
}

/// Signature for executing a notification command in [LocalDesktopNotificationService].
typedef NotificationCommandRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Pure-Dart Linux desktop notification service using `notify-send`.
class LocalDesktopNotificationService
    implements DesktopNotificationService, ConsolidatedNotificationFeed {
  /// Creates a [LocalDesktopNotificationService].
  LocalDesktopNotificationService({
    required this._settingsService,
    NotificationCommandRunner? commandRunner,
    DateTime Function()? clock,
  })  : _commandRunner = commandRunner ?? Process.run,
        _clock = clock ?? DateTime.now;

  final SettingsService _settingsService;
  final NotificationCommandRunner _commandRunner;
  final DateTime Function() _clock;
  final List<ConsolidatedNotification> _notifications =
      <ConsolidatedNotification>[];
  final StreamController<List<ConsolidatedNotification>>
      _notificationsController =
      StreamController<List<ConsolidatedNotification>>.broadcast();

  @override
  List<ConsolidatedNotification> get activeNotifications =>
      List<ConsolidatedNotification>.unmodifiable(_notifications);

  @override
  Stream<List<ConsolidatedNotification>> get notificationsStream =>
      _notificationsController.stream;

  @override
  void recordActionableNotification({
    required NotificationType type,
    required String title,
    required String body,
    String? actionLabel,
    NotificationActionTarget? actionTarget,
  }) {
    final now = _clock().toUtc();
    final defaults = _defaultActionForType(type);
    final resolvedLabel = actionLabel ?? defaults.$1;
    final resolvedTarget = actionTarget ?? defaults.$2;
    final bucketId = 'notif_${type.name}';

    final existingIdx = _notifications.indexWhere((n) => n.id == bucketId);
    if (existingIdx >= 0) {
      final existing = _notifications[existingIdx];
      _notifications.removeAt(existingIdx);
      _notifications.insert(
        0,
        existing.copyWith(
          title: title,
          body: body,
          occurrenceCount: existing.occurrenceCount + 1,
          updatedAt: now,
          actionLabel: resolvedLabel,
          actionTarget: resolvedTarget,
        ),
      );
    } else {
      _notifications.insert(
        0,
        ConsolidatedNotification(
          id: bucketId,
          type: type,
          title: title,
          body: body,
          occurrenceCount: 1,
          createdAt: now,
          updatedAt: now,
          actionLabel: resolvedLabel,
          actionTarget: resolvedTarget,
        ),
      );
    }
    if (!_notificationsController.isClosed) {
      _notificationsController.add(activeNotifications);
    }
  }

  @override
  void dismissNotification(String id) {
    final before = _notifications.length;
    _notifications.removeWhere((n) => n.id == id);
    if (_notifications.length != before && !_notificationsController.isClosed) {
      _notificationsController.add(activeNotifications);
    }
  }

  @override
  void clearNotifications() {
    if (_notifications.isEmpty) {
      return;
    }
    _notifications.clear();
    if (!_notificationsController.isClosed) {
      _notificationsController.add(activeNotifications);
    }
  }

  static (String, NotificationActionTarget) _defaultActionForType(
    NotificationType type,
  ) {
    return switch (type) {
      NotificationType.weeklyReview => (
        'Review in Organise',
        NotificationActionTarget.openOrganise,
      ),
      NotificationType.updatesReady => (
        'Open Maintain',
        NotificationActionTarget.openMaintain,
      ),
      NotificationType.lowSpace => (
        'Review space',
        NotificationActionTarget.openHome,
      ),
      NotificationType.automaticRunSummary => (
        'View in Activity',
        NotificationActionTarget.openActivity,
      ),
      NotificationType.developerAlerts => (
        'Open Labs',
        NotificationActionTarget.openDeveloper,
      ),
    };
  }

  @override
  Future<NotificationPreferences> loadPreferences() async {
    return NotificationPreferences(
      weeklyReview:
          await _settingsService.getBool(NotificationType.weeklyReview.settingsKey) ??
              true,
      updatesReady:
          await _settingsService.getBool(NotificationType.updatesReady.settingsKey) ??
              true,
      lowSpace:
          await _settingsService.getBool(NotificationType.lowSpace.settingsKey) ??
              true,
      automaticRunSummary: await _settingsService
              .getBool(NotificationType.automaticRunSummary.settingsKey) ??
          true,
      developerAlerts: await _settingsService
              .getBool(NotificationType.developerAlerts.settingsKey) ??
          true,
    );
  }

  @override
  Future<void> setEnabled(NotificationType type, {required bool enabled}) {
    return _settingsService.setBool(type.settingsKey, value: enabled);
  }

  @override
  Future<bool> notify({
    required NotificationType type,
    required String title,
    required String body,
    Duration? cooldown,
    bool ignoreCooldown = false,
  }) async {
    final prefs = await loadPreferences();
    if (!prefs.isEnabled(type)) {
      return false;
    }

    final effectiveCooldown = cooldown ?? type.defaultCooldown;
    final now = _clock().toUtc();
    if (!ignoreCooldown && effectiveCooldown > Duration.zero) {
      final lastSent = await _settingsService.getDateTime(type.lastSentKey);
      if (lastSent != null && now.difference(lastSent) < effectiveCooldown) {
        return false;
      }
    }

    recordActionableNotification(
      type: type,
      title: title,
      body: body,
    );

    final urgency = type == NotificationType.lowSpace ? 'critical' : 'normal';
    try {
      final result = await _commandRunner('notify-send', <String>[
        '--app-name=Storage Keeper',
        '--icon=drive-harddisk',
        '--urgency=$urgency',
        title,
        body,
      ]);
      if (result.exitCode != 0) {
        return false;
      }
      await _settingsService.setDateTime(type.lastSentKey, now);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> notifyWeeklyReview({
    required int newPhotoCount,
    required int estimatedMinutes,
    bool ignoreCooldown = false,
  }) {
    if (newPhotoCount <= 0) {
      return Future<bool>.value(false);
    }
    final mins = estimatedMinutes < 1 ? 1 : estimatedMinutes;
    final minuteLabel = mins == 1 ? '1 minute' : '$mins minutes';
    final photoLabel = newPhotoCount == 1 ? '1 new photo' : '$newPhotoCount new photos';
    return notify(
      type: NotificationType.weeklyReview,
      title: 'Weekly media review ready',
      body: '$photoLabel, about $minuteLabel',
      ignoreCooldown: ignoreCooldown,
    );
  }

  @override
  Future<bool> notifyUpdatesReady({
    required int updateCount,
    int securityCount = 0,
    bool ignoreCooldown = false,
  }) {
    if (updateCount <= 0) {
      return Future<bool>.value(false);
    }
    final updateLabel =
        updateCount == 1 ? '1 update ready' : '$updateCount updates ready';
    final body = securityCount > 0
        ? '$updateLabel ($securityCount security). Open Updates to review and install.'
        : '$updateLabel. Open Updates to review and install.';
    return notify(
      type: NotificationType.updatesReady,
      title: 'Software updates available',
      body: body,
      ignoreCooldown: ignoreCooldown,
    );
  }

  @override
  Future<bool> notifyLowSpace({
    required String freeSpaceLabel,
    bool ignoreCooldown = false,
  }) {
    return notify(
      type: NotificationType.lowSpace,
      title: 'Low disk space',
      body:
          'Only $freeSpaceLabel free. Open Storage Keeper to clean safe junk.',
      ignoreCooldown: ignoreCooldown,
    );
  }

  @override
  Future<bool> notifyAutomaticRunSummary({
    required String taskTitle,
    required String summary,
    bool ignoreCooldown = false,
  }) {
    return notify(
      type: NotificationType.automaticRunSummary,
      title: 'Automatic run: $taskTitle',
      body: summary,
      ignoreCooldown: ignoreCooldown,
    );
  }

  @override
  Future<bool> notifySecurityAdvisories({
    required int projectCount,
    bool ignoreCooldown = false,
  }) {
    if (projectCount <= 0) {
      return Future<bool>.value(false);
    }
    final projectLabel = projectCount == 1 ? '1 project' : '$projectCount projects';
    return notify(
      type: NotificationType.developerAlerts,
      title: 'Developer security alert',
      body: 'Security advisory found in $projectLabel',
      ignoreCooldown: ignoreCooldown,
    );
  }

  @override
  Future<bool> notifyUnpushedCommits({
    required int repoCount,
    bool ignoreCooldown = false,
  }) {
    if (repoCount <= 0) {
      return Future<bool>.value(false);
    }
    final repoLabel = repoCount == 1
        ? '1 repository has unpushed commits'
        : '$repoCount repositories have unpushed commits';
    return notify(
      type: NotificationType.developerAlerts,
      title: 'Repositories need attention',
      body: repoLabel,
      ignoreCooldown: ignoreCooldown,
    );
  }
}
