import 'dart:convert';
import 'dart:io';

import '../../../core/database/models/action_log_entry.dart';
import '../../../core/database/models/auto_care_setting_entry.dart';
import '../../../core/database/repositories/action_log_repository.dart';
import '../../../core/database/repositories/auto_care_settings_repository.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/safety/safety.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../automation/domain/automation_models.dart';
import '../../automation/domain/automation_scheduler_service.dart';
import '../../cleanup/domain/cleanup_models.dart';
import '../../cleanup/domain/cleanup_service.dart';
import '../../dashboard/data/protected_location_filter.dart';
import '../../file_inbox/domain/file_inbox_service.dart';
import '../../storage/domain/smart_cleanup_models.dart';
import '../../storage/domain/smart_cleanup_service.dart';
import '../../updates/domain/update_models.dart';
import '../../updates/domain/update_service.dart';
import '../domain/auto_care_models.dart';
import '../domain/auto_care_service.dart';
import 'linux_power_idle_state_provider.dart';

/// Pure-Dart implementation of [AutoCareService] with V1 schedule migration,
/// battery/idle awareness, safe recovery-only temp cleaning, and combined
/// attention notifications.
class LocalAutoCareService implements AutoCareService {
  /// Creates a [LocalAutoCareService].
  LocalAutoCareService({
    required this.autoCareSettingsRepository,
    required this.settingsService,
    this.actionLogRepository,
    this.notificationService,
    this.powerIdleStateProvider = const LinuxPowerIdleStateProvider(),
    this.schedulerService,
    this.smartCleanupService,
    this.cleanupService,
    this.safeTrashService,
    this.protectedLocationsRepository,
    this.updateService,
    this.fileInboxService,
    this.onSyncSystemdAutoCare,
    DateTime Function()? clock,
    SafetyPolicy? safetyPolicy,
  }) : _clock = clock ?? _defaultUtcClock,
       _safetyPolicy = safetyPolicy ??
           DefaultSafetyPolicy(
             settingsService: settingsService,
             protectedLocationsRepository: protectedLocationsRepository,
           );

  /// Settings key tracking whether V1 schedules were migrated to Auto Care.
  static const String keyMigratedV1 = 'v2_auto_care_migrated_v1';

  /// `auto_care_settings` key for the optional Auto Care master switch.
  static const String keyMasterEnabled = 'auto_care_enabled';

  /// Action log type for an Auto Care run.
  static const String actionTypeRun = 'auto_care_run';

  /// Action log type for migrating V1 schedules into Auto Care.
  static const String actionTypeMigrateV1 = 'auto_care_migrate_v1';

  static const String _v1JobsKey = 'automation_jobs_v1';
  static const String _neverTouchKey = 'media_excluded_folders';

  static const Set<CleanupCategoryId> _approvedTempCategories =
      <CleanupCategoryId>{
    CleanupCategoryId.userCaches,
    CleanupCategoryId.thumbnailsCache,
  };

  static const Set<String> _sourceCodeExtensions = <String>{
    '.dart',
    '.py',
    '.js',
    '.ts',
    '.tsx',
    '.jsx',
    '.rs',
    '.go',
    '.java',
    '.kt',
    '.c',
    '.cpp',
    '.h',
    '.hpp',
    '.cs',
    '.rb',
    '.php',
    '.swift',
    '.sh',
    '.json',
    '.yaml',
    '.yml',
    '.toml',
    '.md',
  };

  static const Set<String> _personalDirectoryMarkers = <String>{
    '/documents/',
    '/pictures/',
    '/videos/',
    '/music/',
    '/desktop/',
    '/downloads/',
  };

  /// Persistence for Auto Care settings.
  final AutoCareSettingsRepository autoCareSettingsRepository;

  /// App settings service (used for V1 migration and excluded folders).
  final SettingsService settingsService;

  /// Optional action log repository for recording Auto Care history.
  final ActionLogRepository? actionLogRepository;

