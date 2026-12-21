import 'package:material_ui/material_ui.dart';

import '../domain/automation_models.dart';
import '../domain/automation_service.dart';
import '../domain/sorting_rule_models.dart';
import '../domain/sorting_rule_service.dart';

/// UI state controller for scheduled automation jobs, dry-run previews,
/// never-touch folders, and simple sorting rules.
class AutomationController extends ChangeNotifier {
  /// Creates an [AutomationController].
  AutomationController({
    required this.service,
    this.automationService,
  });

  /// Underlying sorting rule service.
  final SortingRuleService service;

  /// Optional scheduled automation service.
  final AutomationService? automationService;

  bool _isInitialized = false;
  bool _isLoading = false;
  bool _isPreviewing = false;
  bool _isApplying = false;
  bool _isLoadingConfig = false;
  bool _isRunningDryRun = false;
  bool _isSyncingJob = false;
  String? _errorMessage;
  String? _statusMessage;
  List<SortingRule> _rules = const <SortingRule>[];
  List<RuleMatchCandidate> _previewCandidates = const <RuleMatchCandidate>[];
  RuleApplyResult? _lastApplyResult;
  AutomationConfig? _automationConfig;
  AutomationDryRunPreview? _dryRunPreview;

  /// Whether initial load has run.
  bool get isInitialized => _isInitialized;

  /// Whether rules are currently loading.
  bool get isLoading => _isLoading;

  /// Whether rule matching preview is running.
  bool get isPreviewing => _isPreviewing;

  /// Whether confirmed matches are currently being applied.
  bool get isApplying => _isApplying;

  /// Whether scheduled automation config is currently loading.
  bool get isLoadingConfig => _isLoadingConfig;

  /// Whether a dry-run preview is currently running.
  bool get isRunningDryRun => _isRunningDryRun;

  /// Whether a scheduled job change is currently syncing.
  bool get isSyncingJob => _isSyncingJob;

  /// Current scheduled automation configuration, if available.
  AutomationConfig? get automationConfig => _automationConfig;

  /// Latest dry-run preview across automation jobs, if generated.
  AutomationDryRunPreview? get dryRunPreview => _dryRunPreview;

  /// Latest error message, if any.
  String? get errorMessage => _errorMessage;

  /// Latest status message, if any.
  String? get statusMessage => _statusMessage;

  /// Saved sorting rules.
  List<SortingRule> get rules => _rules;

  /// Latest previewed file matches.
  List<RuleMatchCandidate> get previewCandidates => _previewCandidates;

  /// Latest apply result, used for one-click Undo.
  RuleApplyResult? get lastApplyResult => _lastApplyResult;

  /// Loads saved rules and scheduled automation configuration.
  Future<void> initialize() async {
    _isInitialized = true;
    await Future.wait<void>(<Future<void>>[
      loadRules(),
      loadAutomationConfig(),
    ]);
  }

