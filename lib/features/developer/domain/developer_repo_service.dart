import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// Progress callback invoked during repository discovery and inspection.
typedef DeveloperScanProgressCallback = void Function(
  DeveloperScanProgress progress,
);

/// Read-only service for discovering and inspecting local Git repositories.
abstract interface class DeveloperRepoService {
  /// Returns the user-configured list of root folders to scan.
  Future<List<String>> loadScanFolders();

  /// Persists the list of root folders to scan.
  Future<void> saveScanFolders(List<String> folders);

  /// Opens a native folder picker and returns the chosen path, or `null`.
  Future<String?> pickScanFolder();

  /// Loads the most recently cached scan result, if any.
  Future<DeveloperScanResult?> loadCachedResult();

  /// Discovers supported projects directly from the shared unified index
  /// (`DEV-01`), optionally scoped to [folders].
  Future<DeveloperScanResult> discoverProjectsFromIndex({
    List<String> folders = const <String>[],
  });

  /// Scans [folders] for all Git repositories (including nested ones)
  /// without making any network calls or modifying any repository.
  Future<DeveloperScanResult> scanRepositories(
    List<String> folders, {
    DeveloperScanProgressCallback? onProgress,
  });
}
