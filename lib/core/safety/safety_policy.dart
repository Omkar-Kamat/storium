import 'dart:io';

import '../database/repositories/protected_locations_repository.dart';
import '../scanner/enumeration_models.dart';
import '../scanner/posix_lstat.dart';
import '../services/protected_location_checker.dart';
import '../services/settings_service.dart';
import 'safety_models.dart';

/// Central safety policy enforced across every Storium entry point
/// (SAF-01 to SAF-05, SAF-14, SAF-15).
abstract interface class SafetyPolicy {
  /// Settings key persisting Read-Only analysis mode (`bool`, default `false`).
  static const String readOnlyModeSettingKey = 'safety_read_only_mode';

  /// Returns `true` when Read-Only mode is active (blocking all mutations).
  Future<bool> isReadOnlyMode();

  /// Persists Read-Only mode in settings.
  Future<void> setReadOnlyMode(bool enabled);

  /// Captures a point-in-time `lstat` identity snapshot for [path], or `null`
  /// if [path] does not exist.
  Future<FileIdentitySnapshot?> captureIdentity(String path);

  /// Ensures mutations are currently allowed from [entryPoint] for [operation].
  ///
  /// Throws [SafetyPolicyException] with [SafetyViolationCode.readOnlyMode]
  /// if Read-Only mode is active (for any non-scan operation).
  Future<void> ensureWritable({
    required SafetyEntryPoint entryPoint,
    required SafetyOperationKind operation,
    String? targetPath,
  });

  /// Validates [request] against Read-Only mode, protected locations,
  /// explicit personal-file approval, symlink/containment safety, and
  /// source identity revalidation.
  Future<SafetyCheckResult> validateOperation(SafetyCheckRequest request);
}

/// Default implementation of [SafetyPolicy] backed by [SettingsService],
/// [ProtectedLocationChecker], and [PosixLstat].
class DefaultSafetyPolicy implements SafetyPolicy {
  /// Creates a [DefaultSafetyPolicy].
  DefaultSafetyPolicy({
    this.settingsService,
    this.protectedLocationsRepository,
    this.readOnlyOverride,
    String? homeDirectoryPath,
  }) : _explicitHomePath = homeDirectoryPath;

  /// Optional settings persistence for `safety_read_only_mode` and legacy
  /// `never_touch_folders`.
  final SettingsService? settingsService;

  /// Optional repository of user-protected locations.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Optional in-memory override (e.g. CLI `--read-only` flag).
  final bool? readOnlyOverride;

  final String? _explicitHomePath;

  static const Set<SafetyOperationKind> _destructiveOperations =
      <SafetyOperationKind>{
    SafetyOperationKind.trash,
    SafetyOperationKind.purge,
    SafetyOperationKind.cleanup,
    SafetyOperationKind.hibernation,
  };

  static const Set<String> _personalDirSegments = <String>{
    '/documents/',
    '/pictures/',
    '/videos/',
    '/music/',
    '/desktop/',
    '/downloads/',
  };

  @override
  Future<bool> isReadOnlyMode() async {
    if (readOnlyOverride != null) {
      return readOnlyOverride!;
    }
    final settings = settingsService;
    if (settings == null) {
      return false;
    }
    return await settings.getBool(SafetyPolicy.readOnlyModeSettingKey) ?? false;
  }

  @override
  Future<void> setReadOnlyMode(bool enabled) async {
    final settings = settingsService;
    if (settings == null) {
      return;
    }
    await settings.setBool(SafetyPolicy.readOnlyModeSettingKey, value: enabled);
  }

  @override
  Future<FileIdentitySnapshot?> captureIdentity(String path) async {
    final normalized = ProtectedLocationChecker.normalizePath(path);
    if (normalized.isEmpty) {
      return null;
    }
    final lstat = PosixLstat();
    try {
      final stat = lstat.lstat(normalized);
      if (stat == null) {
        return null;
      }
      return FileIdentitySnapshot(
        path: normalized,
        kind: stat.kind,
        sizeBytes: stat.logicalSizeBytes,
        modifiedAtMs: stat.modifiedAtMs,
        deviceId: stat.deviceId,
        inode: stat.inode,
        changedAtMs: stat.changedAtMs,
      );
    } finally {
      lstat.dispose();
    }
  }

  @override
  Future<void> ensureWritable({
    required SafetyEntryPoint entryPoint,
    required SafetyOperationKind operation,
    String? targetPath,
  }) async {
    if (operation == SafetyOperationKind.scan) {
      return;
    }
    if (await isReadOnlyMode()) {
      throw SafetyPolicyException(
        code: SafetyViolationCode.readOnlyMode,
        message:
            'Read-Only mode is active. All changes are blocked across UI, CLI, automation, and Labs.',
        path: targetPath,
        entryPoint: entryPoint,
      );
    }
  }

