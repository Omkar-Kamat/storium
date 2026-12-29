import 'dart:io';

import 'package:storage_keeper/core/auth/auth.dart';
import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/applications/data/application_parsers.dart';
import 'package:storage_keeper/features/applications/domain/application_models.dart';
import 'package:storage_keeper/features/applications/domain/application_service.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';
import 'package:storage_keeper/features/updates/data/update_command_validator.dart';

/// Pure-Dart [ApplicationService] inventorying APT, Snap, Flatpak, and indexed
/// AppImage applications on Linux (`APP-01`–`APP-10`).
class LocalApplicationService implements ApplicationService {
  /// Creates a [LocalApplicationService].
  LocalApplicationService({
    required this._settingsService,
    required this._adminSessionService,
    this._unifiedIndexRepository,
    this._safeTrashService,
    this._actionLogRepository,
    SafetyPolicy? safetyPolicy,
    this._commandRunner = const ProcessUpdateCommandRunner(),
    this._rebootStatusReader = const LinuxRebootStatusReader(),
    Map<String, int> Function()? snapFileSizeReader,
    DateTime Function()? clock,
  })  : _safetyPolicy = safetyPolicy ??
            DefaultSafetyPolicy(settingsService: _settingsService),
        _snapFileSizeReader = snapFileSizeReader ?? _defaultReadSnapSizes,
        _clock = clock ?? DateTime.now;

  static const int _minFreeBytesWarning = 500 * 1024 * 1024;
  static const int _minFreeBytesRequired = 50 * 1024 * 1024;

  static const String _nativeRollbackNotice =
      'Native package removal cannot be automatically rolled back by Storium. '
      'If you remove an app by mistake, reinstall it from its package source.';

  static const String _appImageRollbackNotice =
      'This AppImage will be moved to Storium Recovery. You can restore it '
      'from Activity > Recovery; disk space is not freed until Recovery is purged.';

  final SettingsService _settingsService;
  final AdminSessionService _adminSessionService;
  final UnifiedIndexRepository? _unifiedIndexRepository;
  final SafeTrashService? _safeTrashService;
  final ActionLogRepository? _actionLogRepository;
  final SafetyPolicy _safetyPolicy;
  final UpdateCommandRunner _commandRunner;
  final RebootStatusReader _rebootStatusReader;
  final Map<String, int> Function() _snapFileSizeReader;
  final DateTime Function() _clock;

  @override
  Future<ApplicationInventorySnapshot> loadInventory() async {
    final results = await Future.wait<({
      List<InstalledApplication> apps,
      AppSourceStatus status,
    })>([
      _loadAptApps(),
      _loadSnapApps(),
      _loadFlatpakApps(),
      _loadAppImageApps(),
    ]);

    final rawApps = <InstalledApplication>[
      for (final result in results) ...result.apps,
    ];
    final detected = ApplicationParsers.detectMultiFormatApps(rawApps);
    final sorted = List<InstalledApplication>.from(detected.apps)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return ApplicationInventorySnapshot(
      apps: List<InstalledApplication>.unmodifiable(sorted),
      sourceStatuses: results.map((r) => r.status).toList(growable: false),
      multiFormatGroups: detected.groups,
      checkedAt: _clock().toUtc(),
    );
  }

