import 'automation_models.dart';

/// Contract for managing scheduled automation jobs, never-touch folders,
/// dry-run previews, and headless/one-click task execution.
abstract interface class AutomationService {
  /// Loads the current [AutomationConfig] from local storage.
  Future<AutomationConfig> loadConfig();

  /// Saves an updated [jobConfig] and synchronizes user-level scheduled jobs.
  Future<AutomationConfig> saveJobConfig(AutomationJobConfig jobConfig);

  /// Opens a native folder picker for selecting a never-touch folder.
  Future<String?> pickNeverTouchFolder();

  /// Adds [folderPath] to the persistent never-touch folder list.
  Future<AutomationConfig> addNeverTouchFolder(String folderPath);

  /// Removes [folderPath] from the persistent never-touch folder list.
  Future<AutomationConfig> removeNeverTouchFolder(String folderPath);

  /// Runs a single named [task], or simulates it when [dryRun] is `true`.
  ///
  /// Strictly enforces that personal media and documents are never deleted
  /// automatically—they are only queued for user review.
  Future<AutomationTaskRunResult> runTask(
    AutomationTaskKind task, {
    bool dryRun = false,
  });

  /// Generates a dry-run preview for all enabled jobs (or all safe jobs if none
  /// are enabled yet) without modifying files or installing packages.
  Future<AutomationDryRunPreview> previewDryRun();

  /// Executes one-click safe junk cleanup for low-disk-space recovery.
  Future<AutomationTaskRunResult> runOneClickLowDiskCleanup();
}
