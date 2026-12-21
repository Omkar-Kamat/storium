import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/features/developer/data/local_git_maintenance_service.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_models.dart';

GitRepoInfo _makeRepo({
  required String name,
  required String path,
  String? remoteName = 'origin',
  int uncommittedCount = 0,
  int unpushedCommits = 0,
  int commitsBehind = 0,
}) {
  return GitRepoInfo(
    name: name,
    path: path,
    projectType: ProjectType.flutterDart,
    currentBranch: 'main',
    remoteName: remoteName,
    remoteUrl: remoteName == null ? null : 'git@example.com:org/$name.git',
    lastCommitDate: DateTime(2026, 12, 20),
    uncommittedCount: uncommittedCount,
    unpushedCommits: unpushedCommits,
    commitsBehind: commitsBehind,
    sizeBytes: 2048,
    regenerableBytes: 0,
    regenerableDirs: const <String>[],
  );
}

void main() {
  late AppDatabase db;
  late SqliteActionLogRepository actionLogRepo;

  setUp(() async {
    db = AppDatabase.openInMemory();
    actionLogRepo = SqliteActionLogRepository(db);
  });

  tearDown(() {
    db.close();
  });

  test('fetchAllRepositories reports progress and per-repo errors', () async {
    final service = LocalGitMaintenanceService(
      actionLogRepository: actionLogRepo,
      commandRunner: (args, {required workingDirectory}) async {
        if (workingDirectory == '/repos/fail') {
          return const GitCommandResult(
            exitCode: 128,
            stdout: '',
            stderr: 'Could not read from remote repository.',
          );
        }
        return const GitCommandResult(
          exitCode: 0,
          stdout: '',
          stderr: 'From origin\n * [new branch] main -> origin/main',
        );
      },
    );

    final progressEvents = <GitFetchProgress>[];
    final result = await service.fetchAllRepositories(
      <GitRepoInfo>[
        _makeRepo(name: 'ok', path: '/repos/ok'),
        _makeRepo(name: 'fail', path: '/repos/fail'),
        _makeRepo(name: 'local-only', path: '/repos/local', remoteName: null),
      ],
      onProgress: progressEvents.add,
    );

    expect(result.succeededCount, 1);
    expect(result.failedCount, 2);
    expect(result.failures[0].repoName, 'fail');
    expect(
      result.failures[0].errorMessage,
      contains('Could not read from remote'),
    );
    expect(result.failures[1].repoName, 'local-only');
    expect(progressEvents.last.completedCount, 3);
  });

  test('pullFastForwardIfClean refuses dirty tree and runs --ff-only when clean',
      () async {
    final commandsRun = <List<String>>[];
    final service = LocalGitMaintenanceService(
      actionLogRepository: actionLogRepo,
      commandRunner: (args, {required workingDirectory}) async {
        commandsRun.add(args);
        if (args.first == 'status') {
          return const GitCommandResult(exitCode: 0, stdout: '', stderr: '');
        }
        return const GitCommandResult(
          exitCode: 0,
          stdout: 'Fast-forward\n 1 file changed',
          stderr: '',
        );
      },
    );

    final dirtyResult = await service.pullFastForwardIfClean(
      _makeRepo(name: 'dirty', path: '/repos/dirty', uncommittedCount: 2, commitsBehind: 1),
    );
    expect(dirtyResult.success, isFalse);
    expect(dirtyResult.eligibility, GitPullEligibility.dirtyWorkingTree);
    expect(commandsRun, isEmpty);

    final cleanResult = await service.pullFastForwardIfClean(
      _makeRepo(name: 'clean', path: '/repos/clean', commitsBehind: 3),
    );
    expect(cleanResult.success, isTrue);
    expect(commandsRun.any((c) => c.contains('--ff-only')), isTrue);
  });

  test('deleteBranch logs commit ID before deletion and undoDeleteBranch recreates it',
      () async {
    final commandsRun = <List<String>>[];
    final service = LocalGitMaintenanceService(
      actionLogRepository: actionLogRepo,
      commandRunner: (args, {required workingDirectory}) async {
        commandsRun.add(args);
        if (args[0] == 'rev-parse') {
          return const GitCommandResult(
            exitCode: 0,
            stdout: 'deadbeef1234567890abcdef1234567890abcdef\n',
            stderr: '',
          );
        }
        return const GitCommandResult(exitCode: 0, stdout: '', stderr: '');
      },
    );

    final protectedRes = await service.deleteBranch(
      repoPath: '/repos/app',
      branchName: 'main',
      commitId: 'abc',
      defaultBranch: 'main',
    );
    expect(protectedRes.success, isFalse);
    expect(await actionLogRepo.getRecent(), isEmpty);

    final delRes = await service.deleteBranch(
      repoPath: '/repos/app',
      branchName: 'feature/old',
      commitId: 'fallback',
      defaultBranch: 'main',
    );
    expect(delRes.success, isTrue);
    expect(delRes.actionLogId, isNotNull);
    expect(delRes.commitId, 'deadbeef1234567890abcdef1234567890abcdef');

    final logged = await actionLogRepo.getById(delRes.actionLogId!);
    expect(logged, isNotNull);
    expect(logged!.status, ActionLogStatus.applied);
    final undoMap = jsonDecode(logged.undoData) as Map<String, Object?>;
    expect(undoMap['commitId'], 'deadbeef1234567890abcdef1234567890abcdef');
    expect(undoMap['branchName'], 'feature/old');

    final undoRes = await service.undoDeleteBranch(
      actionLogId: delRes.actionLogId!,
      repoPath: '/repos/app',
      branchName: 'feature/old',
      commitId: delRes.commitId,
    );
    expect(undoRes.success, isTrue);
    expect(
      commandsRun.any(
        (c) =>
            c.length == 4 &&
            c[0] == 'branch' &&
            c[1] == '--' &&
            c[2] == 'feature/old' &&
            c[3] == 'deadbeef1234567890abcdef1234567890abcdef',
      ),
      isTrue,
    );
    final updatedLog = await actionLogRepo.getById(delRes.actionLogId!);
    expect(updatedLog!.status, ActionLogStatus.undone);
  });
}