  /// Reloads all rules.
  Future<void> loadRules() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _rules = await service.loadRules();
    } catch (error) {
      _errorMessage = 'Could not load rules: $error';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Creates or updates [rule].
  Future<void> saveRule(SortingRule rule) async {
    _errorMessage = null;
    try {
      await service.saveRule(rule);
      _rules = await service.loadRules();
      _statusMessage = 'Saved rule "${rule.name}".';
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not save rule: $error';
      notifyListeners();
    }
  }

  /// Enables or disables [rule].
  Future<void> toggleRule(SortingRule rule, bool isEnabled) async {
    final id = rule.id;
    if (id == null) {
      return;
    }
    try {
      await service.setRuleEnabled(id, isEnabled: isEnabled);
      _rules = await service.loadRules();
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not update rule: $error';
      notifyListeners();
    }
  }

  /// Deletes [rule].
  Future<void> deleteRule(SortingRule rule) async {
    final id = rule.id;
    if (id == null) {
      return;
    }
    try {
      await service.deleteRule(id);
      _rules = await service.loadRules();
      _statusMessage = 'Deleted rule "${rule.name}".';
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not delete rule: $error';
      notifyListeners();
    }
  }

  /// Scans [folderPath] and previews matching files without modifying disk.
  Future<void> previewMatches(String folderPath) async {
    _isPreviewing = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();
    try {
      _previewCandidates = await service.previewMatches(
        folderPath: folderPath,
        rules: _rules,
      );
      _statusMessage = _previewCandidates.isEmpty
          ? 'No matching files found in $folderPath.'
          : 'Found ${_previewCandidates.length} matching file(s) ready for review.';
    } catch (error) {
      _errorMessage = 'Could not preview matches: $error';
    } finally {
      _isPreviewing = false;
      notifyListeners();
    }
  }

  /// Applies user-confirmed [candidates].
  Future<void> applyConfirmedMatches(List<RuleMatchCandidate> candidates) async {
    if (candidates.isEmpty) {
      return;
    }
    _isApplying = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await service.applyMatches(candidates);
      _lastApplyResult = result;
      final appliedPaths = candidates.map((c) => c.path).toSet();
      _previewCandidates = _previewCandidates
          .where((c) => !appliedPaths.contains(c.path))
          .toList(growable: false);
      _statusMessage =
          'Processed ${result.totalProcessed} file(s)'
          '${result.failures.isNotEmpty ? ' (${result.failures.length} failed)' : ''}.';
    } catch (error) {
      _errorMessage = 'Could not apply rules: $error';
    } finally {
      _isApplying = false;
      notifyListeners();
    }
  }

  /// Undoes the most recent rule apply batch.
  Future<void> undoLastApply() async {
    final result = _lastApplyResult;
    if (result == null) {
      return;
    }
    try {
      await service.undoApply(result);
      _lastApplyResult = null;
      _statusMessage = 'Undid last rule batch.';
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not undo rule batch: $error';
      notifyListeners();
    }
  }

  /// Opens a native folder picker.
  Future<String?> pickFolder({String? initialPath}) {
    return service.pickDestinationFolder(initialPath: initialPath);
  }

  /// Loads scheduled automation jobs and never-touch folders.
  Future<void> loadAutomationConfig() async {
    final auto = automationService;
    if (auto == null) {
      return;
    }
    _isLoadingConfig = true;
    notifyListeners();
    try {
      _automationConfig = await auto.loadConfig();
    } catch (error) {
      _errorMessage = 'Could not load automation settings: $error';
    } finally {
      _isLoadingConfig = false;
      notifyListeners();
    }
  }

  /// Toggles a scheduled job on or off and syncs user-level timers.
  Future<void> toggleScheduledJob(
    AutomationTaskKind task,
    bool isEnabled,
  ) async {
    final auto = automationService;
    final current = _automationConfig?.jobFor(task);
    if (auto == null || current == null) {
      return;
    }
    await _saveJob(current.copyWith(isEnabled: isEnabled));
  }

  /// Updates the schedule cadence for a scheduled job.
  Future<void> updateJobSchedule(
    AutomationTaskKind task,
    AutomationSchedule schedule,
  ) async {
    final auto = automationService;
    final current = _automationConfig?.jobFor(task);
    if (auto == null || current == null) {
      return;
    }
    await _saveJob(current.copyWith(schedule: schedule));
  }

  Future<void> _saveJob(AutomationJobConfig updatedJob) async {
    final auto = automationService;
    if (auto == null) {
      return;
    }
    _isSyncingJob = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _automationConfig = await auto.saveJobConfig(updatedJob);
      _statusMessage = updatedJob.isEnabled
          ? 'Scheduled "${updatedJob.task.title}" (${updatedJob.schedule.label}).'
          : 'Paused "${updatedJob.task.title}".';
    } catch (error) {
      _errorMessage = 'Could not update schedule: $error';
    } finally {
      _isSyncingJob = false;
      notifyListeners();
    }
  }

  /// Runs a dry-run simulation of enabled automation tasks.
  Future<void> runDryRunPreview() async {
    final auto = automationService;
    if (auto == null) {
      return;
    }
    _isRunningDryRun = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _dryRunPreview = await auto.previewDryRun();
      _statusMessage = 'Dry-run preview ready. No files were changed.';
    } catch (error) {
      _errorMessage = 'Could not run dry-run preview: $error';
    } finally {
      _isRunningDryRun = false;
      notifyListeners();
    }
  }

  /// Opens the native folder picker and adds the chosen folder to never-touch.
  Future<void> pickAndAddNeverTouchFolder() async {
    final auto = automationService;
    if (auto == null) {
      return;
    }
    final picked = await auto.pickNeverTouchFolder();
    if (picked == null || picked.trim().isEmpty) {
      return;
    }
    await addNeverTouchFolder(picked);
  }

  /// Adds [folderPath] to the never-touch folder list.
  Future<void> addNeverTouchFolder(String folderPath) async {
    final auto = automationService;
    if (auto == null) {
      return;
    }
    _errorMessage = null;
    try {
      _automationConfig = await auto.addNeverTouchFolder(folderPath);
      _statusMessage = 'Added "$folderPath" to never-touch folders.';
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not add never-touch folder: $error';
      notifyListeners();
    }
  }

  /// Removes [folderPath] from the never-touch folder list.
  Future<void> removeNeverTouchFolder(String folderPath) async {
    final auto = automationService;
    if (auto == null) {
      return;
    }
    _errorMessage = null;
    try {
      _automationConfig = await auto.removeNeverTouchFolder(folderPath);
      _statusMessage = 'Removed "$folderPath" from never-touch folders.';
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not remove never-touch folder: $error';
      notifyListeners();
    }
  }
}
