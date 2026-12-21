import 'dart:io';
import 'dart:isolate';

import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/features/developer/data/artifact_catalog.dart';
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
    String? homeDirectory,
  }) : this._(
          safeTrashService: safeTrashService,
          actionLogRepository: actionLogRepository,
          dockerInspector: dockerInspector,
          homeDirectory: homeDirectory,
        );

  LocalDeveloperCacheService._({
    required this._safeTrashService,
    this._actionLogRepository,
    DockerInspector? dockerInspector,
    this._homeDirectory,
  }) : _dockerInspector = dockerInspector ?? const DockerInspector();

  final SafeTrashService _safeTrashService;
  final ActionLogRepository? _actionLogRepository;
  final DockerInspector _dockerInspector;
  final String? _homeDirectory;

  String get _resolvedHome =>
      _homeDirectory ?? Platform.environment['HOME'] ?? '';

  @override
  Future<int> getDevArtifactRetentionDays() =>
      _safeTrashService.getDevArtifactRetentionDays();

  @override
  Future<void> setDevArtifactRetentionDays(int days) =>
      _safeTrashService.setDevArtifactRetentionDays(days);

  @override
  Future<TrashUndoResult> undoLastTrash() => _safeTrashService.undoLast();

  @override
  Future<List<ProjectArtifact>> scanProjectArtifacts(
    List<GitRepoInfo> repos,
  ) async {
    if (repos.isEmpty) {
      return const <ProjectArtifact>[];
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

  static bool _isProtectedGitOrSourcePath(String path) {
    final normalized = path.replaceAll('\\', '/');
    return normalized == '.git' ||
        normalized.endsWith('/.git') ||
        normalized.contains('/.git/');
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
