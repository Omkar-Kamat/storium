import 'dart:convert';
import 'dart:io';

import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/developer/data/dependency_command_runner.dart';
import 'package:storage_keeper/features/developer/data/dependency_parsers.dart';
import 'package:storage_keeper/features/developer/domain/dependency_manager_service.dart';
import 'package:storage_keeper/features/developer/domain/dependency_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// Injectable lookup returning shared local cache bytes for a package.
typedef SharedCacheSizeLookup = Future<int> Function(
  ProjectType ecosystem,
  String packageName,
);

/// Local implementation of [DependencyManagerService] that delegates process
/// execution to [DependencyProcessRunner] and output parsing to
/// [DependencyParsers].
class LocalDependencyManagerService implements DependencyManagerService {
  /// Creates a [LocalDependencyManagerService].
  LocalDependencyManagerService({
    required ActionLogRepository actionLogRepository,
    DependencyProcessRunner? commandRunner,
    SharedCacheSizeLookup? cacheSizeLookup,
    DateTime Function()? clock,
    SettingsService? settingsService,
    SafetyPolicy? safetyPolicy,
  }) : this._(
          actionLogRepository: actionLogRepository,
          commandRunner: commandRunner,
          cacheSizeLookup: cacheSizeLookup,
          clock: clock,
          settingsService: settingsService,
          safetyPolicy: safetyPolicy,
        );

  LocalDependencyManagerService._({
    required this._actionLogRepository,
    DependencyProcessRunner? commandRunner,
    SharedCacheSizeLookup? cacheSizeLookup,
    DateTime Function()? clock,
    SettingsService? settingsService,
    SafetyPolicy? safetyPolicy,
  })  : _commandRunner = commandRunner ?? defaultDependencyProcessRunner,
        _cacheSizeLookup = cacheSizeLookup ?? _defaultSharedCacheSizeLookup,
        _clock = clock ?? DateTime.now,
        _safetyPolicy = safetyPolicy ??
            DefaultSafetyPolicy(settingsService: settingsService);

  final ActionLogRepository _actionLogRepository;
  final DependencyProcessRunner _commandRunner;
  final SharedCacheSizeLookup _cacheSizeLookup;
  final DateTime Function() _clock;
  final SafetyPolicy _safetyPolicy;

  @override
  Future<ProjectDependencyReport> inspectProject(GitRepoInfo repo) async {
    final repoDir = Directory(repo.path);
    final entries = await _listTopLevelEntries(repoDir);
    final isFlutter = await _detectIsFlutterProject(repo.path, entries);
    final files = DependencyParsers.detectDependencyFiles(
      ecosystem: repo.projectType,
      entryNames: entries,
      isFlutterProject: isFlutter,
    );

    if (!files.hasManifestOrLockfile ||
        repo.projectType == ProjectType.other) {
      return ProjectDependencyReport(
        repo: repo,
        files: files,
        dependencies: const <ProjectDependency>[],
        advisories: const <SecurityAdvisory>[],
        outdatedToolStatus: ToolExecutionStatus.unsupported,
        auditToolStatus: ToolExecutionStatus.unsupported,
        licenseToolStatus: ToolExecutionStatus.unsupported,
        scannedAt: _clock(),
      );
    }

    final outdatedResult = await _inspectOutdated(repo, files);
    final auditResult = await _inspectAudit(repo, files);
    final licenseResult = await _inspectLicenses(repo, files);

    final mergedDeps = _mergeDependencies(
      base: outdatedResult.dependencies,
      licenses: licenseResult.licenses,
      advisories: auditResult.advisories,
    );

    return ProjectDependencyReport(
      repo: repo,
      files: files,
      dependencies: mergedDeps,
      advisories: auditResult.advisories,
      outdatedToolStatus: outdatedResult.status,
      auditToolStatus: auditResult.status,
      licenseToolStatus: licenseResult.status,
      scannedAt: _clock(),
      errorMessage: outdatedResult.errorMessage,
    );
  }

  @override
  Future<List<ProjectDependencyReport>> inspectAllProjects(
    List<GitRepoInfo> repos, {
    DependencyScanProgressCallback? onProgress,
  }) async {
    final reports = <ProjectDependencyReport>[];
    for (var i = 0; i < repos.length; i++) {
      final repo = repos[i];
      onProgress?.call(i, repos.length, repo.name);
      reports.add(await inspectProject(repo));
    }
    onProgress?.call(repos.length, repos.length, '');
    return reports;
  }

