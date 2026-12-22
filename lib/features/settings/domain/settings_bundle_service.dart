import 'settings_bundle_models.dart';

/// Pure-Dart service for exporting and importing Storage Keeper preferences
/// across machines.
abstract interface class SettingsBundleService {
  /// Serializes protected locations, favourites, learned preferences, and
  /// Auto Care choices into a JSON string.
  Future<String> exportToJson();

  /// Writes the settings bundle JSON to [filePath].
  Future<SettingsBundleSummary> exportToFile(String filePath);

  /// Validates and restores settings from [jsonContent].
  Future<SettingsBundleSummary> importFromJson(String jsonContent);

  /// Reads and restores settings from [filePath].
  Future<SettingsBundleSummary> importFromFile(String filePath);

  /// Opens a desktop save-file dialog for exporting settings.
  Future<String?> pickExportFile({String? suggestedFileName});

  /// Opens a desktop open-file dialog for importing settings.
  Future<String?> pickImportFile();
}