  Future<({List<InstalledApplication> apps, AppSourceStatus status})>
      _loadAptApps() async {
    final manualOut = await _commandRunner.run('apt-mark', ['showmanual']);
    final manualPackages = manualOut.exitCode == 0
        ? manualOut.stdout
            .split('\n')
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .toSet()
        : const <String>{};

    final dpkgOut = await _commandRunner.run('dpkg-query', [
      '-W',
      r'-f=${Package}\t${Version}\t${Installed-Size}\t${Status}\t${Section}\t${binary:Summary}\n',
    ]);
    if (dpkgOut.executableMissing) {
      return (
        apps: const <InstalledApplication>[],
        status: const AppSourceStatus(
          source: AppPackageSource.apt,
          available: false,
          appCount: 0,
          errorMessage: 'APT / dpkg-query is not available on this system.',
        ),
      );
    }
    if (dpkgOut.exitCode != 0) {
      return (
        apps: const <InstalledApplication>[],
        status: AppSourceStatus(
          source: AppPackageSource.apt,
          available: false,
          appCount: 0,
          errorMessage: dpkgOut.stderr.trim().isNotEmpty
              ? dpkgOut.stderr.trim()
              : 'Could not query APT packages.',
        ),
      );
    }

    final apps = ApplicationParsers.parseDpkgQuery(
      dpkgOut.stdout,
      manualPackages: manualPackages,
    );
    return (
      apps: apps,
      status: AppSourceStatus(
        source: AppPackageSource.apt,
        available: true,
        appCount: apps.length,
      ),
    );
  }

  Future<({List<InstalledApplication> apps, AppSourceStatus status})>
      _loadSnapApps() async {
    final out = await _commandRunner.run('snap', ['list']);
    if (out.executableMissing) {
      return (
        apps: const <InstalledApplication>[],
        status: const AppSourceStatus(
          source: AppPackageSource.snap,
          available: false,
          appCount: 0,
          errorMessage: 'Snap is not installed on this system.',
        ),
      );
    }
    if (out.exitCode != 0) {
      return (
        apps: const <InstalledApplication>[],
        status: AppSourceStatus(
          source: AppPackageSource.snap,
          available: false,
          appCount: 0,
          errorMessage: out.stderr.trim().isNotEmpty
              ? out.stderr.trim()
              : 'Could not list installed Snap packages.',
        ),
      );
    }

    final snapSizes = _snapFileSizeReader();
    final apps = ApplicationParsers.parseSnapList(
      out.stdout,
      snapFileSizes: snapSizes,
    );
    return (
      apps: apps,
      status: AppSourceStatus(
        source: AppPackageSource.snap,
        available: true,
        appCount: apps.length,
      ),
    );
  }

  Future<({List<InstalledApplication> apps, AppSourceStatus status})>
      _loadFlatpakApps() async {
    final out = await _commandRunner.run('flatpak', [
      'list',
      '--app',
      '--columns=application,name,version,origin,installation,size',
    ]);
    if (out.executableMissing) {
      return (
        apps: const <InstalledApplication>[],
        status: const AppSourceStatus(
          source: AppPackageSource.flatpak,
          available: false,
          appCount: 0,
          errorMessage: 'Flatpak is not installed on this system.',
        ),
      );
    }
    if (out.exitCode != 0) {
      return (
        apps: const <InstalledApplication>[],
        status: AppSourceStatus(
          source: AppPackageSource.flatpak,
          available: false,
          appCount: 0,
          errorMessage: out.stderr.trim().isNotEmpty
              ? out.stderr.trim()
              : 'Could not list installed Flatpak applications.',
        ),
      );
    }

    final apps = ApplicationParsers.parseFlatpakList(out.stdout);
    return (
      apps: apps,
      status: AppSourceStatus(
        source: AppPackageSource.flatpak,
        available: true,
        appCount: apps.length,
      ),
    );
  }

  Future<({List<InstalledApplication> apps, AppSourceStatus status})>
      _loadAppImageApps() async {
    final repo = _unifiedIndexRepository;
    if (repo == null) {
      return (
        apps: const <InstalledApplication>[],
        status: const AppSourceStatus(
          source: AppPackageSource.appimage,
          available: false,
          appCount: 0,
          errorMessage: 'Unified file index is not connected for AppImage discovery.',
        ),
      );
    }

    try {
      final page = await repo.queryEntriesKeyset(
        const IndexEntryQuery(
          nameSuffix: '.appimage',
          entryKind: IndexEntryKind.file,
        ),
        limit: 200,
      );
      final apps = page.items
          .map(ApplicationParsers.parseAppImageEntry)
          .toList(growable: false);
      return (
        apps: apps,
        status: AppSourceStatus(
          source: AppPackageSource.appimage,
          available: true,
          appCount: apps.length,
        ),
      );
    } catch (error) {
      return (
        apps: const <InstalledApplication>[],
        status: AppSourceStatus(
          source: AppPackageSource.appimage,
          available: false,
          appCount: 0,
          errorMessage: 'Could not query indexed AppImage files: $error',
        ),
      );
    }
  }