  @override
  Future<List<CrossProjectPackageUsage>> buildCrossProjectSummary(
    List<ProjectDependencyReport> reports,
  ) async {
    final grouped = <(ProjectType, String), Map<String, String>>{};
    for (final report in reports) {
      for (final dep in report.dependencies) {
        final key = (report.files.ecosystem, dep.name);
        final map = grouped.putIfAbsent(key, () => <String, String>{});
        map[report.repo.name] = dep.currentVersion ?? 'unknown';
      }
    }

    final usages = <CrossProjectPackageUsage>[];
    for (final entry in grouped.entries) {
      if (entry.value.length < 2) {
        continue;
      }
      final cacheBytes = await _cacheSizeLookup(
        entry.key.$1,
        entry.key.$2,
      );
      usages.add(
        CrossProjectPackageUsage(
          packageName: entry.key.$2,
          ecosystem: entry.key.$1,
          versionsByProject: Map<String, String>.unmodifiable(entry.value),
          sharedCacheBytes: cacheBytes,
        ),
      );
    }

    usages.sort((a, b) {
      final byCount = b.projectCount.compareTo(a.projectCount);
      if (byCount != 0) {
        return byCount;
      }
      final byCache = b.sharedCacheBytes.compareTo(a.sharedCacheBytes);
      if (byCache != 0) {
        return byCache;
      }
      return a.packageName.compareTo(b.packageName);
    });
    return usages;
  }

  @override
  Future<DependencyUpdateResult> updateDependencyOnNewBranch({
    required GitRepoInfo repo,
    required ProjectDependency dependency,
    String? targetVersion,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.developer,
      targetPath: repo.path,
    );
    final statusResult = await _commandRunner(
      'git',
      const ['status', '--porcelain'],
      workingDirectory: repo.path,
    );
    if (statusResult.missingTool || statusResult.exitCode != 0) {
      return DependencyUpdateResult(
        repoPath: repo.path,
        packageName: dependency.name,
        targetVersion: targetVersion ?? dependency.latestVersion,
        succeeded: false,
        refusalReason:
            'Could not verify Git working tree status: ${statusResult.stderr}',
      );
    }
    if (DependencyParsers.isWorkingTreeDirty(statusResult.stdout)) {
      return DependencyUpdateResult(
        repoPath: repo.path,
        packageName: dependency.name,
        targetVersion: targetVersion ?? dependency.latestVersion,
        succeeded: false,
        refusalReason:
            'Working tree has uncommitted changes. Commit or stash your changes before updating a dependency.',
      );
    }

    final branchResult = await _commandRunner(
      'git',
      const ['rev-parse', '--abbrev-ref', 'HEAD'],
      workingDirectory: repo.path,
    );
    final previousBranch = branchResult.stdout.trim();
    if (branchResult.exitCode != 0 ||
        previousBranch.isEmpty ||
        previousBranch == 'HEAD') {
      return DependencyUpdateResult(
        repoPath: repo.path,
        packageName: dependency.name,
        targetVersion: targetVersion ?? dependency.latestVersion,
        succeeded: false,
        refusalReason:
            'Repository is in detached HEAD state. Check out a branch first.',
      );
    }

    final desiredVersion = targetVersion ?? dependency.latestVersion;
    var branchName = DependencyParsers.buildUpdateBranchName(
      dependency.name,
      desiredVersion,
    );
    final checkBranch = await _commandRunner(
      'git',
      ['rev-parse', '--verify', branchName],
      workingDirectory: repo.path,
    );
    if (checkBranch.exitCode == 0) {
      branchName = '$branchName-${_clock().millisecondsSinceEpoch}';
    }

    final checkoutResult = await _commandRunner(
      'git',
      ['checkout', '-b', branchName],
      workingDirectory: repo.path,
    );
    if (checkoutResult.exitCode != 0) {
      return DependencyUpdateResult(
        repoPath: repo.path,
        packageName: dependency.name,
        targetVersion: desiredVersion,
        previousBranch: previousBranch,
        succeeded: false,
        errorMessage:
            'Failed to create branch $branchName: ${checkoutResult.stderr}',
      );
    }

    final entries = await _listTopLevelEntries(Directory(repo.path));
    final isFlutter = await _detectIsFlutterProject(repo.path, entries);
    final files = DependencyParsers.detectDependencyFiles(
      ecosystem: repo.projectType,
      entryNames: entries,
      isFlutterProject: isFlutter,
    );

    final updateSpec = _buildUpdateCommand(
      files: files,
      packageName: dependency.name,
      targetVersion: desiredVersion,
    );
    if (updateSpec == null) {
      await _safeRestoreBranch(repo.path, previousBranch, branchName);
      return DependencyUpdateResult(
        repoPath: repo.path,
        packageName: dependency.name,
        targetVersion: desiredVersion,
        previousBranch: previousBranch,
        succeeded: false,
        refusalReason:
            'Automated dependency updates are not supported for ${files.packageManagerLabel}.',
      );
    }

    final updateCmdResult = await _commandRunner(
      updateSpec.$1,
      updateSpec.$2,
      workingDirectory: repo.path,
    );
    final updateCommandStr = '${updateSpec.$1} ${updateSpec.$2.join(' ')}';

    final diffResult = await _commandRunner(
      'git',
      const ['diff'],
      workingDirectory: repo.path,
    );

    final testSpec = _buildTestCommand(files);
    bool? testsPassed;
    var testOutput = '';
    String? testCommandStr;
    if (testSpec != null) {
      testCommandStr = '${testSpec.$1} ${testSpec.$2.join(' ')}';
      final testRes = await _commandRunner(
        testSpec.$1,
        testSpec.$2,
        workingDirectory: repo.path,
      );
      testsPassed = !testRes.missingTool && testRes.exitCode == 0;
      testOutput = [
        if (testRes.stdout.trim().isNotEmpty) testRes.stdout.trim(),
        if (testRes.stderr.trim().isNotEmpty) testRes.stderr.trim(),
      ].join('\n');
    }

    final succeeded = !updateCmdResult.missingTool && updateCmdResult.exitCode == 0;
    await _actionLogRepository.insert(
      ActionLogEntry(
        actionType: 'dependency_update',
        targetPath: repo.path,
        destinationPath: branchName,
        undoData: jsonEncode(<String, Object?>{
          'package': dependency.name,
          'branchName': branchName,
          'previousBranch': previousBranch,
        }),
        status: succeeded ? ActionLogStatus.applied : ActionLogStatus.failed,
        createdAt: _clock().toUtc(),
      ),
    );

    return DependencyUpdateResult(
      repoPath: repo.path,
      packageName: dependency.name,
      targetVersion: desiredVersion,
      succeeded: succeeded,
      branchName: branchName,
      previousBranch: previousBranch,
      updateCommand: updateCommandStr,
      testCommand: testCommandStr,
      testsPassed: testsPassed,
      testOutput: testOutput,
      gitDiff: diffResult.stdout,
      errorMessage: succeeded
          ? null
          : (updateCmdResult.stderr.trim().isNotEmpty
              ? updateCmdResult.stderr.trim()
              : updateCmdResult.stdout.trim()),
    );
  }

