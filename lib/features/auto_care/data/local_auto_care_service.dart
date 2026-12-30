import 'dart:convert';
import 'dart:io';

import '../../../core/auth/admin_session_models.dart';
import '../../../core/auth/admin_session_service.dart';
import '../../../core/database/models/action_log_entry.dart';
import '../../../core/database/models/auto_care_setting_entry.dart';
import '../../../core/database/repositories/action_log_repository.dart';
import '../../../core/database/repositories/auto_care_settings_repository.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/safety/safety.dart';
import '../../../core/services/learned_filing_preferences_models.dart';
import '../../../core/services/learned_filing_preferences_service.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/safe_file_mover.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../automation/data/systemd_scheduler_service.dart';
import '../../automation/domain/automation_models.dart';
import '../../automation/domain/automation_scheduler_service.dart';
import '../../automation/domain/sorting_rule_models.dart';
import '../../automation/domain/sorting_rule_service.dart';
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

/// Unified pure-Dart implementation of [AutoCareService] (`AUT-01` to `AUT-10`,
/// `CON-04`) combining V1 schedule migration, battery/idle/load awareness,
/// maintenance windows, temporary pause, failure backoff, per-run limits,
/// rule/preference-based approval queueing, and safe recovery-only temp cleaning.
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
    this.adminSessionService,
    this.sortingRuleService,
    this.learnedFilingPreferencesService,
    this.safeFileMover,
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

  /// `auto_care_settings` key for [AutoCarePreferences].
  static const String keyPreferences = 'auto_care_preferences';

  /// `auto_care_settings` key for per-task [AutoCareFailureState] map.
  static const String keyFailureStates = 'auto_care_failure_states';

  /// `auto_care_settings` key for queued [AutoCarePendingApproval] items.
  static const String keyPendingApprovals = 'auto_care_pending_approvals';

  /// Action log type for an Auto Care run.
  static const String actionTypeRun = 'auto_care_run';

  /// Action log type for migrating V1 schedules into Auto Care.
  static const String actionTypeMigrateV1 = 'auto_care_migrate_v1';

  static const String _v1JobsKey = 'automation_jobs_v1';
  static const String _neverTouchKey = 'media_excluded_folders';
  static const int _maxQueuedApprovals = 50;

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

  /// Provider for battery, idle, and system load state.
  final PowerIdleStateProvider powerIdleStateProvider;

  /// Unified scheduler used for Auto Care and retiring legacy timers.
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

  /// Optional administrator session service (`AUT-10`).
  final AdminSessionService? adminSessionService;

  /// Optional user sorting rules service (`AUT-05`).
  final SortingRuleService? sortingRuleService;

  /// Optional learned filing preferences service (`AUT-05`).
  final LearnedFilingPreferencesService? learnedFilingPreferencesService;

  /// Optional safe file mover for executing approved personal-file moves.
  final SafeFileMover? safeFileMover;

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

    final preferences = _decodePreferences(byKey[keyPreferences]?.configJson);
    final failureStates = _decodeFailureStates(
      byKey[keyFailureStates]?.configJson,
    );
    final pendingApprovals = _decodePendingApprovals(
      byKey[keyPendingApprovals]?.configJson,
    );

    return AutoCareConfig(
      isEnabled: master?.isEnabled ?? false,
      switches: Map<AutoCareSwitchKind, bool>.unmodifiable(switches),
      preferences: preferences,
      failureStates:
          Map<AutoCareSwitchKind, AutoCareFailureState>.unmodifiable(
        failureStates,
      ),
      pendingApprovals:
          List<AutoCarePendingApproval>.unmodifiable(pendingApprovals),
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
    final config = await loadConfig();
    await _syncSystemd(enabled, preferences: config.preferences);
    return config;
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
  Future<AutoCareConfig> updatePreferences(
    AutoCarePreferences preferences,
  ) async {
    await _savePreferences(preferences);
    final config = await loadConfig();
    await _syncSystemd(config.isEnabled, preferences: config.preferences);
    return config;
  }

  @override
  Future<AutoCareConfig> pauseAutoCare(Duration duration) async {
    final config = await loadConfig();
    final now = _clock().toUtc();
    final nextPrefs = config.preferences.copyWith(
      pausedUntil: now.add(duration),
    );
    await _savePreferences(nextPrefs);
    return loadConfig();
  }

  @override
  Future<AutoCareConfig> resumeAutoCare() async {
    final config = await loadConfig();
    final nextPrefs = config.preferences.copyWith(clearPausedUntil: true);
    await _savePreferences(nextPrefs);
    return loadConfig();
  }

  @override
  Future<AutoCareConfig> approvePendingChange(String id) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.automation,
      operation: SafetyOperationKind.automation,
    );
    final config = await loadConfig();
    final target = config.pendingApprovals
        .where((p) => p.id == id)
        .firstOrNull;
    if (target == null) {
      return config;
    }

    if (target.isTrashSuggestion && safeTrashService != null) {
      await safeTrashService!.moveToHolding(target.sourcePath);
    } else if (!target.isTrashSuggestion && safeFileMover != null) {
      await safeFileMover!.moveFile(
        sourcePath: target.sourcePath,
        destinationDir: target.suggestedDestination,
        actionType: 'auto_care_approved_move',
      );
    }

    final remaining = config.pendingApprovals
        .where((p) => p.id != id)
        .toList(growable: false);
    await _savePendingApprovals(remaining);
    return loadConfig();
  }

  @override
  Future<AutoCareConfig> dismissPendingChange(String id) async {
    final config = await loadConfig();
    final remaining = config.pendingApprovals
        .where((p) => p.id != id)
        .toList(growable: false);
    await _savePendingApprovals(remaining);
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

    final prefs = config.preferences;
    if (prefs.isPausedAt(now)) {
      return AutoCareRunResult(
        ranAt: now,
        summary: 'Auto Care is temporarily paused.',
        deferredPaused: true,
      );
    }

    if (!ignoreIdle && !prefs.isWithinMaintenanceWindow(now.toLocal())) {
      return AutoCareRunResult(
        ranAt: now,
        summary:
            'Deferred Auto Care until maintenance window (${prefs.maintenanceWindowStartHour.toString().padLeft(2, '0')}:00–${prefs.maintenanceWindowEndHour.toString().padLeft(2, '0')}:00).',
        deferredMaintenanceWindow: true,
      );
    }

    if (!ignoreIdle &&
        config.lastRunAt != null &&
        prefs.minIntervalMinutes > 0 &&
        now.difference(config.lastRunAt!).inMinutes <
            prefs.minIntervalMinutes) {
      return AutoCareRunResult(
        ranAt: now,
        summary: 'Deferred Auto Care until the minimum run interval elapses.',
        deferredMinInterval: true,
      );
    }

    final systemState = await powerIdleStateProvider.readSystemState();
    if (!ignoreIdle && prefs.requireIdle && !systemState.isIdle) {
      return AutoCareRunResult(
        ranAt: now,
        summary: 'Deferred Auto Care until the computer is idle.',
        deferredNotIdle: true,
      );
    }

    final skipHeavyOnBattery = systemState.onBattery && !prefs.allowOnBattery;
    final skipHeavyHighLoad = systemState.loadRatio > prefs.maxLoadRatio;

    final ranTasks = <AutoCareSwitchKind>[];
    final skippedOnBattery = <AutoCareSwitchKind>[];
    final skippedHighLoad = <AutoCareSwitchKind>[];
    final skippedInBackoff = <AutoCareSwitchKind>[];
    final failedTasks = <AutoCareSwitchKind>[];
    final attentionItems = <String>[];
    final failureStates = Map<AutoCareSwitchKind, AutoCareFailureState>.from(
      config.failureStates,
    );
    var pendingApprovals = List<AutoCarePendingApproval>.from(
      config.pendingApprovals,
    );

    var bytesMovedToRecovery = 0;
    var clutterBytesFound = 0;
    var updatesAvailableCount = 0;
    var securityUpdatesInstalled = 0;
    var inboxItemsReady = 0;
    var queuedApprovalsCount = 0;
    var skippedExpiredAdminAuth = false;

    Future<void> runGuarded(
      AutoCareSwitchKind kind,
      Future<void> Function() body,
    ) async {
      if (!config.isSwitchEnabled(kind)) {
        return;
      }
      if (!ignoreIdle && (failureStates[kind]?.isInBackoffAt(now) ?? false)) {
        skippedInBackoff.add(kind);
        return;
      }
      if (kind.isHeavy && skipHeavyOnBattery) {
        skippedOnBattery.add(kind);
        return;
      }
      if (kind.isHeavy && skipHeavyHighLoad) {
        skippedHighLoad.add(kind);
        return;
      }
      try {
        await body();
        ranTasks.add(kind);
        failureStates.remove(kind);
        await _markLastRun(kind.key, now);
      } catch (error) {
        failedTasks.add(kind);
        final prev = failureStates[kind]?.consecutiveFailures ?? 0;
        final nextCount = prev + 1;
        final backoffMinutes = (15 * (1 << (nextCount - 1).clamp(0, 6)))
            .clamp(15, 24 * 60);
        failureStates[kind] = AutoCareFailureState(
          consecutiveFailures: nextCount,
          lastFailureAt: now,
          backoffUntil: now.add(Duration(minutes: backoffMinutes)),
          lastError: error.toString(),
        );
        attentionItems.add('${kind.title} failed and will back off');
      }
    }

    // 1. Scan for clutter (weekly recommendations, heavy).
    await runGuarded(AutoCareSwitchKind.scanForClutter, () async {
      if (smartCleanupService == null) {
        return;
      }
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
    });

    // 2. Clean verified temporary files (approved low-risk categories only, heavy).
    await runGuarded(AutoCareSwitchKind.cleanTempFiles, () async {
      if (cleanupService == null || safeTrashService == null) {
        return;
      }
      bytesMovedToRecovery = await _cleanVerifiedTempFiles(prefs);
    });

    // 3. Prepare the File Inbox & queue personal-file suggestions (light).
    if (fileInboxService != null) {
      await runGuarded(AutoCareSwitchKind.prepareFileInbox, () async {
        final inbox = await fileInboxService!.scanInbox();
        inboxItemsReady = inbox.items.length;
        if (inboxItemsReady > 0) {
          attentionItems.add('$inboxItemsReady files waiting in File Inbox');
        }
        final newApprovals = await _collectPersonalFileProposals(
          inbox.items,
          existing: pendingApprovals,
          now: now,
        );
        if (newApprovals.isNotEmpty) {
          pendingApprovals = <AutoCarePendingApproval>[
            ...pendingApprovals,
            ...newApprovals,
          ];
          if (pendingApprovals.length > _maxQueuedApprovals) {
            pendingApprovals = pendingApprovals.sublist(
              pendingApprovals.length - _maxQueuedApprovals,
            );
          }
          queuedApprovalsCount = newApprovals.length;
          attentionItems.add(
            '$queuedApprovalsCount personal-file suggestions ready for approval',
          );
        }
      });
    }

    // 4. Install security updates (never bypasses or uses expired admin auth).
    final installedSecurityIds = <String>{};
    if (updateService != null) {
      await runGuarded(AutoCareSwitchKind.installSecurityUpdates, () async {
        final snapshot = await updateService!.checkForUpdates();
        final securityUpdates = snapshot.updates
            .where(
              (u) => u.isSecurity && u.source == UpdateSource.system,
            )
            .toList(growable: false);
        if (securityUpdates.isEmpty) {
          return;
        }
        if (!_canUseAdminSession(isBackgroundRun: !ignoreIdle, now: now)) {
          skippedExpiredAdminAuth = true;
          attentionItems.add(
            '${securityUpdates.length} security update(s) require your administrator approval',
          );
          return;
        }
        final installResult = await updateService!.installUpdates(
          securityUpdates,
        );
        securityUpdatesInstalled = installResult.succeededIds.length;
        installedSecurityIds.addAll(installResult.succeededIds);
        if (installResult.rebootRequired) {
          attentionItems.add('Restart needed after security updates');
        } else if (installResult.failedIds.isNotEmpty) {
          attentionItems.add(
            '${installResult.failedIds.length} security updates need attention',
          );
        }
      });
    }

    // 5. Check for updates (light).
    if (updateService != null) {
      await runGuarded(AutoCareSwitchKind.checkForUpdates, () async {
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
      });
    }

    await _saveFailureStates(failureStates);
    await _savePendingApprovals(pendingApprovals);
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
      skippedHighLoad: skippedHighLoad,
      skippedInBackoff: skippedInBackoff,
      failedTasks: failedTasks,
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
            'skippedHighLoad':
                skippedHighLoad.map((t) => t.key).toList(growable: false),
            'skippedInBackoff':
                skippedInBackoff.map((t) => t.key).toList(growable: false),
            'failedTasks':
                failedTasks.map((t) => t.key).toList(growable: false),
            'attentionItems': attentionItems,
            'notificationSent': notificationSent,
            'bytesMovedToRecovery': bytesMovedToRecovery,
            'clutterBytesFound': clutterBytesFound,
            'updatesAvailableCount': updatesAvailableCount,
            'securityUpdatesInstalled': securityUpdatesInstalled,
            'inboxItemsReady': inboxItemsReady,
            'queuedApprovalsCount': queuedApprovalsCount,
            'skippedExpiredAdminAuth': skippedExpiredAdminAuth,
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
      skippedHighLoad: List<AutoCareSwitchKind>.unmodifiable(skippedHighLoad),
      skippedInBackoff: List<AutoCareSwitchKind>.unmodifiable(skippedInBackoff),
      failedTasks: List<AutoCareSwitchKind>.unmodifiable(failedTasks),
      attentionItems: List<String>.unmodifiable(attentionItems),
      notificationSent: notificationSent,
      skippedExpiredAdminAuth: skippedExpiredAdminAuth,
      bytesMovedToRecovery: bytesMovedToRecovery,
      clutterBytesFound: clutterBytesFound,
      updatesAvailableCount: updatesAvailableCount,
      securityUpdatesInstalled: securityUpdatesInstalled,
      inboxItemsReady: inboxItemsReady,
      queuedApprovalsCount: queuedApprovalsCount,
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

  bool _canUseAdminSession({
    required bool isBackgroundRun,
    required DateTime now,
  }) {
    if (isBackgroundRun) {
      return false;
    }
    final session = adminSessionService;
    if (session == null) {
      return true;
    }
    final status = session.currentStatus;
    if (status.state != AdminSessionState.active) {
      return false;
    }
    final expiresAt = status.expiresAt;
    if (expiresAt != null && !expiresAt.isAfter(now)) {
      return false;
    }
    return true;
  }

  Future<List<AutoCarePendingApproval>> _collectPersonalFileProposals(
    List<dynamic> inboxItems, {
    required List<AutoCarePendingApproval> existing,
    required DateTime now,
  }) async {
    if (inboxItems.isEmpty ||
        (sortingRuleService == null &&
            learnedFilingPreferencesService == null)) {
      return const <AutoCarePendingApproval>[];
    }
    final existingSources = existing.map((e) => e.sourcePath).toSet();
    final rules = sortingRuleService != null
        ? await sortingRuleService!.loadRules(onlyEnabled: true)
        : const <SortingRule>[];
    final proposals = <AutoCarePendingApproval>[];

    for (final item in inboxItems) {
      final path = (item as dynamic).path as String?;
      final name = (item as dynamic).name as String?;
      final modifiedAt = (item as dynamic).modifiedAt as DateTime?;
      if (path == null ||
          name == null ||
          modifiedAt == null ||
          existingSources.contains(path)) {
        continue;
      }

      if (sortingRuleService != null && rules.isNotEmpty) {
        final matched = await sortingRuleService!.matchFile(
          fileName: name,
          modifiedAt: modifiedAt,
          rules: rules,
        );
        if (matched != null) {
          final isTrash = matched.actionType == RuleActionType.stageToTrash;
          proposals.add(
            AutoCarePendingApproval(
              id: 'rule:${matched.id ?? 0}:${path.hashCode}',
              sourcePath: path,
              suggestedDestination:
                  isTrash ? 'Recovery' : (matched.destination ?? ''),
              reason: 'Matches rule "${matched.name}"',
              createdAt: now,
              ruleId: matched.id,
              isTrashSuggestion: isTrash,
            ),
          );
          existingSources.add(path);
          continue;
        }
      }

      if (learnedFilingPreferencesService != null) {
        final suggestion =
            await learnedFilingPreferencesService!.suggestDestination(
          FilingItemMetadata(
            filePath: path,
            fileName: name,
            fileType: 'other',
          ),
        );
        if (suggestion != null && suggestion.destinationPath.trim().isNotEmpty) {
          proposals.add(
            AutoCarePendingApproval(
              id: 'learned:${path.hashCode}',
              sourcePath: path,
              suggestedDestination: suggestion.destinationPath,
              reason: 'Based on your previous filing choices',
              createdAt: now,
            ),
          );
          existingSources.add(path);
        }
      }
    }

    return proposals;
  }

  Future<int> _cleanVerifiedTempFiles(AutoCarePreferences prefs) async {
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

    var movedItems = 0;
    var movedBytes = 0;
    for (final category in scan.categories) {
      if (category.requiresAdmin ||
          !_approvedTempCategories.contains(category.id)) {
        continue;
      }
      for (final item in category.items) {
        if (movedItems >= prefs.maxCleanupItemsPerRun ||
            movedBytes + item.sizeBytes > prefs.maxCleanupBytesPerRun) {
          break;
        }
        if (_isUnsafeAutoDeletePath(item.path, excludedFilter)) {
          continue;
        }
        try {
          await safeTrashService!.moveToHolding(item.path);
          movedItems++;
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
    if (FileSystemEntity.isLinkSync(rawPath)) {
      return true;
    }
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
          // Never carry over automatic Recovery purge (`AUT-10` / safety).
          if (task == 'purge-expired-trash') {
            continue;
          }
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

  Future<void> _savePreferences(AutoCarePreferences prefs) async {
    final now = _clock().toUtc();
    await autoCareSettingsRepository.upsert(
      AutoCareSettingEntry(
        key: keyPreferences,
        isEnabled: true,
        schedule: 'when_idle',
        configJson: jsonEncode(prefs.toJson()),
        updatedAt: now,
      ),
    );
  }

  Future<void> _saveFailureStates(
    Map<AutoCareSwitchKind, AutoCareFailureState> states,
  ) async {
    final now = _clock().toUtc();
    final encoded = <String, Object?>{
      for (final entry in states.entries) entry.key.key: entry.value.toJson(),
    };
    await autoCareSettingsRepository.upsert(
      AutoCareSettingEntry(
        key: keyFailureStates,
        isEnabled: true,
        schedule: 'when_idle',
        configJson: jsonEncode(encoded),
        updatedAt: now,
      ),
    );
  }

  Future<void> _savePendingApprovals(
    List<AutoCarePendingApproval> approvals,
  ) async {
    final now = _clock().toUtc();
    await autoCareSettingsRepository.upsert(
      AutoCareSettingEntry(
        key: keyPendingApprovals,
        isEnabled: true,
        schedule: 'when_idle',
        configJson: jsonEncode(
          approvals.map((a) => a.toJson()).toList(growable: false),
        ),
        updatedAt: now,
      ),
    );
  }

  AutoCarePreferences _decodePreferences(String? raw) {
    final map = _decodeJson(raw);
    if (map.isEmpty) {
      return const AutoCarePreferences();
    }
    return AutoCarePreferences.fromJson(map);
  }

  Map<AutoCareSwitchKind, AutoCareFailureState> _decodeFailureStates(
    String? raw,
  ) {
    final map = _decodeJson(raw);
    if (map.isEmpty) {
      return const <AutoCareSwitchKind, AutoCareFailureState>{};
    }
    final result = <AutoCareSwitchKind, AutoCareFailureState>{};
    for (final kind in AutoCareSwitchKind.values) {
      final rawState = map[kind.key];
      if (rawState is Map) {
        result[kind] = AutoCareFailureState.fromJson(
          Map<String, Object?>.from(rawState),
        );
      }
    }
    return result;
  }

  List<AutoCarePendingApproval> _decodePendingApprovals(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return const <AutoCarePendingApproval>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<Object?, Object?>>()
            .map(
              (m) => AutoCarePendingApproval.fromJson(
                Map<String, Object?>.from(m),
              ),
            )
            .where((a) => a.id.isNotEmpty && a.sourcePath.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {
      // Ignore malformed JSON.
    }
    return const <AutoCarePendingApproval>[];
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

  Future<void> _syncSystemd(
    bool enabled, {
    AutoCarePreferences? preferences,
  }) async {
    if (onSyncSystemdAutoCare != null) {
      try {
        await onSyncSystemdAutoCare!(enabled);
      } catch (_) {
        // Ignore scheduler errors when systemctl is unavailable.
      }
      return;
    }
    if (schedulerService != null) {
      try {
        await schedulerService!.syncAutoCare(
          enabled: enabled,
          preferences: preferences,
        );
      } catch (_) {
        // Ignore scheduler errors when systemctl is unavailable.
      }
    }
  }

  String _buildRunSummary({
    required List<AutoCareSwitchKind> ranTasks,
    required List<AutoCareSwitchKind> skippedOnBattery,
    required List<AutoCareSwitchKind> skippedHighLoad,
    required List<AutoCareSwitchKind> skippedInBackoff,
    required List<AutoCareSwitchKind> failedTasks,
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
    if (skippedHighLoad.isNotEmpty) {
      parts.add('Skipped heavy work under high system load');
    }
    if (skippedInBackoff.isNotEmpty) {
      parts.add('Backed off previously failed task(s)');
    }
    if (failedTasks.isNotEmpty && attentionItems.isEmpty) {
      parts.add('${failedTasks.length} task(s) failed');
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
      if (decoded is Map<Object?, Object?>) {
        return Map<String, Object?>.from(decoded);
      }
    } catch (_) {
      // Ignore malformed JSON.
    }
    return const <String, Object?>{};
  }
}

/// Syncs the single unified `storage-keeper-auto-care` systemd user timer via
/// [SystemdSchedulerService] (`AUT-01`, `CON-04`).
Future<void> syncSystemdAutoCareUnit({
  required bool enabled,
  String? systemdUserDirectory,
  String? executablePath,
  AutoCarePreferences? preferences,
}) async {
  final scheduler = SystemdSchedulerService(
    systemdUserDirectory: systemdUserDirectory,
    executablePath: executablePath,
  );
  try {
    await scheduler.syncAutoCare(enabled: enabled, preferences: preferences);
  } catch (_) {
    // Ignore when systemctl --user is unavailable in headless/CI environments.
  }
}