  /// Optional desktop notification service.
  final DesktopNotificationService? notificationService;

  /// Provider for battery and idle state.
  final PowerIdleStateProvider powerIdleStateProvider;

  /// Optional V1 scheduler used to disable migrated V1 timers.
  final AutomationSchedulerService? schedulerService;

  /// Optional Smart Cleanup service used for weekly clutter recommendations.
  final SmartCleanupService? smartCleanupService;

  /// Optional Cleanup service used for approved low-risk temporary caches.
  final CleanupService? cleanupService;

  /// Optional Recovery (Safe Trash) service.
  final SafeTrashService? safeTrashService;

  /// Optional protected locations repository.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Optional update service for checking and installing security updates.
  final UpdateService? updateService;

  /// Optional File Inbox service for preparing the inbox.
  final FileInboxService? fileInboxService;

  /// Optional callback to sync a lightweight idle systemd timer when enabled.
  final Future<void> Function(bool enabled)? onSyncSystemdAutoCare;

  final DateTime Function() _clock;
  final SafetyPolicy _safetyPolicy;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  @override
  Future<AutoCareConfig> loadConfig() async {
    final migrated = await _migrateV1SchedulesIfNeeded();
    await _ensureDefaultsIfMissing();

    final entries = await autoCareSettingsRepository.getAll();
    final byKey = <String, AutoCareSettingEntry>{
      for (final entry in entries) entry.key: entry,
    };

    final master = byKey[keyMasterEnabled];
    final switches = <AutoCareSwitchKind, bool>{};
    var latestRun = master?.lastRunAt;

    for (final kind in AutoCareSwitchKind.values) {
      final entry = byKey[kind.key];
      switches[kind] = entry?.isEnabled ?? kind.defaultEnabled;
      final runAt = entry?.lastRunAt;
      if (runAt != null && (latestRun == null || runAt.isAfter(latestRun))) {
        latestRun = runAt;
      }
    }

    return AutoCareConfig(
      isEnabled: master?.isEnabled ?? false,
      switches: Map<AutoCareSwitchKind, bool>.unmodifiable(switches),
      lastRunAt: latestRun,
      migratedFromV1: migrated,
    );
  }

  @override
  Future<AutoCareConfig> setMasterEnabled({required bool enabled}) async {
    final now = _clock().toUtc();
    final existing = await autoCareSettingsRepository.getByKey(keyMasterEnabled);
    await autoCareSettingsRepository.upsert(
      AutoCareSettingEntry(
        key: keyMasterEnabled,
        isEnabled: enabled,
        schedule: 'when_idle',
        configJson: existing?.configJson ?? '{}',
        lastRunAt: existing?.lastRunAt,
        updatedAt: now,
      ),
    );
    await _syncSystemd(enabled);
    return loadConfig();
  }

  @override
  Future<AutoCareConfig> setSwitchEnabled(
    AutoCareSwitchKind kind, {
    required bool enabled,
  }) async {
    final now = _clock().toUtc();
    final existing = await autoCareSettingsRepository.getByKey(kind.key);
    await autoCareSettingsRepository.upsert(
      AutoCareSettingEntry(
        key: kind.key,
        isEnabled: enabled,
        schedule: kind == AutoCareSwitchKind.scanForClutter
            ? 'weekly'
            : 'when_idle',
        configJson: existing?.configJson ?? '{}',
        lastRunAt: existing?.lastRunAt,
        updatedAt: now,
      ),
    );
    return loadConfig();
  }