  @override
  Future<DependencyUpdateResult> revertDependencyUpdate({
    required GitRepoInfo repo,
    required DependencyUpdateResult previousResult,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.restore,
      targetPath: repo.path,
    );
    final branchName = previousResult.branchName;
    final previousBranch = previousResult.previousBranch;
    if (branchName == null || previousBranch == null) {
      return previousResult.copyWith(
        errorMessage: 'Missing branch metadata required to revert.',
      );
    }

    final ok = await _safeRestoreBranch(repo.path, previousBranch, branchName);
    if (!ok) {
      return previousResult.copyWith(
        errorMessage:
            'Could not revert branch $branchName back to $previousBranch.',
      );
    }

    await _actionLogRepository.insert(
      ActionLogEntry(
        actionType: 'dependency_revert',
        targetPath: repo.path,
        destinationPath: previousBranch,
        undoData: jsonEncode(<String, Object?>{
          'package': previousResult.packageName,
          'deletedBranch': branchName,
        }),
        createdAt: _clock().toUtc(),
      ),
    );

    return previousResult.copyWith(reverted: true);
  }

  Future<bool> _safeRestoreBranch(
    String repoPath,
    String previousBranch,
    String tempBranch,
  ) async {
    final headResult = await _commandRunner(
      'git',
      const ['rev-parse', '--abbrev-ref', 'HEAD'],
      workingDirectory: repoPath,
    );
    if (headResult.exitCode != 0 || headResult.stdout.trim() != tempBranch) {
      return false;
    }

    await _commandRunner(
      'git',
      const ['reset', '--hard', 'HEAD'],
      workingDirectory: repoPath,
    );
    final checkout = await _commandRunner(
      'git',
      ['checkout', previousBranch],
      workingDirectory: repoPath,
    );
    if (checkout.exitCode != 0) {
      return false;
    }
    await _commandRunner(
      'git',
      ['branch', '-D', '--', tempBranch],
      workingDirectory: repoPath,
    );
    return true;
  }

