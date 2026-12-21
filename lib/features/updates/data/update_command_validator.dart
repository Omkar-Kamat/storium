/// Strict allowlist validation for package identifiers and commands.
abstract final class UpdateCommandValidator {
  static final RegExp _aptPackagePattern =
      RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9.+\-:]{0,127}$');
  static final RegExp _snapNamePattern =
      RegExp(r'^[a-z0-9][a-z0-9\-]{0,63}$');
  static final RegExp _snapRevisionPattern = RegExp(r'^[0-9]{1,12}$');
  static final RegExp _flatpakIdPattern =
      RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.\-/]{0,191}$');

  /// Validates an APT package name against strict Debian package naming rules.
  static bool isValidAptPackage(String name) =>
      name.isNotEmpty &&
      !name.startsWith('-') &&
      !name.contains('..') &&
      _aptPackagePattern.hasMatch(name);

  /// Validates a Snap package name.
  static bool isValidSnapName(String name) =>
      name.isNotEmpty &&
      !name.startsWith('-') &&
      _snapNamePattern.hasMatch(name);

  /// Validates a numeric Snap revision.
  static bool isValidSnapRevision(String revision) =>
      _snapRevisionPattern.hasMatch(revision);

  /// Validates a Flatpak application or runtime identifier.
  static bool isValidFlatpakId(String id) =>
      id.isNotEmpty &&
      !id.startsWith('-') &&
      !id.contains('..') &&
      _flatpakIdPattern.hasMatch(id);

  /// Filters and validates APT package names, throwing [FormatException] on
  /// any invalid identifier.
  static List<String> validateAptPackages(Iterable<String> names) {
    final result = <String>[];
    for (final name in names) {
      if (!isValidAptPackage(name)) {
        throw FormatException('Invalid APT package name: $name');
      }
      result.add(name);
    }
    return result;
  }

  /// Validates Snap package names, throwing [FormatException] on invalid input.
  static List<String> validateSnapNames(Iterable<String> names) {
    final result = <String>[];
    for (final name in names) {
      if (!isValidSnapName(name)) {
        throw FormatException('Invalid Snap package name: $name');
      }
      result.add(name);
    }
    return result;
  }

  /// Validates Flatpak IDs, throwing [FormatException] on invalid input.
  static List<String> validateFlatpakIds(Iterable<String> ids) {
    final result = <String>[];
    for (final id in ids) {
      if (!isValidFlatpakId(id)) {
        throw FormatException('Invalid Flatpak identifier: $id');
      }
      result.add(id);
    }
    return result;
  }
}
