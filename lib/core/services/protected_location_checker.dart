import 'dart:convert';
import 'dart:io';

import '../database/repositories/protected_locations_repository.dart';
import 'settings_service.dart';

/// Operation type evaluated by [ProtectedLocationChecker].
enum ProtectedOperation {
  /// Scanning directories for storage overview or indexing.
  scan,

  /// Moving files to Recovery or cleaning clutter.
  cleanup,

  /// Moving or organizing personal files into folders.
  filing,

  /// Background or rule-driven automatic cleanup/sorting.
  automation,
}

/// Category explaining why a path is protected.
enum ProtectedLocationCategory {
  /// Operating system virtual or core directories (e.g. `/proc`, `/usr`, `/etc`).
  systemFolder,

  /// Hidden configuration, keys, and credentials (e.g. `~/.config`, `~/.ssh`).
  hiddenConfig,

  /// Git repositories, project manifests, and source code files.
  sourceCode,

  /// Backup archives, snapshots, and recovery/backup folders.
  backup,

  /// Cloud or peer-to-peer synchronized folders (e.g. Dropbox, Nextcloud, Syncthing).
  syncFolder,

  /// User-selected protected folder from the Places list.
  userProtected,
}

/// Match result returned when a path is protected.
class ProtectedLocationMatch {
  /// Creates a [ProtectedLocationMatch].
  const ProtectedLocationMatch({
    required this.path,
    required this.category,
    required this.reason,
  });

  /// Normalized path that was checked.
  final String path;

  /// Why this path is protected.
  final ProtectedLocationCategory category;

  /// Plain-language explanation for UI or failure messages.
  final String reason;
}

/// Plain-language summary of a built-in default protection group.
class DefaultProtectionGroup {
  /// Creates a [DefaultProtectionGroup].
  const DefaultProtectionGroup({
    required this.category,
    required this.title,
    required this.description,
    required this.examples,
  });

  /// Protection category.
  final ProtectedLocationCategory category;

  /// Friendly group title.
  final String title;

  /// Plain-language explanation of what is protected and why.
  final String description;

  /// Representative paths or patterns covered by this group.
  final List<String> examples;
}

/// Exception thrown when an operation attempts to modify a protected location.
class ProtectedLocationException implements Exception {
  /// Creates a [ProtectedLocationException].
  const ProtectedLocationException(this.match);

  /// Details of the protection rule that blocked the operation.
  final ProtectedLocationMatch match;

  @override
  String toString() => 'Protected location (${match.reason}): ${match.path}';
}

/// Shared protection guard respected by cleanup, filing, scanning, and
/// automation services across Storium.
class ProtectedLocationChecker {
  /// Creates a [ProtectedLocationChecker] with user-protected [protectedPaths].
  ProtectedLocationChecker(
    Iterable<String> protectedPaths, {
    String? homeDirectoryPath,
  })  : _homePath = _resolveHomePath(homeDirectoryPath),
        _userProtectedPaths = protectedPaths
            .map(normalizePath)
            .where((p) => p.isNotEmpty)
            .toSet()
            .toList(growable: false);

  /// Legacy settings key for Automation's "Never touch" folder list.
  static const String legacyNeverTouchKey = 'never_touch_folders';

  /// Linux system virtual and core directories protected by default.
  static const Set<String> defaultSystemPaths = <String>{
    '/proc',
    '/sys',
    '/dev',
    '/run',
    '/snap',
    '/boot',
    '/lost+found',
    '/bin',
    '/sbin',
    '/lib',
    '/lib64',
    '/usr',
    '/etc',
  };

  /// Relative directories under `$HOME` containing hidden configuration or keys.
  static const Set<String> defaultHiddenConfigSubdirs = <String>{
    '.config',
    '.ssh',
    '.gnupg',
    '.pki',
    '.kube',
    '.aws',
    '.docker',
    '.local/share/keyrings',
  };

  /// Sensitive hidden configuration dotfiles protected by default.
  static const Set<String> defaultHiddenConfigFiles = <String>{
    '.env',
    '.env.local',
    '.env.production',
    '.bashrc',
    '.bash_profile',
    '.zshrc',
    '.profile',
    '.netrc',
    '.npmrc',
    '.pypirc',
    '.gitconfig',
  };

