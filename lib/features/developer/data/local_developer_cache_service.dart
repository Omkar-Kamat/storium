import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/developer/data/artifact_catalog.dart';
import 'package:storage_keeper/features/developer/data/dependency_command_runner.dart';
import 'package:storage_keeper/features/developer/data/docker_inspector.dart';
import 'package:storage_keeper/features/developer/data/project_type_detector.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_service.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// Pure-Dart implementation of [DeveloperCacheService] backed by
/// [SafeTrashService] and [DockerInspector].
class LocalDeveloperCacheService implements DeveloperCacheService {
  /// Creates a [LocalDeveloperCacheService].
  LocalDeveloperCacheService({
    required SafeTrashService safeTrashService,
    ActionLogRepository? actionLogRepository,
    DockerInspector? dockerInspector,
    SettingsService? settingsService,
    DependencyProcessRunner? processRunner,
    String? homeDirectory,
    UnifiedIndexRepository? unifiedIndexRepository,
    SafetyPolicy? safetyPolicy,
  }) : this._(
          safeTrashService: safeTrashService,
          actionLogRepository: actionLogRepository,
          dockerInspector: dockerInspector,
          settingsService: settingsService,
          processRunner: processRunner,
          homeDirectory: homeDirectory,
          unifiedIndexRepository: unifiedIndexRepository,
          safetyPolicy: safetyPolicy,
        );

  LocalDeveloperCacheService._({
    required this._safeTrashService,
    this._actionLogRepository,
    DockerInspector? dockerInspector,
    this._settingsService,
    DependencyProcessRunner? processRunner,
    this._homeDirectory,
    this._unifiedIndexRepository,
    SafetyPolicy? safetyPolicy,
  })  : _dockerInspector = dockerInspector ?? const DockerInspector(),
        _processRunner = processRunner ?? defaultDependencyProcessRunner,
        _safetyPolicy = safetyPolicy ??
            DefaultSafetyPolicy(
              settingsService: _settingsService,
              homeDirectoryPath: _homeDirectory,
            );

  static const String _hibernatedProjectsKey = 'v2_hibernated_projects';

  final SafeTrashService _safeTrashService;
  final ActionLogRepository? _actionLogRepository;
  final DockerInspector _dockerInspector;
  final SettingsService? _settingsService;
  final DependencyProcessRunner _processRunner;
  final String? _homeDirectory;
  final UnifiedIndexRepository? _unifiedIndexRepository;
  final SafetyPolicy _safetyPolicy;

  String get _resolvedHome =>
      _homeDirectory ?? Platform.environment['HOME'] ?? '';

  @override
  Future<int> getDevArtifactRetentionDays() =>
      _safeTrashService.getDevArtifactRetentionDays();

