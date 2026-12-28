import 'dart:convert';
import 'dart:io';

import '../../../core/database/models/action_log_entry.dart';
import '../../../core/database/repositories/action_log_repository.dart';
import '../../../core/safety/safety.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../cleanup/domain/cleanup_models.dart';
import '../../cleanup/domain/cleanup_service.dart';
import '../../developer/domain/dependency_manager_service.dart';
import '../../developer/domain/developer_cache_service.dart';
import '../../developer/domain/developer_models.dart';
import '../../developer/domain/developer_repo_service.dart';
import '../../developer/domain/git_maintenance_service.dart';
import '../../updates/domain/update_models.dart';
import '../../updates/domain/update_service.dart';
import '../domain/automation_models.dart';
import '../domain/automation_scheduler_service.dart';
import '../domain/automation_service.dart';

/// Callback for picking a never-touch folder in the UI.
typedef AutomationFolderPicker = Future<String?> Function();

/// Pure-Dart implementation of [AutomationService] coordinating safe cleanup,
/// expired Safe Trash purging, update checks/installs, never-touch folders,
/// and systemd user scheduling.
class LocalAutomationService implements AutomationService {
  /// Creates a [LocalAutomationService].
  LocalAutomationService({
    required this.settingsService,
    required this.cleanupService,
    required this.safeTrashService,
    required this.updateService,
    required this.schedulerService,
    this.actionLogRepository,
    this.notificationService,
    this.developerRepoService,
    this.gitMaintenanceService,
    this.dependencyManagerService,
    this.developerCacheService,
    AutomationFolderPicker? folderPicker,
    DateTime Function()? clock,
    SafetyPolicy? safetyPolicy,
  })  : _folderPicker = folderPicker ?? _defaultFolderPicker,
        _clock = clock ?? _defaultUtcClock,
        _safetyPolicy = safetyPolicy ??
            DefaultSafetyPolicy(settingsService: settingsService);

  static const String _keyJobs = 'automation_jobs_v1';
  static const String _keyNeverTouchFolders = 'media_excluded_folders';

  /// Settings key storing count of repositories with unpushed commits.
  static const String keyDevUnpushedReposCount =
      'dev_weekly_unpushed_repos_count';

  /// Settings key storing count of projects with security advisories.
  static const String keyDevAdvisoryProjectsCount =
      'dev_weekly_advisory_projects_count';

  /// Settings key storing total outdated dependency count across projects.
  static const String keyDevOutdatedDepsCount =
      'dev_weekly_outdated_deps_count';

  /// Settings key storing estimated stale build output bytes for review.
  static const String keyDevStaleBuildBytes = 'dev_weekly_stale_build_bytes';

  /// Settings persistence.
  final SettingsService settingsService;

  /// Safe junk cleanup service.
  final CleanupService cleanupService;

  /// Recoverable holding area service.
  final SafeTrashService safeTrashService;

  /// Update check & install service.
  final UpdateService updateService;

  /// Optional desktop notification service for automatic-run summaries.
  final DesktopNotificationService? notificationService;

  /// User-level OS job scheduler.
  final AutomationSchedulerService schedulerService;

  /// Optional action log repository for recording automated runs.
  final ActionLogRepository? actionLogRepository;

  /// Optional developer repository discovery service.
  final DeveloperRepoService? developerRepoService;

  /// Optional Git maintenance service (fetch-only in automation).
  final GitMaintenanceService? gitMaintenanceService;

  /// Optional dependency inspection service (read-only in automation).
  final DependencyManagerService? dependencyManagerService;

  /// Optional developer cache & build scanner (read-only suggestion in automation).
  final DeveloperCacheService? developerCacheService;

  final AutomationFolderPicker _folderPicker;
  final DateTime Function() _clock;
  final SafetyPolicy _safetyPolicy;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  static Future<String?> _defaultFolderPicker() async {
    try {
      final result = await Process.run('zenity', <String>[
        '--file-selection',
        '--directory',
        '--title=Select Never-Touch Folder',
      ]);
      if (result.exitCode != 0) {
        return null;
      }
      final selected = result.stdout.toString().trim();
      return selected.isEmpty ? null : selected;
    } catch (_) {
      return null;
    }
  }