  /// Source code file extensions protected during cleanup and automation.
  static const Set<String> defaultSourceExtensions = <String>{
    '.dart',
    '.py',
    '.js',
    '.jsx',
    '.mjs',
    '.cjs',
    '.ts',
    '.tsx',
    '.rs',
    '.go',
    '.c',
    '.h',
    '.cpp',
    '.hpp',
    '.cc',
    '.java',
    '.kt',
    '.kts',
    '.swift',
    '.rb',
    '.php',
    '.cs',
    '.sh',
    '.bash',
    '.zsh',
    '.lua',
    '.scala',
    '.r',
    '.sql',
  };

  /// Lowercase project manifest and lock filenames protected during cleanup and automation.
  static const Set<String> defaultProjectManifestNames = <String>{
    'pubspec.yaml',
    'pubspec.lock',
    'package.json',
    'package-lock.json',
    'yarn.lock',
    'pnpm-lock.yaml',
    'cargo.toml',
    'cargo.lock',
    'pyproject.toml',
    'requirements.txt',
    'go.mod',
    'go.sum',
    'cmakelists.txt',
    'makefile',
    'dockerfile',
    '.gitignore',
  };

  /// System backup paths protected by default.
  static const Set<String> defaultSystemBackupPaths = <String>{
    '/timeshift',
    '/var/backups',
  };

  /// Relative directories under `$HOME` (or path segments) representing backups.
  static const Set<String> defaultBackupSubdirs = <String>{
    'backups',
    'backup',
    '.local/share/timeshift',
    '.deja-dup',
    'timeshift',
  };

  /// Relative directories under `$HOME` representing cloud/P2P sync folders.
  static const Set<String> defaultSyncSubdirs = <String>{
    'dropbox',
    'google drive',
    'onedrive',
    'nextcloud',
    'owncloud',
    'sync',
    'syncthing',
    'icloud',
    'mega',
    'pcloud',
    'protondrive',
    'box',
  };

  /// Sync metadata marker filenames/folders indicating a synchronized directory.
  static const Set<String> defaultSyncMarkerNames = <String>{
    '.dropbox',
    '.dropbox.attr',
    '.stfolder',
    '.owncloudsync.log',
    '.nextcloudsync.log',
    '.sync',
  };

  final String? _homePath;
  final List<String> _userProtectedPaths;

  /// Unmodifiable list of normalized user-protected paths plus [defaultSystemPaths].
  List<String> get paths => List<String>.unmodifiable(<String>{
        ...defaultSystemPaths,
        ..._userProtectedPaths,
      });

  /// Unmodifiable list of normalized user-protected paths only.
  List<String> get userProtectedPaths =>
      List<String>.unmodifiable(_userProtectedPaths);

  /// Loads protected locations from [repository] and optional [settingsService]
  /// (`never_touch_folders`), merged with sensible default protections.
  static Future<ProtectedLocationChecker> load(
    ProtectedLocationsRepository? repository, {
    SettingsService? settingsService,
    String? homeDirectoryPath,
  }) async {
    final paths = <String>{};
    if (repository != null) {
      final entries = await repository.getAll();
      for (final entry in entries) {
        final normalized = normalizePath(entry.path);
        if (normalized.isNotEmpty) {
          paths.add(normalized);
        }
      }
    }

    if (settingsService != null) {
      final rawNeverTouch = await settingsService.getString(legacyNeverTouchKey);
      if (rawNeverTouch != null && rawNeverTouch.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(rawNeverTouch);
          if (decoded is List) {
            for (final item in decoded.whereType<String>()) {
              final normalized = normalizePath(item);
              if (normalized.isNotEmpty) {
                paths.add(normalized);
              }
            }
          }
        } catch (_) {
          // Ignore malformed legacy JSON.
        }
      }
    }

