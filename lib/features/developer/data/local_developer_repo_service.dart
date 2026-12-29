import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/developer/data/git_status_parser.dart';
import 'package:storage_keeper/features/developer/data/project_type_detector.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_repo_service.dart';

/// Function signature for picking a folder path from the OS.
typedef DeveloperFolderPicker = Future<String?> Function();

/// Local, read-only implementation of [DeveloperRepoService].
///
/// Uses a background [Isolate] to discover Git repositories (including nested
/// ones) and inspects them strictly with local `git` CLI commands without
/// making any network requests.
class LocalDeveloperRepoService implements DeveloperRepoService {
  /// Creates a [LocalDeveloperRepoService].
  LocalDeveloperRepoService({
    required SettingsService settingsService,
    DeveloperFolderPicker? folderPicker,
    UnifiedIndexRepository? unifiedIndexRepository,
  }) : this._(
          settingsService: settingsService,
          folderPicker: folderPicker,
          unifiedIndexRepository: unifiedIndexRepository,
        );

  LocalDeveloperRepoService._({
    required this._settingsService,
    DeveloperFolderPicker? folderPicker,
    this._unifiedIndexRepository,
  }) : _folderPicker = folderPicker ?? _defaultFolderPicker;

  static const String _scanFoldersKey = 'developer_scan_folders';
  static const String _scanCacheKey = 'developer_scan_cache';

  final SettingsService _settingsService;
  final DeveloperFolderPicker _folderPicker;
  final UnifiedIndexRepository? _unifiedIndexRepository;

