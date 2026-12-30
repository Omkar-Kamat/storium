import '../scanner/enumeration_models.dart';
import '../services/protected_location_checker.dart';

/// Entry point from which a filesystem or system mutation is requested.
///
/// Used to enforce uniform safety guarantees across every surface (SAF-15).
enum SafetyEntryPoint {
  /// Interactive desktop UI (Storage, Organise, Maintain, Activity, Settings).
  ui,

  /// Headless command-line interface (`--headless`, `--task=...`).
  cli,

  /// Scheduled or rule-driven background automation and Auto Care.
  automation,

  /// Hidden Labs area (developer tools, toolchains, experimental flags).
  labs,
}

/// High-level mutation or analysis operation evaluated by [SafetyPolicy].
enum SafetyOperationKind {
  /// Read-only filesystem scanning or inspection (allowed in read-only mode).
  scan,

  /// Moving clutter or temporary files to Recovery.
  cleanup,

  /// Filing or organizing files into folders.
  filing,

  /// Moving files or directories into Recovery.
  trash,

  /// Restoring items from Recovery back to disk.
  restore,

  /// Permanently purging items from Recovery.
  purge,

  /// Renaming files or directories in place.
  rename,

  /// Project hibernation or wake actions.
  hibernation,

  /// Scheduled or rule-driven automation execution.
  automation,

  /// Package, update, or system maintenance operations.
  maintenance,

  /// Developer/Labs maintenance (Git branch cleanup, cache clean, deps).
  developer,

  /// Mutating persistent application settings, rules, or schedules.
  settingsMutation,
}

/// Categorized reason a [SafetyPolicy] check rejected an operation.
enum SafetyViolationCode {
  /// Read-only analysis mode is active (SAF-14, SAF-15).
  readOnlyMode,

  /// Path is protected (system, hidden config, `.git`, source, backup, user place).
  protectedLocation,

  /// Path is inside a sync folder and requires explicit acknowledgement.
  syncFolderWarning,

  /// Destructive personal-file operation lacks explicit user confirmation (SAF-04).
  explicitApprovalRequired,

  /// File identity (`deviceId`, `inode`, `size`, `mtime`, `ctime`) changed (SAF-02).
  identityMismatch,

  /// Symlink or path-traversal race detected on source or destination.
  symlinkRace,

  /// Resolved destination escapes the allowed destination root directory.
  destinationOutsideRoot,

  /// Expected source file or directory no longer exists.
  sourceMissing,
}

/// Exception thrown when [SafetyPolicy] blocks an unsafe or disallowed operation.
class SafetyPolicyException implements Exception {
  /// Creates a [SafetyPolicyException].
  const SafetyPolicyException({
    required this.code,
    required this.message,
    this.path,
    this.entryPoint,
    this.protectionMatch,
  });

  /// Structured violation code.
  final SafetyViolationCode code;

  /// Plain-language explanation of why the operation was blocked.
  final String message;

  /// Path associated with the violation, if applicable.
  final String? path;

  /// Entry point that attempted the operation, if known.
  final SafetyEntryPoint? entryPoint;

  /// Underlying [ProtectedLocationMatch] when [code] is
  /// [SafetyViolationCode.protectedLocation] or
  /// [SafetyViolationCode.syncFolderWarning].
  final ProtectedLocationMatch? protectionMatch;

  @override
  String toString() {
    final prefix = 'SafetyPolicyException(${code.name})';
    if (path == null || path!.isEmpty) {
      return '$prefix: $message';
    }
    return '$prefix: $message ($path)';
  }
}

/// Point-in-time filesystem identity snapshot used for pre-execution
/// revalidation (SAF-02).
class FileIdentitySnapshot {
  /// Creates a [FileIdentitySnapshot].
  const FileIdentitySnapshot({
    required this.path,
    required this.kind,
    required this.sizeBytes,
    required this.modifiedAtMs,
    this.deviceId,
    this.inode,
    this.changedAtMs,
  });

