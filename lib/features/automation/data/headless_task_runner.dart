import '../../../core/auth/admin_session_service.dart';
import '../../../core/database/database.dart';
import '../../../core/safety/safety.dart';
import '../../../core/services/learned_filing_preferences_service.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../../auto_care/data/local_auto_care_service.dart';
import '../../cleanup/data/local_cleanup_service.dart';
import '../../developer/data/local_dependency_manager_service.dart';
import '../../developer/data/local_developer_cache_service.dart';
import '../../developer/data/local_developer_repo_service.dart';
import '../../developer/data/local_git_maintenance_service.dart';
import '../../updates/data/local_update_service.dart';
import '../domain/automation_models.dart';
import '../domain/automation_service.dart';
import 'headless_cli_parser.dart';
import 'local_automation_service.dart';
import 'local_sorting_rule_service.dart';
import 'systemd_scheduler_service.dart';

/// Pure-Dart runner for executing a single named Storage Keeper task in
/// headless mode and exiting cleanly.
class HeadlessTaskRunner {
  /// Creates a [HeadlessTaskRunner].
  const HeadlessTaskRunner({
    this.automationService,
    this.safetyPolicy,
    void Function(String line)? stdoutWrite,
    void Function(String line)? stderrWrite,
  })  : _stdout = stdoutWrite,
        _stderr = stderrWrite;

  /// Optional injected automation service (used for testing).
  final AutomationService? automationService;

  /// Optional injected safety policy (used for testing).
  final SafetyPolicy? safetyPolicy;
  final void Function(String line)? _stdout;
  final void Function(String line)? _stderr;

  void _out(String line) {
    final fn = _stdout;
    if (fn != null) {
      fn(line);
    } else {
      // ignore: avoid_print
      print(line);
    }
  }

  void _err(String line) {
    final fn = _stderr;
    if (fn != null) {
      fn(line);
    } else {
      // ignore: avoid_print
      print('[ERROR] $line');
    }
  }