  @override
  Future<ApplicationRemovalPreview> previewRemoval(
    InstalledApplication app,
  ) async {
    switch (app.source) {
      case AppPackageSource.apt:
        if (!UpdateCommandValidator.isValidAptPackage(app.packageName)) {
          return ApplicationRemovalPreview(
            app: app,
            affectedPackages: const <String>[],
            consequences: const <String>['Invalid APT package identifier.'],
            rollbackNotice: _nativeRollbackNotice,
            isBlocked: true,
            blockReason: 'Invalid APT package identifier.',
          );
        }
        final simOut = await _commandRunner.run(
          'apt-get',
          ['remove', '--simulate', '--', app.packageName],
        );
        if (simOut.executableMissing) {
          return ApplicationRemovalPreview(
            app: app,
            affectedPackages: const <String>[],
            consequences: const <String>[
              'apt-get is not available to simulate dependency impact.',
            ],
            rollbackNotice: _nativeRollbackNotice,
            estimatedFreedBytes: app.attributableBytes,
          );
        }
        if (simOut.exitCode != 0) {
          final err = simOut.stderr.trim();
          return ApplicationRemovalPreview(
            app: app,
            affectedPackages: const <String>[],
            consequences: <String>[
              if (err.isNotEmpty) err else 'Could not simulate APT removal.',
            ],
            rollbackNotice: _nativeRollbackNotice,
            isBlocked: err.toLowerCase().contains('essential'),
            blockReason: err.toLowerCase().contains('essential')
                ? 'Essential system package cannot be removed safely.'
                : null,
          );
        }
        final parsed = ApplicationParsers.parseAptSimulateRemove(simOut.stdout);
        final extraDeps = parsed.affectedPackages
            .where((pkg) => pkg != app.packageName)
            .toList(growable: false);
        final consequences = <String>[
          'Removes ${app.packageName} using APT (keeps system configuration files).',
          if (extraDeps.isNotEmpty)
            'Also removes ${extraDeps.length} dependent package(s): ${extraDeps.take(6).join(', ')}${extraDeps.length > 6 ? '…' : ''}.',
          'User files and personal settings in your home folder are left untouched.',
        ];
        return ApplicationRemovalPreview(
          app: app,
          affectedPackages: parsed.affectedPackages,
          consequences: consequences,
          rollbackNotice: _nativeRollbackNotice,
          estimatedFreedBytes: parsed.freedBytes ?? app.attributableBytes,
        );

      case AppPackageSource.snap:
        return ApplicationRemovalPreview(
          app: app,
          affectedPackages: <String>[app.packageName],
          consequences: <String>[
            'Removes the ${app.packageName} Snap package via snap remove.',
            'Snap automatically saves a snapshot of app data by default (unless Snap snapshots are disabled).',
            if (app.isSystemPackage)
              'Warning: this appears to be a base or shared runtime Snap used by other Snaps.',
          ],
          rollbackNotice: _nativeRollbackNotice,
          estimatedFreedBytes: app.attributableBytes,
        );

      case AppPackageSource.flatpak:
        final scopeFlag = app.isFlatpakUserInstall ? '--user' : '--system';
        final dryOut = await _commandRunner.run('flatpak', [
          'uninstall',
          scopeFlag,
          '--noninteractive',
          '--assumeno',
          '--',
          app.packageName,
        ]);
        final extraConsequences = <String>[
          'Uninstalls ${app.name} (${app.sourceDetail}).',
          'Shared Flatpak runtimes are kept if other applications still need them.',
          if (app.isFlatpakUserInstall)
            'User-scoped Flatpak: no administrator password required.',
        ];
        if (dryOut.exitCode == 0 && dryOut.stdout.trim().isNotEmpty) {
          extraConsequences.add(
            'Flatpak preview checked; review any listed extensions before confirming.',
          );
        }
        return ApplicationRemovalPreview(
          app: app,
          affectedPackages: <String>[app.packageName],
          consequences: extraConsequences,
          rollbackNotice: _nativeRollbackNotice,
          estimatedFreedBytes: app.attributableBytes,
        );

      case AppPackageSource.appimage:
        return ApplicationRemovalPreview(
          app: app,
          affectedPackages: const <String>[],
          consequences: <String>[
            'Moves ${app.packageName} to Storium Recovery instead of permanently deleting it.',
            'Desktop shortcuts or AppImageLauncher entries (if any) are not modified.',
          ],
          rollbackNotice: _appImageRollbackNotice,
          estimatedFreedBytes: app.attributableBytes,
        );
    }
  }

