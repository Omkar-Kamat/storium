import 'dart:io';

/// Snapshot of currently running applications, active development processes,
/// and locked/open paths detected on the local machine (`CLN-06`).
class ActiveRuntimeSnapshot {
  /// Creates an [ActiveRuntimeSnapshot].
  const ActiveRuntimeSnapshot({
    this.runningAppTokens = const <String>{},
    this.activeProjectRoots = const <String>{},
    this.lockedPaths = const <String>{},
    this.processLabelsByToken = const <String, String>{},
  });

  /// Empty snapshot used when no active processes are detected.
  static const ActiveRuntimeSnapshot empty = ActiveRuntimeSnapshot();

  /// Normalized lowercase application/process tokens (e.g. `firefox`, `chrome`,
  /// `code`, `dart`, `node`).
  final Set<String> runningAppTokens;

  /// Normalized project/working directory paths of active dev processes.
  final Set<String> activeProjectRoots;

  /// Normalized file or directory paths currently holding lock files or open fds.
  final Set<String> lockedPaths;

  /// Human-friendly display labels keyed by lowercase token.
  final Map<String, String> processLabelsByToken;

  /// Returns a plain-language protection reason if [normalizedPath] belongs to
  /// a running application, active development process, or locked file;
  /// otherwise returns `null`.
  String? matchProtectedReason(String normalizedPath) {
    final lower = normalizedPath.toLowerCase();

    for (final locked in lockedPaths) {
      if (normalizedPath == locked ||
          normalizedPath.startsWith('$locked/') ||
          locked.startsWith('$normalizedPath/')) {
        return 'Protected because a file or lock is currently active';
      }
    }

    for (final root in activeProjectRoots) {
      if (normalizedPath == root || normalizedPath.startsWith('$root/')) {
        return 'Protected while a development process is active in this project';
      }
    }

    for (final token in runningAppTokens) {
      final keywords = _appPathKeywords[token] ?? <String>[token];
      for (final keyword in keywords) {
        if (lower.contains('/$keyword') || lower.endsWith(keyword)) {
          final label = processLabelsByToken[token] ?? token;
          return 'Protected while $label is running';
        }
      }
    }

    return null;
  }

  static const Map<String, List<String>> _appPathKeywords =
      <String, List<String>>{
    'chrome': <String>['google-chrome', 'chrome'],
    'chromium': <String>['chromium'],
    'firefox': <String>['mozilla/firefox', 'firefox'],
    'brave': <String>['bravesoftware', 'brave'],
    'msedge': <String>['microsoft-edge'],
    'opera': <String>['opera'],
    'vivaldi': <String>['vivaldi'],
    'code': <String>['/.vscode', '/code/', '/code -', 'vscode'],
    'codium': <String>['vscodium', 'codium'],
    'slack': <String>['slack'],
    'discord': <String>['discord'],
    'spotify': <String>['spotify'],
    'telegram': <String>['telegramdesktop', 'telegram'],
    'steam': <String>['steam'],
    'jetbrains': <String>['jetbrains', 'intellij', 'pycharm', 'clion'],
    'dart': <String>['.dart_tool', 'pub-cache', '.pub-cache'],
    'flutter': <String>['.dart_tool', 'flutter', 'build/linux'],
    'node': <String>['node_modules', '.npm', '.next', '.nuxt', '.vite'],
    'cargo': <String>['/target', '.cargo'],
    'gradle': <String>['.gradle', '/build'],
  };
}

/// Pure-Dart contract for detecting active files, running applications, and
/// active development processes (`CLN-06`).
abstract interface class ActiveRuntimeDetector {
  /// Inspects currently running processes and active lock files.
  Future<ActiveRuntimeSnapshot> detect();
}

/// Default Linux `/proc` + lock-file implementation of [ActiveRuntimeDetector].
class LinuxActiveRuntimeDetector implements ActiveRuntimeDetector {
  /// Creates a [LinuxActiveRuntimeDetector].
  const LinuxActiveRuntimeDetector({
    this.procRoot = '/proc',
    this.homeDirectoryPath,
  });

  /// Root of procfs (defaults to `/proc`).
  final String procRoot;

  /// Optional override for the user's home directory.
  final String? homeDirectoryPath;

