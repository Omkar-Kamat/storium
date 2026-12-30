import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/auto_care/data/local_auto_care_service.dart';
import 'package:storage_keeper/features/auto_care/domain/auto_care_models.dart';
import 'package:storage_keeper/features/automation/data/headless_cli_parser.dart';
import 'package:storage_keeper/features/automation/data/headless_task_runner.dart';
import 'package:storage_keeper/features/automation/data/local_automation_service.dart';
import 'package:storage_keeper/features/automation/data/local_sorting_rule_service.dart';
import 'package:storage_keeper/features/automation/domain/automation_models.dart';
import 'package:storage_keeper/features/automation/domain/automation_scheduler_service.dart';
import 'package:storage_keeper/features/automation/domain/sorting_rule_models.dart';
import 'package:storage_keeper/features/cleanup/data/local_cleanup_service.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';
import 'package:storage_keeper/features/developer/data/dependency_command_runner.dart';
import 'package:storage_keeper/features/developer/data/local_dependency_manager_service.dart';
import 'package:storage_keeper/features/developer/data/local_developer_cache_service.dart';
import 'package:storage_keeper/features/developer/data/local_git_maintenance_service.dart';
import 'package:storage_keeper/features/developer/domain/dependency_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/updates/data/local_update_service.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

class _NoopSchedulerService implements AutomationSchedulerService {
  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<bool> isJobRegistered(AutomationTaskKind task) async => false;

  @override
  Future<void> syncJobs(List<AutomationJobConfig> jobs) async {}

  @override
  Future<void> syncAutoCare({
    required bool enabled,
    AutoCarePreferences? preferences,
  }) async {}

  @override
  Future<bool> isAutoCareRegistered() async => false;
}

class _FakeUpdateCommandRunner implements UpdateCommandRunner {
  @override
  Future<CommandOutput> run(String executable, List<String> arguments) async {
    return const CommandOutput(exitCode: 0, stdout: '', stderr: '');
  }

  @override
  Future<CommandOutput> runStreaming(
    String executable,
    List<String> arguments, {
    void Function(String line)? onLine,
    Duration timeout = const Duration(minutes: 20),
  }) async {
    return const CommandOutput(exitCode: 0, stdout: '', stderr: '');
  }
}

