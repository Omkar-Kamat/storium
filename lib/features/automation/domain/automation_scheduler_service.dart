import 'automation_models.dart';

/// Contract for registering and unregistering user-level scheduled jobs on Linux.
abstract interface class AutomationSchedulerService {
  /// Returns `true` if user-level scheduling (e.g. `systemctl --user`) is available.
  Future<bool> isAvailable();

  /// Synchronizes OS-level user timers/services with [jobs].
  Future<void> syncJobs(List<AutomationJobConfig> jobs);

  /// Returns `true` if the timer for [task] is currently registered/enabled.
  Future<bool> isJobRegistered(AutomationTaskKind task);
}