  @override
  Future<List<String>> loadScanFolders() async {
    final raw = await _settingsService.getString(_scanFoldersKey);
    if (raw == null || raw.trim().isEmpty) {
      return const <String>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List<Object?>) {
        return decoded
            .whereType<String>()
            .map((p) => p.trim())
            .where((p) => p.isNotEmpty)
            .toSet()
            .toList(growable: false);
      }
    } catch (_) {
      // Ignore corrupted settings value and return empty list.
    }
    return const <String>[];
  }

  @override
  Future<void> saveScanFolders(List<String> folders) async {
    final normalized = folders
        .map(_normalizePath)
        .where((p) => p.isNotEmpty)
        .toSet()
        .toList(growable: false);
    await _settingsService.setString(_scanFoldersKey, jsonEncode(normalized));
  }

  @override
  Future<String?> pickScanFolder() => _folderPicker();

  @override
  Future<DeveloperScanResult?> loadCachedResult() async {
    final raw = await _settingsService.getString(_scanCacheKey);
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        return DeveloperScanResult.fromJson(decoded);
      }
    } catch (_) {
      // Ignore corrupted cache entry.
    }
    return null;
  }

  static const Set<String> _projectMarkerFileNames = <String>{
    'pubspec.yaml',
    'package.json',
    'Cargo.toml',
    'go.mod',
    'pom.xml',
    'build.gradle',
    'build.gradle.kts',
    'pyproject.toml',
    'requirements.txt',
  };

  @override
  Future<DeveloperScanResult> discoverProjectsFromIndex({
    List<String> folders = const <String>[],
  }) async {
    final indexRepo = _unifiedIndexRepository;
    final normalizedFolders = folders
        .map(_normalizePath)
        .where((p) => p.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (indexRepo == null) {
      return DeveloperScanResult(
        scanFolders: normalizedFolders,
        repositories: const <GitRepoInfo>[],
        scannedAt: DateTime.now(),
      );
    }

    final candidateRoots = <String, int?>{};
    final prefixes = normalizedFolders.isEmpty
        ? const <String?>[null]
        : normalizedFolders;

    for (final prefix in prefixes) {
      // 1. Discover .git directories from shared index.
      final gitPage = await indexRepo.queryEntriesKeyset(
        IndexEntryQuery(
          onlineOnly: true,
          entryKind: IndexEntryKind.directory,
          pathPrefix: prefix,
          nameContains: '.git',
        ),
        limit: 500,
      );
      for (final entry in gitPage.items) {
        if (entry.name == '.git' && !_isInsideIgnoredSegment(entry.path)) {
          final parent = _parentDir(entry.path);
          if (parent != null) {
            candidateRoots[parent] = entry.parentId;
          }
        }
      }

      // 2. Discover supported ecosystem manifests from shared index.
      for (final marker in _projectMarkerFileNames) {
        final page = await indexRepo.queryEntriesKeyset(
          IndexEntryQuery(
            onlineOnly: true,
            entryKind: IndexEntryKind.file,
            pathPrefix: prefix,
            nameContains: marker,
          ),
          limit: 500,
        );
        for (final entry in page.items) {
          if (entry.name == marker && !_isInsideIgnoredSegment(entry.path)) {
            final parent = _parentDir(entry.path);
            if (parent != null) {
              candidateRoots.putIfAbsent(parent, () => entry.parentId);
            }
          }
        }
      }
    }

    final sortedPaths = candidateRoots.keys.toList()..sort();
    final repos = <GitRepoInfo>[];
    for (final rootPath in sortedPaths) {
      final isNested = sortedPaths.any(
        (other) => other != rootPath && rootPath.startsWith('$other/'),
      );
      final rootId = candidateRoots[rootPath] ??
          (await indexRepo.getByPath(rootPath))?.id;
      if (rootId == null) {
        continue;
      }

      final rootEntry = await indexRepo.getById(rootId);
      final agg = await indexRepo.getDirectoryAggregate(rootId);
      final children = await indexRepo.listChildrenKeyset(
        parentId: rootId,
        limit: 500,
      );
      final childAggs = await indexRepo.listChildAggregates(
        rootId,
        limit: 500,
      );
      final aggByChildId = <int, IndexDirectoryAggregate>{
        for (final a in childAggs) a.directoryId: a,
      };

      final childNames = children.items.map((c) => c.name).toList();
      final projectType = ProjectTypeDetector.detectFromEntries(childNames);
      final hasGit = childNames.contains('.git');

      // Skip plain directories that have neither Git nor a recognized ecosystem.
      if (!hasGit && projectType == ProjectType.other) {
        continue;
      }

      var regenerableBytes = 0;
      final regenerableDirs = <String>[];
      var latestModifiedMs = rootEntry?.modifiedAt;

      for (final child in children.items) {
        if (latestModifiedMs == null || child.modifiedAt > latestModifiedMs) {
          latestModifiedMs = child.modifiedAt;
        }
        if (child.entryKind == IndexEntryKind.directory &&
            child.name != '.git' &&
            ProjectTypeDetector.isVerifiedRegenerableForProject(
              projectType,
              child.name,
            )) {
          regenerableDirs.add(child.name);
          final childAgg = child.id == null ? null : aggByChildId[child.id!];
          regenerableBytes += childAgg?.logicalSizeBytes ?? child.logicalSizeBytes;
        }
      }
      regenerableDirs.sort();

      final latestModified = latestModifiedMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(latestModifiedMs, isUtc: true)
              .toLocal();

      final totalBytes = agg?.logicalSizeBytes ?? rootEntry?.logicalSizeBytes ?? 0;
      final name = _basename(rootPath);

      if (hasGit && Directory(rootPath).existsSync()) {
        final gitInfo = _inspectGitMetadataOnly(
          repoPath: rootPath,
          name: name,
          projectType: projectType,
          sizeBytes: totalBytes,
          regenerableBytes: regenerableBytes,
          regenerableDirs: regenerableDirs,
          fallbackActivity: latestModified,
          isNested: isNested,
        );
        repos.add(gitInfo);
      } else {
        repos.add(
          GitRepoInfo(
            name: name,
            path: rootPath,
            projectType: projectType,
            currentBranch: hasGit ? 'HEAD' : 'No Git',
            remoteName: null,
            remoteUrl: null,
            lastCommitDate: latestModified,
            uncommittedCount: 0,
            unpushedCommits: 0,
            commitsBehind: 0,
            sizeBytes: totalBytes,
            regenerableBytes: regenerableBytes,
            regenerableDirs: regenerableDirs,
            isNested: isNested,
          ),
        );
      }
    }

    repos.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
    return DeveloperScanResult(
      scanFolders: normalizedFolders,
      repositories: repos,
      scannedAt: DateTime.now(),
    );
  }

  @override
  Future<DeveloperScanResult> scanRepositories(
    List<String> folders, {
    DeveloperScanProgressCallback? onProgress,
  }) async {
    final normalizedFolders = folders
        .map(_normalizePath)
        .where((p) => p.isNotEmpty)
        .toSet()
        .toList(growable: false);

    if (normalizedFolders.isEmpty) {
      final indexed = await discoverProjectsFromIndex();
      await _settingsService.setString(
        _scanCacheKey,
        jsonEncode(indexed.toJson()),
      );
      return indexed;
    }

    // Prefer shared-index discovery for any folder already in UnifiedIndex.
    final indexRepo = _unifiedIndexRepository;
    final unindexedFolders = <String>[];
    final indexedRepos = <GitRepoInfo>[];

    if (indexRepo != null) {
      final discovered = await discoverProjectsFromIndex(
        folders: normalizedFolders,
      );
      indexedRepos.addAll(discovered.repositories);
      for (final folder in normalizedFolders) {
        final hasAny = await indexRepo.queryEntriesKeyset(
          IndexEntryQuery(onlineOnly: true, pathPrefix: folder),
          limit: 1,
        );
        if (hasAny.items.isEmpty) {
          unindexedFolders.add(folder);
        }
      }
    } else {
      unindexedFolders.addAll(normalizedFolders);
    }

    if (unindexedFolders.isEmpty) {
      onProgress?.call(
        DeveloperScanProgress(
          scannedFolders: normalizedFolders.length,
          totalFolders: normalizedFolders.length,
          reposFound: indexedRepos.length,
        ),
      );
      final result = DeveloperScanResult(
        scanFolders: normalizedFolders,
        repositories: indexedRepos,
        scannedAt: DateTime.now(),
      );
      await _settingsService.setString(
        _scanCacheKey,
        jsonEncode(result.toJson()),
      );
      return result;
    }

    final receivePort = ReceivePort();
    final completer = Completer<DeveloperScanResult>();
    Isolate? worker;

    final subscription = receivePort.listen((Object? message) {
      if (message is Map<String, Object?>) {
        final kind = message['kind'] as String?;
        if (kind == 'progress') {
          onProgress?.call(
            DeveloperScanProgress(
              scannedFolders: message['scannedFolders'] as int? ?? 0,
              totalFolders: message['totalFolders'] as int? ?? 0,
              reposFound: message['reposFound'] as int? ?? 0,
              currentPath: message['currentPath'] as String?,
            ),
          );
        } else if (kind == 'done') {
          final payload = message['result'] as Map<String, Object?>?;
          if (!completer.isCompleted) {
            completer.complete(
              payload == null
                  ? DeveloperScanResult(
                      scanFolders: normalizedFolders,
                      repositories: const <GitRepoInfo>[],
                      scannedAt: DateTime.now(),
                    )
                  : DeveloperScanResult.fromJson(payload),
            );
          }
        } else if (kind == 'error') {
          if (!completer.isCompleted) {
            completer.completeError(
              StateError(message['message'] as String? ?? 'Scan failed'),
            );
          }
        }
      }
    });

    try {
      worker = await Isolate.spawn(
        _scanIsolateEntry,
        <String, Object?>{
          'sendPort': receivePort.sendPort,
          'folders': unindexedFolders,
        },
      );
      final result = await completer.future;
      final enriched = await _enrichFromUnifiedIndex(result);
      final mergedByPath = <String, GitRepoInfo>{
        for (final repo in indexedRepos) repo.path: repo,
        for (final repo in enriched.repositories) repo.path: repo,
      };
      final mergedList = mergedByPath.values.toList(growable: false)
        ..sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
      final merged = DeveloperScanResult(
        scanFolders: normalizedFolders,
        repositories: mergedList,
        scannedAt: enriched.scannedAt,
        warnings: enriched.warnings,
      );
      await _settingsService.setString(
        _scanCacheKey,
        jsonEncode(merged.toJson()),
      );
      return merged;
    } finally {
      await subscription.cancel();
      receivePort.close();
      worker?.kill(priority: Isolate.immediate);
    }
  }

  Future<DeveloperScanResult> _enrichFromUnifiedIndex(
    DeveloperScanResult result,
  ) async {
    final indexRepo = _unifiedIndexRepository;
    if (indexRepo == null || result.repositories.isEmpty) {
      return result;
    }
    final updatedRepos = <GitRepoInfo>[];
    for (final repo in result.repositories) {
      final entry = await indexRepo.getByPath(repo.path);
      if (entry == null || entry.id == null) {
        updatedRepos.add(repo);
        continue;
      }
      final agg = await indexRepo.getDirectoryAggregate(entry.id!);
      final indexedBytes = agg?.logicalSizeBytes ?? repo.sizeBytes;
      final children = await indexRepo.listChildrenKeyset(
        parentId: entry.id!,
        limit: 500,
      );
      final regenerable = <String>{...repo.regenerableDirs};
      for (final child in children.items) {
        if (child.entryKind == IndexEntryKind.directory &&
            child.name != '.git' &&
            ProjectTypeDetector.isRegenerableDirectory(child.name)) {
          regenerable.add(child.name);
        }
      }
      updatedRepos.add(
        GitRepoInfo(
          name: repo.name,
          path: repo.path,
          projectType: repo.projectType,
          currentBranch: repo.currentBranch,
          remoteName: repo.remoteName,
          remoteUrl: repo.remoteUrl,
          lastCommitDate: repo.lastCommitDate,
          uncommittedCount: repo.uncommittedCount,
          unpushedCommits: repo.unpushedCommits,
          commitsBehind: repo.commitsBehind,
          sizeBytes: indexedBytes > 0 ? indexedBytes : repo.sizeBytes,
          regenerableBytes: repo.regenerableBytes,
          regenerableDirs: regenerable.toList(growable: false)..sort(),
          isNested: repo.isNested,
        ),
      );
    }
    return DeveloperScanResult(
      scanFolders: result.scanFolders,
      repositories: updatedRepos,
      scannedAt: result.scannedAt,
      warnings: result.warnings,
    );
  }

  static Future<String?> _defaultFolderPicker() async {
    try {
      final zenity = await Process.run('zenity', const <String>[
        '--file-selection',
        '--directory',
        '--title=Select Developer Folder',
      ]);
      if (zenity.exitCode == 0) {
        final out = (zenity.stdout as String).trim();
        if (out.isNotEmpty) {
          return out;
        }
      }
    } catch (_) {
      // Fall back to kdialog if zenity is unavailable.
    }
    try {
      final kdialog = await Process.run('kdialog', const <String>[
        '--getexistingdirectory',
      ]);
      if (kdialog.exitCode == 0) {
        final out = (kdialog.stdout as String).trim();
        if (out.isNotEmpty) {
          return out;
        }
      }
    } catch (_) {
      // Neither native picker is available.
    }
    return null;
  }

  static String _normalizePath(String path) {
    var trimmed = path.trim();
    while (trimmed.length > 1 && trimmed.endsWith(Platform.pathSeparator)) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }
}