  @override
  Future<MaintenancePrerequisiteStatus> checkPrerequisites(
    List<InstalledApplication> apps,
  ) async {
    final warnings = <String>[];
    final blockingReasons = <String>[];

    final isReadOnly = await _safetyPolicy.isReadOnlyMode();
    if (isReadOnly) {
      blockingReasons.add(
        'Read-Only Mode is active. Disable Read-Only Mode in Settings before removing applications.',
      );
    }

    int? freeRootBytes;
    var hasSufficientSpace = true;
    final dfOut = await _commandRunner.run('df', ['-Pk', '/']);
    if (dfOut.exitCode == 0) {
      freeRootBytes = ApplicationParsers.parseDfAvailableBytes(dfOut.stdout);
      if (freeRootBytes != null) {
        if (freeRootBytes < _minFreeBytesRequired &&
            apps.any((a) => a.source != AppPackageSource.appimage)) {
          hasSufficientSpace = false;
          blockingReasons.add(
            'Less than 50 MB free on /. Free a little space before running package-manager changes.',
          );
        } else if (freeRootBytes < _minFreeBytesWarning) {
          warnings.add(
            'Low disk space on / (under 500 MB free). Snapshots or package metadata updates may fail.',
          );
        }
      }
    }

    var isLocked = false;
    String? lockReason;

    if (apps.any((a) => a.source == AppPackageSource.apt)) {
      final fuserOut = await _commandRunner.run('fuser', [
        '/var/lib/dpkg/lock-frontend',
        '/var/lib/dpkg/lock',
        '/var/lib/apt/lists/lock',
        '/var/cache/apt/archives/lock',
      ]);
      if (!fuserOut.executableMissing && fuserOut.exitCode == 0) {
        isLocked = true;
        lockReason =
            'Another APT or dpkg process is currently running. Wait for it to finish and try again.';
        blockingReasons.add(lockReason);
      }
    }

    if (!isLocked && apps.any((a) => a.source == AppPackageSource.snap)) {
      final snapChanges = await _commandRunner.run('snap', ['changes']);
      if (snapChanges.exitCode == 0 &&
          snapChanges.stdout.contains(RegExp(r'\bDoing\b'))) {
        isLocked = true;
        lockReason =
            'Snap currently has a change in progress. Wait for it to finish and try again.';
        blockingReasons.add(lockReason);
      }
    }

    var helperAvailable = true;
    if (apps.any((a) => a.requiresAdminForRemoval)) {
      helperAvailable =
          _adminSessionService.currentStatus.state != AdminSessionState.unavailable;
      if (!helperAvailable) {
        warnings.add(
          'System maintenance helper is not installed; Storium will fall back to per-operation pkexec prompts.',
        );
      }
    }

    return MaintenancePrerequisiteStatus(
      freeRootBytes: freeRootBytes,
      hasSufficientSpace: hasSufficientSpace,
      isPackageSystemLocked: isLocked,
      lockReason: lockReason,
      isReadOnlyMode: isReadOnly,
      helperAvailable: helperAvailable,
      warnings: List<String>.unmodifiable(warnings),
      blockingReasons: List<String>.unmodifiable(blockingReasons),
    );
  }