  @override
  Future<SafetyCheckResult> validateOperation(
    SafetyCheckRequest request,
  ) async {
    // 1. Read-Only mode blocks every non-scan operation across all entry points.
    await ensureWritable(
      entryPoint: request.entryPoint,
      operation: request.operation,
      targetPath: request.sourcePath ?? request.destinationPath,
    );

    if (request.operation == SafetyOperationKind.scan) {
      return const SafetyCheckResult();
    }

    final warnings = <String>[];
    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
      homeDirectoryPath: _explicitHomePath,
    );
    final protectedOp = _mapProtectedOperation(request.operation);

    final sourcePath = request.sourcePath;
    if (sourcePath != null && sourcePath.trim().isNotEmpty) {
      final normalizedSource = ProtectedLocationChecker.normalizePath(
        sourcePath,
      );
      _rejectTraversalSegments(normalizedSource, request.entryPoint);

      // 2. Protected location check on source.
      final match = checker.check(normalizedSource, operation: protectedOp);
      if (match != null) {
        if (match.category == ProtectedLocationCategory.syncFolder) {
          if (request.entryPoint == SafetyEntryPoint.automation ||
              request.entryPoint == SafetyEntryPoint.cli ||
              !request.approval.syncFolderAcknowledged) {
            throw SafetyPolicyException(
              code: SafetyViolationCode.syncFolderWarning,
              message: match.reason,
              path: normalizedSource,
              entryPoint: request.entryPoint,
              protectionMatch: match,
            );
          }
          warnings.add(match.reason);
        } else {
          throw SafetyPolicyException(
            code: SafetyViolationCode.protectedLocation,
            message: match.reason,
            path: normalizedSource,
            entryPoint: request.entryPoint,
            protectionMatch: match,
          );
        }
      }

      // 3. Explicit user approval for destructive personal-file operations (SAF-04).
      if (_destructiveOperations.contains(request.operation)) {
        final isPersonal =
            request.isPersonalFile ?? _isLikelyPersonalPath(normalizedSource);
        if (isPersonal) {
          if (request.entryPoint == SafetyEntryPoint.automation ||
              !request.approval.explicitUserApproval) {
            throw SafetyPolicyException(
              code: SafetyViolationCode.explicitApprovalRequired,
              message:
                  'Explicit user confirmation is required before modifying or removing personal files.',
              path: normalizedSource,
              entryPoint: request.entryPoint,
            );
          }
        }
      }
    }

    // 4. Destination protection, traversal, and containment checks.
    String? resolvedDestination;
    final destinationPath = request.destinationPath;
    if (destinationPath != null && destinationPath.trim().isNotEmpty) {
      final normalizedDest = ProtectedLocationChecker.normalizePath(
        destinationPath,
      );
      _rejectTraversalSegments(normalizedDest, request.entryPoint);

      final destMatch = checker.check(normalizedDest, operation: protectedOp);
      if (destMatch != null) {
        if (destMatch.category == ProtectedLocationCategory.syncFolder) {
          if (request.entryPoint == SafetyEntryPoint.automation ||
              request.entryPoint == SafetyEntryPoint.cli ||
              !request.approval.syncFolderAcknowledged) {
            throw SafetyPolicyException(
              code: SafetyViolationCode.syncFolderWarning,
              message: destMatch.reason,
              path: normalizedDest,
              entryPoint: request.entryPoint,
              protectionMatch: destMatch,
            );
          }
          warnings.add(destMatch.reason);
        } else {
          throw SafetyPolicyException(
            code: SafetyViolationCode.protectedLocation,
            message: destMatch.reason,
            path: normalizedDest,
            entryPoint: request.entryPoint,
            protectionMatch: destMatch,
          );
        }
      }

      resolvedDestination = _validateDestinationContainment(
        destinationPath: normalizedDest,
        destinationRoot: request.destinationRoot,
        entryPoint: request.entryPoint,
      );
    }

    // 5. Source symlink race & identity revalidation immediately before mutation (SAF-02).
    FileIdentitySnapshot? revalidatedIdentity;
    if (sourcePath != null && sourcePath.trim().isNotEmpty) {
      final normalizedSource = ProtectedLocationChecker.normalizePath(
        sourcePath,
      );
      revalidatedIdentity = await captureIdentity(normalizedSource);
      if (revalidatedIdentity == null) {
        if (request.expectedIdentity != null) {
          throw SafetyPolicyException(
            code: SafetyViolationCode.sourceMissing,
            message: 'Source file disappeared before execution.',
            path: normalizedSource,
            entryPoint: request.entryPoint,
          );
        }
      } else {
        if (!request.allowSymlinkSource &&
            revalidatedIdentity.kind == EnumeratedEntryKind.symlink) {
          throw SafetyPolicyException(
            code: SafetyViolationCode.symlinkRace,
            message:
                'Refusing to operate on symbolic link (possible symlink race).',
            path: normalizedSource,
            entryPoint: request.entryPoint,
          );
        }
        final expected = request.expectedIdentity;
        if (expected != null && !revalidatedIdentity.matches(expected)) {
          throw SafetyPolicyException(
            code: SafetyViolationCode.identityMismatch,
            message:
                'File changed on disk between selection and execution; revalidation failed.',
            path: normalizedSource,
            entryPoint: request.entryPoint,
          );
        }
      }
    }