  /// Normalizes a filesystem path by trimming whitespace and trailing slashes.
  static String normalizePath(String rawPath) {
    var path = rawPath.trim();
    while (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return path;
  }

  /// Returns `true` if [candidatePath] is equal to or inside any folder in
  /// [neverTouchFolders].
  static bool isPathProtected(
    String candidatePath,
    List<String> neverTouchFolders,
  ) {
    final normalized = normalizePath(candidatePath);
    if (normalized.isEmpty) {
      return false;
    }
    for (final raw in neverTouchFolders) {
      final protected = normalizePath(raw);
      if (protected.isEmpty) {
        continue;
      }
      if (normalized == protected || normalized.startsWith('$protected/')) {
        return true;
      }
    }
    return false;
  }

  @override
  Future<AutomationConfig> loadConfig() async {
    final jobs = await _readJobs();
    final neverTouch = await _readNeverTouchFolders();
    final available = await schedulerService.isAvailable();
    return AutomationConfig(
      jobs: jobs,
      neverTouchFolders: neverTouch,
      schedulerAvailable: available,
    );
  }

  @override
  Future<AutomationConfig> saveJobConfig(AutomationJobConfig jobConfig) async {
    final jobs = await _readJobs();
    final updated = jobs
        .map((j) => j.task == jobConfig.task ? jobConfig : j)
        .toList(growable: false);
    await _writeJobs(updated);
    await schedulerService.syncJobs(updated);
    return loadConfig();
  }

  @override
  Future<String?> pickNeverTouchFolder() => _folderPicker();

  @override
  Future<AutomationConfig> addNeverTouchFolder(String folderPath) async {
    final normalized = normalizePath(folderPath);
    if (normalized.isEmpty) {
      return loadConfig();
    }
    final current = await _readNeverTouchFolders();
    if (!current.contains(normalized)) {
      await settingsService.setString(
        _keyNeverTouchFolders,
        jsonEncode(<String>[...current, normalized]),
      );
    }
    return loadConfig();
  }

  @override
  Future<AutomationConfig> removeNeverTouchFolder(String folderPath) async {
    final normalized = normalizePath(folderPath);
    final current = await _readNeverTouchFolders();
    final next = current.where((p) => p != normalized).toList(growable: false);
    await settingsService.setString(_keyNeverTouchFolders, jsonEncode(next));
    return loadConfig();
  }

  @override
  Future<AutomationTaskRunResult> runTask(
    AutomationTaskKind task, {
    bool dryRun = false,
  }) async {
    final now = _clock().toUtc();
    if (!dryRun && _isMutatingTask(task)) {
      try {
        await _safetyPolicy.ensureWritable(
          entryPoint: SafetyEntryPoint.automation,
          operation: SafetyOperationKind.automation,
        );
      } on SafetyPolicyException catch (error) {
        return AutomationTaskRunResult(
          task: task,
          dryRun: dryRun,
          success: false,
          summary: error.message,
          errorMessage: error.message,
          ranAt: now,
        );
      }
    }
    final AutomationTaskRunResult result;

    switch (task) {
      case AutomationTaskKind.safeJunkCleanup:
        result = await _runSafeJunkCleanup(now: now, dryRun: dryRun);
      case AutomationTaskKind.purgeExpiredTrash:
        result = await _runPurgeExpiredTrash(now: now, dryRun: dryRun);
      case AutomationTaskKind.updateChecks:
        result = await _runUpdateChecks(now: now, dryRun: dryRun);
      case AutomationTaskKind.installUpdates:
        result = await _runInstallUpdates(now: now, dryRun: dryRun);
      case AutomationTaskKind.devFetchRepos:
        result = await _runDevFetchRepos(now: now, dryRun: dryRun);
      case AutomationTaskKind.devCheckDependencies:
        result = await _runDevCheckDependencies(now: now, dryRun: dryRun);
      case AutomationTaskKind.devStaleBuildSuggestion:
        result = await _runDevStaleBuildSuggestion(now: now, dryRun: dryRun);
    }

    if (!dryRun) {
      await _recordLastRun(result);
      await _logAutomationAction(result);
      await notificationService?.notifyAutomaticRunSummary(
        taskTitle: task.title,
        summary: result.summary,
      );
      if (task == AutomationTaskKind.updateChecks && result.itemsAffected > 0) {
        await notificationService?.notifyUpdatesReady(
          updateCount: result.itemsAffected,
        );
      }
    }

    return result;
  }

  static bool _isMutatingTask(AutomationTaskKind task) {
    return switch (task) {
      AutomationTaskKind.safeJunkCleanup ||
      AutomationTaskKind.purgeExpiredTrash ||
      AutomationTaskKind.installUpdates ||
      AutomationTaskKind.devFetchRepos =>
        true,
      AutomationTaskKind.updateChecks ||
      AutomationTaskKind.devCheckDependencies ||
      AutomationTaskKind.devStaleBuildSuggestion =>
        false,
    };
  }

  @override
  Future<AutomationDryRunPreview> previewDryRun() async {
    final config = await loadConfig();
    final enabledTasks = config.jobs
        .where((j) => j.isEnabled)
        .map((j) => j.task)
        .toList(growable: false);

    // If no jobs are toggled on yet, still preview the core safe tasks so
    // the user can see what automation would do before enabling them.
    final tasksToPreview = enabledTasks.isNotEmpty
        ? enabledTasks
        : const <AutomationTaskKind>[
            AutomationTaskKind.safeJunkCleanup,
            AutomationTaskKind.purgeExpiredTrash,
            AutomationTaskKind.updateChecks,
          ];

    final results = <AutomationTaskRunResult>[];
    var totalBytes = 0;
    var totalQueued = 0;

    for (final task in tasksToPreview) {
      final res = await runTask(task, dryRun: true);
      results.add(res);
      totalBytes += res.bytesReclaimed;
      totalQueued += res.queuedForReviewCount;
    }

    return AutomationDryRunPreview(
      generatedAt: _clock().toUtc(),
      taskResults: results,
      totalEstimatedBytesReclaimed: totalBytes,
      totalPersonalItemsQueuedForReview: totalQueued,
    );
  }

  @override
  Future<AutomationTaskRunResult> runOneClickLowDiskCleanup() {
    return runTask(AutomationTaskKind.safeJunkCleanup);
  }

  Future<AutomationTaskRunResult> _runSafeJunkCleanup({
    required DateTime now,
    required bool dryRun,
  }) async {
    try {
      final neverTouch = await _readNeverTouchFolders();
      final scanResult = await cleanupService.scanCategories();

      // Strict rule: never touch admin categories, never touch protected
      // folders, and never touch personal media or documents.
      final safeCategories = <CleanupCategory>[];
      for (final category in scanResult.categories) {
        if (category.requiresAdmin) {
          continue;
        }
        final allowedItems = category.items
            .where((item) => !isPathProtected(item.path, neverTouch))
            .toList(growable: false);
        if (allowedItems.isEmpty) {
          continue;
        }
        final totalBytes = allowedItems.fold<int>(
          0,
          (sum, item) => sum + item.sizeBytes,
        );
        safeCategories.add(
          CleanupCategory(
            id: category.id,
            title: category.title,
            explanation: category.explanation,
            requiresAdmin: false,
            items: allowedItems,
            totalBytes: totalBytes,
            adminNotice: category.adminNotice,
            accessRestricted: category.accessRestricted,
          ),
        );
      }

      if (safeCategories.isEmpty) {
        return AutomationTaskRunResult(
          task: AutomationTaskKind.safeJunkCleanup,
          dryRun: dryRun,
          success: true,
          summary: dryRun
              ? 'Dry run: no safe junk items found to clean. Personal files are never touched.'
              : 'No safe junk items found to clean.',
          ranAt: now,
        );
      }

      final execResult = await cleanupService.cleanSelected(
        categories: safeCategories,
        dryRun: dryRun,
      );

      final formattedBytes = ByteFormatter.format(execResult.recoveredBytes);
      final summary = dryRun
          ? 'Dry run: would move ${execResult.cleanedItemCount} safe junk item(s) ($formattedBytes) to Safe Trash. Personal files are never auto-deleted.'
          : 'Moved ${execResult.cleanedItemCount} safe junk item(s) ($formattedBytes) to Safe Trash.';

      return AutomationTaskRunResult(
        task: AutomationTaskKind.safeJunkCleanup,
        dryRun: dryRun,
        success: execResult.failures.isEmpty,
        summary: summary,
        ranAt: now,
        itemsAffected: execResult.cleanedItemCount,
        bytesReclaimed: execResult.recoveredBytes,
        errorMessage: execResult.failures.isEmpty
            ? null
            : '${execResult.failures.length} item(s) could not be moved.',
      );
    } catch (error) {
      return AutomationTaskRunResult(
        task: AutomationTaskKind.safeJunkCleanup,
        dryRun: dryRun,
        success: false,
        summary: 'Safe junk cleanup failed.',
        ranAt: now,
        errorMessage: error.toString(),
      );
    }
  }

  Future<AutomationTaskRunResult> _runPurgeExpiredTrash({
    required DateTime now,
    required bool dryRun,
  }) async {
    try {
      if (dryRun) {
        final active = await safeTrashService.listActive();
        final expired = active
            .where((entry) => !entry.expiresAt.isAfter(now))
            .toList(growable: false);
        final bytes = expired.fold<int>(0, (sum, e) => sum + e.sizeBytes);
        final formatted = ByteFormatter.format(bytes);
        return AutomationTaskRunResult(
          task: AutomationTaskKind.purgeExpiredTrash,
          dryRun: true,
          success: true,
          summary: expired.isEmpty
              ? 'Dry run: no expired Safe Trash items to purge.'
              : 'Dry run: would permanently purge ${expired.length} expired Safe Trash item(s) ($formatted).',
          ranAt: now,
          itemsAffected: expired.length,
          bytesReclaimed: bytes,
        );
      }

      final purgeResult = await safeTrashService.purgeExpired(asOf: now);
      final formatted = ByteFormatter.format(purgeResult.freedBytes);
      return AutomationTaskRunResult(
        task: AutomationTaskKind.purgeExpiredTrash,
        dryRun: false,
        success: purgeResult.failures.isEmpty,
        summary: purgeResult.purgedCount == 0
            ? 'No expired Safe Trash items to purge.'
            : 'Purged ${purgeResult.purgedCount} expired Safe Trash item(s) ($formatted).',
        ranAt: now,
        itemsAffected: purgeResult.purgedCount,
        bytesReclaimed: purgeResult.freedBytes,
        errorMessage: purgeResult.failures.isEmpty
            ? null
            : '${purgeResult.failures.length} expired item(s) failed to purge.',
      );
    } catch (error) {
      return AutomationTaskRunResult(
        task: AutomationTaskKind.purgeExpiredTrash,
        dryRun: dryRun,
        success: false,
        summary: 'Expired Safe Trash purge failed.',
        ranAt: now,
        errorMessage: error.toString(),
      );
    }
  }

  Future<AutomationTaskRunResult> _runUpdateChecks({
    required DateTime now,
    required bool dryRun,
  }) async {
    try {
      if (dryRun) {
        final cached = await updateService.loadCachedSnapshot();
        final cachedText = cached == null
            ? 'no cached check yet'
            : '${cached.totalCount} pending update(s) in last check';
        return AutomationTaskRunResult(
          task: AutomationTaskKind.updateChecks,
          dryRun: true,
          success: true,
          summary:
              'Dry run: would check APT, Snap, and Flatpak for updates ($cachedText).',
          ranAt: now,
          itemsAffected: cached?.totalCount ?? 0,
        );
      }

      final snapshot = await updateService.checkForUpdates();
      final total = snapshot.totalCount;
      final security = snapshot.securityCount;
      return AutomationTaskRunResult(
        task: AutomationTaskKind.updateChecks,
        dryRun: false,
        success: true,
        summary: total == 0
            ? 'System and apps are up to date.'
            : 'Found $total pending update(s)'
                '${security > 0 ? ' ($security security)' : ''}.',
        ranAt: now,
        itemsAffected: total,
      );
    } catch (error) {
      return AutomationTaskRunResult(
        task: AutomationTaskKind.updateChecks,
        dryRun: dryRun,
        success: false,
        summary: 'Update check failed.',
        ranAt: now,
        errorMessage: error.toString(),
      );
    }
  }

  Future<AutomationTaskRunResult> _runInstallUpdates({
    required DateTime now,
    required bool dryRun,
  }) async {
    try {
      final snapshot = await updateService.checkForUpdates();
      final nonInteractive = snapshot.updates
          .where((u) => u.source == UpdateSource.flatpak)
          .toList(growable: false);
      final adminRequiredCount = snapshot.updates.length - nonInteractive.length;

      if (dryRun) {
        return AutomationTaskRunResult(
          task: AutomationTaskKind.installUpdates,
          dryRun: true,
          success: true,
          summary: nonInteractive.isEmpty
              ? 'Dry run: no non-interactive Flatpak updates ready'
                  '${adminRequiredCount > 0 ? ' ($adminRequiredCount system update(s) await manual approval).' : '.'}'
              : 'Dry run: would install ${nonInteractive.length} Flatpak update(s)'
                  '${adminRequiredCount > 0 ? ' ($adminRequiredCount system update(s) await manual approval).' : '.'}',
          ranAt: now,
          itemsAffected: nonInteractive.length,
        );
      }

      if (nonInteractive.isEmpty) {
        return AutomationTaskRunResult(
          task: AutomationTaskKind.installUpdates,
          dryRun: false,
          success: true,
          summary: adminRequiredCount > 0
              ? '0 background updates installed; $adminRequiredCount system update(s) await your approval in Updates.'
              : 'No background updates needed.',
          ranAt: now,
        );
      }

      final installResult = await updateService.installUpdates(nonInteractive);
      return AutomationTaskRunResult(
        task: AutomationTaskKind.installUpdates,
        dryRun: false,
        success: installResult.isSuccess,
        summary: installResult.isSuccess
            ? 'Installed ${installResult.succeededIds.length} background update(s).'
            : (installResult.errorMessage ?? 'Background update install failed.'),
        ranAt: now,
        itemsAffected: installResult.succeededIds.length,
        errorMessage: installResult.errorMessage,
      );
    } catch (error) {
      return AutomationTaskRunResult(
        task: AutomationTaskKind.installUpdates,
        dryRun: dryRun,
        success: false,
        summary: 'Background update installation failed.',
        ranAt: now,
        errorMessage: error.toString(),
      );
    }
  }

  Future<AutomationTaskRunResult> _runDevFetchRepos({
    required DateTime now,
    required bool dryRun,
  }) async {
    try {
      final repos = await _loadAllowedDeveloperRepos();
      final reposWithRemotes = repos
          .where((r) => (r.remoteName?.isNotEmpty ?? false) || (r.remoteUrl?.isNotEmpty ?? false))
          .toList(growable: false);
      final unpushedCount =
          repos.where((r) => r.unpushedCommits > 0).length;

      if (dryRun) {
        return AutomationTaskRunResult(
          task: AutomationTaskKind.devFetchRepos,
          dryRun: true,
          success: true,
          summary: reposWithRemotes.isEmpty
              ? 'Dry run: no Git repositories with remotes configured.'
              : 'Dry run: would fetch ${reposWithRemotes.length} repository(ies) '
                  '(read-only fetch; never pulls into a dirty tree).',
          ranAt: now,
          itemsAffected: reposWithRemotes.length,
        );
      }

      if (gitMaintenanceService == null || reposWithRemotes.isEmpty) {
        await settingsService.setInt(keyDevUnpushedReposCount, unpushedCount);
        if (unpushedCount > 0) {
          await notificationService?.notifyUnpushedCommits(
            repoCount: unpushedCount,
          );
        }
        return AutomationTaskRunResult(
          task: AutomationTaskKind.devFetchRepos,
          dryRun: false,
          success: true,
          summary: reposWithRemotes.isEmpty
              ? 'No repositories with remotes found to fetch.'
              : 'Scanned ${repos.length} repositories; $unpushedCount with unpushed commits.',
          ranAt: now,
          itemsAffected: reposWithRemotes.length,
        );
      }

      final fetchResult =
          await gitMaintenanceService!.fetchAllRepositories(reposWithRemotes);
      final refreshedRepos = await _loadAllowedDeveloperRepos();
      final finalUnpushedCount =
          refreshedRepos.where((r) => r.unpushedCommits > 0).length;
      await settingsService.setInt(
        keyDevUnpushedReposCount,
        finalUnpushedCount,
      );
      if (finalUnpushedCount > 0) {
        await notificationService?.notifyUnpushedCommits(
          repoCount: finalUnpushedCount,
        );
      }

      return AutomationTaskRunResult(
        task: AutomationTaskKind.devFetchRepos,
        dryRun: false,
        success: fetchResult.failedCount == 0,
        summary:
            'Fetched ${fetchResult.succeededCount}/${fetchResult.results.length} repository(ies)'
            '${finalUnpushedCount > 0 ? '; $finalUnpushedCount with unpushed commits.' : '.'}',
        ranAt: now,
        itemsAffected: fetchResult.succeededCount,
        errorMessage: fetchResult.failedCount > 0
            ? '${fetchResult.failedCount} repository fetch(es) failed.'
            : null,
      );
    } catch (error) {
      return AutomationTaskRunResult(
        task: AutomationTaskKind.devFetchRepos,
        dryRun: dryRun,
        success: false,
        summary: 'Repository fetch failed.',
        ranAt: now,
        errorMessage: error.toString(),
      );
    }
  }

  Future<AutomationTaskRunResult> _runDevCheckDependencies({
    required DateTime now,
    required bool dryRun,
  }) async {
    try {
      final repos = await _loadAllowedDeveloperRepos();
      if (dryRun) {
        return AutomationTaskRunResult(
          task: AutomationTaskKind.devCheckDependencies,
          dryRun: true,
          success: true,
          summary: repos.isEmpty
              ? 'Dry run: no developer repositories configured to check.'
              : 'Dry run: would check ${repos.length} repository(ies) for outdated & vulnerable dependencies (read-only).',
          ranAt: now,
          itemsAffected: repos.length,
        );
      }

      if (dependencyManagerService == null || repos.isEmpty) {
        return AutomationTaskRunResult(
          task: AutomationTaskKind.devCheckDependencies,
          dryRun: false,
          success: true,
          summary: repos.isEmpty
              ? 'No developer repositories found to check.'
              : 'Dependency inspection service unavailable.',
          ranAt: now,
        );
      }

      final reports = await dependencyManagerService!.inspectAllProjects(repos);
      final advisoryProjects =
          reports.where((r) => r.vulnerableCount > 0).length;
      final outdatedCount =
          reports.fold<int>(0, (sum, r) => sum + r.outdatedCount);

      await settingsService.setInt(
        keyDevAdvisoryProjectsCount,
        advisoryProjects,
      );
      await settingsService.setInt(keyDevOutdatedDepsCount, outdatedCount);

      if (advisoryProjects > 0) {
        await notificationService?.notifySecurityAdvisories(
          projectCount: advisoryProjects,
        );
      }

      return AutomationTaskRunResult(
        task: AutomationTaskKind.devCheckDependencies,
        dryRun: false,
        success: true,
        summary:
            'Checked ${reports.length} project(s): $outdatedCount outdated package(s), '
            '$advisoryProjects project(s) with security advisories (no updates applied).',
        ranAt: now,
        itemsAffected: outdatedCount,
        queuedForReviewCount: advisoryProjects,
      );
    } catch (error) {
      return AutomationTaskRunResult(
        task: AutomationTaskKind.devCheckDependencies,
        dryRun: dryRun,
        success: false,
        summary: 'Dependency check failed.',
        ranAt: now,
        errorMessage: error.toString(),
      );
    }
  }

  Future<AutomationTaskRunResult> _runDevStaleBuildSuggestion({
    required DateTime now,
    required bool dryRun,
  }) async {
    try {
      final repos = await _loadAllowedDeveloperRepos();
      final cutoff = now.subtract(const Duration(days: 30));
      final staleRepos = repos
          .where(
            (r) =>
                r.regenerableBytes > 0 &&
                (r.lastCommitDate == null || r.lastCommitDate!.isBefore(cutoff)),
          )
          .toList(growable: false);

      var staleBytes = staleRepos.fold<int>(
        0,
        (sum, r) => sum + r.regenerableBytes,
      );
      var artifactCount = staleRepos.length;

      if (developerCacheService != null && staleRepos.isNotEmpty) {
        final artifacts =
            await developerCacheService!.scanProjectArtifacts(staleRepos);
        if (artifacts.isNotEmpty) {
          artifactCount = artifacts.length;
          staleBytes = artifacts.fold<int>(0, (sum, a) => sum + a.sizeBytes);
        }
      }

      if (!dryRun) {
        await settingsService.setInt(keyDevStaleBuildBytes, staleBytes);
      }

      final prefix = dryRun ? 'Dry run: would suggest' : 'Suggested';
      return AutomationTaskRunResult(
        task: AutomationTaskKind.devStaleBuildSuggestion,
        dryRun: dryRun,
        success: true,
        summary: staleRepos.isEmpty
            ? '${dryRun ? 'Dry run: ' : ''}no stale build output (30+ days) found.'
            : '$prefix ${ByteFormatter.format(staleBytes)} of stale build output '
                'across ${staleRepos.length} repository(ies) for your review (nothing deleted).',
        ranAt: now,
        itemsAffected: artifactCount,
        queuedForReviewCount: artifactCount,
      );
    } catch (error) {
      return AutomationTaskRunResult(
        task: AutomationTaskKind.devStaleBuildSuggestion,
        dryRun: dryRun,
        success: false,
        summary: 'Stale build output scan failed.',
        ranAt: now,
        errorMessage: error.toString(),
      );
    }
  }

  Future<List<GitRepoInfo>> _loadAllowedDeveloperRepos() async {
    final repoService = developerRepoService;
    if (repoService == null) {
      return const <GitRepoInfo>[];
    }
    final neverTouch = await _readNeverTouchFolders();
    final folders = await repoService.loadScanFolders();
    final scanResult = folders.isNotEmpty
        ? await repoService.scanRepositories(folders)
        : await repoService.loadCachedResult();
    if (scanResult == null) {
      return const <GitRepoInfo>[];
    }
    return scanResult.repositories
        .where((r) => !isPathProtected(r.path, neverTouch))
        .toList(growable: false);
  }

  Future<List<AutomationJobConfig>> _readJobs() async {
    final defaults = AutomationTaskKind.values
        .map(
          (task) => AutomationJobConfig(
            task: task,
            isEnabled: false,
            schedule: task.defaultSchedule,
          ),
        )
        .toList(growable: false);

    final raw = await settingsService.getString(_keyJobs);
    if (raw == null || raw.trim().isEmpty) {
      return defaults;
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return defaults;
      }
      return AutomationTaskKind.values.map((task) {
        final entry = decoded[task.cliName];
        if (entry is Map<String, dynamic>) {
          return AutomationJobConfig.fromJson(
            task,
            entry.cast<String, Object?>(),
          );
        }
        return AutomationJobConfig(
          task: task,
          isEnabled: false,
          schedule: task.defaultSchedule,
        );
      }).toList(growable: false);
    } catch (_) {
      return defaults;
    }
  }