void _scanIsolateEntry(Map<String, Object?> args) {
  final sendPort = args['sendPort']! as SendPort;
  final folders = (args['folders']! as List<Object?>).cast<String>();

  try {
    final warnings = <String>[];
    final discoveredPaths = <String>{};

    void emitProgress({
      required int scannedFolders,
      required int reposFound,
      String? currentPath,
    }) {
      sendPort.send(<String, Object?>{
        'kind': 'progress',
        'scannedFolders': scannedFolders,
        'totalFolders': folders.length,
        'reposFound': reposFound,
        'currentPath': currentPath,
      });
    }

    for (var i = 0; i < folders.length; i++) {
      final rootPath = folders[i];
      emitProgress(
        scannedFolders: i,
        reposFound: discoveredPaths.length,
        currentPath: rootPath,
      );
      final rootDir = Directory(rootPath);
      if (!rootDir.existsSync()) {
        warnings.add('Folder not found: $rootPath');
        continue;
      }
      _discoverReposRecursive(
        directory: rootDir,
        discoveredPaths: discoveredPaths,
        warnings: warnings,
        onRepoFound: (path) => emitProgress(
          scannedFolders: i,
          reposFound: discoveredPaths.length,
          currentPath: path,
        ),
      );
    }

    final sortedPaths = discoveredPaths.toList()..sort();
    final discoveredSet = sortedPaths.toSet();
    final repos = <GitRepoInfo>[];
    for (var i = 0; i < sortedPaths.length; i++) {
      final repoPath = sortedPaths[i];
      emitProgress(
        scannedFolders: folders.length,
        reposFound: sortedPaths.length,
        currentPath: repoPath,
      );
      final isNested = sortedPaths.any(
        (other) =>
            other != repoPath &&
            repoPath.startsWith('$other${Platform.pathSeparator}'),
      );
      repos.add(
        _inspectRepository(
          repoPath: repoPath,
          isNested: isNested,
          allRepoPaths: discoveredSet,
          warnings: warnings,
        ),
      );
    }

    final result = DeveloperScanResult(
      scanFolders: folders,
      repositories: repos,
      scannedAt: DateTime.now(),
      warnings: warnings,
    );
    sendPort.send(<String, Object?>{
      'kind': 'done',
      'result': result.toJson(),
    });
  } catch (error) {
    sendPort.send(<String, Object?>{
      'kind': 'error',
      'message': error.toString(),
    });
  }
}

