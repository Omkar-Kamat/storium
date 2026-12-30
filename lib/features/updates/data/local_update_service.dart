import 'dart:convert';

import 'package:storage_keeper/core/auth/auth.dart';
import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_service.dart';
import 'package:storage_keeper/features/updates/data/developer_toolchain_service.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';
import 'package:storage_keeper/features/updates/data/update_command_validator.dart';
import 'package:storage_keeper/features/updates/data/update_error_classifier.dart';
import 'package:storage_keeper/features/updates/data/update_parsers.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

/// [UpdateService] checking, installing, and cleaning up APT, Snap, and Flatpak updates on Linux.
class LocalUpdateService implements UpdateService {
  /// Creates a [LocalUpdateService].
  LocalUpdateService({
    required this._settingsService,
    this._commandRunner = const ProcessUpdateCommandRunner(),
    this._rebootStatusReader = const LinuxRebootStatusReader(),
    this._actionLogRepository,
    this._cleanupService,
    DeveloperToolchainService? developerToolchainService,
    DateTime Function()? clock,
    SafetyPolicy? safetyPolicy,
    AdminSessionService? adminSessionService,
  })  : _developerToolchainService = developerToolchainService ??
            DeveloperToolchainService(commandRunner: _commandRunner),
        _clock = clock ?? DateTime.now,
        _safetyPolicy = safetyPolicy ??
            DefaultSafetyPolicy(settingsService: _settingsService),
        _adminSessionService = adminSessionService ??
            DefaultAdminSessionService(
              settingsService: _settingsService,
              commandRunner: _commandRunner,
            );

  /// Settings key storing the last update check UTC timestamp.
  static const String lastCheckedAtKey = 'updates_last_checked_at';

  /// Settings key storing the serialized [UpdateCheckSnapshot].
  static const String cachedSnapshotKey = 'updates_cached_snapshot';

  /// Settings key storing persisted [UpdateHistoryEntry] records.
  static const String historyEntriesKey = 'updates_history_entries';

  /// Maximum number of history entries retained locally.
  static const int maxHistoryEntries = 50;

  final SettingsService _settingsService;
  final UpdateCommandRunner _commandRunner;
  final RebootStatusReader _rebootStatusReader;
  final ActionLogRepository? _actionLogRepository;
  final CleanupService? _cleanupService;
  final DeveloperToolchainService _developerToolchainService;
  final DateTime Function() _clock;
  final SafetyPolicy _safetyPolicy;
  final AdminSessionService _adminSessionService;

