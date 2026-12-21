import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/developer/data/local_developer_repo_service.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

void main() {
  late AppDatabase db;
  late SettingsService settingsService;
  late Directory tempRoot;
  late LocalDeveloperRepoService service;

  setUp(() async {
    db = AppDatabase.openInMemory();
    settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    tempRoot = await Directory.systemTemp.createTemp('storium_dev_test_');
    service = LocalDeveloperRepoService(settingsService: settingsService);
  });

  tearDown(() async {
    db.close();
    if (tempRoot.existsSync()) {
      await tempRoot.delete(recursive: true);
    }
  });

  Future<void> runGit(
    String cwd,
    List<String> args, {
    String? commitIso,
  }) async {
    final env = <String, String>{
      'GIT_TERMINAL_PROMPT': '0',
      'GIT_AUTHOR_DATE': ?commitIso,
      'GIT_COMMITTER_DATE': ?commitIso,
    };
    final result = await Process.run(
      'git',
      args,
      workingDirectory: cwd,
      environment: env,
    );
    if (result.exitCode != 0) {
      throw StateError(
        'git ${args.join(' ')} failed in $cwd: ${result.stderr}',
      );
    }
  }

  test('discovers nested repos, detects types, git status, and regenerable size', () async {
    final workspace = Directory('${tempRoot.path}/code')..createSync();
    final remoteBare = Directory('${tempRoot.path}/remote.git')..createSync();
    await runGit(remoteBare.path, ['init', '--bare', '-b', 'main']);

    // Parent Node repo with node_modules and unpushed + dirty state.
    final parentRepo = Directory('${workspace.path}/web-app')..createSync();
    await runGit(parentRepo.path, ['init', '-b', 'main']);
    await runGit(parentRepo.path, ['config', 'user.name', 'Tester']);
    await runGit(parentRepo.path, ['config', 'user.email', 'test@local']);
    File('${parentRepo.path}/package.json').writeAsStringSync('{"name":"web"}');
    File('${parentRepo.path}/.gitignore')
        .writeAsStringSync('node_modules/\npackages/\n');
    await runGit(parentRepo.path, ['add', '.']);
    await runGit(
      parentRepo.path,
      ['commit', '-m', 'init'],
      commitIso: '2026-12-01T10:00:00Z',
    );
    await runGit(parentRepo.path, ['remote', 'add', 'origin', remoteBare.path]);
    await runGit(parentRepo.path, ['push', '-u', 'origin', 'main']);

    // Add 1 unpushed commit and 1 dirty file.
    File('${parentRepo.path}/extra.txt').writeAsStringSync('ahead');
    await runGit(parentRepo.path, ['add', '.']);
    await runGit(
      parentRepo.path,
      ['commit', '-m', 'ahead'],
      commitIso: '2026-12-10T10:00:00Z',
    );
    File('${parentRepo.path}/wip.txt').writeAsStringSync('dirty');

    // Add regenerable node_modules (2048 bytes).
    final nodeModules = Directory('${parentRepo.path}/node_modules/pkg')
      ..createSync(recursive: true);
    File('${nodeModules.path}/index.js').writeAsBytesSync(List.filled(2048, 65));

    // Nested Rust repo inside packages/rust-core (stale > 90 days).
    final nestedRepo = Directory('${parentRepo.path}/packages/rust-core')
      ..createSync(recursive: true);
    await runGit(nestedRepo.path, ['init', '-b', 'main']);
    await runGit(nestedRepo.path, ['config', 'user.name', 'Tester']);
    await runGit(nestedRepo.path, ['config', 'user.email', 'test@local']);
    File('${nestedRepo.path}/Cargo.toml').writeAsStringSync('[package]\nname="r"\n');
    File('${nestedRepo.path}/.gitignore').writeAsStringSync('target/\n');
    await runGit(nestedRepo.path, ['add', '.']);
    await runGit(
      nestedRepo.path,
      ['commit', '-m', 'old commit'],
      commitIso: '2025-01-01T10:00:00Z',
    );
    final targetDir = Directory('${nestedRepo.path}/target/debug')
      ..createSync(recursive: true);
    File('${targetDir.path}/lib.rlib').writeAsBytesSync(List.filled(4096, 66));

    await service.saveScanFolders([workspace.path]);
    expect(await service.loadScanFolders(), [workspace.path]);

    final result = await service.scanRepositories([workspace.path]);
    expect(result.repositories.length, 2);

    final web = result.repositories.firstWhere((r) => r.name == 'web-app');
    expect(web.projectType, ProjectType.node);
    expect(web.isNested, isFalse);
    expect(web.currentBranch, 'main');
    expect(web.remoteName, 'origin');
    expect(web.remoteUrl, remoteBare.path);
    expect(web.uncommittedCount, 1);
    expect(web.unpushedCommits, 1);
    expect(web.commitsBehind, 0);
    expect(web.regenerableBytes, 2048);
    expect(web.regenerableDirs, contains('node_modules'));

    final rust = result.repositories.firstWhere((r) => r.name == 'rust-core');
    expect(rust.projectType, ProjectType.rust);
    expect(rust.isNested, isTrue);
    expect(rust.uncommittedCount, 0);
    expect(rust.regenerableBytes, 4096);
    expect(rust.isStale(now: DateTime(2026, 12, 21)), isTrue);

    // Cached result should be persisted and loadable.
    final cached = await service.loadCachedResult();
    expect(cached, isNotNull);
    expect(cached!.repositories.length, 2);
  });
}