  /// Executes headless CLI [options] and returns a process exit code.
  Future<int> run(HeadlessCliOptions options) async {
    if (options.errorMessage != null) {
      _err(options.errorMessage!);
      _out(HeadlessCliParser.usageText());
      return 2;
    }

    if (options.showHelp) {
      _out(HeadlessCliParser.usageText());
      return 0;
    }

    if (options.listTasks) {
      _out('auto-care\tAuto Care (background care)');
      for (final task in AutomationTaskKind.values) {
        _out('${task.cliName}\t${task.title}');
      }
      return 0;
    }

    if (!options.dryRun && options.readOnly) {
      _err(
        'Read-Only mode is active (--read-only). Mutating CLI tasks are blocked.',
      );
      return 1;
    }

    if (!options.dryRun && safetyPolicy != null) {
      try {
        await safetyPolicy!.ensureWritable(
          entryPoint: SafetyEntryPoint.cli,
          operation: SafetyOperationKind.automation,
        );
      } on SafetyPolicyException catch (error) {
        _err(error.message);
        return 1;
      }
    }

    if (options.isAutoCareTask) {
      AppDatabase? ownedDatabase;
      try {
        final db = AppDatabase.open();
        ownedDatabase = db;
        final settingsRepo = SqliteSettingsRepository(db);
        final trashRepo = SqliteTrashIndexRepository(db);
        final actionLogRepo = SqliteActionLogRepository(db);
        final autoCareRepo = SqliteAutoCareSettingsRepository(db);
        final protectedRepo = SqliteProtectedLocationsRepository(db);
        final settings = DefaultSettingsService(settingsRepo);
        final policy = safetyPolicy ??
            DefaultSafetyPolicy(
              settingsService: settings,
              protectedLocationsRepository: protectedRepo,
              readOnlyOverride: options.readOnly ? true : null,
            );
        if (!options.dryRun) {
          await policy.ensureWritable(
            entryPoint: SafetyEntryPoint.cli,
            operation: SafetyOperationKind.automation,
          );
        }
        final journalRepo = SqliteOperationJournalRepository(db);
        final safeTrash = DefaultSafeTrashService(
          trashIndexRepository: trashRepo,
          actionLogRepository: actionLogRepo,
          settingsService: settings,
          safetyPolicy: policy,
          journalRepository: journalRepo,
        );
        final cleanup = LocalCleanupService(
          safeTrashService: safeTrash,
          protectedLocationsRepository: protectedRepo,
          settingsService: settings,
          safetyPolicy: policy,
        );
        final updates = LocalUpdateService(
          settingsService: settings,
          actionLogRepository: actionLogRepo,
          cleanupService: cleanup,
          safetyPolicy: policy,
        );
        final adminSession = DefaultAdminSessionService(
          settingsService: settings,
        );
        final sortingRules = LocalSortingRuleService(
          rulesRepository: SqliteRulesRepository(db),
          actionLogRepository: actionLogRepo,
          safeTrashService: safeTrash,
          protectedLocationsRepository: protectedRepo,
          settingsService: settings,
          safetyPolicy: policy,
        );
        final learnedPrefs = LocalLearnedFilingPreferencesService(
          preferencesRepository: SqliteFilingPreferencesRepository(db),
          settingsService: settings,
        );
        final autoCare = LocalAutoCareService(
          autoCareSettingsRepository: autoCareRepo,
          settingsService: settings,
          actionLogRepository: actionLogRepo,
          notificationService: LocalDesktopNotificationService(
            settingsService: settings,
          ),
          schedulerService: SystemdSchedulerService(),
          cleanupService: cleanup,
          safeTrashService: safeTrash,
          protectedLocationsRepository: protectedRepo,
          updateService: updates,
          adminSessionService: adminSession,
          sortingRuleService: sortingRules,
          learnedFilingPreferencesService: learnedPrefs,
          safetyPolicy: policy,
        );
        final result = await autoCare.runAutoCare(ignoreIdle: false);
        _out('[auto-care] ${result.summary}');
        return 0;
      } on SafetyPolicyException catch (error) {
        _err(error.message);
        return 1;
      } catch (error) {
        _err('Auto Care failed: $error');
        return 1;
      } finally {
        ownedDatabase?.close();
      }
    }

    final task = options.taskKind;
    if (task == null) {
      _err('No task specified.');
      return 2;
    }

    AppDatabase? ownedDatabase;
    try {
      final service = automationService ??
          () {
            final db = AppDatabase.open();
            ownedDatabase = db;
            final settingsRepo = SqliteSettingsRepository(db);
            final trashRepo = SqliteTrashIndexRepository(db);
            final actionLogRepo = SqliteActionLogRepository(db);
            final protectedRepo = SqliteProtectedLocationsRepository(db);
            final settings = DefaultSettingsService(settingsRepo);
            final policy = safetyPolicy ??
                DefaultSafetyPolicy(
                  settingsService: settings,
                  protectedLocationsRepository: protectedRepo,
                  readOnlyOverride: options.readOnly ? true : null,
                );
            final journalRepo = SqliteOperationJournalRepository(db);
            final safeTrash = DefaultSafeTrashService(
              trashIndexRepository: trashRepo,
              actionLogRepository: actionLogRepo,
              settingsService: settings,
              safetyPolicy: policy,
              journalRepository: journalRepo,
            );
            final cleanup = LocalCleanupService(
              safeTrashService: safeTrash,
              protectedLocationsRepository: protectedRepo,
              settingsService: settings,
              safetyPolicy: policy,
            );
            final updates = LocalUpdateService(
              settingsService: settings,
              actionLogRepository: actionLogRepo,
              cleanupService: cleanup,
              safetyPolicy: policy,
            );
            final devRepoService = LocalDeveloperRepoService(
              settingsService: settings,
            );
            final gitMaintenance = LocalGitMaintenanceService(
              actionLogRepository: actionLogRepo,
              settingsService: settings,
              safetyPolicy: policy,
            );
            final depManager = LocalDependencyManagerService(
              actionLogRepository: actionLogRepo,
              settingsService: settings,
              safetyPolicy: policy,
            );
            final devCache = LocalDeveloperCacheService(
              safeTrashService: safeTrash,
              actionLogRepository: actionLogRepo,
              settingsService: settings,
              safetyPolicy: policy,
            );
            return LocalAutomationService(
              settingsService: settings,
              cleanupService: cleanup,
              safeTrashService: safeTrash,
              updateService: updates,
              schedulerService: SystemdSchedulerService(),
              actionLogRepository: actionLogRepo,
              notificationService: LocalDesktopNotificationService(
                settingsService: settings,
              ),
              developerRepoService: devRepoService,
              gitMaintenanceService: gitMaintenance,
              dependencyManagerService: depManager,
              developerCacheService: devCache,
              safetyPolicy: policy,
            );
          }();

      final result = await service.runTask(task, dryRun: options.dryRun);
      _out('[${task.cliName}] ${result.summary}');
      if (!result.success) {
        if (result.errorMessage != null) {
          _err(result.errorMessage!);
        }
        return 1;
      }
      return 0;
    } on SafetyPolicyException catch (error) {
      _err(error.message);
      return 1;
    } catch (error) {
      _err('Headless task failed: $error');
      return 1;
    } finally {
      ownedDatabase?.close();
    }
  }
}
