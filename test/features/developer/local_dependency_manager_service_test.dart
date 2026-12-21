import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/features/developer/data/dependency_command_runner.dart';
import 'package:storage_keeper/features/developer/data/local_dependency_manager_service.dart';
import 'package:storage_keeper/features/developer/domain/dependency_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late ActionLogRepository actionLogRepo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('storium_dep_mgr_test_');
    db = AppDatabase.openInMemory();
    actionLogRepo = SqliteActionLogRepository(db);
  });

  tearDown(() async {
    db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  GitRepoInfo makeRepo(String name, ProjectType type, {String branch = 'main'}) {
    final dir = Directory('${tempDir.path}/$name')..createSync(recursive: true);
    return GitRepoInfo(
      name: name,
      path: dir.path,
      projectType: type,
      currentBranch: branch,
      remoteName: 'origin',
      remoteUrl: 'https://example.com/$name.git',
      lastCommitDate: DateTime(2026, 12, 2),
      uncommittedCount: 0,
      unpushedCommits: 0,
      commitsBehind: 0,
      sizeBytes: 1024,
      regenerableBytes: 0,
      regenerableDirs: const <String>[],
    );
  }

  test('inspectProject detects manifests, parses outdated/audit/licenses, and builds cross-project summary', () async {
    final nodeRepo = makeRepo('web-app', ProjectType.node);
    await File('${nodeRepo.path}/package.json').writeAsString(
      '{"name":"web-app","dependencies":{"lodash":"^4.17.20","axios":"^1.6.0"}}',
    );
    await File('${nodeRepo.path}/package-lock.json').writeAsString('{}');

    final nodeRepo2 = makeRepo('api-app', ProjectType.node);
    await File('${nodeRepo2.path}/package.json').writeAsString(
      '{"name":"api-app","dependencies":{"lodash":"^4.17.21"}}',
    );
    await File('${nodeRepo2.path}/package-lock.json').writeAsString('{}');

    final service = LocalDependencyManagerService(
      actionLogRepository: actionLogRepo,
      cacheSizeLookup: (eco, pkg) async => pkg == 'lodash' ? 4096 : 0,
      commandRunner: (exe, args, {required workingDirectory, environment}) async {
        if (exe == 'npm' && args.first == 'outdated') {
          if (workingDirectory == nodeRepo.path) {
            return const DependencyCommandResult(
              exitCode: 1,
              stdout:
                  '{"lodash":{"current":"4.17.20","wanted":"4.17.21","latest":"4.17.21"}}',
              stderr: '',
            );
          }
          return const DependencyCommandResult(
            exitCode: 0,
            stdout: '{}',
            stderr: '',
          );
        }
        if (exe == 'npm' && args.first == 'audit') {
          if (workingDirectory == nodeRepo.path) {
            return const DependencyCommandResult(
              exitCode: 1,
              stdout:
                  '{"vulnerabilities":{"lodash":{"name":"lodash","severity":"high","via":[{"source":1065,"name":"lodash","title":"Prototype Pollution","severity":"high"}]}}}',
              stderr: '',
            );
          }
          return const DependencyCommandResult(
            exitCode: 0,
            stdout: '{"vulnerabilities":{}}',
            stderr: '',
          );
        }
        if (exe == 'npm' && args.first == 'ls') {
          return const DependencyCommandResult(
            exitCode: 0,
            stdout:
                '{"dependencies":{"lodash":{"version":"4.17.20","license":"MIT"}}}',
            stderr: '',
          );
        }
        return const DependencyCommandResult(exitCode: 0, stdout: '', stderr: '');
      },
    );

    final reports = await service.inspectAllProjects([nodeRepo, nodeRepo2]);
    expect(reports, hasLength(2));
    final first = reports.first;
    expect(first.files.manifestFile, 'package.json');
    expect(first.files.lockFile, 'package-lock.json');
    final lodash = first.dependencies.firstWhere((d) => d.name == 'lodash');
    expect(lodash.updateSeverity, UpdateSeverity.patch);
    expect(lodash.license, 'MIT');
    expect(lodash.advisories, hasLength(1));
    expect(lodash.advisories.first.severity, AdvisorySeverity.high);

    final cross = await service.buildCrossProjectSummary(reports);
    expect(cross, hasLength(1));
    expect(cross.first.packageName, 'lodash');
    expect(cross.first.projectCount, 2);
    expect(cross.first.sharedCacheBytes, 4096);
  });

  test('updateDependencyOnNewBranch refuses when working tree is dirty', () async {
    final repo = makeRepo('dirty-repo', ProjectType.flutterDart);
    final commandsRun = <String>[];

    final service = LocalDependencyManagerService(
      actionLogRepository: actionLogRepo,
      commandRunner: (exe, args, {required workingDirectory, environment}) async {
        commandsRun.add('$exe ${args.join(' ')}');
        if (exe == 'git' && args.first == 'status') {
          return const DependencyCommandResult(
            exitCode: 0,
            stdout: ' M pubspec.yaml\n',
            stderr: '',
          );
        }
        return const DependencyCommandResult(exitCode: 0, stdout: '', stderr: '');
      },
    );

    final result = await service.updateDependencyOnNewBranch(
      repo: repo,
      dependency: const ProjectDependency(
        name: 'http',
        currentVersion: '0.13.6',
        latestVersion: '1.2.2',
        updateSeverity: UpdateSeverity.major,
      ),
    );

    expect(result.succeeded, isFalse);
    expect(result.refusalReason, contains('uncommitted changes'));
    expect(commandsRun, ['git status --porcelain']);
  });

  test('updateDependencyOnNewBranch creates new branch, runs tests, shows diff, and supports one-click revert', () async {
    final repo = makeRepo('clean-repo', ProjectType.flutterDart);
    await File('${repo.path}/pubspec.yaml').writeAsString('name: clean_repo\n');
    final commandsRun = <String>[];
    var currentBranch = 'main';

    final service = LocalDependencyManagerService(
      actionLogRepository: actionLogRepo,
      commandRunner: (exe, args, {required workingDirectory, environment}) async {
        commandsRun.add('$exe ${args.join(' ')}');
        if (exe == 'git' && args[0] == 'status') {
          return const DependencyCommandResult(exitCode: 0, stdout: '', stderr: '');
        }
        if (exe == 'git' && args[0] == 'checkout') {
          if (args.length >= 3 && args[1] == '-b') {
            currentBranch = args[2];
          } else if (args.length >= 2) {
            currentBranch = args[1];
          }
          return const DependencyCommandResult(exitCode: 0, stdout: '', stderr: '');
        }
        if (exe == 'git' && args[0] == 'rev-parse' && args[1] == '--abbrev-ref') {
          return DependencyCommandResult(
            exitCode: 0,
            stdout: '$currentBranch\n',
            stderr: '',
          );
        }
        if (exe == 'git' && args[0] == 'rev-parse' && args[1] == '--verify') {
          return const DependencyCommandResult(
            exitCode: 1,
            stdout: '',
            stderr: 'not found',
          );
        }
        if (exe == 'git' && args[0] == 'diff') {
          return const DependencyCommandResult(
            exitCode: 0,
            stdout: '--- a/pubspec.lock\n+++ b/pubspec.lock\n-  version: "0.13.6"\n+  version: "1.2.2"',
            stderr: '',
          );
        }
        if (exe == 'dart' && args[0] == 'test') {
          return const DependencyCommandResult(
            exitCode: 0,
            stdout: '00:01 +5: All tests passed!',
            stderr: '',
          );
        }
        return const DependencyCommandResult(exitCode: 0, stdout: '', stderr: '');
      },
    );

    final result = await service.updateDependencyOnNewBranch(
      repo: repo,
      dependency: const ProjectDependency(
        name: 'http',
        currentVersion: '0.13.6',
        latestVersion: '1.2.2',
        updateSeverity: UpdateSeverity.major,
      ),
    );

    expect(result.succeeded, isTrue);
    expect(result.branchName, 'chore/update-http-1.2.2');
    expect(result.previousBranch, 'main');
    expect(result.testsPassed, isTrue);
    expect(result.gitDiff, contains('+  version: "1.2.2"'));
    expect(commandsRun.any((c) => c.contains('git commit')), isFalse);

    final reverted = await service.revertDependencyUpdate(
      repo: repo,
      previousResult: result,
    );
    expect(reverted.reverted, isTrue);
    expect(commandsRun, contains('git reset --hard HEAD'));
    expect(commandsRun, contains('git checkout main'));
    expect(commandsRun, contains('git branch -D -- chore/update-http-1.2.2'));

    final logs = await actionLogRepo.getRecent(limit: 10);
    expect(logs.map((l) => l.actionType), containsAll(['dependency_update', 'dependency_revert']));
  });
}
