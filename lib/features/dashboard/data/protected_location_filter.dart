import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../../core/services/settings_service.dart';

/// Filters out system, hidden config, `.git`, and user-protected paths during
/// storage scans and feature operations.
class ProtectedLocationFilter {
  /// Creates a [ProtectedLocationFilter] with normalized [protectedPaths].
  ProtectedLocationFilter(
    Iterable<String> protectedPaths, {
    String? homeDirectoryPath,
  }) : _checker = ProtectedLocationChecker(
          protectedPaths,
          homeDirectoryPath: homeDirectoryPath,
        );

  ProtectedLocationFilter._fromChecker(this._checker);

  /// System virtual and protected directories skipped by default on Linux.
  static const Set<String> defaultSystemPaths =
      ProtectedLocationChecker.defaultSystemPaths;

  final ProtectedLocationChecker _checker;

  /// Underlying shared [ProtectedLocationChecker] instance.
  ProtectedLocationChecker get checker => _checker;

  /// Unmodifiable list of normalized protected paths for isolate transfer.
  List<String> get paths => _checker.paths;

  /// Loads protected paths from [repository] and optional [settingsService]
  /// merged with sensible default protections.
  static Future<ProtectedLocationFilter> load(
    ProtectedLocationsRepository? repository, {
    SettingsService? settingsService,
    String? homeDirectoryPath,
  }) async {
    final checker = await ProtectedLocationChecker.load(
      repository,
      settingsService: settingsService,
      homeDirectoryPath: homeDirectoryPath,
    );
    return ProtectedLocationFilter._fromChecker(checker);
  }

  /// Normalizes a filesystem path for prefix comparison.
  static String normalizePath(String path) =>
      ProtectedLocationChecker.normalizePath(path);

  /// Returns `true` if [path] is a protected location or inside one.
  bool isProtected(
    String path, {
    ProtectedOperation operation = ProtectedOperation.scan,
  }) {
    return _checker.isProtected(path, operation: operation);
  }
}