void main() {
  late Directory tempDir;
  late Directory homeDir;
  late Directory workDir;
  late Directory holdingDir;
  late AppDatabase db;
  late SettingsService settingsService;
  late ProtectedLocationsRepository protectedRepo;
  late ActionLogRepository actionLogRepo;
  late TrashIndexRepository trashIndexRepo;
  late RulesRepository rulesRepo;
  late AutoCareSettingsRepository autoCareRepo;
  late DefaultSafetyPolicy policy;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('storium_safety_test_');
    homeDir = Directory('${tempDir.path}/home')..createSync(recursive: true);
    workDir = Directory('${tempDir.path}/work')..createSync(recursive: true);
    holdingDir = Directory('${tempDir.path}/holding')
      ..createSync(recursive: true);
    db = AppDatabase.openInMemory();
    settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
    protectedRepo = SqliteProtectedLocationsRepository(db);
    actionLogRepo = SqliteActionLogRepository(db);
    trashIndexRepo = SqliteTrashIndexRepository(db);
    rulesRepo = SqliteRulesRepository(db);
    autoCareRepo = SqliteAutoCareSettingsRepository(db);
    policy = DefaultSafetyPolicy(
      settingsService: settingsService,
      protectedLocationsRepository: protectedRepo,
      homeDirectoryPath: homeDir.path,
    );
  });

  tearDown(() {
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('SAF-01 / SAF-03: Protected locations', () {
    test(
      'protects system, personal, hidden config, git, sources/manifests, sync folders, and backups',
      () async {
        final personalPlace = Directory('${workDir.path}/ImportantDocs')
          ..createSync(recursive: true);
        await protectedRepo.upsert(
          ProtectedLocationEntry(
            path: personalPlace.path,
            label: 'ImportantDocs',
            createdAt: DateTime.now().toUtc(),
          ),
        );

        final blockedPaths = <String>[
          '/etc/passwd',
          '/usr/bin/env',
          '${homeDir.path}/.ssh/id_ed25519',
          '${homeDir.path}/.config/app/settings.json',
          '${workDir.path}/.env',
          '${workDir.path}/repo/.git/HEAD',
          '${workDir.path}/repo/lib/main.dart',
          '${workDir.path}/repo/pubspec.yaml',
          '${homeDir.path}/Backups/archive.tar.gz',
          '/timeshift/snapshots/2026-01-01',
          '/var/backups/dpkg.status.0',
          '${personalPlace.path}/contract.pdf',
        ];

        for (final path in blockedPaths) {
          await expectLater(
            policy.validateOperation(
              SafetyCheckRequest(
                entryPoint: SafetyEntryPoint.ui,
                operation: SafetyOperationKind.cleanup,
                sourcePath: path,
                approval: SafetyApproval.confirmed,
              ),
            ),
            throwsA(
              isA<SafetyPolicyException>().having(
                (e) => e.code,
                'code',
                SafetyViolationCode.protectedLocation,
              ),
            ),
            reason: 'Expected $path to be protected',
          );
        }

        // Sync folders block automation/unacknowledged changes, and warn when acknowledged in UI.
        final syncFile = File('${homeDir.path}/Dropbox/notes.txt')
          ..createSync(recursive: true)
          ..writeAsStringSync('synced');

        await expectLater(
          policy.validateOperation(
            SafetyCheckRequest(
              entryPoint: SafetyEntryPoint.automation,
              operation: SafetyOperationKind.automation,
              sourcePath: syncFile.path,
            ),
          ),
          throwsA(
            isA<SafetyPolicyException>().having(
              (e) => e.code,
              'code',
              SafetyViolationCode.syncFolderWarning,
            ),
          ),
        );

        final ackResult = await policy.validateOperation(
          SafetyCheckRequest(
            entryPoint: SafetyEntryPoint.ui,
            operation: SafetyOperationKind.filing,
            sourcePath: syncFile.path,
            approval: const SafetyApproval(
              explicitUserApproval: true,
              syncFolderAcknowledged: true,
            ),
          ),
        );
        expect(ackResult.warnings, isNotEmpty);
      },
    );
  });

  group('SAF-02: Identity revalidation, containment & symlink races', () {
    test('rejects mutation when file changes after identity capture', () async {
      final target = File('${workDir.path}/note.txt')
        ..writeAsStringSync('initial');
      final snapshot = await policy.captureIdentity(target.path);
      expect(snapshot, isNotNull);

      // Mutate file on disk before execution.
      target.writeAsStringSync('modified-content-longer');

      await expectLater(
        policy.validateOperation(
          SafetyCheckRequest(
            entryPoint: SafetyEntryPoint.ui,
            operation: SafetyOperationKind.filing,
            sourcePath: target.path,
            expectedIdentity: snapshot,
            approval: SafetyApproval.confirmed,
          ),
        ),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.identityMismatch,
          ),
        ),
      );
    });

    test('rejects symlink source, traversal, and escaping destination symlink', () async {
      final realFile = File('${workDir.path}/real.txt')
        ..writeAsStringSync('real');
      final symlinkSource = Link('${workDir.path}/link.txt')
        ..createSync(realFile.path);

      await expectLater(
        policy.validateOperation(
          SafetyCheckRequest(
            entryPoint: SafetyEntryPoint.ui,
            operation: SafetyOperationKind.trash,
            sourcePath: symlinkSource.path,
            approval: SafetyApproval.confirmed,
          ),
        ),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.symlinkRace,
          ),
        ),
      );

      final destRoot = Directory('${workDir.path}/dest_root')..createSync();
      final outsideDir = Directory('${workDir.path}/outside')..createSync();
      Link('${destRoot.path}/escape').createSync(outsideDir.path);

      await expectLater(
        policy.validateOperation(
          SafetyCheckRequest(
            entryPoint: SafetyEntryPoint.ui,
            operation: SafetyOperationKind.filing,
            sourcePath: realFile.path,
            destinationPath: '${destRoot.path}/escape/real.txt',
            destinationRoot: destRoot.path,
            approval: SafetyApproval.confirmed,
          ),
        ),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.destinationOutsideRoot,
          ),
        ),
      );

      await expectLater(
        policy.validateOperation(
          SafetyCheckRequest(
            entryPoint: SafetyEntryPoint.ui,
            operation: SafetyOperationKind.filing,
            sourcePath: realFile.path,
            destinationPath: '${destRoot.path}/../outside/real.txt',
            destinationRoot: destRoot.path,
            approval: SafetyApproval.confirmed,
          ),
        ),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.symlinkRace,
          ),
        ),
      );
    });
  });

  group('SAF-04 & SAF-05: Explicit approval & metadata preservation', () {
    test('requires explicit user approval for destructive personal-file actions', () async {
      final photo = File('${homeDir.path}/Pictures/family.jpg')
        ..createSync(recursive: true)
        ..writeAsStringSync('jpeg-bytes');

      await expectLater(
        policy.validateOperation(
          SafetyCheckRequest(
            entryPoint: SafetyEntryPoint.ui,
            operation: SafetyOperationKind.trash,
            sourcePath: photo.path,
          ),
        ),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.explicitApprovalRequired,
          ),
        ),
      );

      // Automation is never allowed to trash personal files even with flag.
      await expectLater(
        policy.validateOperation(
          SafetyCheckRequest(
            entryPoint: SafetyEntryPoint.automation,
            operation: SafetyOperationKind.trash,
            sourcePath: photo.path,
            approval: SafetyApproval.confirmed,
          ),
        ),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.explicitApprovalRequired,
          ),
        ),
      );

      // Confirmed UI operation succeeds.
      final ok = await policy.validateOperation(
        SafetyCheckRequest(
          entryPoint: SafetyEntryPoint.ui,
          operation: SafetyOperationKind.trash,
          sourcePath: photo.path,
          approval: SafetyApproval.confirmed,
        ),
      );
      expect(ok.revalidatedIdentity, isNotNull);
    });

    test('PosixMetadataPreserver preserves permissions and mtime', () async {
      final preserver = PosixMetadataPreserver();
      final src = File('${workDir.path}/script.sh')
        ..writeAsStringSync('#!/bin/sh\necho hi\n');
      final dst = File('${workDir.path}/script_copy.sh')
        ..writeAsStringSync('#!/bin/sh\necho hi\n');

      Process.runSync('chmod', <String>['0750', src.path]);
      final expectedMtime = DateTime.utc(2024, 5, 10, 12, 30);
      src.setLastModifiedSync(expectedMtime);

      final captured = await preserver.capture(src.path);
      expect(captured, isNotNull);
      await preserver.apply(dst.path, captured);

      final dstStat = dst.statSync();
      expect(dstStat.mode & 0x0FFF, equals(0x1E8)); // 0750 octal == 0x1E8
      expect(
        dstStat.modified.toUtc().millisecondsSinceEpoch,
        closeTo(expectedMtime.millisecondsSinceEpoch, 1000),
      );
    });
  });

  group('SAF-14 & SAF-15: Read-only mode blocks every entry point', () {
    test('blocks UI / core mutators when read-only mode is enabled', () async {
      await policy.setReadOnlyMode(true);
      expect(await policy.isReadOnlyMode(), isTrue);

      final sample = File('${workDir.path}/sample.tmp')
        ..writeAsStringSync('keep-me');
      final destDir = Directory('${workDir.path}/dest')..createSync();

      final safeTrash = DefaultSafeTrashService(
        trashIndexRepository: trashIndexRepo,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        holdingDirectoryPath: holdingDir.path,
        safetyPolicy: policy,
      );
      final mover = SafeFileMover(
        actionLogRepository: actionLogRepo,
        safetyPolicy: policy,
      );
      final cleanup = LocalCleanupService(
        safeTrashService: safeTrash,
        settingsService: settingsService,
        safetyPolicy: policy,
      );
      final updates = LocalUpdateService(
        settingsService: settingsService,
        commandRunner: _FakeUpdateCommandRunner(),
        safetyPolicy: policy,
      );

      await expectLater(
        safeTrash.moveToHolding(sample.path),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.readOnlyMode,
          ),
        ),
      );
      await expectLater(
        safeTrash.emptyRecovery(userConfirmed: true),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.readOnlyMode,
          ),
        ),
      );
      await expectLater(
        mover.moveFile(sourcePath: sample.path, destinationDir: destDir.path),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.readOnlyMode,
          ),
        ),
      );
      await expectLater(
        cleanup.cleanSelected(
          categories: <CleanupCategory>[
            CleanupCategory(
              id: CleanupCategoryId.userCaches,
              title: 'User caches',
              explanation: 'Temporary cache files',
              requiresAdmin: false,
              items: <CleanupItem>[
                CleanupItem(
                  path: sample.path,
                  name: 'sample.tmp',
                  sizeBytes: 7,
                ),
              ],
              totalBytes: 7,
            ),
          ],
          dryRun: false,
        ),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.readOnlyMode,
          ),
        ),
      );
      await expectLater(
        updates.installUpdates(const <PendingUpdate>[]),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.readOnlyMode,
          ),
        ),
      );

      // Read-only scan/validation remains allowed.
      await policy.validateOperation(
        SafetyCheckRequest(
          entryPoint: SafetyEntryPoint.ui,
          operation: SafetyOperationKind.scan,
          sourcePath: sample.path,
        ),
      );
      expect(sample.existsSync(), isTrue);
    });

    test('blocks CLI entry point when --read-only or read-only setting is active', () async {
      final parsed = HeadlessCliParser.parse(
        <String>['--task=safe-junk-cleanup', '--read-only'],
      );
      expect(parsed.isHeadless, isTrue);
      expect(parsed.readOnly, isTrue);

      final errors = <String>[];
      final runner = HeadlessTaskRunner(
        safetyPolicy: policy,
        stderrWrite: errors.add,
      );
      final exitCode = await runner.run(parsed);
      expect(exitCode, equals(1));
      expect(errors.join('\n'), contains('Read-Only'));

      // Persisted read-only mode also blocks CLI without --read-only flag.
      await policy.setReadOnlyMode(true);
      final parsedPersisted = HeadlessCliParser.parse(
        <String>['--task=purge-expired-trash'],
      );
      final errors2 = <String>[];
      final runner2 = HeadlessTaskRunner(
        safetyPolicy: policy,
        stderrWrite: errors2.add,
      );
      final exitCode2 = await runner2.run(parsedPersisted);
      expect(exitCode2, equals(1));
      expect(errors2.join('\n'), contains('Read-Only'));
    });

    test('blocks Automation entry points when read-only mode is active', () async {
      await policy.setReadOnlyMode(true);

      final safeTrash = DefaultSafeTrashService(
        trashIndexRepository: trashIndexRepo,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        holdingDirectoryPath: holdingDir.path,
        safetyPolicy: policy,
      );
      final cleanup = LocalCleanupService(
        safeTrashService: safeTrash,
        settingsService: settingsService,
        safetyPolicy: policy,
      );
      final updates = LocalUpdateService(
        settingsService: settingsService,
        commandRunner: _FakeUpdateCommandRunner(),
        safetyPolicy: policy,
      );

      final automation = LocalAutomationService(
        settingsService: settingsService,
        cleanupService: cleanup,
        safeTrashService: safeTrash,
        updateService: updates,
        schedulerService: _NoopSchedulerService(),
        safetyPolicy: policy,
      );
      final autoRun = await automation.runTask(
        AutomationTaskKind.safeJunkCleanup,
      );
      expect(autoRun.success, isFalse);
      expect(autoRun.errorMessage, contains('Read-Only'));

      final autoCare = LocalAutoCareService(
        autoCareSettingsRepository: autoCareRepo,
        settingsService: settingsService,
        cleanupService: cleanup,
        safeTrashService: safeTrash,
        safetyPolicy: policy,
      );
      await expectLater(
        autoCare.runAutoCare(),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.readOnlyMode,
          ),
        ),
      );

      final sorting = LocalSortingRuleService(
        rulesRepository: rulesRepo,
        actionLogRepository: actionLogRepo,
        safeTrashService: safeTrash,
        settingsService: settingsService,
        safetyPolicy: policy,
      );
      await expectLater(
        sorting.applyMatches(const <RuleMatchCandidate>[]),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.readOnlyMode,
          ),
        ),
      );
    });

    test('blocks Labs entry points when read-only mode is active', () async {
      await policy.setReadOnlyMode(true);

      final safeTrash = DefaultSafeTrashService(
        trashIndexRepository: trashIndexRepo,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        holdingDirectoryPath: holdingDir.path,
        safetyPolicy: policy,
      );
      final devCache = LocalDeveloperCacheService(
        safeTrashService: safeTrash,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        safetyPolicy: policy,
      );
      final gitMaint = LocalGitMaintenanceService(
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        safetyPolicy: policy,
      );
      final depManager = LocalDependencyManagerService(
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        safetyPolicy: policy,
        commandRunner: (
          String executable,
          List<String> arguments, {
          required String workingDirectory,
          Map<String, String>? environment,
        }) async {
          return const DependencyCommandResult(
            exitCode: 0,
            stdout: '',
            stderr: '',
          );
        },
      );

      await expectLater(
        devCache.cleanProjectArtifacts(const <ProjectArtifact>[]),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.readOnlyMode,
          ),
        ),
      );
      await expectLater(
        devCache.hibernateProjects(const <HibernationProjectSummary>[]),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.readOnlyMode,
          ),
        ),
      );
      await expectLater(
        gitMaint.deleteBranch(
          repoPath: workDir.path,
          branchName: 'feature/old',
          commitId: 'abc1234',
        ),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.readOnlyMode,
          ),
        ),
      );
      await expectLater(
        depManager.updateDependencyOnNewBranch(
          repo: GitRepoInfo(
            path: workDir.path,
            name: 'repo',
            projectType: ProjectType.flutterDart,
            currentBranch: 'main',
            remoteName: 'origin',
            remoteUrl: 'https://example.com/repo.git',
            lastCommitDate: DateTime.now().toUtc(),
            uncommittedCount: 0,
            unpushedCommits: 0,
            commitsBehind: 0,
            sizeBytes: 1024,
            regenerableBytes: 0,
            regenerableDirs: const <String>[],
          ),
          dependency: const ProjectDependency(
            name: 'path',
            currentVersion: '1.8.0',
            latestVersion: '1.9.0',
          ),
        ),
        throwsA(
          isA<SafetyPolicyException>().having(
            (e) => e.code,
            'code',
            SafetyViolationCode.readOnlyMode,
          ),
        ),
      );
    });

    test(
      'SafeFileMover blocks protected destination before creating directories',
      () async {
        final srcFile = File('${workDir.path}/sample.txt')
          ..writeAsStringSync('hello');
        final protectedDest = '${homeDir.path}/.ssh/new_subdir';
        final mover = SafeFileMover(
          actionLogRepository: actionLogRepo,
          safetyPolicy: policy,
        );

        await expectLater(
          mover.moveFile(
            sourcePath: srcFile.path,
            destinationDir: protectedDest,
          ),
          throwsA(isA<SafeMoveException>()),
        );
        expect(Directory(protectedDest).existsSync(), isFalse);
        expect(srcFile.existsSync(), isTrue);
      },
    );
  });
}
