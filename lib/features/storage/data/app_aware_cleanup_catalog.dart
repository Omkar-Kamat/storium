import 'dart:io';

/// Result of classifying a path against Storium's application-aware catalog.
enum AppCatalogCategory {
  /// Disposable cache that apps rebuild automatically (`CLN-01`, `CLN-02`).
  disposableCache,

  /// Important application state (profiles, settings, logins, databases)
  /// that must never be offered as disposable (`CLN-02`).
  importantState,

  /// Old installer package or disk image (`CLN-03`).
  oldInstaller,

  /// Incomplete/partial download (`CLN-03`).
  incompleteDownload,

  /// Unnecessary temporary or backup file (`CLN-03`).
  temporaryFile,
}

/// Metadata produced by [AppAwareCleanupCatalog] for a matched path.
class AppCatalogMatch {
  /// Creates an [AppCatalogMatch].
  const AppCatalogMatch({
    required this.category,
    required this.appName,
    required this.reason,
    required this.consequence,
    required this.regenerationRequirement,
    this.detailNote,
  });

  /// Classification category.
  final AppCatalogCategory category;

  /// Recognised application or tool name (e.g. `Google Chrome`, `VS Code`).
  final String appName;

  /// Short plain-language reason.
  final String reason;

  /// Plain-language consequence of removing this item (`CLN-07`).
  final String consequence;

  /// What must be regenerated, or why it cannot be regenerated (`CLN-07`).
  final String regenerationRequirement;

  /// Optional secondary detail note.
  final String? detailNote;
}

/// Pure-Dart contract for detecting installed desktop/package applications
/// to identify potentially abandoned app data (`CLN-05`).
abstract interface class InstalledAppDetector {
  /// Returns lowercase normalised tokens of currently installed applications.
  Future<Set<String>> detectInstalledAppTokens();
}

/// Default Linux implementation of [InstalledAppDetector] scanning `.desktop`
/// entries, Flatpak app directories, and Snap directories without executing
/// any privileged commands.
class LinuxInstalledAppDetector implements InstalledAppDetector {
  /// Creates a [LinuxInstalledAppDetector].
  const LinuxInstalledAppDetector({
    this.applicationDirs = const <String>[
      '/usr/share/applications',
      '/usr/local/share/applications',
    ],
    this.flatpakAppDirs = const <String>[
      '/var/lib/flatpak/app',
    ],
    this.snapDir = '/snap',
    this.homeDirectoryPath,
  });

  /// System `.desktop` directories.
  final List<String> applicationDirs;

  /// System Flatpak app directories.
  final List<String> flatpakAppDirs;

  /// System Snap directory.
  final String snapDir;

  /// Optional override for user's home directory.
  final String? homeDirectoryPath;

  @override
  Future<Set<String>> detectInstalledAppTokens() async {
    final tokens = <String>{};
    final home = _resolveHome();

    final desktopDirs = <String>[
      ...applicationDirs,
      if (home.isNotEmpty) '$home/.local/share/applications',
    ];
    for (final dirPath in desktopDirs) {
      _collectBasenameTokens(dirPath, tokens, stripDesktopSuffix: true);
    }

    final flatpakDirs = <String>[
      ...flatpakAppDirs,
      if (home.isNotEmpty) '$home/.local/share/flatpak/app',
    ];
    for (final dirPath in flatpakDirs) {
      _collectBasenameTokens(dirPath, tokens);
    }

    _collectBasenameTokens(snapDir, tokens);
    return Set<String>.unmodifiable(tokens);
  }

  String _resolveHome() {
    final explicit = homeDirectoryPath;
    if (explicit != null && explicit.trim().isNotEmpty) {
      return explicit.trim();
    }
    return Platform.environment['HOME'] ?? '';
  }

  static void _collectBasenameTokens(
    String dirPath,
    Set<String> out, {
    bool stripDesktopSuffix = false,
  }) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) {
      return;
    }
    List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } catch (_) {
      return;
    }
    for (final entry in entries) {
      var name = entry.path.split('/').last.toLowerCase();
      if (stripDesktopSuffix && name.endsWith('.desktop')) {
        name = name.substring(0, name.length - '.desktop'.length);
      }
      if (name.isEmpty || name == 'bin' || name == 'readme') {
        continue;
      }
      out.add(name);
      for (final part in name.split(RegExp(r'[-_.]'))) {
        if (part.length >= 3) {
          out.add(part);
        }
      }
    }
  }
}

