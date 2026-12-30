import 'dart:io';

/// Resolves the standard per-user application data directory and database path.
class AppDataPathResolver {
  /// Creates a resolver with an optional [environment] override for testing.
  const AppDataPathResolver({
    this.environment,
    this.appDirectoryName = 'storium',
    this.databaseFileName = 'storium.db',
  });

  /// Legacy application directory name used by Storage Keeper V1/V2.
  static const String legacyAppDirectoryName = 'storage_keeper';

  /// Legacy SQLite database filename used by Storage Keeper V1/V2.
  static const String legacyDatabaseFileName = 'storage_keeper.db';

  /// Optional environment map override (defaults to [Platform.environment]).
  final Map<String, String>? environment;

  /// Application folder name under the user's XDG data directory.
  final String appDirectoryName;

  /// File name of the local SQLite database.
  final String databaseFileName;

  /// Returns the user's standard application data directory for Storium.
  ///
  /// Uses `$XDG_DATA_HOME/<appDirectoryName>` when set and non-empty,
  /// otherwise falls back to `$HOME/.local/share/<appDirectoryName>`.
  Directory resolveAppDataDirectory() =>
      _resolveDirectoryForName(appDirectoryName);

  /// Returns the legacy Storage Keeper application data directory.
  Directory resolveLegacyAppDataDirectory() =>
      _resolveDirectoryForName(legacyAppDirectoryName);

  /// Returns the full path to the legacy Storage Keeper SQLite database file.
  String resolveLegacyDatabasePath() =>
      _joinPaths(resolveLegacyAppDataDirectory().path, legacyDatabaseFileName);

  Directory _resolveDirectoryForName(String dirName) {
    final env = environment ?? Platform.environment;
    final xdgDataHome = env['XDG_DATA_HOME']?.trim();
    if (xdgDataHome != null && xdgDataHome.isNotEmpty) {
      return Directory(_joinPaths(xdgDataHome, dirName));
    }

    final home = env['HOME']?.trim();
    if (home != null && home.isNotEmpty) {
      return Directory(
        _joinPaths(
          _joinPaths(_joinPaths(home, '.local'), 'share'),
          dirName,
        ),
      );
    }

    return Directory(_joinPaths(Directory.current.path, '.$dirName'));
  }

  /// Returns the user's standard FreeDesktop Trash directory on Linux.
  ///
  /// Uses `$XDG_DATA_HOME/Trash` when set and non-empty, otherwise falls back
  /// to `$HOME/.local/share/Trash`.
  Directory resolveUserTrashDirectory() {
    final env = environment ?? Platform.environment;
    final xdgDataHome = env['XDG_DATA_HOME']?.trim();
    if (xdgDataHome != null && xdgDataHome.isNotEmpty) {
      return Directory(_joinPaths(xdgDataHome, 'Trash'));
    }

    final home = env['HOME']?.trim();
    if (home != null && home.isNotEmpty) {
      return Directory(
        _joinPaths(_joinPaths(_joinPaths(home, '.local'), 'share'), 'Trash'),
      );
    }

    return Directory(_joinPaths(Directory.current.path, '.Trash'));
  }

  /// Returns the full path to the SQLite database file, creating the parent
  /// directory if it does not already exist.
  String resolveDatabasePath({bool ensureDirectoryExists = true}) {
    final directory = resolveAppDataDirectory();
    if (ensureDirectoryExists && !directory.existsSync()) {
      directory.createSync(recursive: true);
    }
    return _joinPaths(directory.path, databaseFileName);
  }

  String _joinPaths(String base, String child) {
    final separator = Platform.pathSeparator;
    final normalizedBase =
        base.endsWith(separator) ? base.substring(0, base.length - 1) : base;
    return '$normalizedBase$separator$child';
  }
}