  Future<_OutdatedInspection> _inspectOutdated(
    GitRepoInfo repo,
    DependencyFileInfo files,
  ) async {
    switch (files.ecosystem) {
      case ProjectType.flutterDart:
        final exe = files.isFlutterProject ? 'flutter' : 'dart';
        final res = await _commandRunner(
          exe,
          const ['pub', 'outdated', '--json'],
          workingDirectory: repo.path,
        );
        if (res.missingTool) {
          return _fallbackManifestOutdated(
            repo.path,
            files,
            ToolExecutionStatus.missingTool,
            '$exe is not installed.',
          );
        }
        final parsed = DependencyParsers.parsePubOutdatedJson(res.stdout);
        if (parsed.isEmpty && res.exitCode != 0) {
          return _fallbackManifestOutdated(
            repo.path,
            files,
            ToolExecutionStatus.error,
            res.stderr.trim().isNotEmpty ? res.stderr.trim() : null,
          );
        }
        return _OutdatedInspection(
          dependencies: parsed.isNotEmpty
              ? parsed
              : await _readManifestFallback(repo.path, files),
          status: ToolExecutionStatus.ok,
        );

      case ProjectType.node:
        final pm = files.packageManagerLabel;
        final res = await _commandRunner(
          pm,
          const ['outdated', '--json'],
          workingDirectory: repo.path,
        );
        if (res.missingTool) {
          return _fallbackManifestOutdated(
            repo.path,
            files,
            ToolExecutionStatus.missingTool,
            '$pm is not installed.',
          );
        }
        final outdated = DependencyParsers.parseNpmOutdatedJson(res.stdout);
        final manifestDeps = await _readManifestFallback(repo.path, files);
        final merged = _mergeManifestWithOutdated(manifestDeps, outdated);
        return _OutdatedInspection(
          dependencies: merged,
          status: ToolExecutionStatus.ok,
        );

      case ProjectType.rust:
        final res = await _commandRunner(
          'cargo',
          const ['outdated', '--format', 'json'],
          workingDirectory: repo.path,
        );
        if (res.missingTool || res.exitCode != 0) {
          return _fallbackManifestOutdated(
            repo.path,
            files,
            res.missingTool
                ? ToolExecutionStatus.missingTool
                : ToolExecutionStatus.error,
            res.missingTool ? 'cargo is not installed.' : null,
          );
        }
        final outdated = DependencyParsers.parseCargoOutdatedJson(res.stdout);
        final manifestDeps = await _readManifestFallback(repo.path, files);
        return _OutdatedInspection(
          dependencies: _mergeManifestWithOutdated(manifestDeps, outdated),
          status: ToolExecutionStatus.ok,
        );

      case ProjectType.go:
        final res = await _commandRunner(
          'go',
          const ['list', '-m', '-u', '-json', 'all'],
          workingDirectory: repo.path,
        );
        if (res.missingTool) {
          return _fallbackManifestOutdated(
            repo.path,
            files,
            ToolExecutionStatus.missingTool,
            'go is not installed.',
          );
        }
        final parsed = DependencyParsers.parseGoListOutdatedJson(res.stdout);
        return _OutdatedInspection(
          dependencies: parsed,
          status: res.exitCode == 0
              ? ToolExecutionStatus.ok
              : ToolExecutionStatus.error,
        );

      case ProjectType.python:
        final res = await _commandRunner(
          'pip',
          const ['list', '--outdated', '--format=json'],
          workingDirectory: repo.path,
        );
        if (res.missingTool) {
          return _fallbackManifestOutdated(
            repo.path,
            files,
            ToolExecutionStatus.missingTool,
            'pip is not installed.',
          );
        }
        final outdated = DependencyParsers.parsePipOutdatedJson(res.stdout);
        final manifestDeps = await _readManifestFallback(repo.path, files);
        return _OutdatedInspection(
          dependencies: _mergeManifestWithOutdated(manifestDeps, outdated),
          status: res.exitCode == 0
              ? ToolExecutionStatus.ok
              : ToolExecutionStatus.error,
        );

      case ProjectType.java:
          if (files.packageManagerLabel == 'maven') {
            final res = await _commandRunner(
              'mvn',
              const ['versions:display-dependency-updates', '-B'],
              workingDirectory: repo.path,
            );
            if (res.missingTool) {
              return const _OutdatedInspection(
                dependencies: <ProjectDependency>[],
                status: ToolExecutionStatus.missingTool,
                errorMessage: 'mvn is not installed.',
              );
            }
            return _OutdatedInspection(
              dependencies: DependencyParsers.parseMavenOutdatedOutput(res.stdout),
              status: res.exitCode == 0
                  ? ToolExecutionStatus.ok
                  : ToolExecutionStatus.error,
            );
          }
          return const _OutdatedInspection(
            dependencies: <ProjectDependency>[],
            status: ToolExecutionStatus.unsupported,
          );

      case ProjectType.other:
        return const _OutdatedInspection(
          dependencies: <ProjectDependency>[],
          status: ToolExecutionStatus.unsupported,
        );
    }
  }

