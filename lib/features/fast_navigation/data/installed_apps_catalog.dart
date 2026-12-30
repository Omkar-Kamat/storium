import 'dart:io';

/// Lightweight metadata for a locally installed desktop application (`SRC-01`).
class InstalledAppEntry {
  /// Creates an [InstalledAppEntry].
  const InstalledAppEntry({
    required this.desktopId,
    required this.name,
    this.comment = '',
    this.exec = '',
    this.categories = const <String>[],
    this.desktopFilePath = '',
  });

  /// Desktop entry ID (e.g. `org.gnome.Files.desktop`).
  final String desktopId;

  /// Human-readable application name (`Name=` in `.desktop`).
  final String name;

  /// Optional plain-language description (`Comment=` in `.desktop`).
  final String comment;

  /// Optional command hint (`Exec=` in `.desktop`).
  final String exec;

  /// XDG categories (`Categories=` in `.desktop`).
  final List<String> categories;

  /// Path to the `.desktop` file on disk.
  final String desktopFilePath;
}

/// Abstract contract for listing locally installed desktop applications.
abstract interface class InstalledAppsCatalog {
  /// Returns locally installed visible desktop applications.
  Future<List<InstalledAppEntry>> listInstalledApps();
}

/// Default Linux implementation scanning XDG `.desktop` directories without
/// executing any privileged commands.
class LinuxInstalledAppsCatalog implements InstalledAppsCatalog {
  /// Creates a [LinuxInstalledAppsCatalog].
  LinuxInstalledAppsCatalog({
    this.applicationDirs = const <String>[
      '/usr/share/applications',
      '/usr/local/share/applications',
      '/var/lib/flatpak/exports/share/applications',
      '/var/lib/snapd/desktop/applications',
    ],
    this.homeDirectoryPath,
    this.cacheTtl = const Duration(minutes: 5),
  });

  /// System `.desktop` directories to scan.
  final List<String> applicationDirs;

  /// Optional override for user's home directory.
  final String? homeDirectoryPath;

  /// Duration to keep the parsed app list cached in memory.
  final Duration cacheTtl;

  List<InstalledAppEntry>? _cached;
  DateTime? _cachedAt;

  @override
  Future<List<InstalledAppEntry>> listInstalledApps() async {
    final now = DateTime.now();
    if (_cached != null &&
        _cachedAt != null &&
        now.difference(_cachedAt!) < cacheTtl) {
      return _cached!;
    }

    final home = _resolveHome();
    final dirs = <String>[
      if (home.isNotEmpty) '$home/.local/share/applications',
      if (home.isNotEmpty) '$home/.local/share/flatpak/exports/share/applications',
      ...applicationDirs,
    ];

    final byId = <String, InstalledAppEntry>{};
    for (final dirPath in dirs) {
      final dir = Directory(dirPath);
      if (!dir.existsSync()) {
        continue;
      }
      List<FileSystemEntity> entities;
      try {
        entities = dir.listSync();
      } catch (_) {
        continue;
      }
      for (final entity in entities) {
        if (entity is! File || !entity.path.endsWith('.desktop')) {
          continue;
        }
        final desktopId = entity.path.split('/').last;
        if (byId.containsKey(desktopId)) {
          continue;
        }
        final parsed = _parseDesktopFile(entity, desktopId);
        if (parsed != null) {
          byId[desktopId] = parsed;
        }
      }
    }

    final sorted = byId.values.toList(growable: false)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _cached = List<InstalledAppEntry>.unmodifiable(sorted);
    _cachedAt = now;
    return _cached!;
  }

  String _resolveHome() {
    final explicit = homeDirectoryPath;
    if (explicit != null && explicit.trim().isNotEmpty) {
      return explicit.trim();
    }
    return Platform.environment['HOME'] ?? '';
  }

  static InstalledAppEntry? _parseDesktopFile(File file, String desktopId) {
    List<String> lines;
    try {
      lines = file.readAsLinesSync();
    } catch (_) {
      return null;
    }

    var inDesktopEntry = false;
    var noDisplay = false;
    var hidden = false;
    String? type;
    String? name;
    var comment = '';
    var exec = '';
    var categories = const <String>[];

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) {
        continue;
      }
      if (line.startsWith('[') && line.endsWith(']')) {
        inDesktopEntry = line == '[Desktop Entry]';
        continue;
      }
      if (!inDesktopEntry) {
        continue;
      }
      final eq = line.indexOf('=');
      if (eq <= 0) {
        continue;
      }
      final key = line.substring(0, eq).trim();
      final value = line.substring(eq + 1).trim();
      switch (key) {
        case 'NoDisplay':
          noDisplay = value.toLowerCase() == 'true';
        case 'Hidden':
          hidden = value.toLowerCase() == 'true';
        case 'Type':
          type = value;
        case 'Name':
          name ??= value;
        case 'Comment':
          if (comment.isEmpty) {
            comment = value;
          }
        case 'Exec':
          exec = value;
        case 'Categories':
          categories = value
              .split(';')
              .map((c) => c.trim())
              .where((c) => c.isNotEmpty)
              .toList(growable: false);
      }
    }

    if (noDisplay || hidden) {
      return null;
    }
    if (type != null && type != 'Application') {
      return null;
    }
    if (name == null || name.isEmpty) {
      return null;
    }

    return InstalledAppEntry(
      desktopId: desktopId,
      name: name,
      comment: comment,
      exec: exec,
      categories: categories,
      desktopFilePath: file.path,
    );
  }
}