  @override
  Future<void> setDevArtifactRetentionDays(int days) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.settingsMutation,
    );
    return _safeTrashService.setDevArtifactRetentionDays(days);
  }

  @override
  Future<TrashUndoResult> undoLastTrash() async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.restore,
    );
    return _safeTrashService.undoLast();
  }

  @override
  Future<List<ProjectArtifact>> scanProjectArtifacts(
    List<GitRepoInfo> repos,
  ) async {
    if (repos.isEmpty) {
      return const <ProjectArtifact>[];
    }
    final indexRepo = _unifiedIndexRepository;
    if (indexRepo != null) {
      final indexedArtifacts = <ProjectArtifact>[];
      final unindexedRepos = <GitRepoInfo>[];

      for (final repo in repos) {
        final repoEntry = await indexRepo.getByPath(repo.path);
        if (repoEntry == null || repoEntry.id == null) {
          unindexedRepos.add(repo);
          continue;
        }
        final childAggregates = await indexRepo.listChildAggregates(
          repoEntry.id!,
          limit: 500,
        );
        final aggByDirId = <int, IndexDirectoryAggregate>{
          for (final agg in childAggregates) agg.directoryId: agg,
        };
        final childrenPage = await indexRepo.listChildrenKeyset(
          parentId: repoEntry.id!,
          limit: 500,
        );
        for (final child in childrenPage.items) {
          if (child.entryKind != IndexEntryKind.directory) {
            continue;
          }
          final dirName = child.name;
          if (dirName == '.git' ||
              !ProjectTypeDetector.isRegenerableDirectory(dirName)) {
            continue;
          }
          final agg = child.id == null ? null : aggByDirId[child.id!];
          final sizeBytes = agg?.logicalSizeBytes ?? child.logicalSizeBytes;
          final containsUntracked = _hasUntrackedFiles(repo.path, dirName);
          final spec = ArtifactCatalog.describeProjectDir(
            repo.projectType,
            dirName,
          );
          indexedArtifacts.add(
            ProjectArtifact(
              id: child.path,
              repoPath: repo.path,
              repoName: repo.name,
              projectType: repo.projectType,
              dirName: dirName,
              path: child.path,
              kind: spec.kind,
              sizeBytes: sizeBytes,
              lastActivity: DateTime.fromMillisecondsSinceEpoch(
                child.modifiedAt,
                isUtc: true,
              ),
              rebuildCommand: spec.rebuildCommand,
              isGitClean: !repo.hasUncommittedChanges,
              containsUntrackedFiles: containsUntracked,
            ),
          );
        }
      }

      if (unindexedRepos.isNotEmpty) {
        final serialized =
            unindexedRepos.map((r) => r.toJson()).toList(growable: false);
        final fallback = await Isolate.run(
          () => _scanProjectArtifactsInIsolate(serialized),
        );
        indexedArtifacts.addAll(fallback);
      }

      indexedArtifacts.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
      return indexedArtifacts;
    }

    final serialized = repos.map((r) => r.toJson()).toList(growable: false);
    return Isolate.run(() => _scanProjectArtifactsInIsolate(serialized));
  }

  @override
  Future<List<GlobalCacheItem>> scanGlobalCaches() async {
    final home = _resolvedHome.trim();
    if (home.isEmpty) {
      return const <GlobalCacheItem>[];
    }
    return Isolate.run(() => _scanGlobalCachesInIsolate(home));
  }

  @override
  Future<DockerSummary> inspectDocker() => _dockerInspector.inspect();

  @override
  StaleProjectCleanPlan planStaleProjectCleanup({
    required List<GitRepoInfo> repos,
    required List<ProjectArtifact> artifacts,
    required int notTouchedInDays,
    bool includeDirtyWithConfirmation = false,
    bool dryRun = true,
    DateTime? now,
  }) {
    final referenceNow = now ?? DateTime.now();
    final staleRepoPaths = <String>{};
    for (final repo in repos) {
      if (repo.isStale(days: notTouchedInDays, now: referenceNow)) {
        staleRepoPaths.add(repo.path);
      }
    }

    final eligible = <ProjectArtifact>[];
    final skippedDirty = <ProjectArtifact>[];
    for (final artifact in artifacts) {
      if (!staleRepoPaths.contains(artifact.repoPath)) {
        continue;
      }
      if (artifact.isSafeByDefault || includeDirtyWithConfirmation) {
        eligible.add(artifact);
      } else {
        skippedDirty.add(artifact);
      }
    }

    return StaleProjectCleanPlan(
      daysThreshold: notTouchedInDays,
      dryRun: dryRun,
      eligibleItems: eligible,
      skippedDirtyItems: skippedDirty,
      staleRepoCount: staleRepoPaths.length,
    );
  }

  @override
  Future<DeveloperCleanResult> cleanProjectArtifacts(
    List<ProjectArtifact> items, {
    bool confirmedDirtyRepos = false,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.developer,
    );
    final retentionDays = await getDevArtifactRetentionDays();
    final trashed = <TrashIndexEntry>[];
    final failures = <DeveloperCleanFailure>[];
    var freedBytes = 0;

    for (final item in items) {
      if (_isProtectedGitOrSourcePath(item.path) ||
          !ProjectTypeDetector.isRegenerableDirectory(item.dirName)) {
        failures.add(
          DeveloperCleanFailure(
            label: '${item.repoName}/${item.dirName}',
            path: item.path,
            reason: 'Refused: protected source or .git path.',
          ),
        );
        continue;
      }

      if (!item.isSafeByDefault && !confirmedDirtyRepos) {
        failures.add(
          DeveloperCleanFailure(
            label: '${item.repoName}/${item.dirName}',
            path: item.path,
            reason:
                'Repository has uncommitted or untracked changes; explicit confirmation required.',
          ),
        );
        continue;
      }

      try {
        final entry = await _safeTrashService.moveToHolding(
          item.path,
          retentionDays: retentionDays,
          entryPoint: SafetyEntryPoint.labs,
        );
        trashed.add(entry);
        freedBytes += item.sizeBytes;
      } catch (error) {
        failures.add(
          DeveloperCleanFailure(
            label: '${item.repoName}/${item.dirName}',
            path: item.path,
            reason: error.toString(),
          ),
        );
      }
    }

    return DeveloperCleanResult(
      cleanedCount: trashed.length,
      freedBytes: freedBytes,
      trashedEntries: trashed,
      failures: failures,
      retentionDaysUsed: retentionDays,
    );
  }

  @override
  Future<DeveloperCleanResult> cleanGlobalCaches(
    List<GlobalCacheItem> items,
  ) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.developer,
    );
    final retentionDays = await getDevArtifactRetentionDays();
    final trashed = <TrashIndexEntry>[];
    final failures = <DeveloperCleanFailure>[];
    var freedBytes = 0;

    for (final item in items) {
      if (item.isDocker) {
        failures.add(
          DeveloperCleanFailure(
            label: item.name,
            path: item.path,
            reason: 'Docker items must be cleaned via Docker commands.',
          ),
        );
        continue;
      }
      if (_isProtectedGitOrSourcePath(item.path)) {
        failures.add(
          DeveloperCleanFailure(
            label: item.name,
            path: item.path,
            reason: 'Refused: protected .git path.',
          ),
        );
        continue;
      }

      try {
        final entry = await _safeTrashService.moveToHolding(
          item.path,
          retentionDays: retentionDays,
          entryPoint: SafetyEntryPoint.labs,
        );
        trashed.add(entry);
        freedBytes += item.sizeBytes;
      } catch (error) {
        failures.add(
          DeveloperCleanFailure(
            label: item.name,
            path: item.path,
            reason: error.toString(),
          ),
        );
      }
    }

    return DeveloperCleanResult(
      cleanedCount: trashed.length,
      freedBytes: freedBytes,
      trashedEntries: trashed,
      failures: failures,
      retentionDaysUsed: retentionDays,
    );
  }

  @override
  Future<DeveloperCleanResult> executeDockerCleanup(
    List<GlobalCacheItem> dockerItems,
  ) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.developer,
    );
    final failures = <DeveloperCleanFailure>[];
    final executedCommands = <String>[];
    var cleanedCount = 0;
    var freedBytes = 0;

    for (final item in dockerItems) {
      if (!item.isDocker) {
        continue;
      }
      final cmdPreview = item.dockerCommandPreview ?? 'docker';
      try {
        final result = await _dockerInspector.removeItem(item);
        if (result.exitCode == 0) {
          cleanedCount += 1;
          freedBytes += item.sizeBytes;
          executedCommands.add(cmdPreview);
          await _logDockerAction(item, cmdPreview, ActionLogStatus.applied);
        } else {
          final reason = result.stderr.trim().isEmpty
              ? 'docker exited with code ${result.exitCode}'
              : result.stderr.trim();
          failures.add(
            DeveloperCleanFailure(
              label: item.name,
              path: item.path,
              reason: reason,
            ),
          );
          await _logDockerAction(item, cmdPreview, ActionLogStatus.failed);
        }
      } catch (error) {
        failures.add(
          DeveloperCleanFailure(
            label: item.name,
            path: item.path,
            reason: error.toString(),
          ),
        );
      }
    }

    return DeveloperCleanResult(
      cleanedCount: cleanedCount,
      freedBytes: freedBytes,
      trashedEntries: const <TrashIndexEntry>[],
      failures: failures,
      executedDockerCommands: executedCommands,
    );
  }

  Future<void> _logDockerAction(
    GlobalCacheItem item,
    String commandPreview,
    ActionLogStatus status,
  ) async {
    final repo = _actionLogRepository;
    if (repo == null) {
      return;
    }
    await repo.insert(
      ActionLogEntry(
        actionType: 'docker_clean',
        targetPath: item.path,
        destinationPath: commandPreview,
        undoData: '{"command":"$commandPreview"}',
        status: status,
        createdAt: DateTime.now().toUtc(),
      ),
    );
  }

  @override
  List<HibernationProjectSummary> buildProjectSummaries({
    required List<GitRepoInfo> repos,
    required List<ProjectArtifact> artifacts,
    List<HibernatedProjectRecord> hibernatedRecords =
        const <HibernatedProjectRecord>[],
  }) {
    final artifactsByRepo = <String, List<ProjectArtifact>>{};
    for (final artifact in artifacts) {
      artifactsByRepo
          .putIfAbsent(artifact.repoPath, () => <ProjectArtifact>[])
          .add(artifact);
    }
    final recordByRepo = <String, HibernatedProjectRecord>{
      for (final record in hibernatedRecords) record.repoPath: record,
    };

    final summaries = <HibernationProjectSummary>[];
    for (final repo in repos) {
      final repoArtifacts =
          artifactsByRepo[repo.path] ?? const <ProjectArtifact>[];
      final recoverableBytes = repoArtifacts.fold<int>(
        0,
        (sum, item) => sum + item.sizeBytes,
      );
      var latestActivity = repo.lastCommitDate;
      for (final artifact in repoArtifacts) {
        final activity = artifact.lastActivity;
        if (activity != null &&
            (latestActivity == null || activity.isAfter(latestActivity))) {
          latestActivity = activity;
        }
      }
      final hasUncommitted = repo.hasUncommittedChanges ||
          repoArtifacts.any((a) => a.containsUntrackedFiles);
      final warnings = <String>[
        if (repo.uncommittedCount > 0)
          '${repo.uncommittedCount} uncommitted '
              '${repo.uncommittedCount == 1 ? 'change' : 'changes'}',
        if (repoArtifacts.any((a) => a.containsUntrackedFiles) &&
            repo.uncommittedCount == 0)
          'Untracked files inside build/cache folders',
        if (repo.unpushedCommits > 0)
          '${repo.unpushedCommits} unpushed '
              '${repo.unpushedCommits == 1 ? 'commit' : 'commits'}',
        if (repo.commitsBehind > 0)
          '${repo.commitsBehind} '
              '${repo.commitsBehind == 1 ? 'commit' : 'commits'} behind remote',
      ];
      final dirNames = repoArtifacts.map((a) => a.dirName).toList();
      final record = recordByRepo[repo.path];
      final commands = dirNames.isNotEmpty
          ? ArtifactCatalog.restorationCommandsForProject(
              repo.projectType,
              dirNames,
            )
          : (record?.restorationCommands ?? const <RestorationCommand>[]);

      summaries.add(
        HibernationProjectSummary(
          repo: repo,
          artifacts: List<ProjectArtifact>.unmodifiable(repoArtifacts),
          lastActivity: latestActivity,
          totalSizeBytes: repo.sizeBytes,
          recoverableBytes: recoverableBytes,
          hasUncommittedChanges: hasUncommitted,
          gitStatusWarnings: List<String>.unmodifiable(warnings),
          restorationCommands: List<RestorationCommand>.unmodifiable(commands),
          hibernatedRecord: record,
        ),
      );
    }

    summaries.sort((a, b) {
      final byRecoverable = b.recoverableBytes.compareTo(a.recoverableBytes);
      if (byRecoverable != 0) {
        return byRecoverable;
      }
      return b.totalSizeBytes.compareTo(a.totalSizeBytes);
    });
    return summaries;
  }

  @override
  Future<DeveloperCleanResult> hibernateProjects(
    List<HibernationProjectSummary> projects, {
    bool confirmedUncommitted = false,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.hibernation,
    );
    final retentionDays = await getDevArtifactRetentionDays();
    final trashed = <TrashIndexEntry>[];
    final failures = <DeveloperCleanFailure>[];
    final hibernatedRecords = <HibernatedProjectRecord>[];
    var freedBytes = 0;

    for (final project in projects) {
      if (project.hasUncommittedChanges && !confirmedUncommitted) {
        failures.add(
          DeveloperCleanFailure(
            label: project.repo.name,
            path: project.repo.path,
            reason:
                'Blocked: project has uncommitted changes. Explicit confirmation required.',
          ),
        );
        continue;
      }

      if (project.artifacts.isEmpty) {
        continue;
      }

      var projectFreed = 0;
      final removedDirNames = <String>[];
      for (final item in project.artifacts) {
        if (_isProtectedGitOrSourcePath(item.path) ||
            !ProjectTypeDetector.isRegenerableDirectory(item.dirName)) {
          failures.add(
            DeveloperCleanFailure(
              label: '${item.repoName}/${item.dirName}',
              path: item.path,
              reason:
                  'Refused: only verified regenerable folders can be removed.',
            ),
          );
          continue;
        }
        try {
          final entry = await _safeTrashService.moveToHolding(
            item.path,
            retentionDays: retentionDays,
            entryPoint: SafetyEntryPoint.labs,
          );
          trashed.add(entry);
          freedBytes += item.sizeBytes;
          projectFreed += item.sizeBytes;
          removedDirNames.add(item.dirName);
        } catch (error) {
          failures.add(
            DeveloperCleanFailure(
              label: '${item.repoName}/${item.dirName}',
              path: item.path,
              reason: error.toString(),
            ),
          );
        }
      }

      if (removedDirNames.isNotEmpty) {
        final commands = ArtifactCatalog.restorationCommandsForProject(
          project.repo.projectType,
          removedDirNames,
        );
        hibernatedRecords.add(
          HibernatedProjectRecord(
            repoPath: project.repo.path,
            repoName: project.repo.name,
            projectType: project.repo.projectType,
            hibernatedAt: DateTime.now(),
            freedBytes: projectFreed,
            removedDirNames: List<String>.unmodifiable(removedDirNames),
            restorationCommands: List<RestorationCommand>.unmodifiable(commands),
          ),
        );
      }
    }

    if (hibernatedRecords.isNotEmpty) {
      await _persistHibernatedRecords(hibernatedRecords);
    }

    return DeveloperCleanResult(
      cleanedCount: trashed.length,
      freedBytes: freedBytes,
      trashedEntries: trashed,
      failures: failures,
      retentionDaysUsed: retentionDays,
      hibernatedProjects: hibernatedRecords,
    );
  }

  @override
  Future<List<HibernatedProjectRecord>> loadHibernatedProjects() async {
    final settings = _settingsService;
    if (settings == null) {
      return const <HibernatedProjectRecord>[];
    }
    final raw = await settings.getString(_hibernatedProjectsKey);
    if (raw == null || raw.trim().isEmpty) {
      return const <HibernatedProjectRecord>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List<Object?>) {
        return decoded
            .whereType<Map<String, Object?>>()
            .map(HibernatedProjectRecord.fromJson)
            .where((r) => r.repoPath.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {
      // Ignore corrupted hibernation history.
    }
    return const <HibernatedProjectRecord>[];
  }

  @override
  Future<void> dismissHibernatedProject(String repoPath) async {
    final settings = _settingsService;
    if (settings == null) {
      return;
    }
    final existing = await loadHibernatedProjects();
    final remaining = existing
        .where((record) => record.repoPath != repoPath)
        .map((record) => record.toJson())
        .toList(growable: false);
    await settings.setString(_hibernatedProjectsKey, jsonEncode(remaining));
  }

  @override
  Future<RestorationRunResult> runRestorationCommand(
    String projectPath,
    RestorationCommand command,
  ) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.developer,
      targetPath: projectPath,
    );
    final executable = command.executable;
    if (!command.isSupported || executable == null) {
      return RestorationRunResult(
        projectPath: projectPath,
        command: command,
        exitCode: -1,
        stdout: '',
        stderr:
            'This restoration step is manual and cannot be run automatically.',
      );
    }
    if (!Directory(projectPath).existsSync()) {
      return RestorationRunResult(
        projectPath: projectPath,
        command: command,
        exitCode: -1,
        stdout: '',
        stderr: 'Project folder does not exist: $projectPath',
      );
    }

    final result = await _processRunner(
      executable,
      command.args,
      workingDirectory: projectPath,
    );
    return RestorationRunResult(
      projectPath: projectPath,
      command: command,
      exitCode: result.exitCode,
      stdout: result.stdout,
      stderr: result.stderr,
      missingTool: result.missingTool,
    );
  }

  Future<void> _persistHibernatedRecords(
    List<HibernatedProjectRecord> added,
  ) async {
    final settings = _settingsService;
    if (settings == null) {
      return;
    }
    final existing = await loadHibernatedProjects();
    final byPath = <String, HibernatedProjectRecord>{
      for (final record in existing) record.repoPath: record,
      for (final record in added) record.repoPath: record,
    };
    final serialized =
        byPath.values.map((r) => r.toJson()).toList(growable: false);
    await settings.setString(_hibernatedProjectsKey, jsonEncode(serialized));
  }

  static const Set<String> _protectedFileNames = <String>{
    'pubspec.yaml',
    'pubspec.lock',
    'package.json',
    'package-lock.json',
    'yarn.lock',
    'pnpm-lock.yaml',
    'Cargo.toml',
    'Cargo.lock',
    'go.mod',
    'go.sum',
    'pom.xml',
    'build.gradle',
    'build.gradle.kts',
    'pyproject.toml',
    'requirements.txt',
    'poetry.lock',
    'uv.lock',
    'Gemfile.lock',
    '.gitignore',
    '.gitattributes',
  };

  static bool _isProtectedGitOrSourcePath(String path) {
    final normalized = path.replaceAll('\\', '/');
    final base = normalized.split('/').last;
    return normalized == '.git' ||
        normalized.endsWith('/.git') ||
        normalized.contains('/.git/') ||
        _protectedFileNames.contains(base);
  }
}

