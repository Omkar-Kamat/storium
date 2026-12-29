import 'package:storage_keeper/features/applications/domain/application_models.dart';

/// Service for inventorying, previewing, and safely removing installed
/// applications across APT, Snap, Flatpak, and AppImage (`APP-01`–`APP-10`).
abstract interface class ApplicationService {
  /// Inventories installed APT, Snap, Flatpak, and indexed AppImage apps.
  Future<ApplicationInventorySnapshot> loadInventory();

  /// Generates a dry-run removal preview with affected dependencies and
  /// honest rollback/consequence notices (`APP-05`).
  Future<ApplicationRemovalPreview> previewRemoval(InstalledApplication app);

  /// Checks available disk space, package locks, read-only mode, and
  /// authentication prerequisites before executing a plan (`APP-07`).
  Future<MaintenancePrerequisiteStatus> checkPrerequisites(
    List<InstalledApplication> apps,
  );

  /// Executes a reviewed removal plan for [apps], grouping privileged
  /// operations into one `MaintenancePlan` through `AdminSessionService`
  /// while running user-level Flatpak and AppImage removals without admin
  /// prompts (`APP-04`, `APP-08`, `APP-09`, `APP-10`).
  Future<ApplicationBatchRemovalResult> removeApplications(
    List<InstalledApplication> apps, {
    void Function(String line)? onLogLine,
    void Function(int completed, int total, InstalledApplication current)?
        onProgress,
  });
}
