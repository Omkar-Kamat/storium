import 'auto_care_models.dart';

/// Pure-Dart provider for reading battery, idle, and system load state (`AUT-02`).
abstract interface class PowerIdleStateProvider {
  /// Reads whether the computer is on battery, idle, and its current CPU load.
  Future<AutoCareSystemState> readSystemState();
}

/// Contract for configuring and running the unified Auto Care engine.
abstract interface class AutoCareService {
  /// Loads the current [AutoCareConfig], migrating any V1 schedules once.
  Future<AutoCareConfig> loadConfig();

  /// Turns the optional Auto Care feature on or off.
  Future<AutoCareConfig> setMasterEnabled({required bool enabled});

  /// Updates one of the five Auto Care switches.
  Future<AutoCareConfig> setSwitchEnabled(
    AutoCareSwitchKind kind, {
    required bool enabled,
  });

  /// Updates [AutoCarePreferences] (battery, idle, load, maintenance window, limits).
  Future<AutoCareConfig> updatePreferences(AutoCarePreferences preferences);

  /// Temporarily pauses Auto Care for [duration].
  Future<AutoCareConfig> pauseAutoCare(Duration duration);

  /// Resumes Auto Care immediately by clearing any temporary pause.
  Future<AutoCareConfig> resumeAutoCare();

  /// Runs enabled Auto Care tasks respecting idle, battery, load, maintenance
  /// windows, pause, limits, and failure backoff.
  Future<AutoCareRunResult> runAutoCare({bool ignoreIdle = true});

  /// Approves and executes a queued personal-file change by [id] (`AUT-08`).
  Future<AutoCareConfig> approvePendingChange(String id);

  /// Dismisses a queued personal-file change by [id] without modifying files.
  Future<AutoCareConfig> dismissPendingChange(String id);

  /// Loads a short recent Auto Care history for the Activity screen.
  Future<List<AutoCareHistoryItem>> loadHistory({int limit = 5});
}