Future<List<ProjectArtifact>> _scanProjectArtifactsInIsolate(
  List<Map<String, Object?>> serializedRepos,
) async {
  final artifacts = <ProjectArtifact>[];

  for (final raw in serializedRepos) {
    final repo = GitRepoInfo.fromJson(raw);
    final repoDir = Directory(repo.path);
    if (!repoDir.existsSync()) {
      continue;
    }

    final candidateNames = repo.regenerableDirs.toSet();
    if (candidateNames.isEmpty) {
      try {
        for (final entity in repoDir.listSync(followLinks: false)) {
          if (entity is Directory) {
            final name = _baseName(entity.path);
            if (name != '.git' &&
                ProjectTypeDetector.isRegenerableDirectory(name)) {
              candidateNames.add(name);
            }
          }
        }
      } on FileSystemException {
        continue;
      }
    }

    for (final dirName in candidateNames) {
      if (dirName == '.git' ||
          !ProjectTypeDetector.isRegenerableDirectory(dirName)) {
        continue;
      }
      final fullPath = _joinPath(repo.path, dirName);
      final dir = Directory(fullPath);
      if (!dir.existsSync()) {
        continue;
      }

      final stats = _measureDirectory(dir);
      final containsUntracked = _hasUntrackedFiles(repo.path, dirName);
      final spec = ArtifactCatalog.describeProjectDir(
        repo.projectType,
        dirName,
      );

      artifacts.add(
        ProjectArtifact(
          id: fullPath,
          repoPath: repo.path,
          repoName: repo.name,
          projectType: repo.projectType,
          dirName: dirName,
          path: fullPath,
          kind: spec.kind,
          sizeBytes: stats.sizeBytes,
          lastActivity: stats.lastModified ?? repo.lastCommitDate,
          rebuildCommand: spec.rebuildCommand,
          isGitClean: !repo.hasUncommittedChanges,
          containsUntrackedFiles: containsUntracked,
        ),
      );
    }
  }

  artifacts.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
  return artifacts;
}