  Future<_AuditInspection> _inspectAudit(
    GitRepoInfo repo,
    DependencyFileInfo files,
  ) async {
    switch (files.ecosystem) {
      case ProjectType.node:
        final res = await _commandRunner(
          files.packageManagerLabel,
          const ['audit', '--json'],
          workingDirectory: repo.path,
        );
        if (res.missingTool) {
          return const _AuditInspection(
            advisories: <SecurityAdvisory>[],
            status: ToolExecutionStatus.missingTool,
          );
        }
        return _AuditInspection(
          advisories: DependencyParsers.parseNpmAuditJson(res.stdout),
          status: ToolExecutionStatus.ok,
        );

      case ProjectType.rust:
        final res = await _commandRunner(
          'cargo',
          const ['audit', '--json'],
          workingDirectory: repo.path,
        );
        if (res.missingTool) {
          return const _AuditInspection(
            advisories: <SecurityAdvisory>[],
            status: ToolExecutionStatus.missingTool,
          );
        }
        return _AuditInspection(
          advisories: DependencyParsers.parseCargoAuditJson(res.stdout),
          status: ToolExecutionStatus.ok,
        );

      case ProjectType.go:
        final res = await _commandRunner(
          'govulncheck',
          const ['-json', './...'],
          workingDirectory: repo.path,
        );
        if (res.missingTool) {
          return const _AuditInspection(
            advisories: <SecurityAdvisory>[],
            status: ToolExecutionStatus.missingTool,
          );
        }
        return _AuditInspection(
          advisories: DependencyParsers.parseGovulncheckJson(res.stdout),
          status: ToolExecutionStatus.ok,
        );

      case ProjectType.python:
        final res = await _commandRunner(
          'pip-audit',
          const ['--format', 'json'],
          workingDirectory: repo.path,
        );
        if (res.missingTool) {
          return const _AuditInspection(
            advisories: <SecurityAdvisory>[],
            status: ToolExecutionStatus.missingTool,
          );
        }
        return _AuditInspection(
          advisories: DependencyParsers.parsePipAuditJson(res.stdout),
          status: ToolExecutionStatus.ok,
        );

      case ProjectType.flutterDart:
      case ProjectType.java:
      case ProjectType.other:
        return const _AuditInspection(
          advisories: <SecurityAdvisory>[],
          status: ToolExecutionStatus.unsupported,
        );
    }
  }

  Future<_LicenseInspection> _inspectLicenses(
    GitRepoInfo repo,
    DependencyFileInfo files,
  ) async {
    switch (files.ecosystem) {
      case ProjectType.node:
        final res = await _commandRunner(
          'npm',
          const ['ls', '--json', '--long', '--depth=0'],
          workingDirectory: repo.path,
        );
        if (res.missingTool) {
          return const _LicenseInspection(
            licenses: <String, String>{},
            status: ToolExecutionStatus.missingTool,
          );
        }
        final parsed = DependencyParsers.parseNpmLsJson(res.stdout);
        return _LicenseInspection(
          licenses: <String, String>{
            for (final entry in parsed.entries)
              if (entry.value.license != null) entry.key: entry.value.license!,
          },
          status: ToolExecutionStatus.ok,
        );

      case ProjectType.rust:
        final res = await _commandRunner(
          'cargo',
          const ['metadata', '--format-version', '1', '--no-deps'],
          workingDirectory: repo.path,
        );
        if (res.missingTool) {
          return const _LicenseInspection(
            licenses: <String, String>{},
            status: ToolExecutionStatus.missingTool,
          );
        }
        final parsed = DependencyParsers.parseCargoMetadataJson(res.stdout);
        return _LicenseInspection(
          licenses: <String, String>{
            for (final entry in parsed.entries)
              if (entry.value.license != null) entry.key: entry.value.license!,
          },
          status: ToolExecutionStatus.ok,
        );

      case ProjectType.flutterDart:
      case ProjectType.go:
      case ProjectType.python:
      case ProjectType.java:
      case ProjectType.other:
        return const _LicenseInspection(
          licenses: <String, String>{},
          status: ToolExecutionStatus.unsupported,
        );
    }
  }

