import 'dart:io';

import '../domain/quick_look_models.dart';

/// Process runner signature for testable native Open With operations.
typedef PreviewCommandRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Pure-Dart service for resolving and launching native Linux Open With apps (`QLK-03`).
abstract class NativeOpenWithService {
  /// Detects the MIME type of [path], if possible.
  Future<String?> detectMimeType(String path);

  /// Lists compatible desktop applications for [path].
  Future<List<QuickLookOpenWithApp>> listAppsForFile(String path);

  /// Opens [path] with the system default application.
  Future<bool> openDefault(String path);

  /// Opens [path] with [app].
  Future<bool> openWithApp(String path, QuickLookOpenWithApp app);

  /// Reveals [path] in the system file manager.
  Future<bool> showInFolder(String path);
}

/// Linux implementation backed by `gio` and `xdg-open`.
class LinuxOpenWithService implements NativeOpenWithService {
  /// Creates a [LinuxOpenWithService].
  LinuxOpenWithService({
    PreviewCommandRunner? commandRunner,
    List<String>? desktopSearchDirs,
  })  : _runCommand = commandRunner ?? Process.run,
        _desktopSearchDirs = desktopSearchDirs ?? _defaultDesktopSearchDirs();

  final PreviewCommandRunner _runCommand;
  final List<String> _desktopSearchDirs;
  final Map<String, String> _desktopNameCache = <String, String>{};
  final Map<String, String?> _desktopPathCache = <String, String?>{};

  static List<String> _defaultDesktopSearchDirs() {
    final home = Platform.environment['HOME']?.trim();
    return <String>[
      if (home != null && home.isNotEmpty) '$home/.local/share/applications',
      '/usr/local/share/applications',
      '/usr/share/applications',
      '/var/lib/snapd/desktop/applications',
      '/var/lib/flatpak/exports/share/applications',
    ];
  }