void _discoverReposRecursive({
  required Directory directory,
  required Set<String> discoveredPaths,
  required List<String> warnings,
  required void Function(String path) onRepoFound,
}) {
  List<FileSystemEntity> entries;
  try {
    entries = directory.listSync(followLinks: false);
  } on FileSystemException catch (e) {
    warnings.add('Skipped ${directory.path}: ${e.message}');
    return;
  }

  var hasGitMarker = false;
  final subdirs = <Directory>[];

  for (final entity in entries) {
    final name = _basename(entity.path);
    if (name == '.git') {
      hasGitMarker = true;
      continue;
    }
    if (entity is Directory) {
      if (ProjectTypeDetector.isRegenerableDirectory(name)) {
        continue;
      }
      subdirs.add(entity);
    }
  }

  if (hasGitMarker) {
    final added = discoveredPaths.add(directory.path);
    if (added) {
      onRepoFound(directory.path);
    }
  }

  for (final subdir in subdirs) {
    _discoverReposRecursive(
      directory: subdir,
      discoveredPaths: discoveredPaths,
      warnings: warnings,
      onRepoFound: onRepoFound,
    );
  }
}

GitRepoInfo _inspectRepository({
  required String repoPath,
  required bool isNested,
  required Set<String> allRepoPaths,
  required List<String> warnings,
}) {
  final dir = Directory(repoPath);
  final name = _basename(repoPath);

  final topLevelNames = <String>[];
  try {
    for (final entity in dir.listSync(followLinks: false)) {
      topLevelNames.add(_basename(entity.path));
    }
  } on FileSystemException catch (e) {
    warnings.add('Failed listing $repoPath: ${e.message}');
  }

  final projectType = ProjectTypeDetector.detectFromEntries(topLevelNames);
  final sizeMeasurement = _measureRepoSizes(dir, allRepoPaths, warnings);

  final gitEnv = <String, String>{
    'GIT_TERMINAL_PROMPT': '0',
  };

  final statusResult = _runGit(
    repoPath,
    const <String>['status', '--porcelain=v2', '--branch'],
    gitEnv,
  );
  final parsedStatus = statusResult != null
      ? GitStatusParser.parseStatusPorcelainV2(statusResult)
      : const ParsedGitStatus(
          branch: 'HEAD',
          uncommittedCount: 0,
          unpushedCommits: 0,
          commitsBehind: 0,
        );

  final logResult = _runGit(
    repoPath,
    const <String>['log', '-1', '--format=%ct'],
    gitEnv,
  );
  final lastCommitDate = logResult != null
      ? GitStatusParser.parseLastCommitTimestamp(logResult)
      : null;

  final remoteResult = _runGit(
    repoPath,
    const <String>['remote', '-v'],
    gitEnv,
  );
  final primaryRemote = remoteResult != null
      ? GitStatusParser.parsePrimaryRemote(remoteResult)
      : null;

  return GitRepoInfo(
    name: name,
    path: repoPath,
    projectType: projectType,
    currentBranch: parsedStatus.branch,
    remoteName: primaryRemote?.name,
    remoteUrl: primaryRemote?.url,
    lastCommitDate: lastCommitDate,
    uncommittedCount: parsedStatus.uncommittedCount,
    unpushedCommits: parsedStatus.unpushedCommits,
    commitsBehind: parsedStatus.commitsBehind,
    sizeBytes: sizeMeasurement.totalBytes,
    regenerableBytes: sizeMeasurement.regenerableBytes,
    regenerableDirs: sizeMeasurement.regenerableDirs,
    isNested: isNested,
  );
}