    return SafetyCheckResult(
      warnings: List<String>.unmodifiable(warnings),
      revalidatedIdentity: revalidatedIdentity,
      resolvedDestinationPath: resolvedDestination,
    );
  }

  static ProtectedOperation _mapProtectedOperation(
    SafetyOperationKind operation,
  ) {
    return switch (operation) {
      SafetyOperationKind.scan => ProtectedOperation.scan,
      SafetyOperationKind.automation => ProtectedOperation.automation,
      SafetyOperationKind.filing ||
      SafetyOperationKind.rename ||
      SafetyOperationKind.restore =>
        ProtectedOperation.filing,
      SafetyOperationKind.cleanup ||
      SafetyOperationKind.trash ||
      SafetyOperationKind.purge ||
      SafetyOperationKind.hibernation ||
      SafetyOperationKind.maintenance ||
      SafetyOperationKind.developer ||
      SafetyOperationKind.settingsMutation =>
        ProtectedOperation.cleanup,
    };
  }

  bool _isLikelyPersonalPath(String normalizedPath) {
    final lower = normalizedPath.toLowerCase();
    if (lower.contains('/.cache/') ||
        lower.contains('/.local/share/trash/') ||
        lower.contains('/storium/trash/') ||
        lower.contains('/storage_keeper/trash/')) {
      return false;
    }
    for (final marker in _personalDirSegments) {
      if (lower.contains(marker) ||
          lower.endsWith(marker.substring(0, marker.length - 1))) {
        return true;
      }
    }
    return false;
  }

  static void _rejectTraversalSegments(
    String normalizedPath,
    SafetyEntryPoint entryPoint,
  ) {
    final segments = normalizedPath.split('/');
    for (final segment in segments) {
      if (segment == '..') {
        throw SafetyPolicyException(
          code: SafetyViolationCode.symlinkRace,
          message: 'Path traversal ("..") is not permitted.',
          path: normalizedPath,
          entryPoint: entryPoint,
        );
      }
    }
  }

  static String _validateDestinationContainment({
    required String destinationPath,
    required String? destinationRoot,
    required SafetyEntryPoint entryPoint,
  }) {
    final targetType = FileSystemEntity.typeSync(
      destinationPath,
      followLinks: false,
    );
    if (targetType == FileSystemEntityType.link) {
      throw SafetyPolicyException(
        code: SafetyViolationCode.symlinkRace,
        message: 'Destination path is a symbolic link.',
        path: destinationPath,
        entryPoint: entryPoint,
      );
    }

    if (destinationRoot == null || destinationRoot.trim().isEmpty) {
      return _resolveThroughDeepestExistingAncestor(destinationPath);
    }

    final normalizedRoot = ProtectedLocationChecker.normalizePath(
      destinationRoot,
    );
    _rejectTraversalSegments(normalizedRoot, entryPoint);

    final resolvedRoot = _resolveThroughDeepestExistingAncestor(normalizedRoot);
    final resolvedDest = _resolveThroughDeepestExistingAncestor(
      destinationPath,
    );

    final contained = resolvedDest == resolvedRoot ||
        resolvedDest.startsWith('$resolvedRoot/');
    if (!contained) {
      throw SafetyPolicyException(
        code: SafetyViolationCode.destinationOutsideRoot,
        message:
            'Destination resolves outside the allowed directory ($resolvedRoot).',
        path: destinationPath,
        entryPoint: entryPoint,
      );
    }

    // Ensure no existing path component inside destinationRoot is a symlink.
    if (destinationPath.startsWith('$normalizedRoot/')) {
      final relative = destinationPath.substring(normalizedRoot.length + 1);
      var current = normalizedRoot;
      for (final segment in relative.split('/')) {
        if (segment.isEmpty) continue;
        current = '$current/$segment';
        final segType = FileSystemEntity.typeSync(current, followLinks: false);
        if (segType == FileSystemEntityType.link) {
          throw SafetyPolicyException(
            code: SafetyViolationCode.symlinkRace,
            message: 'Destination contains a symbolic link component.',
            path: current,
            entryPoint: entryPoint,
          );
        }
      }
    }

    return resolvedDest;
  }

  static String _resolveThroughDeepestExistingAncestor(String normalizedPath) {
    var probe = normalizedPath;
    final trailing = <String>[];

    while (probe.isNotEmpty) {
      final type = FileSystemEntity.typeSync(probe, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        try {
          final resolved = File(probe).resolveSymbolicLinksSync();
          final normResolved = ProtectedLocationChecker.normalizePath(resolved);
          if (trailing.isEmpty) {
            return normResolved;
          }
          return '$normResolved/${trailing.reversed.join('/')}';
        } on FileSystemException {
          break;
        }
      }
      final slash = probe.lastIndexOf('/');
      if (slash <= 0) {
        break;
      }
      trailing.add(probe.substring(slash + 1));
      probe = probe.substring(0, slash);
    }
    return normalizedPath;
  }
}