/// Pure-Dart catalog separating disposable application caches from important
/// application state (`CLN-01`, `CLN-02`), classifying installers/incomplete
/// downloads/temp files (`CLN-03`), and evaluating potentially abandoned app
/// data (`CLN-05`).
class AppAwareCleanupCatalog {
  const AppAwareCleanupCatalog._();

  static const List<(String pattern, String appName)> _knownCacheApps =
      <(String, String)>[
    ('google-chrome', 'Google Chrome'),
    ('chromium', 'Chromium'),
    ('mozilla/firefox', 'Firefox'),
    ('bravesoftware', 'Brave'),
    ('microsoft-edge', 'Microsoft Edge'),
    ('opera', 'Opera'),
    ('vivaldi', 'Vivaldi'),
    ('code', 'VS Code'),
    ('vscodium', 'VSCodium'),
    ('jetbrains', 'JetBrains IDE'),
    ('slack', 'Slack'),
    ('discord', 'Discord'),
    ('spotify', 'Spotify'),
    ('telegramdesktop', 'Telegram'),
    ('steam', 'Steam'),
    ('gimp', 'GIMP'),
    ('blender', 'Blender'),
    ('mesa_shader_cache', 'Mesa GPU Shaders'),
    ('fontconfig', 'Fontconfig'),
    ('thumbnails', 'Desktop Thumbnails'),
    ('pip', 'pip'),
    ('npm', 'npm'),
    ('yarn', 'Yarn'),
    ('pnpm', 'pnpm'),
    ('go-build', 'Go Build Cache'),
  ];

  static const Set<String> _disposableSubdirNames = <String>{
    'cache',
    'cache2',
    'code cache',
    'gpucache',
    'shadercache',
    'dawnwebgpucache',
    'dawngraphitecache',
    'cacheddata',
    'cachedextensionvsixs',
    'thumbnails',
    'shader_cache',
    'mesa_shader_cache',
  };

  static const Set<String> _importantStateNames = <String>{
    'bookmarks',
    'bookmarks.bak',
    'login data',
    'login data for account',
    'cookies',
    'local storage',
    'indexeddb',
    'session storage',
    'sessions',
    'extensions',
    'places.sqlite',
    'key4.db',
    'logins.json',
    'cookies.sqlite',
    'cert9.db',
    'settings.json',
    'keybindings.json',
    'globalstorage',
    'workspacestorage',
    'user',
    'sync data',
    'preferences',
  };

  static const Set<String> _systemConfigAllowlist = <String>{
    'autostart',
    'dconf',
    'fontconfig',
    'glib-2.0',
    'gnome-session',
    'goa-1.0',
    'gtk-3.0',
    'gtk-4.0',
    'ibus',
    'keyrings',
    'mimeapps.list',
    'nautilus',
    'pulse',
    'qt5ct',
    'qt6ct',
    'storium',
    'storage_keeper',
    'systemd',
    'user-dirs.dirs',
    'user-dirs.locale',
    'xdg-desktop-portal',
  };

  static const Set<String> _installerExtensions = <String>{
    'deb',
    'rpm',
    'appimage',
    'snap',
    'flatpak',
    'flatpakref',
    'iso',
    'msi',
    'dmg',
    'pkg',
  };

  static const Set<String> _incompleteExtensions = <String>{
    'part',
    'crdownload',
    'download',
    'partial',
    'aria2',
    'opdownload',
  };

  static const Set<String> _tempExtensions = <String>{
    'tmp',
    'temp',
    'bak',
    'swp',
    'swo',
  };