    return ProtectedLocationChecker(
      paths,
      homeDirectoryPath: homeDirectoryPath,
    );
  }

  /// Plain-language descriptions of the sensible default protections.
  static List<DefaultProtectionGroup> defaultGroupSummaries({
    String? homeDirectoryPath,
  }) {
    final resolvedHome = _resolveHomePath(homeDirectoryPath) ?? '~';
    return <DefaultProtectionGroup>[
      const DefaultProtectionGroup(
        category: ProtectedLocationCategory.systemFolder,
        title: 'System folders',
        description:
            'Core Ubuntu and installed system directories are never scanned or modified.',
        examples: <String>[
          '/usr',
          '/etc',
          '/bin',
          '/boot',
          '/proc',
          '/sys',
          '/snap',
        ],
      ),
      DefaultProtectionGroup(
        category: ProtectedLocationCategory.hiddenConfig,
        title: 'Hidden configuration',
        description:
            'App settings, SSH keys, security keyrings, and shell config files stay untouched.',
        examples: <String>[
          '$resolvedHome/.config',
          '$resolvedHome/.ssh',
          '$resolvedHome/.gnupg',
          '$resolvedHome/.local/share/keyrings',
          '.env / .gitconfig',
        ],
      ),
      const DefaultProtectionGroup(
        category: ProtectedLocationCategory.sourceCode,
        title: 'Source code',
        description:
            'Git repositories, project manifests, and source code files are protected from automatic cleanup.',
        examples: <String>[
          '.git folders',
          'pubspec.yaml / package.json / Cargo.toml',
          '.dart, .py, .js, .ts, .rs, .go, .c, .cpp',
        ],
      ),
      DefaultProtectionGroup(
        category: ProtectedLocationCategory.backup,
        title: 'Backups',
        description:
            'Backup folders and system snapshots are protected from automatic cleanup and accidental deletion.',
        examples: <String>[
          '$resolvedHome/Backups',
          '/timeshift',
          '/var/backups',
        ],
      ),
      DefaultProtectionGroup(
        category: ProtectedLocationCategory.syncFolder,
        title: 'Sync folders',
        description:
            'Cloud and peer-to-peer sync folders are protected from automation and require confirmation before changes.',
        examples: <String>[
          '$resolvedHome/Dropbox',
          '$resolvedHome/Nextcloud',
          '$resolvedHome/OneDrive',
          '$resolvedHome/Syncthing',
        ],
      ),
    ];
  }

  /// Normalizes a filesystem path for consistent prefix comparisons.
  static String normalizePath(String path) {
    var normalized = path.trim().replaceAll('\\', '/');
    while (normalized.contains('//')) {
      normalized = normalized.replaceAll('//', '/');
    }
    if (normalized.length > 1 && normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  static String? _resolveHomePath(String? explicitHome) {
    if (explicitHome != null && explicitHome.trim().isNotEmpty) {
      return normalizePath(explicitHome);
    }
    final envHome = Platform.environment['HOME'];
    if (envHome != null && envHome.trim().isNotEmpty) {
      return normalizePath(envHome);
    }
    return null;
  }

  /// Returns a [ProtectedLocationMatch] if [path] is protected for [operation],
  /// or `null` if the operation is allowed.
  ProtectedLocationMatch? check(
    String path, {
    ProtectedOperation operation = ProtectedOperation.cleanup,
  }) {
    final normalized = normalizePath(path);
    if (normalized.isEmpty) {
      return null;
    }

    // 1. User-protected locations apply to every operation.
    for (final protected in _userProtectedPaths) {
      if (_matchesPrefix(normalized, protected)) {
        return ProtectedLocationMatch(
          path: normalized,
          category: ProtectedLocationCategory.userProtected,
          reason: 'Protected by you in Places',
        );
      }
    }

    // 2. System folders apply to every operation.
    for (final sysPath in defaultSystemPaths) {
      if (_matchesPrefix(normalized, sysPath)) {
        return ProtectedLocationMatch(
          path: normalized,
          category: ProtectedLocationCategory.systemFolder,
          reason: 'System folder protected by default',
        );
      }
    }

    // 3. Hidden configuration & credentials apply to every operation.
    if (_isHiddenConfigPath(normalized)) {
      return ProtectedLocationMatch(
        path: normalized,
        category: ProtectedLocationCategory.hiddenConfig,
        reason: 'Hidden configuration protected by default',
      );
    }

    // 4. Git repository metadata (.git) applies to every operation.
    if (_isGitMetadataPath(normalized)) {
      return ProtectedLocationMatch(
        path: normalized,
        category: ProtectedLocationCategory.sourceCode,
        reason: 'Git repository data protected by default',
      );
    }

    // 5. Source code files & project manifests are protected during cleanup and
    // automation so personal code is never removed automatically.
    if (operation == ProtectedOperation.cleanup ||
        operation == ProtectedOperation.automation) {
      if (_isSourceCodeFile(normalized)) {
        return ProtectedLocationMatch(
          path: normalized,
          category: ProtectedLocationCategory.sourceCode,
          reason: 'Source code protected by default',
        );
      }
    }

    // 6. Backup locations are protected for all mutating operations.
    if (operation != ProtectedOperation.scan && _isBackupPath(normalized)) {
      return ProtectedLocationMatch(
        path: normalized,
        category: ProtectedLocationCategory.backup,
        reason: 'Backup location protected by default',
      );
    }

    // 7. Sync folders are protected during cleanup, filing, and automation.
    if (operation != ProtectedOperation.scan && _isSyncFolderPath(normalized)) {
      return ProtectedLocationMatch(
        path: normalized,
        category: ProtectedLocationCategory.syncFolder,
        reason: 'Sync folder protected by default (changes affect synced devices)',
      );
    }

    return null;
  }

  /// Returns `true` if [path] is protected for [operation].
  bool isProtected(
    String path, {
    ProtectedOperation operation = ProtectedOperation.cleanup,
  }) {
    return check(path, operation: operation) != null;
  }

  /// Throws [ProtectedLocationException] if [path] is protected for [operation].
  void ensureAllowed(
    String path, {
    ProtectedOperation operation = ProtectedOperation.cleanup,
  }) {
    final match = check(path, operation: operation);
    if (match != null) {
      throw ProtectedLocationException(match);
    }
  }

  /// Filters [items] to only those whose path is not protected for [operation].
  List<T> filterAllowed<T>(
    Iterable<T> items,
    String Function(T item) pathOf, {
    ProtectedOperation operation = ProtectedOperation.cleanup,
  }) {
    return items
        .where((item) => !isProtected(pathOf(item), operation: operation))
        .toList(growable: false);
  }

  bool _isHiddenConfigPath(String normalized) {
    final lower = normalized.toLowerCase();
    if (_homePath != null && _homePath.isNotEmpty) {
      final lowerHome = _homePath.toLowerCase();
      for (final subdir in defaultHiddenConfigSubdirs) {
        final full = '$lowerHome/$subdir';
        if (_matchesPrefix(lower, full)) {
          return true;
        }
      }
    }

    for (final subdir in defaultHiddenConfigSubdirs) {
      if (lower.contains('/$subdir/') || lower.endsWith('/$subdir')) {
        return true;
      }
    }

    final fileName = _basename(lower);
    if (defaultHiddenConfigFiles.contains(fileName)) {
      return true;
    }

    return false;
  }

  bool _isGitMetadataPath(String normalized) {
    final lower = normalized.toLowerCase();
    return lower == '.git' ||
        lower.endsWith('/.git') ||
        lower.contains('/.git/');
  }

  bool _isBackupPath(String normalized) {
    final lower = normalized.toLowerCase();
    for (final sysBackup in defaultSystemBackupPaths) {
      if (_matchesPrefix(lower, sysBackup)) {
        return true;
      }
    }
    if (_homePath != null && _homePath.isNotEmpty) {
      final lowerHome = _homePath.toLowerCase();
      for (final subdir in defaultBackupSubdirs) {
        if (_matchesPrefix(lower, '$lowerHome/$subdir')) {
          return true;
        }
      }
    }
    if (lower.contains('/storium/backups/') ||
        lower.endsWith('/storium/backups') ||
        lower.contains('/storage_keeper/backups/') ||
        lower.endsWith('/storage_keeper/backups')) {
      return true;
    }
    for (final subdir in defaultBackupSubdirs) {
      if (lower.contains('/$subdir/') || lower.endsWith('/$subdir')) {
        return true;
      }
    }
    return false;
  }

  bool _isSyncFolderPath(String normalized) {
    final lower = normalized.toLowerCase();
    if (_homePath != null && _homePath.isNotEmpty) {
      final lowerHome = _homePath.toLowerCase();
      for (final subdir in defaultSyncSubdirs) {
        if (_matchesPrefix(lower, '$lowerHome/$subdir')) {
          return true;
        }
      }
    }
    for (final subdir in defaultSyncSubdirs) {
      if (lower.contains('/$subdir/') || lower.endsWith('/$subdir')) {
        return true;
      }
    }
    final fileName = _basename(lower);
    if (defaultSyncMarkerNames.contains(fileName)) {
      return true;
    }
    return false;
  }

  bool _isSourceCodeFile(String normalized) {
    final fileName = _basename(normalized).toLowerCase();
    if (defaultProjectManifestNames.contains(fileName)) {
      return true;
    }
    final dotIndex = fileName.lastIndexOf('.');
    if (dotIndex > 0) {
      final ext = fileName.substring(dotIndex);
      if (defaultSourceExtensions.contains(ext)) {
        return true;
      }
    }
    return false;
  }

  static bool _matchesPrefix(String normalizedPath, String protectedPrefix) {
    if (protectedPrefix == '/') {
      return true;
    }
    return normalizedPath == protectedPrefix ||
        normalizedPath.startsWith('$protectedPrefix/');
  }

  static String _basename(String normalizedPath) {
    final slash = normalizedPath.lastIndexOf('/');
    if (slash == -1 || slash == normalizedPath.length - 1) {
      return normalizedPath;
    }
    return normalizedPath.substring(slash + 1);
  }
}