  @override
  Future<ApplicationBatchRemovalResult> removeApplications(
    List<InstalledApplication> apps, {
    void Function(String line)? onLogLine,
    void Function(int completed, int total, InstalledApplication current)?
        onProgress,
  }) async {
    if (apps.isEmpty) {
      return const ApplicationBatchRemovalResult(
        outcomes: <ApplicationRemovalOutcome>[],
        cancelled: false,
        rebootRequired: false,
        summaryMessage: 'No applications selected for removal.',
      );
    }

    if (await _safetyPolicy.isReadOnlyMode()) {
      return ApplicationBatchRemovalResult(
        outcomes: apps
            .map(
              (app) => ApplicationRemovalOutcome(
                app: app,
                succeeded: false,
                message: 'Blocked by Read-Only Mode.',
                failureKind: AdminAuthFailureKind.accessDenied,
                recoveryGuidance:
                    'Disable Read-Only Mode in Settings when you are ready to make changes.',
              ),
            )
            .toList(growable: false),
        cancelled: false,
        rebootRequired: false,
        summaryMessage: 'Removal blocked because Read-Only Mode is active.',
      );
    }

    final privilegedApps =
        apps.where((a) => a.requiresAdminForRemoval).toList(growable: false);
    final privilegedRequests = <InstalledApplication, PrivilegedOperationRequest>{};
    for (final app in privilegedApps) {
      final req = _buildPrivilegedRequest(app);
      if (req != null) {
        privilegedRequests[app] = req;
      }
    }

    final plan = MaintenancePlan(
      requests: privilegedRequests.values.toList(growable: false),
      summary:
          'Remove ${privilegedRequests.length} application(s) via native package managers.',
    );

    final outcomes = <ApplicationRemovalOutcome>[];
    var cancelled = false;
    var completed = 0;

    for (final app in apps) {
      onProgress?.call(completed, apps.length, app);

      if (app.source == AppPackageSource.appimage) {
        outcomes.add(await _removeAppImage(app, onLogLine: onLogLine));
        completed++;
        continue;
      }

      if (app.source == AppPackageSource.flatpak && app.isFlatpakUserInstall) {
        outcomes.add(await _removeUserFlatpak(app, onLogLine: onLogLine));
        completed++;
        continue;
      }

      if (cancelled) {
        outcomes.add(
          ApplicationRemovalOutcome(
            app: app,
            succeeded: false,
            message: 'Skipped after administrator authentication was cancelled.',
            failureKind: AdminAuthFailureKind.cancelled,
          ),
        );
        completed++;
        continue;
      }

      final request = privilegedRequests[app];
      if (request == null) {
        outcomes.add(
          ApplicationRemovalOutcome(
            app: app,
            succeeded: false,
            message: 'Invalid package identifier for ${app.name}.',
            failureKind: AdminAuthFailureKind.invalidArguments,
          ),
        );
        completed++;
        continue;
      }

      onLogLine?.call('Removing ${app.name} (${app.sourceDetail})...');
      final execResult = await _adminSessionService.executePlanStep(
        plan: plan,
        request: request,
        onLogLine: onLogLine,
      );

      if (execResult.exitCode == 0 &&
          execResult.failureKind == AdminAuthFailureKind.none) {
        await _recordActionLog(
          actionType: 'app_remove_${app.source.wireName}',
          targetPath: app.packageName,
          status: ActionLogStatus.applied,
        );
        outcomes.add(
          ApplicationRemovalOutcome(
            app: app,
            succeeded: true,
            message: 'Removed ${app.name} (${app.sourceDetail}).',
          ),
        );
      } else {
        if (execResult.failureKind == AdminAuthFailureKind.cancelled) {
          cancelled = true;
        }
        outcomes.add(
          ApplicationRemovalOutcome(
            app: app,
            succeeded: false,
            message: execResult.errorMessage ?? 'Failed to remove ${app.name}.',
            failureKind: execResult.failureKind,
            recoveryGuidance: _guidanceForFailure(
              execResult.failureKind,
              app.source,
            ),
          ),
        );
      }
      completed++;
    }

    final rebootStatus = await _rebootStatusReader.readRebootStatus();
    final succeededCount = outcomes.where((o) => o.succeeded).length;
    final failedCount = outcomes.length - succeededCount;

    final summaryMessage = cancelled
        ? 'Administrator authentication was cancelled. $succeededCount removed, $failedCount skipped or failed.'
        : failedCount == 0
            ? 'Successfully removed $succeededCount application(s).'
            : '$succeededCount removed, $failedCount failed. Review recovery guidance below.';

    return ApplicationBatchRemovalResult(
      outcomes: List<ApplicationRemovalOutcome>.unmodifiable(outcomes),
      cancelled: cancelled,
      rebootRequired: rebootStatus.rebootRequired,
      summaryMessage: summaryMessage,
    );
  }