  Future<void> _writeJobs(List<AutomationJobConfig> jobs) async {
    final payload = <String, Object?>{
      for (final job in jobs) job.task.cliName: job.toJson(),
    };
    await settingsService.setString(_keyJobs, jsonEncode(payload));
  }

  Future<List<String>> _readNeverTouchFolders() async {
    final raw = await settingsService.getString(_keyNeverTouchFolders);
    if (raw == null || raw.trim().isEmpty) {
      return const <String>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const <String>[];
      }
      return decoded
          .whereType<String>()
          .map(normalizePath)
          .where((p) => p.isNotEmpty)
          .toSet()
          .toList(growable: false);
    } catch (_) {
      return const <String>[];
    }
  }

  Future<void> _recordLastRun(AutomationTaskRunResult result) async {
    final jobs = await _readJobs();
    final updated = jobs
        .map(
          (j) => j.task == result.task
              ? j.copyWith(
                  lastRunAt: result.ranAt,
                  lastRunSummary: result.summary,
                )
              : j,
        )
        .toList(growable: false);
    await _writeJobs(updated);
  }

  Future<void> _logAutomationAction(AutomationTaskRunResult result) async {
    final repo = actionLogRepository;
    if (repo == null) {
      return;
    }
    await repo.insert(
      ActionLogEntry(
        actionType: 'automation_${result.task.cliName}',
        targetPath: result.task.cliName,
        undoData: jsonEncode(<String, Object?>{
          'summary': result.summary,
          'itemsAffected': result.itemsAffected,
          'bytesReclaimed': result.bytesReclaimed,
          'success': result.success,
        }),
        status: result.success
            ? ActionLogStatus.applied
            : ActionLogStatus.failed,
        createdAt: result.ranAt,
      ),
    );
  }
}