  @override
  Future<String?> detectMimeType(String path) async {
    try {
      final result = await _runCommand('gio', <String>[
        'info',
        '-a',
        'standard::content-type',
        path,
      ]);
      if (result.exitCode == 0 && result.stdout is String) {
        final output = result.stdout as String;
        for (final line in output.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.startsWith('standard::content-type:')) {
            final mime = trimmed.split(':').last.trim();
            if (mime.isNotEmpty) {
              return mime;
            }
          }
        }
      }
    } catch (_) {
      // Fall back to extension-based MIME guess.
    }
    return _guessMimeFromExtension(path);
  }

  @override
  Future<List<QuickLookOpenWithApp>> listAppsForFile(String path) async {
    final mime = await detectMimeType(path);
    if (mime == null || mime.isEmpty) {
      return const <QuickLookOpenWithApp>[];
    }

    try {
      final result = await _runCommand('gio', <String>['mime', mime]);
      if (result.exitCode != 0 || result.stdout is! String) {
        return const <QuickLookOpenWithApp>[];
      }
      return parseGioMimeOutput(result.stdout as String);
    } catch (_) {
      return const <QuickLookOpenWithApp>[];
    }
  }

  /// Parses `gio mime <mime>` stdout into deduplicated [QuickLookOpenWithApp]s.
  List<QuickLookOpenWithApp> parseGioMimeOutput(String output) {
    String? defaultId;
    final ids = <String>[];
    var inList = false;

    for (final rawLine in output.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      if (line.startsWith('Default application for')) {
        final colon = line.lastIndexOf(':');
        if (colon != -1) {
          final candidate = line.substring(colon + 1).trim();
          if (candidate.endsWith('.desktop')) {
            defaultId = candidate;
            if (!ids.contains(candidate)) {
              ids.add(candidate);
            }
          }
        }
        inList = false;
        continue;
      }
      if (line.startsWith('Registered applications:') ||
          line.startsWith('Recommended applications:')) {
        inList = true;
        continue;
      }
      if (inList && line.endsWith('.desktop')) {
        if (!ids.contains(line)) {
          ids.add(line);
        }
      } else if (inList && line.contains(':')) {
        inList = false;
      }
    }

    return ids.map((id) {
      final desktopPath = _resolveDesktopFilePath(id);
      final name = _resolveDesktopName(id, desktopPath);
      return QuickLookOpenWithApp(
        id: id,
        name: name,
        desktopFile: desktopPath,
        isDefault: id == defaultId,
      );
    }).toList(growable: false);
  }

  @override
  Future<bool> openDefault(String path) async {
    try {
      final result = await _runCommand('xdg-open', <String>[path]);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openWithApp(String path, QuickLookOpenWithApp app) async {
    try {
      final desktopTarget = app.desktopFile ?? _resolveDesktopFilePath(app.id);
      if (desktopTarget != null) {
        final result = await _runCommand('gio', <String>[
          'launch',
          desktopTarget,
          path,
        ]);
        if (result.exitCode == 0) {
          return true;
        }
      }
      final fallback = await _runCommand('gtk-launch', <String>[app.id, path]);
      return fallback.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> showInFolder(String path) async {
    try {
      final target = await Directory(path).exists()
          ? path
          : File(path).parent.path;
      if (!await Directory(target).exists()) {
        return false;
      }
      final result = await _runCommand('xdg-open', <String>[target]);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  String? _resolveDesktopFilePath(String id) {
    if (_desktopPathCache.containsKey(id)) {
      return _desktopPathCache[id];
    }
    for (final dir in _desktopSearchDirs) {
      final candidate = '$dir/$id';
      if (File(candidate).existsSync()) {
        _desktopPathCache[id] = candidate;
        return candidate;
      }
    }
    _desktopPathCache[id] = null;
    return null;
  }

  String _resolveDesktopName(String id, String? desktopPath) {
    if (_desktopNameCache.containsKey(id)) {
      return _desktopNameCache[id]!;
    }
    if (desktopPath != null) {
      try {
        final lines = File(desktopPath).readAsLinesSync();
        var inDesktopEntry = false;
        for (final line in lines) {
          final trimmed = line.trim();
          if (trimmed.startsWith('[')) {
            inDesktopEntry = trimmed == '[Desktop Entry]';
            continue;
          }
          if (inDesktopEntry && trimmed.startsWith('Name=')) {
            final name = trimmed.substring(5).trim();
            if (name.isNotEmpty) {
              _desktopNameCache[id] = name;
              return name;
            }
          }
        }
      } catch (_) {
        // Fall back to formatted desktop id.
      }
    }
    final formatted = _formatDesktopId(id);
    _desktopNameCache[id] = formatted;
    return formatted;
  }

  static String _formatDesktopId(String id) {
    var stem = id.endsWith('.desktop')
        ? id.substring(0, id.length - '.desktop'.length)
        : id;
    if (stem.contains('.')) {
      stem = stem.split('.').last;
    }
    return stem.replaceAll('-', ' ').replaceAll('_', ' ');
  }

  static String? _guessMimeFromExtension(String path) {
    final dot = path.lastIndexOf('.');
    if (dot == -1 || dot == path.length - 1) {
      return null;
    }
    return switch (path.substring(dot + 1).toLowerCase()) {
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'bmp' => 'image/bmp',
      'svg' => 'image/svg+xml',
      'mp4' => 'video/mp4',
      'mkv' => 'video/x-matroska',
      'webm' => 'video/webm',
      'mov' => 'video/quicktime',
      'mp3' => 'audio/mpeg',
      'flac' => 'audio/flac',
      'wav' => 'audio/wav',
      'ogg' => 'audio/ogg',
      'm4a' => 'audio/mp4',
      'pdf' => 'application/pdf',
      'txt' || 'log' => 'text/plain',
      'md' => 'text/markdown',
      'json' => 'application/json',
      'csv' => 'text/csv',
      'html' || 'htm' => 'text/html',
      _ => null,
    };
  }
}