Future<List<GlobalCacheItem>> _scanGlobalCachesInIsolate(String home) async {
  final items = <GlobalCacheItem>[];

  for (final descriptor in ArtifactCatalog.globalCaches) {
    final fullPath = _joinPath(home, descriptor.relativePath);
    final dir = Directory(fullPath);
    if (!dir.existsSync()) {
      continue;
    }

    if (descriptor.isVersionCollection) {
      final versionEntries = <_VersionEntry>[];
      try {
        for (final entity in dir.listSync(followLinks: false)) {
          if (entity is Directory) {
            final stats = _measureDirectory(entity);
            versionEntries.add(
              _VersionEntry(
                name: _baseName(entity.path),
                path: entity.path,
                sizeBytes: stats.sizeBytes,
                lastModified: stats.lastModified,
              ),
            );
          }
        }
      } on FileSystemException {
        continue;
      }

      // Keep the most recently active SDK version untouched; only offer older
      // versions when more than one exists.
      if (versionEntries.length <= 1) {
        continue;
      }
      versionEntries.sort((a, b) {
        final aTime = a.lastModified ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bTime = b.lastModified ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bTime.compareTo(aTime);
      });

      for (var i = 1; i < versionEntries.length; i++) {
        final entry = versionEntries[i];
        items.add(
          GlobalCacheItem(
            id: '${descriptor.id}-${entry.name}',
            name: '${descriptor.name} (${entry.name})',
            categoryLabel: descriptor.categoryLabel,
            path: entry.path,
            kind: descriptor.kind,
            sizeBytes: entry.sizeBytes,
            lastActivity: entry.lastModified,
            rebuildCommand: descriptor.rebuildCommand,
          ),
        );
      }
      continue;
    }

    final stats = _measureDirectory(dir);
    if (stats.sizeBytes == 0) {
      continue;
    }
    items.add(
      GlobalCacheItem(
        id: descriptor.id,
        name: descriptor.name,
        categoryLabel: descriptor.categoryLabel,
        path: fullPath,
        kind: descriptor.kind,
        sizeBytes: stats.sizeBytes,
        lastActivity: stats.lastModified,
        rebuildCommand: descriptor.rebuildCommand,
      ),
    );
  }

  items.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
  return items;
}

