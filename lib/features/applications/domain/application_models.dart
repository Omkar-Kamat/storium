import 'package:storage_keeper/core/auth/admin_session_models.dart';

/// Package or distribution source for an installed application.
enum AppPackageSource {
  /// System APT / `.deb` package.
  apt('apt', 'APT'),

  /// Snap package.
  snap('snap', 'Snap'),

  /// Flatpak application (system or user).
  flatpak('flatpak', 'Flatpak'),

  /// Self-contained AppImage file discovered in the unified index.
  appimage('appimage', 'AppImage');

  const AppPackageSource(this.wireName, this.label);

  /// Stable serialization identifier.
  final String wireName;

  /// Plain-language source label.
  final String label;
}

/// Availability status for an application inventory source.
class AppSourceStatus {
  /// Creates an [AppSourceStatus].
  const AppSourceStatus({
    required this.source,
    required this.available,
    required this.appCount,
    this.errorMessage,
  });

  /// Package source.
  final AppPackageSource source;

  /// Whether the source was queried successfully.
  final bool available;

  /// Number of installed apps discovered from this source.
  final int appCount;

  /// Honest error or unavailability reason, if any.
  final String? errorMessage;
}

/// Installed application entry across APT, Snap, Flatpak, or AppImage (`APP-01`, `APP-02`).
class InstalledApplication {
  /// Creates an [InstalledApplication].
  const InstalledApplication({
    required this.id,
    required this.name,
    required this.packageName,
    required this.version,
    required this.source,
    required this.sourceDetail,
    required this.normalizedKey,
    this.attributableBytes,
    this.storageNote = '',
    this.description = '',
    this.installPath,
    this.isSystemPackage = false,
    this.isManuallyInstalled = true,
    this.isFlatpakUserInstall = false,
    this.duplicateFormats = const <AppPackageSource>[],
    this.canRemove = true,
  });

  /// Stable unique identifier (e.g. `apt:vlc`, `snap:firefox`, `appimage:/path`).
  final String id;

  /// Human-readable application name.
  final String name;

  /// Native package identifier used by the package manager or file name.
  final String packageName;

  /// Installed version string (or `'Unknown'` when unavailable).
  final String version;

  /// Distribution source (`APT`, `Snap`, `Flatpak`, `AppImage`).
  final AppPackageSource source;

  /// Specific source detail (e.g. `'APT'`, `'Flatpak (user)'`, `'AppImage'`).
  final String sourceDetail;

  /// Normalized key used to detect apps installed in multiple formats (`APP-03`).
  final String normalizedKey;

  /// Attributable storage in bytes when reliably measurable (`APP-02`).
  final int? attributableBytes;

  /// Honest explanation of what [attributableBytes] includes or omits.
  final String storageNote;

  /// Short summary or description.
  final String description;

  /// File path for AppImage entries or binary hint.
  final String? installPath;

  /// Whether this is a low-level system library/core package (APT `libs` etc.).
  final bool isSystemPackage;

  /// Whether an APT package was explicitly installed rather than pulled as a dependency.
  final bool isManuallyInstalled;

  /// Whether a Flatpak app is installed in `--user` scope (no admin password needed).
  final bool isFlatpakUserInstall;

  /// Other formats in which the same application is also installed (`APP-03`).
  final List<AppPackageSource> duplicateFormats;

  /// Whether removal is supported through Storium.
  final bool canRemove;

  /// Whether this app is also installed through at least one other format.
  bool get hasMultipleFormats => duplicateFormats.isNotEmpty;

  /// Whether removing this app requires administrator privileges.
  bool get requiresAdminForRemoval => switch (source) {
        AppPackageSource.apt => true,
        AppPackageSource.snap => true,
        AppPackageSource.flatpak => !isFlatpakUserInstall,
        AppPackageSource.appimage => false,
      };

  /// Returns a copy with [duplicateFormats] updated.
  InstalledApplication copyWith({
    List<AppPackageSource>? duplicateFormats,
  }) {
    return InstalledApplication(
      id: id,
      name: name,
      packageName: packageName,
      version: version,
      source: source,
      sourceDetail: sourceDetail,
      normalizedKey: normalizedKey,
      attributableBytes: attributableBytes,
      storageNote: storageNote,
      description: description,
      installPath: installPath,
      isSystemPackage: isSystemPackage,
      isManuallyInstalled: isManuallyInstalled,
      isFlatpakUserInstall: isFlatpakUserInstall,
      duplicateFormats: duplicateFormats ?? this.duplicateFormats,
      canRemove: canRemove,
    );
  }
}

/// Group of installed entries representing the same app in multiple formats (`APP-03`).
class MultiFormatAppGroup {
  /// Creates a [MultiFormatAppGroup].
  const MultiFormatAppGroup({
    required this.normalizedKey,
    required this.displayName,
    required this.apps,
  });

  /// Shared normalized application key.
  final String normalizedKey;

  /// Representative display name.
  final String displayName;

  /// Installed entries across distinct formats.
  final List<InstalledApplication> apps;
}