  static const Map<String, (String token, String label)> _knownProcessMap =
      <String, (String, String)>{
    'chrome': ('chrome', 'Google Chrome'),
    'google-chrome': ('chrome', 'Google Chrome'),
    'chromium': ('chromium', 'Chromium'),
    'chromium-browse': ('chromium', 'Chromium'),
    'firefox': ('firefox', 'Firefox'),
    'firefox-esr': ('firefox', 'Firefox'),
    'brave': ('brave', 'Brave'),
    'msedge': ('msedge', 'Microsoft Edge'),
    'opera': ('opera', 'Opera'),
    'vivaldi-bin': ('vivaldi', 'Vivaldi'),
    'code': ('code', 'VS Code'),
    'codium': ('codium', 'VSCodium'),
    'slack': ('slack', 'Slack'),
    'discord': ('discord', 'Discord'),
    'spotify': ('spotify', 'Spotify'),
    'telegram-deskto': ('telegram', 'Telegram'),
    'steam': ('steam', 'Steam'),
    'idea': ('jetbrains', 'JetBrains IDE'),
    'pycharm': ('jetbrains', 'PyCharm'),
    'clion': ('jetbrains', 'CLion'),
    'dart': ('dart', 'Dart'),
    'flutter_tester': ('flutter', 'Flutter'),
    'node': ('node', 'Node.js'),
    'npm': ('node', 'npm'),
    'cargo': ('cargo', 'Cargo'),
    'rustc': ('cargo', 'Rust compiler'),
    'gradle': ('gradle', 'Gradle'),
    'java': ('gradle', 'Java/Gradle'),
  };

  static const Set<String> _devProcessTokens = <String>{
    'dart',
    'flutter',
    'node',
    'cargo',
    'gradle',
  };

  @override
  Future<ActiveRuntimeSnapshot> detect() async {
    final procDir = Directory(procRoot);
    if (!procDir.existsSync()) {
      return ActiveRuntimeSnapshot.empty;
    }

    final tokens = <String>{};
    final labels = <String, String>{};
    final projectRoots = <String>{};
    final lockedPaths = <String>{};

    List<FileSystemEntity> entries;
    try {
      entries = procDir.listSync(followLinks: false);
    } catch (_) {
      return ActiveRuntimeSnapshot.empty;
    }

    for (final entry in entries) {
      final pidName = _basename(entry.path);
      if (int.tryParse(pidName) == null) {
        continue;
      }
      final commFile = File('${entry.path}/comm');
      String comm;
      try {
        if (!commFile.existsSync()) {
          continue;
        }
        comm = commFile.readAsStringSync().trim().toLowerCase();
      } catch (_) {
        continue;
      }

      final mapped = _knownProcessMap[comm];
      if (mapped != null) {
        final (token, label) = mapped;
        tokens.add(token);
        labels[token] = label;

        if (_devProcessTokens.contains(token)) {
          try {
            final cwdLink = Link('${entry.path}/cwd');
            final target = cwdLink.resolveSymbolicLinksSync();
            final normalizedCwd = _normalizePath(target);
            if (normalizedCwd.isNotEmpty && normalizedCwd != '/') {
              projectRoots.add(normalizedCwd);
            }
          } catch (_) {
            // Permission denied for other users' processes; ignore safely.
          }
        }
      }
    }

    final home = _resolveHome();
    if (home.isNotEmpty) {
      _collectLockFiles(home, lockedPaths);
    }

    return ActiveRuntimeSnapshot(
      runningAppTokens: Set<String>.unmodifiable(tokens),
      activeProjectRoots: Set<String>.unmodifiable(projectRoots),
      lockedPaths: Set<String>.unmodifiable(lockedPaths),
      processLabelsByToken: Map<String, String>.unmodifiable(labels),
    );
  }

  String _resolveHome() {
    final explicit = homeDirectoryPath;
    if (explicit != null && explicit.trim().isNotEmpty) {
      return _normalizePath(explicit);
    }
    return _normalizePath(Platform.environment['HOME'] ?? '');
  }

  static void _collectLockFiles(String home, Set<String> lockedPaths) {
    final lockCandidates = <String>[
      '$home/.config/google-chrome/SingletonLock',
      '$home/.config/chromium/SingletonLock',
      '$home/.config/BraveSoftware/Brave-Browser/SingletonLock',
      '$home/.config/Code/SingletonLock',
    ];
    for (final candidate in lockCandidates) {
      try {
        if (FileSystemEntity.typeSync(candidate, followLinks: false) !=
            FileSystemEntityType.notFound) {
          lockedPaths.add(File(candidate).parent.path);
        }
      } catch (_) {
        // Ignore unreadable lock paths.
      }
    }
  }

  static String _basename(String path) {
    final idx = path.lastIndexOf('/');
    return idx < 0 ? path : path.substring(idx + 1);
  }

  static String _normalizePath(String path) {
    var normalized = path.replaceAll('\\', '/');
    while (normalized.endsWith('/') && normalized.length > 1) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }
}