  @override
  Future<AutoCareRunResult> runAutoCare({bool ignoreIdle = true}) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.automation,
      operation: SafetyOperationKind.automation,
    );
    final now = _clock().toUtc();
    final config = await loadConfig();
    if (!config.isEnabled) {
      return AutoCareRunResult(
        ranAt: now,
        summary: 'Auto Care is turned off.',
      );
    }

    final systemState = await powerIdleStateProvider.readSystemState();
    if (!ignoreIdle && !systemState.isIdle) {
      return AutoCareRunResult(
        ranAt: now,
        summary: 'Deferred Auto Care until the computer is idle.',
        deferredNotIdle: true,
      );
    }

    final ranTasks = <AutoCareSwitchKind>[];
    final skippedOnBattery = <AutoCareSwitchKind>[];
    final attentionItems = <String>[];
    var bytesMovedToRecovery = 0;
    var clutterBytesFound = 0;
    var updatesAvailableCount = 0;
    var securityUpdatesInstalled = 0;
    var inboxItemsReady = 0;

    // 1. Scan for clutter (weekly recommendations, heavy).
    if (config.isSwitchEnabled(AutoCareSwitchKind.scanForClutter)) {
      if (systemState.onBattery) {
        skippedOnBattery.add(AutoCareSwitchKind.scanForClutter);
      } else if (smartCleanupService != null) {
        ranTasks.add(AutoCareSwitchKind.scanForClutter);
        final scan = await smartCleanupService!.scan();
        final actionable = scan.items
            .where((item) => item.group != SmartCleanupGroup.protected)
            .toList(growable: false);
        clutterBytesFound = actionable.fold<int>(
          0,
          (sum, item) => sum + item.sizeBytes,
        );
        if (clutterBytesFound > 0) {
          attentionItems.add(
            '${ByteFormatter.format(clutterBytesFound)} of clutter ready to review',
          );
        }
        await _markLastRun(AutoCareSwitchKind.scanForClutter.key, now);
      }
    }

    // 2. Clean verified temporary files (approved low-risk categories only, heavy).
    if (config.isSwitchEnabled(AutoCareSwitchKind.cleanTempFiles)) {
      if (systemState.onBattery) {
        skippedOnBattery.add(AutoCareSwitchKind.cleanTempFiles);
      } else if (cleanupService != null && safeTrashService != null) {
        ranTasks.add(AutoCareSwitchKind.cleanTempFiles);
        bytesMovedToRecovery = await _cleanVerifiedTempFiles();
        await _markLastRun(AutoCareSwitchKind.cleanTempFiles.key, now);
      }
    }

    // 3. Prepare the File Inbox (light).
    if (config.isSwitchEnabled(AutoCareSwitchKind.prepareFileInbox) &&
        fileInboxService != null) {
      ranTasks.add(AutoCareSwitchKind.prepareFileInbox);
      final inbox = await fileInboxService!.scanInbox();
      inboxItemsReady = inbox.items.length;
      if (inboxItemsReady > 0) {
        attentionItems.add('$inboxItemsReady files waiting in File Inbox');
      }
      await _markLastRun(AutoCareSwitchKind.prepareFileInbox.key, now);
    }

    // 4. Install security updates (native mechanisms, heavy).
    var installedSecurityIds = <String>{};
    if (config.isSwitchEnabled(AutoCareSwitchKind.installSecurityUpdates)) {
      if (systemState.onBattery) {
        skippedOnBattery.add(AutoCareSwitchKind.installSecurityUpdates);
      } else if (updateService != null) {
        ranTasks.add(AutoCareSwitchKind.installSecurityUpdates);
        final snapshot = await updateService!.checkForUpdates();
        final securityUpdates = snapshot.updates
            .where(
              (u) => u.isSecurity && u.source == UpdateSource.system,
            )
            .toList(growable: false);
        if (securityUpdates.isNotEmpty) {
          final installResult = await updateService!.installUpdates(
            securityUpdates,
          );
          securityUpdatesInstalled = installResult.succeededIds.length;
          installedSecurityIds = installResult.succeededIds.toSet();
          if (installResult.rebootRequired) {
            attentionItems.add('Restart needed after security updates');
          } else if (installResult.failedIds.isNotEmpty) {
            attentionItems.add(
              '${installResult.failedIds.length} security updates need attention',
            );
          }
        }
        await _markLastRun(AutoCareSwitchKind.installSecurityUpdates.key, now);
      }
    }

    // 5. Check for updates (light).
    if (config.isSwitchEnabled(AutoCareSwitchKind.checkForUpdates) &&
        updateService != null) {
      ranTasks.add(AutoCareSwitchKind.checkForUpdates);
      final snapshot = await updateService!.checkForUpdates();
      final remaining = snapshot.updates
          .where(
            (u) =>
                u.source != UpdateSource.developer &&
                !installedSecurityIds.contains(u.id),
          )
          .toList(growable: false);
      updatesAvailableCount = remaining.length;
      if (updatesAvailableCount > 0) {
        attentionItems.add('$updatesAvailableCount updates available');
      }
      await _markLastRun(AutoCareSwitchKind.checkForUpdates.key, now);
    }

    await _markLastRun(keyMasterEnabled, now);

    // Send ONE combined notification only when something needs attention.
    var notificationSent = false;
    if (attentionItems.isNotEmpty && notificationService != null) {
      notificationSent = await notificationService!.notify(
        type: NotificationType.automaticRunSummary,
        title: 'Auto Care summary',
        body: attentionItems.join(' · '),
      );
    }

    final summary = _buildRunSummary(
      ranTasks: ranTasks,
      skippedOnBattery: skippedOnBattery,
      attentionItems: attentionItems,
      bytesMovedToRecovery: bytesMovedToRecovery,
      securityUpdatesInstalled: securityUpdatesInstalled,
    );

    if (actionLogRepository != null) {
      await actionLogRepository!.insert(
        ActionLogEntry(
          actionType: actionTypeRun,
          targetPath: 'auto_care',
          undoData: jsonEncode(<String, Object?>{
            'summary': summary,
            'ranTasks': ranTasks.map((t) => t.key).toList(growable: false),
            'skippedOnBattery':
                skippedOnBattery.map((t) => t.key).toList(growable: false),
            'attentionItems': attentionItems,
            'notificationSent': notificationSent,
            'bytesMovedToRecovery': bytesMovedToRecovery,
            'clutterBytesFound': clutterBytesFound,
            'updatesAvailableCount': updatesAvailableCount,
            'securityUpdatesInstalled': securityUpdatesInstalled,
            'inboxItemsReady': inboxItemsReady,
          }),
          createdAt: now,
        ),
      );
    }

    return AutoCareRunResult(
      ranAt: now,
      summary: summary,
      ranTasks: List<AutoCareSwitchKind>.unmodifiable(ranTasks),
      skippedOnBattery: List<AutoCareSwitchKind>.unmodifiable(skippedOnBattery),
      attentionItems: List<String>.unmodifiable(attentionItems),
      notificationSent: notificationSent,
      bytesMovedToRecovery: bytesMovedToRecovery,
      clutterBytesFound: clutterBytesFound,
      updatesAvailableCount: updatesAvailableCount,
      securityUpdatesInstalled: securityUpdatesInstalled,
      inboxItemsReady: inboxItemsReady,
    );
  }

  @override
  Future<List<AutoCareHistoryItem>> loadHistory({int limit = 5}) async {
    if (actionLogRepository == null) {
      return const <AutoCareHistoryItem>[];
    }
    final recent = await actionLogRepository!.getRecent(limit: 100);
    final items = <AutoCareHistoryItem>[];
    for (final entry in recent) {
      if (entry.actionType != actionTypeRun) {
        continue;
      }
      final data = _decodeJson(entry.undoData);
      final summary = (data['summary'] as String?) ?? 'Auto Care ran';
      final skippedRaw = data['skippedOnBattery'];
      final skipped = skippedRaw is List && skippedRaw.isNotEmpty;
      items.add(
        AutoCareHistoryItem(
          id: entry.id ?? 0,
          timestamp: entry.createdAt,
          summary: summary,
          skippedOnBattery: skipped,
        ),
      );
      if (items.length >= limit) {
        break;
      }
    }
    return List<AutoCareHistoryItem>.unmodifiable(items);
  }

  Future<int> _cleanVerifiedTempFiles() async {
    final scan = await cleanupService!.scanCategories();
    final filter = await ProtectedLocationFilter.load(
      protectedLocationsRepository,
      settingsService: settingsService,
    );
    final excludedRaw = await _readNeverTouchFolders();
    final excludedFilter = ProtectedLocationFilter(<String>[
      ...filter.paths,
      ...excludedRaw,
    ]);

    var movedBytes = 0;
    for (final category in scan.categories) {
      if (category.requiresAdmin ||
          !_approvedTempCategories.contains(category.id)) {
        continue;
      }
      for (final item in category.items) {
        if (_isUnsafeAutoDeletePath(item.path, excludedFilter)) {
          continue;
        }
        try {
          await safeTrashService!.moveToHolding(item.path);
          movedBytes += item.sizeBytes;
        } catch (_) {
          // Best-effort per item; continue safely.
        }
      }
    }
    return movedBytes;
  }

  Future<List<String>> _readNeverTouchFolders() async {
    final raw = await settingsService.getString(_neverTouchKey);
    if (raw == null || raw.trim().isEmpty) {
      return const <String>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().toList(growable: false);
      }
    } catch (_) {
      // Ignore malformed JSON.
    }
    return const <String>[];
  }

  bool _isUnsafeAutoDeletePath(
    String rawPath,
    ProtectedLocationFilter protectedFilter,
  ) {
    if (protectedFilter.isProtected(
      rawPath,
      operation: ProtectedOperation.automation,
    )) {
      return true;
    }
    final lower = rawPath.replaceAll('\\', '/').toLowerCase();
    for (final marker in _personalDirectoryMarkers) {
      if (lower.contains(marker)) {
        return true;
      }
    }
    if (lower.contains('/.git/')) {
      return true;
    }
    final dotIndex = lower.lastIndexOf('.');
    if (dotIndex != -1) {
      final ext = lower.substring(dotIndex);
      if (_sourceCodeExtensions.contains(ext)) {
        return true;
      }
    }
    return false;
  }

  Future<void> _ensureDefaultsIfMissing() async {
    final now = _clock().toUtc();
    final master = await autoCareSettingsRepository.getByKey(keyMasterEnabled);
    if (master == null) {
      await autoCareSettingsRepository.upsert(
        AutoCareSettingEntry(
          key: keyMasterEnabled,
          schedule: 'when_idle',
          updatedAt: now,
        ),
      );
    }
    for (final kind in AutoCareSwitchKind.values) {
      final existing = await autoCareSettingsRepository.getByKey(kind.key);
      if (existing == null) {
        await autoCareSettingsRepository.upsert(
          AutoCareSettingEntry(
            key: kind.key,
            isEnabled: kind.defaultEnabled,
            schedule: kind == AutoCareSwitchKind.scanForClutter
                ? 'weekly'
                : 'when_idle',
            updatedAt: now,
          ),
        );
      }
    }
  }

  Future<bool> _migrateV1SchedulesIfNeeded() async {
    final alreadyMigrated =
        (await settingsService.getBool(keyMigratedV1)) ?? false;
    if (alreadyMigrated) {
      return true;
    }

    final rawV1 = await settingsService.getString(_v1JobsKey);
    if (rawV1 == null || rawV1.trim().isEmpty) {
      await settingsService.setBool(keyMigratedV1, value: true);
      return false;
    }

    var anyV1Enabled = false;
    var cleanTempEnabled = AutoCareSwitchKind.cleanTempFiles.defaultEnabled;
    var checkUpdatesEnabled = AutoCareSwitchKind.checkForUpdates.defaultEnabled;
    var installUpdatesEnabled =
        AutoCareSwitchKind.installSecurityUpdates.defaultEnabled;

    try {
      final decoded = jsonDecode(rawV1);
      if (decoded is List) {
        for (final item in decoded) {
          if (item is! Map) {
            continue;
          }
          final task = item['task'] as String?;
          final enabled = item['isEnabled'] == true;
          if (enabled) {
            anyV1Enabled = true;
          }
          if (task == 'safe-junk-cleanup') {
            cleanTempEnabled = enabled;
          } else if (task == 'check-updates') {
            checkUpdatesEnabled = enabled;
          } else if (task == 'install-updates') {
            installUpdatesEnabled = enabled;
          }
        }
      }
    } catch (_) {
      // Malformed V1 payload: mark migrated and keep sensible defaults.
    }

    final now = _clock().toUtc();
    await autoCareSettingsRepository.upsert(
      AutoCareSettingEntry(
        key: keyMasterEnabled,
        isEnabled: anyV1Enabled,
        schedule: 'when_idle',
        updatedAt: now,
      ),
    );
    await autoCareSettingsRepository.upsert(
      AutoCareSettingEntry(
        key: AutoCareSwitchKind.scanForClutter.key,
        isEnabled: AutoCareSwitchKind.scanForClutter.defaultEnabled,
        updatedAt: now,
      ),
    );
    await autoCareSettingsRepository.upsert(
      AutoCareSettingEntry(
        key: AutoCareSwitchKind.checkForUpdates.key,
        isEnabled: checkUpdatesEnabled,
        schedule: 'when_idle',
        updatedAt: now,
      ),
    );
    await autoCareSettingsRepository.upsert(
      AutoCareSettingEntry(
        key: AutoCareSwitchKind.cleanTempFiles.key,
        isEnabled: cleanTempEnabled,
        schedule: 'when_idle',
        updatedAt: now,
      ),
    );
    await autoCareSettingsRepository.upsert(
      AutoCareSettingEntry(
        key: AutoCareSwitchKind.prepareFileInbox.key,
        isEnabled: AutoCareSwitchKind.prepareFileInbox.defaultEnabled,
        schedule: 'when_idle',
        updatedAt: now,
      ),
    );
    await autoCareSettingsRepository.upsert(
      AutoCareSettingEntry(
        key: AutoCareSwitchKind.installSecurityUpdates.key,
        isEnabled: installUpdatesEnabled,
        schedule: 'when_idle',
        updatedAt: now,
      ),
    );

    if (schedulerService != null) {
      try {
        await schedulerService!.syncJobs(
          AutomationTaskKind.values
              .map(
                (task) => AutomationJobConfig(
                  task: task,
                  isEnabled: false,
                  schedule: task.defaultSchedule,
                ),
              )
              .toList(growable: false),
        );
      } catch (_) {
        // Best-effort cleanup of legacy timers.
      }
    }

    await _syncSystemd(anyV1Enabled);
    await settingsService.setBool(keyMigratedV1, value: true);

    if (actionLogRepository != null) {
      await actionLogRepository!.insert(
        ActionLogEntry(
          actionType: actionTypeMigrateV1,
          targetPath: 'auto_care',
          undoData: jsonEncode(<String, Object?>{
            'enabledAfterMigration': anyV1Enabled,
          }),
          createdAt: now,
        ),
      );
    }

    return true;
  }

  Future<void> _markLastRun(String key, DateTime timestamp) async {
    final existing = await autoCareSettingsRepository.getByKey(key);
    if (existing == null) {
      return;
    }
    await autoCareSettingsRepository.upsert(
      existing.copyWith(lastRunAt: timestamp, updatedAt: timestamp),
    );
  }

  Future<void> _syncSystemd(bool enabled) async {
    if (onSyncSystemdAutoCare != null) {
      try {
        await onSyncSystemdAutoCare!(enabled);
      } catch (_) {
        // Ignore scheduler errors when systemctl is unavailable.
      }
    }
  }

  String _buildRunSummary({
    required List<AutoCareSwitchKind> ranTasks,
    required List<AutoCareSwitchKind> skippedOnBattery,
    required List<String> attentionItems,
    required int bytesMovedToRecovery,
    required int securityUpdatesInstalled,
  }) {
    final parts = <String>[];
    if (bytesMovedToRecovery > 0) {
      parts.add(
        'Moved ${ByteFormatter.format(bytesMovedToRecovery)} of temp files to Recovery',
      );
    }
    if (securityUpdatesInstalled > 0) {
      parts.add('Installed $securityUpdatesInstalled security updates');
    }
    if (attentionItems.isNotEmpty) {
      parts.addAll(attentionItems);
    }
    if (skippedOnBattery.isNotEmpty) {
      parts.add('Skipped heavy work on battery');
    }
    if (parts.isEmpty) {
      if (ranTasks.isEmpty) {
        return 'No Auto Care tasks were enabled.';
      }
      return 'Everything looks good — nothing needed attention.';
    }
    return parts.join(' · ');
  }

  Map<String, Object?> _decodeJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return const <String, Object?>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        return decoded;
      }
      if (decoded is Map) {
        return Map<String, Object?>.from(decoded);
      }
    } catch (_) {
      // Ignore malformed JSON.
    }
    return const <String, Object?>{};
  }
}