  /// Normalized path of the entity when captured.
  final String path;

  /// Entry kind from `lstat`.
  final EnumeratedEntryKind kind;

  /// Logical size in bytes (`st_size`).
  final int sizeBytes;

  /// Modification time in UTC epoch milliseconds (`st_mtim`).
  final int modifiedAtMs;

  /// POSIX `st_dev` device identifier, if available.
  final int? deviceId;

  /// POSIX `st_ino` inode identifier, if available.
  final int? inode;

  /// POSIX `st_ctim` status change time in UTC epoch milliseconds, if available.
  final int? changedAtMs;

  /// Returns `true` if [other] represents the same unmodified entity.
  bool matches(FileIdentitySnapshot other) {
    if (kind != other.kind) {
      return false;
    }
    if (deviceId != null &&
        other.deviceId != null &&
        deviceId != other.deviceId) {
      return false;
    }
    if (inode != null && other.inode != null && inode != other.inode) {
      return false;
    }
    if (sizeBytes != other.sizeBytes || modifiedAtMs != other.modifiedAtMs) {
      return false;
    }
    if (changedAtMs != null &&
        other.changedAtMs != null &&
        changedAtMs != other.changedAtMs) {
      return false;
    }
    return true;
  }
}

/// Explicit user approval metadata attached to a [SafetyCheckRequest].
class SafetyApproval {
  /// Creates a [SafetyApproval].
  const SafetyApproval({
    this.explicitUserApproval = false,
    this.syncFolderAcknowledged = false,
  });

  /// Approval with no destructive personal-file confirmation.
  static const SafetyApproval none = SafetyApproval();

  /// Explicit interactive user confirmation for a destructive action.
  static const SafetyApproval confirmed = SafetyApproval(
    explicitUserApproval: true,
  );

  /// Whether the user explicitly confirmed the destructive action (SAF-04).
  final bool explicitUserApproval;

  /// Whether the user acknowledged operating inside a sync folder.
  final bool syncFolderAcknowledged;
}

/// Request evaluated by [SafetyPolicy.validateOperation].
class SafetyCheckRequest {
  /// Creates a [SafetyCheckRequest].
  const SafetyCheckRequest({
    required this.entryPoint,
    required this.operation,
    this.sourcePath,
    this.destinationPath,
    this.destinationRoot,
    this.expectedIdentity,
    this.approval = SafetyApproval.none,
    this.isPersonalFile,
    this.allowSymlinkSource = false,
  });

  /// Surface requesting the operation.
  final SafetyEntryPoint entryPoint;

  /// Operation kind being performed.
  final SafetyOperationKind operation;

  /// Source file or directory path, if applicable.
  final String? sourcePath;

  /// Destination file or directory path, if applicable.
  final String? destinationPath;

  /// Root directory that [destinationPath] must stay contained within.
  final String? destinationRoot;

  /// Previously captured identity to revalidate immediately before mutation.
  final FileIdentitySnapshot? expectedIdentity;

  /// User confirmation flags.
  final SafetyApproval approval;

  /// Optional explicit override indicating whether [sourcePath] is personal data.
  /// When `null`, [SafetyPolicy] infers it from standard personal locations.
  final bool? isPersonalFile;

  /// Whether [sourcePath] is permitted to be a symlink itself.
  final bool allowSymlinkSource;
}

/// Outcome of a successful [SafetyPolicy.validateOperation] check.
class SafetyCheckResult {
  /// Creates a [SafetyCheckResult].
  const SafetyCheckResult({
    this.warnings = const <String>[],
    this.revalidatedIdentity,
    this.resolvedDestinationPath,
  });

  /// Non-blocking warnings (for example, sync-folder notices).
  final List<String> warnings;

  /// Freshly captured [FileIdentitySnapshot] for [SafetyCheckRequest.sourcePath].
  final FileIdentitySnapshot? revalidatedIdentity;

  /// Canonicalized destination path verified to stay within `destinationRoot`.
  final String? resolvedDestinationPath;
}
