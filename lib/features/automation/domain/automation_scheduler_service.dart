import '../../auto_care/domain/auto_care_models.dart';
import 'automation_models.dart';

/// Contract for registering and unregistering user-level scheduled jobs on Linux.
///
/// Serves as the single scheduler for both unified Auto Care and legacy
/// automation tasks (`AUT-01`, `CON-04`).
abstract interface class AutomationSchedulerService {
  /// Returns `true` if user-level scheduling (e.g. `systemctl --user`) is available.
  Future<bool> isAvailable();

  /// Synchronizes OS-level user timers/services with [jobs].
  Future<void> syncJobs(List<AutomationJobConfig> jobs);

  /// Returns `true` if the timer for [task] is currently registered/enabled.
  Future<bool> isJobRegistered(AutomationTaskKind task);

  /// Synchronizes the single unified Auto Care timer/service and removes any
  /// duplicate legacy per-task timers (`AUT-01`, `CON-04`).
  Future<void> syncAutoCare({
    required bool enabled,
    AutoCarePreferences? preferences,
  });

  /// Returns `true` if the unified Auto Care timer is currently registered.
  Future<bool> isAutoCareRegistered();
}