  Future<_OutdatedInspection> _fallbackManifestOutdated(
    String repoPath,
    DependencyFileInfo files,
    ToolExecutionStatus status,
    String? errorMessage,
  ) async {
    return _OutdatedInspection(
      dependencies: await _readManifestFallback(repoPath, files),
      status: status,
      errorMessage: errorMessage,
    );
  }

  Future<List<ProjectDependency>> _readManifestFallback(
    String repoPath,
    DependencyFileInfo files,
  ) async {
    final manifest = files.manifestFile;
    if (manifest == null) {
      return const <ProjectDependency>[];
    }
    final file = File('$repoPath/$manifest');
    if (!await file.exists()) {
      return const <ProjectDependency>[];
    }
    final content = await file.readAsString();
    switch (files.ecosystem) {
      case ProjectType.flutterDart:
        return DependencyParsers.parsePubspecYamlDependencies(content);
      case ProjectType.node:
        return DependencyParsers.parsePackageJsonDependencies(content);
      case ProjectType.rust:
        return DependencyParsers.parseCargoTomlDependencies(content);
      case ProjectType.python:
        if (manifest == 'requirements.txt') {
          return DependencyParsers.parseRequirementsTxt(content);
        }
        return const <ProjectDependency>[];
      case ProjectType.go:
      case ProjectType.java:
      case ProjectType.other:
        return const <ProjectDependency>[];
    }
  }

  List<ProjectDependency> _mergeManifestWithOutdated(
    List<ProjectDependency> manifest,
    List<ProjectDependency> outdated,
  ) {
    final byName = <String, ProjectDependency>{
      for (final dep in manifest) dep.name: dep,
    };
    for (final dep in outdated) {
      byName[dep.name] = dep;
    }
    return byName.values.toList(growable: false);
  }

  List<ProjectDependency> _mergeDependencies({
    required List<ProjectDependency> base,
    required Map<String, String> licenses,
    required List<SecurityAdvisory> advisories,
  }) {
    final advByPkg = <String, List<SecurityAdvisory>>{};
    for (final adv in advisories) {
      advByPkg.putIfAbsent(adv.packageName, () => <SecurityAdvisory>[]).add(adv);
    }
    return base.map((dep) {
      return dep.copyWith(
        license: licenses[dep.name] ?? dep.license,
        advisories: advByPkg[dep.name] ?? dep.advisories,
      );
    }).toList(growable: false);
  }

  static final RegExp _safePackageNamePattern =
      RegExp(r'^[a-zA-Z0-9@._/\-]+$');
  static final RegExp _safeVersionPattern =
      RegExp(r'^[a-zA-Z0-9._+\-]+$');

  (String, List<String>)? _buildUpdateCommand({
    required DependencyFileInfo files,
    required String packageName,
    String? targetVersion,
  }) {
    if (packageName.isEmpty ||
        packageName.startsWith('-') ||
        !_safePackageNamePattern.hasMatch(packageName)) {
      return null;
    }
    if (targetVersion != null &&
        (targetVersion.isEmpty ||
            targetVersion.startsWith('-') ||
            !_safeVersionPattern.hasMatch(targetVersion))) {
      return null;
    }
    switch (files.ecosystem) {
      case ProjectType.flutterDart:
        final exe = files.isFlutterProject ? 'flutter' : 'dart';
        return (exe, ['pub', 'upgrade', packageName]);
      case ProjectType.node:
        final spec = targetVersion == null
            ? packageName
            : '$packageName@$targetVersion';
        switch (files.packageManagerLabel) {
          case 'yarn':
            return ('yarn', ['upgrade', spec]);
          case 'pnpm':
            return ('pnpm', ['update', spec]);
          default:
            return ('npm', ['install', spec]);
        }
      case ProjectType.rust:
        return ('cargo', ['update', '-p', packageName]);
      case ProjectType.go:
        final spec = targetVersion == null
            ? packageName
            : '$packageName@$targetVersion';
        return ('go', ['get', spec]);
      case ProjectType.python:
        final spec = targetVersion == null
            ? packageName
            : '$packageName==$targetVersion';
        return ('pip', ['install', '--upgrade', spec]);
      case ProjectType.java:
      case ProjectType.other:
        return null;
    }
  }

