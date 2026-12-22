/// Summary of an exported or imported settings bundle.
class SettingsBundleSummary {
  /// Creates a [SettingsBundleSummary].
  const SettingsBundleSummary({
    required this.protectedLocationsCount,
    required this.favouriteFoldersCount,
    required this.learnedPreferencesCount,
    required this.autoCareChoicesCount,
    this.filePath,
    this.warnings = const <String>[],
  });

  /// Number of protected locations in the bundle.
  final int protectedLocationsCount;

  /// Number of favourite folders in the bundle.
  final int favouriteFoldersCount;

  /// Number of learned filing preferences in the bundle.
  final int learnedPreferencesCount;

  /// Number of Auto Care choices in the bundle.
  final int autoCareChoicesCount;

  /// File path written to or read from, if applicable.
  final String? filePath;

  /// Non-fatal warnings (for example, paths that do not exist on this machine).
  final List<String> warnings;

  /// Total number of items included in the bundle.
  int get totalItems =>
      protectedLocationsCount +
      favouriteFoldersCount +
      learnedPreferencesCount +
      autoCareChoicesCount;
}

/// Exception thrown when a settings bundle file cannot be parsed or validated.
class SettingsBundleException implements Exception {
  /// Creates a [SettingsBundleException].
  const SettingsBundleException(this.message);

  /// Plain-language error message.
  final String message;

  @override
  String toString() => message;
}
