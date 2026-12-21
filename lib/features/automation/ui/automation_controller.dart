import 'package:material_ui/material_ui.dart';

import '../domain/sorting_rule_models.dart';
import '../domain/sorting_rule_service.dart';

/// UI state controller for creating, toggling, previewing, and applying simple
/// sorting rules.
class AutomationController extends ChangeNotifier {
  /// Creates an [AutomationController].
  AutomationController({required this.service});

  /// Underlying sorting rule service.
  final SortingRuleService service;

  bool _isInitialized = false;
  bool _isLoading = false;
  bool _isPreviewing = false;
  bool _isApplying = false;
  String? _errorMessage;
  String? _statusMessage;
  List<SortingRule> _rules = const <SortingRule>[];
  List<RuleMatchCandidate> _previewCandidates = const <RuleMatchCandidate>[];
  RuleApplyResult? _lastApplyResult;

  /// Whether initial load has run.
  bool get isInitialized => _isInitialized;

  /// Whether rules are currently loading.
  bool get isLoading => _isLoading;

  /// Whether rule matching preview is running.
  bool get isPreviewing => _isPreviewing;

  /// Whether confirmed matches are currently being applied.
  bool get isApplying => _isApplying;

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

  /// Loads saved rules from storage.
  Future<void> initialize() async {
    _isInitialized = true;
    await loadRules();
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
}