  @override
  Future<DateTime?> getLastCheckedAt() {
    return _settingsService.getDateTime(lastCheckedAtKey);
  }

  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async {
    final raw = await _settingsService.getString(cachedSnapshotKey);
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) {
        return null;
      }
      return UpdateCheckSnapshot.fromJson(decoded);
    } on FormatException {
      return null;
    }
  }

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async {
    final rebootStatus = await _rebootStatusReader.readRebootStatus();
    final results = await Future.wait<_SourceCheckResult>([
      _checkApt(rebootStatus.packages),
      _checkSnap(rebootStatus.packages),
      _checkFlatpak(),
      _checkDeveloperToolchains(),
    ]);

    final updates = <PendingUpdate>[
      for (final result in results) ...result.updates,
    ]..sort(_compareUpdates);

    final statuses = results
        .map((result) => result.status)
        .toList(growable: false);
    final checkedAt = _clock().toUtc();

    final snapshot = UpdateCheckSnapshot(
      updates: updates,
      sourceStatuses: statuses,
      checkedAt: checkedAt,
      systemRebootRequired: rebootStatus.rebootRequired,
    );

    await _settingsService.setDateTime(lastCheckedAtKey, checkedAt);
    await _settingsService.setString(
      cachedSnapshotKey,
      jsonEncode(snapshot.toJson()),
    );

    return snapshot;
  }

  Future<_SourceCheckResult> _checkApt(
    Set<String> rebootRequiredPackages,
  ) async {
    final output = await _commandRunner.run(
      'apt',
      const <String>['list', '--upgradable'],
    );
    if (output.executableMissing) {
      return const _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.system,
          status: PackageManagerStatus.missing,
          message: 'APT is not installed on this system.',
        ),
      );
    }
    if (output.exitCode != 0) {
      return _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.system,
          status: PackageManagerStatus.error,
          message: _errorMessage('APT check failed', output),
        ),
      );
    }

    var updates = UpdateParsers.parseAptUpgradable(
      output.stdout,
      rebootRequiredPackages: rebootRequiredPackages,
    );

    if (updates.isNotEmpty) {
      final sizes = await _fetchAptPackageSizes(
        updates.map((u) => u.packageName).toList(growable: false),
      );
      if (sizes.isNotEmpty) {
        updates = updates
            .map(
              (update) => sizes.containsKey(update.packageName)
                  ? update.copyWith(sizeBytes: sizes[update.packageName])
                  : update,
            )
            .toList(growable: false);
      }
    }

    return _SourceCheckResult(
      updates: updates,
      status: SourceCheckStatus(
        source: UpdateSource.system,
        status: PackageManagerStatus.available,
        updateCount: updates.length,
      ),
    );
  }

  Future<Map<String, int>> _fetchAptPackageSizes(
    List<String> packageNames,
  ) async {
    final sizes = <String, int>{};
    const chunkSize = 50;
    for (var i = 0; i < packageNames.length; i += chunkSize) {
      final end = (i + chunkSize < packageNames.length)
          ? i + chunkSize
          : packageNames.length;
      final chunk = packageNames.sublist(i, end);
      final output = await _commandRunner.run(
        'apt-cache',
        <String>['show', ...chunk],
      );
      if (output.executableMissing || output.exitCode != 0) {
        continue;
      }
      sizes.addAll(UpdateParsers.parseAptCacheSizes(output.stdout));
    }
    return sizes;
  }

  Future<_SourceCheckResult> _checkSnap(
    Set<String> rebootRequiredPackages,
  ) async {
    final refreshOutput = await _commandRunner.run(
      'snap',
      const <String>['refresh', '--list'],
    );
    if (refreshOutput.executableMissing) {
      return const _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.snap,
          status: PackageManagerStatus.missing,
          message: 'Snap is not installed on this system.',
        ),
      );
    }
    if (refreshOutput.exitCode != 0) {
      return _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.snap,
          status: PackageManagerStatus.error,
          message: _errorMessage('Snap check failed', refreshOutput),
        ),
      );
    }

    var installedVersions = const <String, String>{};
    final listOutput = await _commandRunner.run(
      'snap',
      const <String>['list'],
    );
    if (!listOutput.executableMissing && listOutput.exitCode == 0) {
      installedVersions = UpdateParsers.parseSnapList(listOutput.stdout);
    }

    final updates = UpdateParsers.parseSnapRefreshList(
      refreshOutput.stdout,
      installedVersions: installedVersions,
      rebootRequiredPackages: rebootRequiredPackages,
    );

    return _SourceCheckResult(
      updates: updates,
      status: SourceCheckStatus(
        source: UpdateSource.snap,
        status: PackageManagerStatus.available,
        updateCount: updates.length,
      ),
    );
  }

  Future<_SourceCheckResult> _checkFlatpak() async {
    final updatesOutput = await _commandRunner.run(
      'flatpak',
      const <String>[
        'remote-ls',
        '--updates',
        '--columns=application,name,version,branch,download-size,installed-size',
      ],
    );
    if (updatesOutput.executableMissing) {
      return const _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.flatpak,
          status: PackageManagerStatus.missing,
          message: 'Flatpak is not installed on this system.',
        ),
      );
    }
    if (updatesOutput.exitCode != 0) {
      return _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.flatpak,
          status: PackageManagerStatus.error,
          message: _errorMessage('Flatpak check failed', updatesOutput),
        ),
      );
    }

    var installedVersions = const <String, String>{};
    final listOutput = await _commandRunner.run(
      'flatpak',
      const <String>['list', '--columns=application,version,branch'],
    );
    if (!listOutput.executableMissing && listOutput.exitCode == 0) {
      installedVersions = UpdateParsers.parseFlatpakList(listOutput.stdout);
    }

    final updates = UpdateParsers.parseFlatpakUpdates(
      updatesOutput.stdout,
      installedVersions: installedVersions,
    );

    return _SourceCheckResult(
      updates: updates,
      status: SourceCheckStatus(
        source: UpdateSource.flatpak,
        status: PackageManagerStatus.available,
        updateCount: updates.length,
      ),
    );
  }

  Future<_SourceCheckResult> _checkDeveloperToolchains() async {
    try {
      final result = await _developerToolchainService.checkForUpdates();
      return _SourceCheckResult(
        updates: result.updates,
        status: result.status,
      );
    } catch (error) {
      return _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.developer,
          status: PackageManagerStatus.error,
          message: 'Developer toolchain check failed: $error',
        ),
      );
    }
  }

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: entryPoint,
      operation: SafetyOperationKind.maintenance,
    );
    if (updates.isEmpty) {
      return UpdateInstallResult(
        outcome: UpdateHistoryOutcome.success,
        targetedUpdates: const <PendingUpdate>[],
        succeededIds: const <String>[],
        failedIds: const <String>[],
        logs: const <String>[],
        completedAt: _clock().toUtc(),
      );
    }

    final aptUpdates =
        updates.where((u) => u.source == UpdateSource.system).toList();
    final snapUpdates =
        updates.where((u) => u.source == UpdateSource.snap).toList();
    final flatpakUpdates =
        updates.where((u) => u.source == UpdateSource.flatpak).toList();
    final developerUpdates =
        updates.where((u) => u.source == UpdateSource.developer).toList();

    final totalSteps = (aptUpdates.isNotEmpty ? 2 : 0) +
        (snapUpdates.isNotEmpty ? 1 : 0) +
        (flatpakUpdates.isNotEmpty ? 1 : 0) +
        developerUpdates.length;
    var completedSteps = 0;

    final logs = <String>[];
    final succeededIds = <String>[];
    final failedIds = <String>[];
    UpdateFailureKind? lastFailureKind;
    String? lastErrorMessage;
    var cancelled = false;

    void emit({
      required UpdateInstallPhase phase,
      required String stepLabel,
      UpdateSource? source,
    }) {
      onProgress?.call(
        UpdateInstallProgress(
          phase: phase,
          stepLabel: stepLabel,
          completedSteps: completedSteps,
          totalSteps: totalSteps,
          currentSource: source,
          logLines: List<String>.unmodifiable(logs),
        ),
      );
    }

    void appendLog(
      String line, {
      required UpdateInstallPhase phase,
      required String stepLabel,
      UpdateSource? source,
    }) {
      logs.add(line);
      emit(phase: phase, stepLabel: stepLabel, source: source);
    }

    if (aptUpdates.isNotEmpty || snapUpdates.isNotEmpty) {
      final planRequests = <PrivilegedOperationRequest>[];
      List<String>? validatedAptPackages;
      List<String>? validatedSnapNames;

      if (aptUpdates.isNotEmpty) {
        try {
          validatedAptPackages = UpdateCommandValidator.validateAptPackages(
            aptUpdates.map((u) => u.packageName),
          );
          planRequests.add(
            const PrivilegedOperationRequest(
              operationId: PrivilegedOperationId.aptRefresh,
              label: 'Refresh APT package index',
            ),
          );
          planRequests.add(
            PrivilegedOperationRequest(
              operationId: PrivilegedOperationId.aptUpgrade,
              label: 'Upgrade ${validatedAptPackages.length} APT package(s)',
              payload: <String, Object?>{'packages': validatedAptPackages},
            ),
          );
        } on FormatException catch (error) {
          lastFailureKind = UpdateFailureKind.commandFailed;
          lastErrorMessage = error.message;
          failedIds.addAll(aptUpdates.map((u) => u.id));
        }
      }

      if (snapUpdates.isNotEmpty) {
        try {
          validatedSnapNames = UpdateCommandValidator.validateSnapNames(
            snapUpdates.map((u) => u.packageName),
          );
          planRequests.add(
            PrivilegedOperationRequest(
              operationId: PrivilegedOperationId.snapRefresh,
              label: 'Update ${validatedSnapNames.length} Snap package(s)',
              payload: <String, Object?>{'snaps': validatedSnapNames},
            ),
          );
        } on FormatException catch (error) {
          lastFailureKind = UpdateFailureKind.commandFailed;
          lastErrorMessage = error.message;
          failedIds.addAll(snapUpdates.map((u) => u.id));
        }
      }

      final maintenancePlan = MaintenancePlan(
        requests: planRequests,
        summary: 'Install selected system and Snap updates',
      );

      if (validatedAptPackages != null) {
        const refreshLabel = 'Refreshing APT package index…';
        emit(
          phase: UpdateInstallPhase.authenticating,
          stepLabel: 'Requesting administrator authentication for APT…',
          source: UpdateSource.system,
        );
        logs.add('> apt-get update');
        final refreshOut = await _adminSessionService.executePlanStep(
          plan: maintenancePlan,
          request: planRequests[0],
          isBackgroundAutomation: entryPoint == SafetyEntryPoint.automation,
          onLogLine: (line) => appendLog(
            line,
            phase: UpdateInstallPhase.installing,
            stepLabel: refreshLabel,
            source: UpdateSource.system,
          ),
        );

        if (!refreshOut.isSuccess) {
          lastFailureKind = _mapAuthFailureKind(refreshOut.failureKind);
          lastErrorMessage = refreshOut.errorMessage ?? 'APT refresh failed.';
          failedIds.addAll(aptUpdates.map((u) => u.id));
          if (lastFailureKind == UpdateFailureKind.authenticationCancelled) {
            cancelled = true;
          }
        } else {
          completedSteps++;
          final installLabel =
              'Installing ${validatedAptPackages.length} system package(s)…';
          emit(
            phase: UpdateInstallPhase.installing,
            stepLabel: installLabel,
            source: UpdateSource.system,
          );
          logs.add('> apt-get install -y --only-upgrade -- ${validatedAptPackages.join(' ')}');
          final installOut = await _adminSessionService.executePlanStep(
            plan: maintenancePlan,
            request: planRequests[1],
            isBackgroundAutomation: entryPoint == SafetyEntryPoint.automation,
            onLogLine: (line) => appendLog(
              line,
              phase: UpdateInstallPhase.installing,
              stepLabel: installLabel,
              source: UpdateSource.system,
            ),
          );
          if (installOut.isSuccess) {
            completedSteps++;
            succeededIds.addAll(aptUpdates.map((u) => u.id));
          } else {
            lastFailureKind = _mapAuthFailureKind(installOut.failureKind);
            lastErrorMessage = installOut.errorMessage ?? 'APT upgrade failed.';
            failedIds.addAll(aptUpdates.map((u) => u.id));
            if (lastFailureKind == UpdateFailureKind.authenticationCancelled) {
              cancelled = true;
            }
          }
        }
      }

      if (!cancelled && validatedSnapNames != null) {
        final snapLabel =
            'Updating ${validatedSnapNames.length} Snap package(s)…';
        emit(
          phase: UpdateInstallPhase.authenticating,
          stepLabel: 'Requesting administrator authentication for Snap…',
          source: UpdateSource.snap,
        );
        logs.add('> snap refresh -- ${validatedSnapNames.join(' ')}');
        final snapRequest = planRequests.lastWhere(
          (r) => r.operationId == PrivilegedOperationId.snapRefresh,
        );
        final snapOut = await _adminSessionService.executePlanStep(
          plan: maintenancePlan,
          request: snapRequest,
          isBackgroundAutomation: entryPoint == SafetyEntryPoint.automation,
          onLogLine: (line) => appendLog(
            line,
            phase: UpdateInstallPhase.installing,
            stepLabel: snapLabel,
            source: UpdateSource.snap,
          ),
        );
        if (snapOut.isSuccess) {
          completedSteps++;
          succeededIds.addAll(snapUpdates.map((u) => u.id));
        } else {
          lastFailureKind = _mapAuthFailureKind(snapOut.failureKind);
          lastErrorMessage = snapOut.errorMessage ?? 'Snap refresh failed.';
          failedIds.addAll(snapUpdates.map((u) => u.id));
          if (lastFailureKind == UpdateFailureKind.authenticationCancelled) {
            cancelled = true;
          }
        }
      }
    }

    if (!cancelled && flatpakUpdates.isNotEmpty) {
      try {
        final flatpakIds = UpdateCommandValidator.validateFlatpakIds(
          flatpakUpdates.map((u) => u.packageName),
        );
        final flatpakLabel =
            'Updating ${flatpakIds.length} Flatpak application(s)…';
        emit(
          phase: UpdateInstallPhase.installing,
          stepLabel: flatpakLabel,
          source: UpdateSource.flatpak,
        );
        final args = <String>[
          'update',
          '-y',
          '--noninteractive',
          '--',
          ...flatpakIds,
        ];
        logs.add('> flatpak ${args.join(' ')}');
        final flatpakOut = await _commandRunner.runStreaming(
          'flatpak',
          args,
          onLine: (line) => appendLog(
            line,
            phase: UpdateInstallPhase.installing,
            stepLabel: flatpakLabel,
            source: UpdateSource.flatpak,
          ),
        );
        if (flatpakOut.exitCode == 0) {
          completedSteps++;
          succeededIds.addAll(flatpakUpdates.map((u) => u.id));
        } else {
          final classified = UpdateErrorClassifier.classify(
            flatpakOut,
            logs: logs,
          );
          lastFailureKind = classified.kind;
          lastErrorMessage = classified.message;
          failedIds.addAll(flatpakUpdates.map((u) => u.id));
        }
      } on FormatException catch (error) {
        lastFailureKind = UpdateFailureKind.commandFailed;
        lastErrorMessage = error.message;
        failedIds.addAll(flatpakUpdates.map((u) => u.id));
      }
    }

    for (final devUpdate in developerUpdates) {
      final devLabel = 'Updating ${devUpdate.name}…';
      emit(
        phase: UpdateInstallPhase.installing,
        stepLabel: devLabel,
        source: UpdateSource.developer,
      );
      logs.add('> ${devUpdate.name} (${devUpdate.currentVersion} -> ${devUpdate.newVersion})');
      try {
        final devOut = await _developerToolchainService.installUpdate(
          devUpdate,
          onLine: (line) => appendLog(
            line,
            phase: UpdateInstallPhase.installing,
            stepLabel: devLabel,
            source: UpdateSource.developer,
          ),
        );
        if (devOut.exitCode == 0) {
          completedSteps++;
          succeededIds.add(devUpdate.id);
        } else {
          final classified = UpdateErrorClassifier.classify(
            devOut,
            logs: logs,
          );
          lastFailureKind = classified.kind;
          lastErrorMessage = classified.message;
          failedIds.add(devUpdate.id);
        }
      } on FormatException catch (error) {
        lastFailureKind = UpdateFailureKind.commandFailed;
        lastErrorMessage = error.message;
        failedIds.add(devUpdate.id);
      }
    }

    final UpdateHistoryOutcome outcome;
    if (failedIds.isEmpty) {
      outcome = UpdateHistoryOutcome.success;
    } else if (succeededIds.isNotEmpty) {
      outcome = UpdateHistoryOutcome.partial;
    } else if (cancelled) {
      outcome = UpdateHistoryOutcome.cancelled;
    } else {
      outcome = UpdateHistoryOutcome.failed;
    }

    var rebootRequired = false;
    try {
      final rebootStatus = await _rebootStatusReader.readRebootStatus();
      rebootRequired = rebootStatus.rebootRequired ||
          updates.any(
            (u) => succeededIds.contains(u.id) && u.requiresRestart,
          );
    } catch (_) {
      rebootRequired = updates.any(
        (u) => succeededIds.contains(u.id) && u.requiresRestart,
      );
    }

    if (succeededIds.isNotEmpty) {
      try {
        await checkForUpdates();
      } catch (_) {
        // Non-fatal: keep install result even if post-install refresh fails.
      }
    }

    final completedAt = _clock().toUtc();
    final result = UpdateInstallResult(
      outcome: outcome,
      targetedUpdates: updates,
      succeededIds: succeededIds,
      failedIds: failedIds,
      logs: List<String>.unmodifiable(logs),
      completedAt: completedAt,
      rebootRequired: rebootRequired,
      failureKind: lastFailureKind,
      errorMessage: lastErrorMessage,
    );

    emit(
      phase: switch (outcome) {
        UpdateHistoryOutcome.success => UpdateInstallPhase.completed,
        UpdateHistoryOutcome.cancelled => UpdateInstallPhase.cancelled,
        UpdateHistoryOutcome.partial ||
        UpdateHistoryOutcome.failed =>
          UpdateInstallPhase.failed,
      },
      stepLabel: switch (outcome) {
        UpdateHistoryOutcome.success =>
          'Installed ${succeededIds.length} update(s) successfully.',
        UpdateHistoryOutcome.partial =>
          'Installed ${succeededIds.length} update(s); ${failedIds.length} failed.',
        UpdateHistoryOutcome.cancelled =>
          'Administrator authentication cancelled.',
        UpdateHistoryOutcome.failed =>
          lastErrorMessage ?? 'Update installation failed.',
      },
    );

    await _recordHistoryAndActionLog(
      kind: UpdateHistoryKind.install,
      summary: switch (outcome) {
        UpdateHistoryOutcome.success =>
          'Installed ${succeededIds.length} update(s)',
        UpdateHistoryOutcome.partial =>
          'Installed ${succeededIds.length} update(s), ${failedIds.length} failed',
        UpdateHistoryOutcome.cancelled =>
          'Update installation cancelled (${updates.length} selected)',
        UpdateHistoryOutcome.failed =>
          'Failed to install ${failedIds.length} update(s)',
      },
      outcome: outcome,
      succeededCount: succeededIds.length,
      failedCount: failedIds.length,
      packageNames: updates.map((u) => u.packageName).toList(growable: false),
      failureMessage: lastErrorMessage,
      logs: logs,
      actionType: 'install_updates',
      targetPath: updates.map((u) => u.id).join(', '),
      timestamp: completedAt,
    );

    return result;
  }

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() async {
    final options = <PostUpdateCleanupOption>[];

    // 1. Old/unused APT dependencies (`apt-get -s autoremove`, read-only).
    final aptCheck = await _commandRunner.run(
      'apt-get',
      const <String>['-s', 'autoremove'],
    );
    if (!aptCheck.executableMissing && aptCheck.exitCode == 0) {
      final remvCount = RegExp(r'^Remv\s+', multiLine: true)
          .allMatches(aptCheck.stdout)
          .length;
      if (remvCount > 0) {
        options.add(
          PostUpdateCleanupOption(
            kind: PostUpdateCleanupKind.autoremoveOldPackages,
            title: 'Unused old packages (APT autoremove)',
            description:
                '$remvCount old package(s) or kernels are no longer needed by any installed software.',
            estimatedBytes: 0,
            requiresAdmin: true,
            itemCount: remvCount,
          ),
        );
      }
    }

    // 2. Disabled older Snap revisions.
    final snapList = await _commandRunner.run(
      'snap',
      const <String>['list', '--all'],
    );
    if (!snapList.executableMissing && snapList.exitCode == 0) {
      final disabledRevs =
          UpdateParsers.parseDisabledSnapRevisions(snapList.stdout);
      if (disabledRevs.isNotEmpty) {
        options.add(
          PostUpdateCleanupOption(
            kind: PostUpdateCleanupKind.oldSnapRevisions,
            title: 'Old Snap revisions',
            description:
                '${disabledRevs.length} disabled older Snap revision(s) left over from previous updates.',
            estimatedBytes: 0,
            requiresAdmin: true,
            itemCount: disabledRevs.length,
            snapRevisions: disabledRevs,
          ),
        );
      }
    }

    // 3. Unused Flatpak runtimes.
    final flatpakCheck = await _commandRunner.run(
      'flatpak',
      const <String>['--version'],
    );
    if (!flatpakCheck.executableMissing && flatpakCheck.exitCode == 0) {
      options.add(
        const PostUpdateCleanupOption(
          kind: PostUpdateCleanupKind.unusedFlatpakRuntimes,
          title: 'Unused Flatpak runtimes',
          description:
              'Remove older Flatpak runtimes and extensions no longer used by any app.',
          estimatedBytes: 0,
          requiresAdmin: false,
        ),
      );
    }

    // 4. Admin-only categories deferred from Prompt 14 (via CleanupService).
    var aptCacheBytes = 0;
    var aptCacheCount = 0;
    var oldLogsBytes = 0;
    var oldLogsCount = 0;
    var crashBytes = 0;
    var crashCount = 0;

    if (_cleanupService != null) {
      try {
        final scanResult = await _cleanupService.scanCategories();
        for (final category in scanResult.categories) {
          switch (category.id) {
            case CleanupCategoryId.packageDownloads:
              aptCacheBytes = category.totalBytes;
              aptCacheCount = category.items.length;
            case CleanupCategoryId.oldLogs:
              oldLogsBytes = category.totalBytes;
              oldLogsCount = category.items.length;
            case CleanupCategoryId.crashReports:
              crashBytes = category.totalBytes;
              crashCount = category.items.length;
            case CleanupCategoryId.userCaches:
            case CleanupCategoryId.thumbnailsCache:
            case CleanupCategoryId.desktopTrash:
            case CleanupCategoryId.browserCaches:
              break;
          }
        }
      } catch (_) {
        // Keep defaults if scanCategories fails.
      }
    }

    if (!aptCheck.executableMissing || aptCacheBytes > 0) {
      options.add(
        PostUpdateCleanupOption(
          kind: PostUpdateCleanupKind.aptPackageCache,
          title: 'Leftover package downloads (APT cache)',
          description:
              'Downloaded .deb installer files cached in /var/cache/apt/archives.',
          estimatedBytes: aptCacheBytes,
          requiresAdmin: true,
          fromPrompt14: true,
          itemCount: aptCacheCount,
        ),
      );
    }

    options.add(
      PostUpdateCleanupOption(
        kind: PostUpdateCleanupKind.oldSystemLogs,
        title: 'Old system logs',
        description:
            'Rotated system log archives (.gz, .old, numbered) in /var/log.',
        estimatedBytes: oldLogsBytes,
        requiresAdmin: true,
        fromPrompt14: true,
        itemCount: oldLogsCount,
      ),
    );

    options.add(
      PostUpdateCleanupOption(
        kind: PostUpdateCleanupKind.systemCrashReports,
        title: 'Old crash reports',
        description: 'System crash dumps stored in /var/crash.',
        estimatedBytes: crashBytes,
        requiresAdmin: true,
        fromPrompt14: true,
        itemCount: crashCount,
      ),
    );

    return options;
  }

  @override
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> options, {
    void Function(UpdateInstallProgress progress)? onProgress,
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: entryPoint,
      operation: SafetyOperationKind.maintenance,
    );
    if (options.isEmpty) {
      return PostUpdateCleanupResult(
        outcome: UpdateHistoryOutcome.success,
        completedKinds: const <PostUpdateCleanupKind>[],
        failedKinds: const <PostUpdateCleanupKind>[],
        reclaimedBytesEstimate: 0,
        logs: const <String>[],
        completedAt: _clock().toUtc(),
      );
    }

    final totalSteps = options.length;
    var completedSteps = 0;
    final logs = <String>[];
    final completedKinds = <PostUpdateCleanupKind>[];
    final failedKinds = <PostUpdateCleanupKind>[];
    var reclaimedBytes = 0;
    UpdateFailureKind? lastFailureKind;
    String? lastErrorMessage;
    var cancelled = false;

    void emit(UpdateInstallPhase phase, String stepLabel) {
      onProgress?.call(
        UpdateInstallProgress(
          phase: phase,
          stepLabel: stepLabel,
          completedSteps: completedSteps,
          totalSteps: totalSteps,
          logLines: List<String>.unmodifiable(logs),
        ),
      );
    }

    final cleanupPlanRequests = <PrivilegedOperationRequest>[
      for (final option in options)
        ..._privilegedRequestsForCleanup(option),
    ];
    final cleanupPlan = MaintenancePlan(
      requests: cleanupPlanRequests,
      summary: 'Run post-update system cleanup',
    );

    for (final option in options) {
      if (cancelled) {
        failedKinds.add(option.kind);
        continue;
      }

      emit(
        option.requiresAdmin
            ? UpdateInstallPhase.authenticating
            : UpdateInstallPhase.installing,
        'Cleaning: ${option.title}…',
      );

      final privRequests = _privilegedRequestsForCleanup(option);
      if (privRequests.isNotEmpty) {
        var stepFailed = false;
        for (final req in privRequests) {
          logs.add('> ${req.operationId.wireId}');
          final res = await _adminSessionService.executePlanStep(
            plan: cleanupPlan,
            request: req,
            isBackgroundAutomation: entryPoint == SafetyEntryPoint.automation,
            onLogLine: (line) {
              logs.add(line);
              emit(UpdateInstallPhase.installing, 'Cleaning: ${option.title}…');
            },
          );
          if (!res.isSuccess) {
            stepFailed = true;
            lastFailureKind = _mapAuthFailureKind(res.failureKind);
            lastErrorMessage = res.errorMessage ?? 'Cleanup failed.';
            if (lastFailureKind == UpdateFailureKind.authenticationCancelled) {
              cancelled = true;
            }
            break;
          }
        }
        if (stepFailed) {
          failedKinds.add(option.kind);
        } else {
          completedSteps++;
          completedKinds.add(option.kind);
          reclaimedBytes += option.estimatedBytes;
        }
        continue;
      }

      final (executable, args) = _cleanupCommandFor(option);
      logs.add('> $executable ${args.join(' ')}');

      final out = await _commandRunner.runStreaming(
        executable,
        args,
        onLine: (line) {
          logs.add(line);
          emit(UpdateInstallPhase.installing, 'Cleaning: ${option.title}…');
        },
      );

      if (out.exitCode == 0) {
        completedSteps++;
        completedKinds.add(option.kind);
        reclaimedBytes += option.estimatedBytes;
      } else {
        final classified = UpdateErrorClassifier.classify(
          out,
          logs: logs,
        );
        lastFailureKind = classified.kind;
        lastErrorMessage = classified.message;
        failedKinds.add(option.kind);
      }
    }

    final UpdateHistoryOutcome outcome;
    if (failedKinds.isEmpty) {
      outcome = UpdateHistoryOutcome.success;
    } else if (completedKinds.isNotEmpty) {
      outcome = UpdateHistoryOutcome.partial;
    } else if (cancelled) {
      outcome = UpdateHistoryOutcome.cancelled;
    } else {
      outcome = UpdateHistoryOutcome.failed;
    }

    final completedAt = _clock().toUtc();
    emit(
      switch (outcome) {
        UpdateHistoryOutcome.success => UpdateInstallPhase.completed,
        UpdateHistoryOutcome.cancelled => UpdateInstallPhase.cancelled,
        UpdateHistoryOutcome.partial ||
        UpdateHistoryOutcome.failed =>
          UpdateInstallPhase.failed,
      },
      switch (outcome) {
        UpdateHistoryOutcome.success =>
          'Completed ${completedKinds.length} cleanup task(s).',
        UpdateHistoryOutcome.partial =>
          'Completed ${completedKinds.length} cleanup task(s); ${failedKinds.length} failed.',
        UpdateHistoryOutcome.cancelled =>
          'Administrator authentication cancelled.',
        UpdateHistoryOutcome.failed =>
          lastErrorMessage ?? 'Cleanup failed.',
      },
    );

    await _recordHistoryAndActionLog(
      kind: UpdateHistoryKind.cleanup,
      summary: switch (outcome) {
        UpdateHistoryOutcome.success =>
          'Cleaned ${completedKinds.length} system item(s)',
        UpdateHistoryOutcome.partial =>
          'Cleaned ${completedKinds.length} system item(s), ${failedKinds.length} failed',
        UpdateHistoryOutcome.cancelled => 'System cleanup cancelled',
        UpdateHistoryOutcome.failed =>
          'System cleanup failed (${failedKinds.length} item(s))',
      },
      outcome: outcome,
      succeededCount: completedKinds.length,
      failedCount: failedKinds.length,
      packageNames: options.map((o) => o.title).toList(growable: false),
      failureMessage: lastErrorMessage,
      logs: logs,
      actionType: 'post_update_cleanup',
      targetPath: options.map((o) => o.kind.name).join(', '),
      timestamp: completedAt,
    );

    return PostUpdateCleanupResult(
      outcome: outcome,
      completedKinds: completedKinds,
      failedKinds: failedKinds,
      reclaimedBytesEstimate: reclaimedBytes,
      logs: List<String>.unmodifiable(logs),
      completedAt: completedAt,
      failureKind: lastFailureKind,
      errorMessage: lastErrorMessage,
    );
  }

  static List<PrivilegedOperationRequest> _privilegedRequestsForCleanup(
    PostUpdateCleanupOption option,
  ) {
    return switch (option.kind) {
      PostUpdateCleanupKind.autoremoveOldPackages => const <PrivilegedOperationRequest>[
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.aptAutoremove,
            label: 'Remove unused APT packages',
          ),
        ],
      PostUpdateCleanupKind.aptPackageCache => const <PrivilegedOperationRequest>[
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.aptClean,
            label: 'Clean APT package cache',
          ),
        ],
      PostUpdateCleanupKind.oldSnapRevisions => option.snapRevisions
          .where(
            (rev) =>
                UpdateCommandValidator.isValidSnapName(rev.name) &&
                UpdateCommandValidator.isValidSnapRevision(rev.revision),
          )
          .map(
            (rev) => PrivilegedOperationRequest(
              operationId: PrivilegedOperationId.snapRemoveRevision,
              label: 'Remove ${rev.name} rev ${rev.revision}',
              payload: <String, Object?>{
                'targets': <Map<String, Object?>>[
                  <String, Object?>{'name': rev.name, 'revision': rev.revision},
                ],
              },
            ),
          )
          .toList(growable: false),
      PostUpdateCleanupKind.oldSystemLogs => const <PrivilegedOperationRequest>[
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.logsPruneRotated,
            label: 'Prune rotated system logs',
          ),
        ],
      PostUpdateCleanupKind.systemCrashReports => const <PrivilegedOperationRequest>[
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.crashPruneReports,
            label: 'Prune system crash reports',
          ),
        ],
      PostUpdateCleanupKind.unusedFlatpakRuntimes =>
        const <PrivilegedOperationRequest>[],
    };
  }

  static UpdateFailureKind _mapAuthFailureKind(AdminAuthFailureKind kind) {
    return switch (kind) {
      AdminAuthFailureKind.cancelled ||
      AdminAuthFailureKind.agentUnavailable ||
      AdminAuthFailureKind.sessionExpired ||
      AdminAuthFailureKind.sessionRevoked ||
      AdminAuthFailureKind.accessDenied =>
        UpdateFailureKind.authenticationCancelled,
      AdminAuthFailureKind.lockedPackageSystem =>
        UpdateFailureKind.lockedPackageSystem,
      AdminAuthFailureKind.interruptedDownload =>
        UpdateFailureKind.interruptedDownload,
      _ => UpdateFailureKind.commandFailed,
    };
  }

  static (String, List<String>) _cleanupCommandFor(
    PostUpdateCleanupOption option,
  ) {
    return switch (option.kind) {
      PostUpdateCleanupKind.unusedFlatpakRuntimes => (
          'flatpak',
          const <String>['uninstall', '--unused', '-y', '--noninteractive'],
        ),
      PostUpdateCleanupKind.oldSnapRevisions => (
          'snap',
          const <String>['list', '--all'],
        ),
      _ => ('true', const <String>[]),
    };
  }

  @override
  Future<List<UpdateHistoryEntry>> loadHistory() async {
    final raw = await _settingsService.getString(historyEntriesKey);
    if (raw == null || raw.trim().isEmpty) {
      return const <UpdateHistoryEntry>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<Object?>) {
        return const <UpdateHistoryEntry>[];
      }
      return decoded
          .whereType<Map<String, Object?>>()
          .map(UpdateHistoryEntry.fromJson)
          .toList(growable: false);
    } on FormatException {
      return const <UpdateHistoryEntry>[];
    }
  }

  @override
  Future<void> requestSystemRestart() async {
    const req = PrivilegedOperationRequest(
      operationId: PrivilegedOperationId.systemReboot,
      label: 'Restart system',
    );
    final plan = MaintenancePlan(
      requests: const <PrivilegedOperationRequest>[req],
      summary: 'Restart computer to apply updates',
    );
    final result = await _adminSessionService.executePlanStep(
      plan: plan,
      request: req,
    );
    if (!result.isSuccess) {
      throw StateError(
        result.errorMessage ??
            'Unable to restart system (exit ${result.exitCode}).',
      );
    }
  }

  Future<void> _recordHistoryAndActionLog({
    required UpdateHistoryKind kind,
    required String summary,
    required UpdateHistoryOutcome outcome,
    required int succeededCount,
    required int failedCount,
    required List<String> packageNames,
    required List<String> logs,
    required String actionType,
    required String targetPath,
    required DateTime timestamp,
    String? failureMessage,
  }) async {
    final tailStart = logs.length > 40 ? logs.length - 40 : 0;
    final entry = UpdateHistoryEntry(
      id: '${timestamp.millisecondsSinceEpoch}_${kind.name}',
      timestamp: timestamp,
      kind: kind,
      summary: summary,
      outcome: outcome,
      succeededCount: succeededCount,
      failedCount: failedCount,
      packageNames: packageNames,
      failureMessage: failureMessage,
      logExcerpt: logs.sublist(tailStart),
    );

    final existing = await loadHistory();
    final updated = <UpdateHistoryEntry>[
      entry,
      ...existing,
    ].take(maxHistoryEntries).toList(growable: false);

    await _settingsService.setString(
      historyEntriesKey,
      jsonEncode(updated.map((e) => e.toJson()).toList(growable: false)),
    );

    if (_actionLogRepository != null) {
      try {
        await _actionLogRepository.insert(
          ActionLogEntry(
            actionType: actionType,
            targetPath: targetPath,
            undoData: jsonEncode(<String, Object?>{
              'outcome': outcome.name,
              'succeededCount': succeededCount,
              'failedCount': failedCount,
            }),
            status: outcome == UpdateHistoryOutcome.failed ||
                    outcome == UpdateHistoryOutcome.cancelled
                ? ActionLogStatus.failed
                : ActionLogStatus.applied,
            createdAt: timestamp,
          ),
        );
      } catch (_) {
        // Action log failure should not break update completion.
      }
    }
  }

  static int _compareUpdates(PendingUpdate a, PendingUpdate b) {
    if (a.isSecurity != b.isSecurity) {
      return a.isSecurity ? -1 : 1;
    }
    if (a.requiresRestart != b.requiresRestart) {
      return a.requiresRestart ? -1 : 1;
    }
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (byName != 0) {
      return byName;
    }
    return a.source.index.compareTo(b.source.index);
  }

  static String _errorMessage(String prefix, CommandOutput output) {
    final detail = output.stderr.trim().isNotEmpty
        ? output.stderr.trim().split('\n').first.trim()
        : 'Exit code ${output.exitCode}';
    return '$prefix: $detail';
  }
}

class _SourceCheckResult {
  const _SourceCheckResult({
    required this.status,
    this.updates = const <PendingUpdate>[],
  });

  final SourceCheckStatus status;
  final List<PendingUpdate> updates;
}