String? _runGit(
  String repoPath,
  List<String> args,
  Map<String, String> environment,
) {
  try {
    final result = Process.runSync(
      'git',
      <String>['-C', repoPath, ...args],
      environment: environment,
    );
    if (result.exitCode == 0) {
      return result.stdout as String;
    }
  } catch (_) {
    // Gracefully fall back if git fails (e.g. unborn repo on git log).
  }
  return null;
}

class _RepoSizeMeasurement {
  const _RepoSizeMeasurement({
    required this.totalBytes,
    required this.regenerableBytes,
    required this.regenerableDirs,
  });

  final int totalBytes;
  final int regenerableBytes;
  final List<String> regenerableDirs;
}

_RepoSizeMeasurement _measureRepoSizes(
  Directory repoRoot,
  Set<String> allRepoPaths,
  List<String> warnings,
) {
  var totalBytes = 0;
  var regenerableBytes = 0;
  final regenerableDirs = <String>[];
  final rootPrefix = '${repoRoot.path}${Platform.pathSeparator}';

  void walk(Directory current, {required bool insideRegenerable}) {
    List<FileSystemEntity> entries;
    try {
      entries = current.listSync(followLinks: false);
    } on FileSystemException catch (e) {
      warnings.add('Size read skipped ${current.path}: ${e.message}');
      return;
    }

    for (final entity in entries) {
      if (entity is File) {
        try {
          final length = entity.lengthSync();
          totalBytes += length;
          if (insideRegenerable) {
            regenerableBytes += length;
          }
        } on FileSystemException {
          // Skip unreadable files without failing the repo scan.
        }
      } else if (entity is Directory) {
        if (allRepoPaths.contains(entity.path)) {
          // Nested Git repository is measured separately to avoid double-counting.
          continue;
        }
        final dirName = _basename(entity.path);
        final isRegenRoot =
            !insideRegenerable && ProjectTypeDetector.isRegenerableDirectory(dirName);
        if (isRegenRoot) {
          final relative = entity.path.startsWith(rootPrefix)
              ? entity.path.substring(rootPrefix.length)
              : dirName;
          regenerableDirs.add(relative);
        }
        walk(entity, insideRegenerable: insideRegenerable || isRegenRoot);
      }
    }
  }

  walk(repoRoot, insideRegenerable: false);
  regenerableDirs.sort();

  return _RepoSizeMeasurement(
    totalBytes: totalBytes,
    regenerableBytes: regenerableBytes,
    regenerableDirs: regenerableDirs,
  );
}