/// Syncs a single lightweight idle `storage-keeper-auto-care` systemd user
/// timer without exposing a schedule builder in the UI.
Future<void> syncSystemdAutoCareUnit({
  required bool enabled,
  String? systemdUserDirectory,
  String? executablePath,
}) async {
  final userDirPath = () {
    if (systemdUserDirectory != null && systemdUserDirectory.trim().isNotEmpty) {
      return systemdUserDirectory.trim();
    }
    final xdg = Platform.environment['XDG_CONFIG_HOME'];
    if (xdg != null && xdg.trim().isNotEmpty) {
      return '${xdg.trim()}/systemd/user';
    }
    final home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/.config/systemd/user';
  }();

  final dir = Directory(userDirPath);
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
  }

  const base = 'storage-keeper-auto-care';
  final serviceFile = File('$userDirPath/$base.service');
  final timerFile = File('$userDirPath/$base.timer');
  final exe = (executablePath != null && executablePath.trim().isNotEmpty)
      ? executablePath.trim()
      : Platform.resolvedExecutable;

  if (enabled) {
    serviceFile.writeAsStringSync(
      '[Unit]\n'
      'Description=Storage Keeper Auto Care\n\n'
      '[Service]\n'
      'Type=oneshot\n'
      'Nice=19\n'
      'IOSchedulingClass=idle\n'
      'ExecStart="$exe" --task=auto-care\n',
    );
    timerFile.writeAsStringSync(
      '[Unit]\n'
      'Description=Storage Keeper Auto Care Timer\n\n'
      '[Timer]\n'
      'OnBootSec=15min\n'
      'OnUnitActiveSec=1d\n'
      'RandomizedDelaySec=2h\n'
      'Persistent=true\n\n'
      '[Install]\n'
      'WantedBy=timers.target\n',
    );
  } else {
    try {
      await Process.run('systemctl', <String>[
        '--user',
        'disable',
        '--now',
        '$base.timer',
      ]);
    } catch (_) {}
    if (serviceFile.existsSync()) {
      serviceFile.deleteSync();
    }
    if (timerFile.existsSync()) {
      timerFile.deleteSync();
    }
  }

  try {
    await Process.run('systemctl', const <String>['--user', 'daemon-reload']);
    if (enabled) {
      await Process.run('systemctl', <String>[
        '--user',
        'enable',
        '--now',
        '$base.timer',
      ]);
    }
  } catch (_) {
    // Ignore when systemctl --user is unavailable in headless/CI environments.
  }
}