  /// Classifies a directory path as either a disposable app cache (`CLN-01`)
  /// or important application state (`CLN-02`), or returns `null` if unknown.
  static AppCatalogMatch? classifyDirectory(String normalizedPath) {
    final lower = normalizedPath.toLowerCase();
    final name = _basename(lower);

    // 1. Important application state inside profiles/configs must always be
    //    protected (`CLN-02`).
    if (_importantStateNames.contains(name) ||
        lower.endsWith('/.ssh') ||
        lower.endsWith('/.gnupg') ||
        lower.contains('/.local/share/keyrings')) {
      final appName = _inferAppName(lower) ?? 'Application';
      return AppCatalogMatch(
        category: AppCatalogCategory.importantState,
        appName: appName,
        reason: '$appName state ($name)',
        consequence:
            'Removing this would erase settings, logins, bookmarks, or user data.',
        regenerationRequirement:
            'Cannot be regenerated automatically — protected application state.',
        detailNote: 'Protected application state is excluded by default.',
      );
    }

    // 2. Flatpak app cache vs config/data (`~/.var/app/<appId>/...`).
    final flatpakMatch = RegExp(r'/\.var/app/([^/]+)/(cache|data|config)$')
        .firstMatch(lower);
    if (flatpakMatch != null) {
      final appId = flatpakMatch.group(1)!;
      final section = flatpakMatch.group(2)!;
      if (section == 'cache') {
        return AppCatalogMatch(
          category: AppCatalogCategory.disposableCache,
          appName: appId,
          reason: 'Flatpak app cache ($appId)',
          consequence:
              'Temporary cached files are cleared; app settings and data stay intact.',
          regenerationRequirement:
              'Regenerated automatically by $appId when needed.',
        );
      }
      return AppCatalogMatch(
        category: AppCatalogCategory.importantState,
        appName: appId,
        reason: 'Flatpak app $section ($appId)',
        consequence:
            'Contains personal settings or app data that cannot be rebuilt.',
        regenerationRequirement: 'Cannot be regenerated automatically.',
        detailNote: 'Protected application state is excluded by default.',
      );
    }

    // 3. Snap app cache vs user state (`~/snap/<app>/common/.cache` vs `current`).
    final snapCacheMatch =
        RegExp(r'/snap/([^/]+)/common/\.cache$').firstMatch(lower);
    if (snapCacheMatch != null) {
      final snapName = snapCacheMatch.group(1)!;
      return AppCatalogMatch(
        category: AppCatalogCategory.disposableCache,
        appName: snapName,
        reason: 'Snap app cache ($snapName)',
        consequence:
            'Temporary Snap cache is cleared; Snap settings and data stay intact.',
        regenerationRequirement:
            'Regenerated automatically by $snapName when needed.',
      );
    }

    // 4. Recognised disposable cache subdirs inside app profiles or `~/.cache`.
    if (_disposableSubdirNames.contains(name)) {
      final appName = _inferAppName(lower);
      if (appName != null || lower.contains('/.cache/')) {
        final displayApp = appName ?? _basename(_parentPath(normalizedPath));
        return AppCatalogMatch(
          category: AppCatalogCategory.disposableCache,
          appName: displayApp,
          reason: '$displayApp cache ($name)',
          consequence:
              'Next launch may take a moment longer while caches warm up.',
          regenerationRequirement:
              'Rebuilt automatically by $displayApp on next use.',
        );
      }
    }

    // 5. Direct children of `~/.cache/<app>` for known apps.
    final cacheChildMatch = RegExp(r'/\.cache/([^/]+)$').firstMatch(lower);
    if (cacheChildMatch != null) {
      final appName = _inferAppName(lower);
      if (appName != null) {
        return AppCatalogMatch(
          category: AppCatalogCategory.disposableCache,
          appName: appName,
          reason: '$appName cache',
          consequence:
              'Next launch or build may take slightly longer to rebuild cached data.',
          regenerationRequirement:
              'Regenerated automatically by $appName when needed.',
        );
      }
    }

    return null;
  }