  PrivilegedOperationRequest? _buildPrivilegedRequest(InstalledApplication app) {
    switch (app.source) {
      case AppPackageSource.apt:
        if (!UpdateCommandValidator.isValidAptPackage(app.packageName)) {
          return null;
        }
        return PrivilegedOperationRequest(
          operationId: PrivilegedOperationId.aptRemove,
          label: 'Remove APT package ${app.packageName}',
          payload: <String, Object?>{
            'packages': <String>[app.packageName],
          },
        );
      case AppPackageSource.snap:
        if (!UpdateCommandValidator.isValidSnapName(app.packageName)) {
          return null;
        }
        return PrivilegedOperationRequest(
          operationId: PrivilegedOperationId.snapRemove,
          label: 'Remove Snap ${app.packageName}',
          payload: <String, Object?>{
            'snaps': <String>[app.packageName],
          },
        );
      case AppPackageSource.flatpak:
        if (!UpdateCommandValidator.isValidFlatpakId(app.packageName)) {
          return null;
        }
        return PrivilegedOperationRequest(
          operationId: PrivilegedOperationId.flatpakUninstall,
          label: 'Uninstall Flatpak ${app.packageName}',
          payload: <String, Object?>{
            'packages': <String>[app.packageName],
          },
        );
      case AppPackageSource.appimage:
        return null;
    }
  }

  Future<ApplicationRemovalOutcome> _removeUserFlatpak(
    InstalledApplication app, {
    void Function(String line)? onLogLine,
  }) async {
    if (!UpdateCommandValidator.isValidFlatpakId(app.packageName)) {
      return ApplicationRemovalOutcome(
        app: app,
        succeeded: false,
        message: 'Invalid Flatpak identifier: ${app.packageName}',
        failureKind: AdminAuthFailureKind.invalidArguments,
      );
    }
    onLogLine?.call('Uninstalling user Flatpak ${app.name}...');
    final out = await _commandRunner.runStreaming(
      'flatpak',
      ['uninstall', '--user', '-y', '--noninteractive', '--', app.packageName],
      onLine: (line) => onLogLine?.call(line),
    );
    if (out.exitCode == 0) {
      await _recordActionLog(
        actionType: 'app_remove_flatpak_user',
        targetPath: app.packageName,
        status: ActionLogStatus.applied,
      );
      return ApplicationRemovalOutcome(
        app: app,
        succeeded: true,
        message: 'Uninstalled ${app.name} (Flatpak user).',
      );
    }
    return ApplicationRemovalOutcome(
      app: app,
      succeeded: false,
      message: out.stderr.trim().isNotEmpty
          ? out.stderr.trim()
          : 'Failed to uninstall ${app.name}.',
      failureKind: AdminAuthFailureKind.commandFailed,
      recoveryGuidance: _guidanceForFailure(
        AdminAuthFailureKind.commandFailed,
        AppPackageSource.flatpak,
      ),
    );
  }