bool _hasUntrackedFiles(String repoPath, String dirName) {
  try {
    final result = Process.runSync(
      'git',
      <String>['ls-files', '--others', '--exclude-standard', '--', dirName],
      workingDirectory: repoPath,
      environment: const <String, String>{'GIT_TERMINAL_PROMPT': '0'},
    );
    if (result.exitCode != 0) {
      return false;
    }
    return (result.stdout as String).trim().isNotEmpty;
  } on ProcessException {
    return false;
  }
}

class _DirStats {
  const _DirStats({required this.sizeBytes, required this.lastModified});
  final int sizeBytes;
  final DateTime? lastModified;
}

class _VersionEntry {
  const _VersionEntry({
    required this.name,
    required this.path,
    required this.sizeBytes,
    required this.lastModified,
  });
  final String name;
  final String path;
  final int sizeBytes;
  final DateTime? lastModified;
}

_DirStats _measureDirectory(Directory dir) {
  var total = 0;
  DateTime? latest;
  try {
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          final stat = entity.statSync();
          total += stat.size;
          if (latest == null || stat.modified.isAfter(latest)) {
            latest = stat.modified;
          }
        } on FileSystemException {
          // Skip transient files.
        }
      }
    }
    latest ??= dir.statSync().modified;
  } on FileSystemException {
    // Skip unreadable directories.
  }
  return _DirStats(sizeBytes: total, lastModified: latest);
}

String _baseName(String path) {
  final idx = path.lastIndexOf('/');
  return idx < 0 ? path : path.substring(idx + 1);
}

String _joinPath(String left, String right) {
  if (left.endsWith('/')) {
    return '$left$right';
  }
  return '$left/$right';
}