  /// Classifies an individual file for old installers, incomplete downloads,
  /// unnecessary temporary files (`CLN-03`), or protected application state
  /// (`CLN-02`).
  static AppCatalogMatch? classifyFile({
    required String normalizedPath,
    required DateTime modifiedAt,
    required DateTime nowUtc,
    int oldInstallerThresholdDays = 14,
  }) {
    final lower = normalizedPath.toLowerCase();
    final name = _basename(lower);
    final ext = _extension(name);

    // Protect important state files.
    if (_importantStateNames.contains(name)) {
      final appName = _inferAppName(lower) ?? 'Application';
      return AppCatalogMatch(
        category: AppCatalogCategory.importantState,
        appName: appName,
        reason: '$appName state ($name)',
        consequence:
            'Removing this file would lose saved logins, bookmarks, or settings.',
        regenerationRequirement: 'Cannot be regenerated automatically.',
        detailNote: 'Protected application state is excluded by default.',
      );
    }

    // Incomplete downloads (`CLN-03`).
    if (_incompleteExtensions.contains(ext)) {
      return AppCatalogMatch(
        category: AppCatalogCategory.incompleteDownload,
        appName: 'Downloads',
        reason: 'Incomplete download (.$ext)',
        consequence:
            'Removes the partial file; any paused download would need to restart.',
        regenerationRequirement: 'Re-download from the source if still needed.',
        detailNote: 'Review before moving to Recovery.',
      );
    }

    // Unnecessary temporary files (`CLN-03`).
    if (_tempExtensions.contains(ext) || name.endsWith('~')) {
      return AppCatalogMatch(
        category: AppCatalogCategory.temporaryFile,
        appName: 'Temporary file',
        reason: name.endsWith('~')
            ? 'Backup temporary file (~)'
            : 'Temporary file (.$ext)',
        consequence:
            'Removes a temporary or editor backup file (recoverable from Recovery).',
        regenerationRequirement: 'Not needed unless actively editing.',
        detailNote: 'Review before moving to Recovery.',
      );
    }

    // Old installers (`CLN-03`).
    if (_installerExtensions.contains(ext)) {
      final ageDays = nowUtc.difference(modifiedAt).inDays;
      if (ageDays >= oldInstallerThresholdDays) {
        return AppCatalogMatch(
          category: AppCatalogCategory.oldInstaller,
          appName: 'Installer',
          reason: 'Old installer (.$ext, $ageDays days old)',
          consequence:
              'Removes the installer file; installed apps are not affected.',
          regenerationRequirement:
              'Re-download the installer if you need to reinstall later.',
          detailNote: 'Moved to Recovery first so you can restore it anytime.',
        );
      }
    }

    return null;
  }

  /// Checks whether a top-level folder under `~/.config/<app>` or
  /// `~/.local/share/<app>` appears to belong to an uninstalled application
  /// (`CLN-05`). Returns `null` if the app appears installed or is a system
  /// configuration directory.
  static AppCatalogMatch? checkPotentiallyAbandonedAppDir({
    required String normalizedPath,
    required Set<String> installedAppTokens,
  }) {
    if (installedAppTokens.isEmpty) {
      return null;
    }
    final lower = normalizedPath.toLowerCase();
    final match =
        RegExp(r'/(\.config|\.local/share)/([^/]+)$').firstMatch(lower);
    if (match == null) {
      return null;
    }
    final dirName = match.group(2)!;
    if (dirName.isEmpty ||
        dirName.startsWith('.') ||
        _systemConfigAllowlist.contains(dirName)) {
      return null;
    }

    // Check if any installed app token matches this folder name.
    final normalizedToken = dirName.replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (normalizedToken.length < 3) {
      return null;
    }
    for (final installed in installedAppTokens) {
      final cleanInstalled = installed.replaceAll(RegExp(r'[^a-z0-9]'), '');
      if (cleanInstalled.isEmpty) {
        continue;
      }
      if (cleanInstalled == normalizedToken ||
          cleanInstalled.contains(normalizedToken) ||
          normalizedToken.contains(cleanInstalled)) {
        return null;
      }
    }

    final displayName = _basename(normalizedPath);
    return AppCatalogMatch(
      category: AppCatalogCategory.importantState,
      appName: displayName,
      reason: 'Potentially abandoned app data ($displayName)',
      consequence:
          'No matching installed app was found. Removing this may delete saved '
          'settings, local data, or license keys.',
      regenerationRequirement:
          'Cannot be regenerated automatically — review carefully before removing.',
      detailNote:
          'Manual review required. Moved to Recovery first if approved.',
    );
  }

  static String? _inferAppName(String lowerPath) {
    for (final (pattern, label) in _knownCacheApps) {
      if (lowerPath.contains(pattern)) {
        return label;
      }
    }
    return null;
  }

  static String _basename(String path) {
    final idx = path.lastIndexOf('/');
    return idx < 0 ? path : path.substring(idx + 1);
  }

  static String _parentPath(String path) {
    final idx = path.lastIndexOf('/');
    return idx <= 0 ? '/' : path.substring(0, idx);
  }

  static String _extension(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) {
      return '';
    }
    return name.substring(dot + 1).toLowerCase();
  }
}