  (String, List<String>)? _buildTestCommand(DependencyFileInfo files) {
    switch (files.ecosystem) {
      case ProjectType.flutterDart:
        return (files.isFlutterProject ? 'flutter' : 'dart', const ['test']);
      case ProjectType.node:
        return (files.packageManagerLabel, const ['test']);
      case ProjectType.rust:
        return ('cargo', const ['test']);
      case ProjectType.go:
        return ('go', const ['test', './...']);
      case ProjectType.python:
        return ('pytest', const []);
      case ProjectType.java:
        return files.packageManagerLabel == 'maven'
            ? ('mvn', const ['test'])
            : ('./gradlew', const ['test']);
      case ProjectType.other:
        return null;
    }
  }

  Future<Set<String>> _listTopLevelEntries(Directory dir) async {
    if (!await dir.exists()) {
      return const <String>{};
    }
    final names = <String>{};
    await for (final entity in dir.list(followLinks: false)) {
      final name = entity.uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .lastOrNull;
      if (name != null) {
        names.add(name);
      }
    }
    return names;
  }

  Future<bool> _detectIsFlutterProject(
    String repoPath,
    Set<String> entries,
  ) async {
    if (!entries.contains('pubspec.yaml')) {
      return false;
    }
    final file = File('$repoPath/pubspec.yaml');
    if (!await file.exists()) {
      return false;
    }
    final content = await file.readAsString();
    return content.contains('sdk: flutter');
  }

  static Future<int> _defaultSharedCacheSizeLookup(
    ProjectType ecosystem,
    String packageName,
  ) async {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) {
      return 0;
    }
    switch (ecosystem) {
      case ProjectType.flutterDart:
        return _sumMatchingEntries(
          Directory('$home/.pub-cache/hosted/pub.dev'),
          prefix: '$packageName-',
        );
      case ProjectType.rust:
        return _sumMatchingEntries(
          Directory('$home/.cargo/registry/cache'),
          prefix: '$packageName-',
          recursiveSearch: true,
        );
      case ProjectType.go:
        return _sumMatchingEntries(
          Directory('$home/go/pkg/mod/$packageName'),
          prefix: '',
        );
      case ProjectType.node:
      case ProjectType.python:
      case ProjectType.java:
      case ProjectType.other:
        return 0;
    }
  }

  static Future<int> _sumMatchingEntries(
    Directory root, {
    required String prefix,
    bool recursiveSearch = false,
  }) async {
    if (!await root.exists()) {
      return 0;
    }
    var total = 0;
    await for (final entity in root.list(
      recursive: recursiveSearch,
      followLinks: false,
    )) {
      final name = entity.uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .lastOrNull;
      if (name == null) {
        continue;
      }
      if (prefix.isNotEmpty && !name.startsWith(prefix)) {
        continue;
      }
      if (entity is File) {
        total += await entity.length();
      } else if (entity is Directory && !recursiveSearch) {
        total += await _directorySize(entity);
      }
    }
    return total;
  }

  static Future<int> _directorySize(Directory dir) async {
    var total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        total += await entity.length();
      }
    }
    return total;
  }
}

class _OutdatedInspection {
  const _OutdatedInspection({
    required this.dependencies,
    required this.status,
    this.errorMessage,
  });

  final List<ProjectDependency> dependencies;
  final ToolExecutionStatus status;
  final String? errorMessage;
}

class _AuditInspection {
  const _AuditInspection({
    required this.advisories,
    required this.status,
  });

  final List<SecurityAdvisory> advisories;
  final ToolExecutionStatus status;
}

class _LicenseInspection {
  const _LicenseInspection({
    required this.licenses,
    required this.status,
  });

  final Map<String, String> licenses;
  final ToolExecutionStatus status;
}