/// Snapshot of all installed applications across supported sources (`APP-01`).
class ApplicationInventorySnapshot {
  /// Creates an [ApplicationInventorySnapshot].
  const ApplicationInventorySnapshot({
    required this.apps,
    required this.sourceStatuses,
    required this.multiFormatGroups,
    required this.checkedAt,
  });

  /// All discovered applications.
  final List<InstalledApplication> apps;

  /// Per-source query statuses.
  final List<AppSourceStatus> sourceStatuses;

  /// Groups of applications installed in more than one format.
  final List<MultiFormatAppGroup> multiFormatGroups;

  /// UTC timestamp when inventory was collected.
  final DateTime checkedAt;

  /// Sum of reliably attributable storage bytes across all apps.
  int get totalAttributableBytes => apps.fold<int>(
        0,
        (sum, app) => sum + (app.attributableBytes ?? 0),
      );
}

/// Dry-run preview of dependencies and consequences for removing an app (`APP-05`).
class ApplicationRemovalPreview {
  /// Creates an [ApplicationRemovalPreview].
  const ApplicationRemovalPreview({
    required this.app,
    required this.affectedPackages,
    required this.consequences,
    required this.rollbackNotice,
    this.estimatedFreedBytes,
    this.isBlocked = false,
    this.blockReason,
  });

  /// Target application.
  final InstalledApplication app;

  /// Dependent or co-removed packages reported by the native package manager.
  final List<String> affectedPackages;

  /// Plain-language consequences and warnings.
  final List<String> consequences;

  /// Honest statement about rollback/restore limits (never promise package rollback).
  final String rollbackNotice;

  /// Estimated disk space freed (or moved to Recovery for AppImage), if known.
  final int? estimatedFreedBytes;

  /// Whether native checks indicate removal should be blocked.
  final bool isBlocked;

  /// Reason removal is blocked, when [isBlocked] is `true`.
  final String? blockReason;
}

/// System prerequisite check before executing application maintenance (`APP-07`).
class MaintenancePrerequisiteStatus {
  /// Creates a [MaintenancePrerequisiteStatus].
  const MaintenancePrerequisiteStatus({
    required this.hasSufficientSpace,
    required this.isPackageSystemLocked,
    required this.isReadOnlyMode,
    required this.helperAvailable,
    this.freeRootBytes,
    this.lockReason,
    this.warnings = const <String>[],
    this.blockingReasons = const <String>[],
  });

  /// Free bytes available on `/` if readable.
  final int? freeRootBytes;

  /// Whether enough disk space is available for safe package-manager metadata/locks.
  final bool hasSufficientSpace;

  /// Whether APT/dpkg or Snap currently holds an active transaction lock.
  final bool isPackageSystemLocked;

  /// Human-readable description of active package lock, if any.
  final String? lockReason;

  /// Whether Storium Read-Only Mode is active.
  final bool isReadOnlyMode;

  /// Whether the restricted D-Bus maintenance helper is reachable.
  final bool helperAvailable;

  /// Non-blocking warnings to show in the reviewed plan.
  final List<String> warnings;

  /// Blocking reasons that prevent execution until resolved.
  final List<String> blockingReasons;

  /// Whether all mandatory prerequisites passed.
  bool get canProceed => blockingReasons.isEmpty;
}

/// Per-application outcome from a removal plan (`APP-09`).
class ApplicationRemovalOutcome {
  /// Creates an [ApplicationRemovalOutcome].
  const ApplicationRemovalOutcome({
    required this.app,
    required this.succeeded,
    required this.message,
    this.failureKind = AdminAuthFailureKind.none,
    this.recoveryGuidance,
    this.movedToRecovery = false,
  });

  /// Application targeted by this step.
  final InstalledApplication app;

  /// Whether this application was removed or moved to Recovery.
  final bool succeeded;

  /// Outcome summary.
  final String message;

  /// Structured failure classification, when [succeeded] is `false`.
  final AdminAuthFailureKind failureKind;

  /// Honest recovery guidance when an error occurred.
  final String? recoveryGuidance;

  /// Whether an AppImage was safely moved to Recovery rather than deleted.
  final bool movedToRecovery;
}

/// Result of executing a batch application removal plan (`APP-08`, `APP-09`, `APP-10`).
class ApplicationBatchRemovalResult {
  /// Creates an [ApplicationBatchRemovalResult].
  const ApplicationBatchRemovalResult({
    required this.outcomes,
    required this.cancelled,
    required this.rebootRequired,
    this.summaryMessage = '',
  });

  /// Per-application outcomes.
  final List<ApplicationRemovalOutcome> outcomes;

  /// Whether the user cancelled administrator authentication.
  final bool cancelled;

  /// Whether the system now reports a pending restart (`/var/run/reboot-required`).
  final bool rebootRequired;

  /// Overall summary message.
  final String summaryMessage;

  /// Number of succeeded removals.
  int get succeededCount => outcomes.where((o) => o.succeeded).length;

  /// Number of failed removals.
  int get failedCount => outcomes.where((o) => !o.succeeded).length;
}
