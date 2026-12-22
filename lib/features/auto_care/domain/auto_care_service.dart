import 'auto_care_models.dart';

/// Pure-Dart provider for reading battery and idle state.
abstract interface class PowerIdleStateProvider {
  /// Reads whether the computer is currently on battery and whether it is idle.
  Future<AutoCareSystemState> readSystemState();
}

/// Contract for configuring and running the optional Auto Care feature.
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

  /// Runs enabled Auto Care tasks respecting idle and battery rules, and sends
  /// one combined notification only when something needs attention.
  Future<AutoCareRunResult> runAutoCare({bool ignoreIdle = true});

  /// Loads a short recent Auto Care history for the Activity screen.
  Future<List<AutoCareHistoryItem>> loadHistory({int limit = 5});
}
