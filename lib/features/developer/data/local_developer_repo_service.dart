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
      final empty = DeveloperScanResult(
        scanFolders: const <String>[],
        repositories: const <GitRepoInfo>[],
        scannedAt: DateTime.now(),
      );
      await _settingsService.setString(_scanCacheKey, jsonEncode(empty.toJson()));
      return empty;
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
          'folders': normalizedFolders,
        },
      );
      final result = await completer.future;
      final enriched = await _enrichFromUnifiedIndex(result);
      await _settingsService.setString(
        _scanCacheKey,
        jsonEncode(enriched.toJson()),
      );
      return enriched;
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
