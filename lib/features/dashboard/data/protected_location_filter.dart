import '../../../core/database/repositories/protected_locations_repository.dart';

/// Filters out system and user-protected paths during storage scans.
class ProtectedLocationFilter {
  /// Creates a [ProtectedLocationFilter] with normalized [protectedPaths].
  ProtectedLocationFilter(Iterable<String> protectedPaths)
      : _protectedPaths = protectedPaths
            .map(normalizePath)
            .where((p) => p.isNotEmpty)
            .toSet()
            .toList(growable: false);

  /// System virtual and protected directories skipped by default on Linux.
  static const Set<String> defaultSystemPaths = <String>{
    '/proc',
    '/sys',
    '/dev',
    '/run',
    '/snap',
    '/boot',
    '/lost+found',
  };

  final List<String> _protectedPaths;

  /// Unmodifiable list of normalized protected paths for isolate transfer.
  List<String> get paths => List<String>.unmodifiable(_protectedPaths);

  /// Loads protected paths from [repository] merged with [defaultSystemPaths].
  static Future<ProtectedLocationFilter> load(
    ProtectedLocationsRepository? repository,
  ) async {
    final paths = <String>{...defaultSystemPaths};
    if (repository != null) {
      final entries = await repository.getAll();
      for (final entry in entries) {
        paths.add(entry.path);
      }
    }
    return ProtectedLocationFilter(paths);
  }

  /// Normalizes a filesystem path for prefix comparison.
  static String normalizePath(String path) {
    final replaced = path.replaceAll('\\', '/');
    if (replaced.length > 1 && replaced.endsWith('/')) {
      return replaced.substring(0, replaced.length - 1);
    }
    return replaced;
  }

  /// Returns `true` if [path] is a protected location or inside one.
  bool isProtected(String path) {
    final normalized = normalizePath(path);
    for (final protected in _protectedPaths) {
      if (protected == '/') {
        return true;
      }
      if (normalized == protected || normalized.startsWith('$protected/')) {
        return true;
      }
    }
    return false;
  }
}
