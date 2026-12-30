import 'package:material_ui/material_ui.dart';

import '../domain/auto_care_models.dart';
import '../domain/auto_care_service.dart';

/// Controller managing unified Auto Care settings, temporary pause,
/// maintenance preferences, pending personal-file approvals, manual runs, and
/// short history.
class AutoCareController extends ChangeNotifier {
  /// Creates an [AutoCareController].
  AutoCareController({required this.service});

  /// Underlying Auto Care service.
  final AutoCareService service;

  AutoCareConfig _config = const AutoCareConfig();
  List<AutoCareHistoryItem> _history = const <AutoCareHistoryItem>[];
  AutoCareRunResult? _lastRunResult;
  bool _isLoading = false;
  bool _isRunning = false;
  bool _isInitialized = false;
  bool _disposed = false;
  String? _statusMessage;
  String? _errorMessage;

  /// Current persisted Auto Care configuration.
  AutoCareConfig get config => _config;

  /// Short recent Auto Care history.
  List<AutoCareHistoryItem> get history => _history;

  /// Most recent manual or background run result from this session.
  AutoCareRunResult? get lastRunResult => _lastRunResult;

  /// Whether initial configuration is loading.
  bool get isLoading => _isLoading;

  /// Whether an Auto Care run is currently in progress.
  bool get isRunning => _isRunning;

  /// Whether [initialize] has completed at least once.
  bool get isInitialized => _isInitialized;

  /// Non-error status banner text.
  String? get statusMessage => _statusMessage;

  /// Error banner text.
  String? get errorMessage => _errorMessage;

  /// Loads configuration and recent Auto Care history.
  Future<void> initialize() async {
    if (_isLoading) {
      return;
    }
    _isLoading = true;
    _errorMessage = null;
    _notify();

    try {
      _config = await service.loadConfig();
      _history = await service.loadHistory();
      _isInitialized = true;
    } catch (error) {
      _errorMessage = 'Could not load Auto Care settings: $error';
    } finally {
      _isLoading = false;
      _notify();
    }
  }

  /// Turns the optional Auto Care feature on or off.
  Future<void> setMasterEnabled({required bool enabled}) async {
    _errorMessage = null;
    _statusMessage = null;
    try {
      _config = await service.setMasterEnabled(enabled: enabled);
      _statusMessage = enabled
          ? 'Auto Care is enabled.'
          : 'Auto Care is paused.';
    } catch (error) {
      _errorMessage = 'Could not update Auto Care: $error';
    }
    _notify();
  }

  /// Updates one of the five plain Auto Care switches.
  Future<void> setSwitchEnabled(
    AutoCareSwitchKind kind, {
    required bool enabled,
  }) async {
    _errorMessage = null;
    _statusMessage = null;
    try {
      _config = await service.setSwitchEnabled(kind, enabled: enabled);
    } catch (error) {
      _errorMessage = 'Could not update "${kind.title}": $error';
    }
    _notify();
  }

  /// Updates Auto Care preferences (battery, idle, load, maintenance window).
  Future<void> updatePreferences(AutoCarePreferences preferences) async {
    _errorMessage = null;
    _statusMessage = null;
    try {
      _config = await service.updatePreferences(preferences);
      _statusMessage = 'Updated Auto Care preferences.';
    } catch (error) {
      _errorMessage = 'Could not update preferences: $error';
    }
    _notify();
  }

  /// Temporarily pauses Auto Care for [duration].
  Future<void> pauseFor(Duration duration) async {
    _errorMessage = null;
    _statusMessage = null;
    try {
      _config = await service.pauseAutoCare(duration);
      _statusMessage = 'Auto Care paused temporarily.';
    } catch (error) {
      _errorMessage = 'Could not pause Auto Care: $error';
    }
    _notify();
  }

  /// Resumes Auto Care immediately.
  Future<void> resume() async {
    _errorMessage = null;
    _statusMessage = null;
    try {
      _config = await service.resumeAutoCare();
      _statusMessage = 'Auto Care resumed.';
    } catch (error) {
      _errorMessage = 'Could not resume Auto Care: $error';
    }
    _notify();
  }

  /// Approves and applies a queued personal-file suggestion by [id].
  Future<void> approvePendingChange(String id) async {
    _errorMessage = null;
    _statusMessage = null;
    try {
      _config = await service.approvePendingChange(id);
      _statusMessage = 'Approved and applied personal-file change.';
    } catch (error) {
      _errorMessage = 'Could not apply pending change: $error';
    }
    _notify();
  }

  /// Dismisses a queued personal-file suggestion by [id].
  Future<void> dismissPendingChange(String id) async {
    _errorMessage = null;
    _statusMessage = null;
    try {
      _config = await service.dismissPendingChange(id);
    } catch (error) {
      _errorMessage = 'Could not dismiss pending change: $error';
    }
    _notify();
  }

  /// Runs enabled Auto Care tasks immediately.
  Future<void> runNow() async {
    if (_isRunning) {
      return;
    }
    _isRunning = true;
    _errorMessage = null;
    _statusMessage = null;
    _notify();

    try {
      final result = await service.runAutoCare();
      _lastRunResult = result;
      _statusMessage = result.summary;
      _config = await service.loadConfig();
      _history = await service.loadHistory();
    } catch (error) {
      _errorMessage = 'Auto Care run failed: $error';
    } finally {
      _isRunning = false;
      _notify();
    }
  }

  /// Clears status and error messages.
  void clearMessages() {
    _statusMessage = null;
    _errorMessage = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