  Future<ApplicationRemovalOutcome> _removeAppImage(
    InstalledApplication app, {
    void Function(String line)? onLogLine,
  }) async {
    final path = app.installPath;
    final trash = _safeTrashService;
    if (path == null || path.isEmpty || trash == null) {
      return ApplicationRemovalOutcome(
        app: app,
        succeeded: false,
        message: 'AppImage recovery service is unavailable for ${app.name}.',
        failureKind: AdminAuthFailureKind.helperUnavailable,
      );
    }
    onLogLine?.call('Moving ${app.name} AppImage to Recovery...');
    try {
      await trash.moveToHolding(path);
      return ApplicationRemovalOutcome(
        app: app,
        succeeded: true,
        movedToRecovery: true,
        message: 'Moved ${app.name} to Recovery (restorable).',
      );
    } catch (error) {
      return ApplicationRemovalOutcome(
        app: app,
        succeeded: false,
        message: 'Could not move ${app.name} to Recovery: $error',
        failureKind: AdminAuthFailureKind.commandFailed,
      );
    }
  }

  String _guidanceForFailure(
    AdminAuthFailureKind kind,
    AppPackageSource source,
  ) {
    switch (kind) {
      case AdminAuthFailureKind.lockedPackageSystem:
        return source == AppPackageSource.apt
            ? 'Another package manager holds the APT/dpkg lock. Wait for it to finish, or run "sudo dpkg --configure -a" in a terminal if a previous update was interrupted.'
            : 'Snap has an active transaction. Wait for "snap changes" to finish before retrying.';
      case AdminAuthFailureKind.cancelled:
        return 'Authentication was cancelled. No changes were made for this item.';
      case AdminAuthFailureKind.agentUnavailable:
        return 'No Polkit authentication agent was found on this desktop session.';
      case AdminAuthFailureKind.helperUnavailable:
        return 'The Storium maintenance helper is not installed; install the Storium .deb package or use pkexec fallback.';
      case AdminAuthFailureKind.accessDenied:
        return 'Permission was denied or Read-Only Mode is active.';
      case AdminAuthFailureKind.sessionExpired:
      case AdminAuthFailureKind.sessionRevoked:
        return 'Your administrator session expired or was locked. Re-approve the plan to continue.';
      default:
        return switch (source) {
          AppPackageSource.apt =>
            'Check dependency status in terminal with "sudo apt-get check" or "sudo dpkg --configure -a".',
          AppPackageSource.snap =>
            'Check "snap changes" in a terminal for details.',
          AppPackageSource.flatpak =>
            'Check "flatpak repair" in a terminal if Flatpak metadata is damaged.',
          AppPackageSource.appimage =>
            'Verify file permissions and that the file still exists at its indexed path.',
        };
    }
  }

  Future<void> _recordActionLog({
    required String actionType,
    required String targetPath,
    required ActionLogStatus status,
  }) async {
    final repo = _actionLogRepository;
    if (repo == null) {
      return;
    }
    try {
      await repo.insert(
        ActionLogEntry(
          actionType: actionType,
          targetPath: targetPath,
          undoData: '',
          status: status,
          createdAt: _clock().toUtc(),
        ),
      );
    } catch (_) {
      // Non-fatal logging failure should not hide package-manager outcome.
    }
  }

  static Map<String, int> _defaultReadSnapSizes() {
    final dir = Directory('/var/lib/snapd/snaps');
    if (!dir.existsSync()) {
      return const <String, int>{};
    }
    final sizes = <String, int>{};
    try {
      for (final entity in dir.listSync()) {
        if (entity is! File || !entity.path.endsWith('.snap')) {
          continue;
        }
        final fileName = entity.path.split('/').last;
        final idx = fileName.lastIndexOf('_');
        if (idx <= 0) {
          continue;
        }
        final snapName = fileName.substring(0, idx);
        final length = entity.lengthSync();
        final current = sizes[snapName] ?? 0;
        if (length > current) {
          sizes[snapName] = length;
        }
      }
    } catch (_) {
      return const <String, int>{};
    }
    return sizes;
  }

  /// Unused directly; kept for consistent constructor signature with other services.
  SettingsService get settingsService => _settingsService;
}