String _basename(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  if (idx == -1 || idx == path.length - 1) {
    return path;
  }
  return path.substring(idx + 1);
}

String? _parentDir(String path) {
  final idx = path.lastIndexOf('/');
  if (idx <= 0) {
    return null;
  }
  return path.substring(0, idx);
}

bool _isInsideIgnoredSegment(String path) {
  const ignoredSegments = <String>{
    'node_modules',
    '.dart_tool',
    '.pub-cache',
    '.venv',
    'venv',
    'target',
    'build',
    '.gradle',
    '__pycache__',
    '.tox',
    '.nox',
  };
  final segments = path.split('/');
  // Check parent segments (excluding the file/marker itself at the end).
  for (var i = 0; i < segments.length - 1; i++) {
    final seg = segments[i];
    if (ignoredSegments.contains(seg) || seg == '.git') {
      return true;
    }
  }
  return false;
}

GitRepoInfo _inspectGitMetadataOnly({
  required String repoPath,
  required String name,
  required ProjectType projectType,
  required int sizeBytes,
  required int regenerableBytes,
  required List<String> regenerableDirs,
  required DateTime? fallbackActivity,
  required bool isNested,
}) {
  const gitEnv = <String, String>{'GIT_TERMINAL_PROMPT': '0'};
  final statusResult = _runGit(
    repoPath,
    const <String>['status', '--porcelain=v2', '--branch'],
    gitEnv,
  );
  final parsedStatus = statusResult != null
      ? GitStatusParser.parseStatusPorcelainV2(statusResult)
      : const ParsedGitStatus(
          branch: 'HEAD',
          uncommittedCount: 0,
          unpushedCommits: 0,
          commitsBehind: 0,
        );
  final logResult = _runGit(
    repoPath,
    const <String>['log', '-1', '--format=%ct'],
    gitEnv,
  );
  final lastCommitDate = (logResult != null
          ? GitStatusParser.parseLastCommitTimestamp(logResult)
          : null) ??
      fallbackActivity;
  final remoteResult = _runGit(
    repoPath,
    const <String>['remote', '-v'],
    gitEnv,
  );
  final primaryRemote = remoteResult != null
      ? GitStatusParser.parsePrimaryRemote(remoteResult)
      : null;

  return GitRepoInfo(
    name: name,
    path: repoPath,
    projectType: projectType,
    currentBranch: parsedStatus.branch,
    remoteName: primaryRemote?.name,
    remoteUrl: primaryRemote?.url,
    lastCommitDate: lastCommitDate,
    uncommittedCount: parsedStatus.uncommittedCount,
    unpushedCommits: parsedStatus.unpushedCommits,
    commitsBehind: parsedStatus.commitsBehind,
    sizeBytes: sizeBytes,
    regenerableBytes: regenerableBytes,
    regenerableDirs: regenerableDirs,
    isNested: isNested,
  );
}
