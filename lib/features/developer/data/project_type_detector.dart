import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// Pure-Dart detector for repository project types and regenerable build folders.
abstract final class ProjectTypeDetector {
  /// Known regenerable dependency and build-output directory names.
  static const Set<String> regenerableDirNames = <String>{
    // Flutter / Dart
    '.dart_tool',
    'build',
    '.pub-cache',
    // Node / JS / TS
    'node_modules',
    'dist',
    '.next',
    '.nuxt',
    '.output',
    '.turbo',
    '.parcel-cache',
    '.svelte-kit',
    '.angular',
    'coverage',
    // Rust
    'target',
    // Java / Gradle / Maven
    '.gradle',
    // Python
    '__pycache__',
    '.venv',
    'venv',
    '.pytest_cache',
    '.mypy_cache',
    '.ruff_cache',
    '.tox',
    '.nox',
  };

  /// Detects the primary [ProjectType] from top-level entry names in a repo.
  static ProjectType detectFromEntries(Iterable<String> entryNames) {
    final names = entryNames.toSet();
    if (names.contains('pubspec.yaml')) {
      return ProjectType.flutterDart;
    }
    if (names.contains('Cargo.toml')) {
      return ProjectType.rust;
    }
    if (names.contains('go.mod')) {
      return ProjectType.go;
    }
    if (names.contains('pom.xml') ||
        names.contains('build.gradle') ||
        names.contains('build.gradle.kts') ||
        names.contains('settings.gradle') ||
        names.contains('settings.gradle.kts')) {
      return ProjectType.java;
    }
    if (names.contains('package.json')) {
      return ProjectType.node;
    }
    if (names.contains('pyproject.toml') ||
        names.contains('setup.py') ||
        names.contains('setup.cfg') ||
        names.contains('requirements.txt') ||
        names.contains('Pipfile')) {
      return ProjectType.python;
    }
    return ProjectType.other;
  }

  /// Returns `true` if [dirName] is a regenerable build or dependency folder.
  static bool isRegenerableDirectory(String dirName) =>
      regenerableDirNames.contains(dirName);

  /// Returns `true` if [dirName] is a verified regenerable dependency, build
  /// output, or tool cache for [projectType] (`DEV-03`).
  static bool isVerifiedRegenerableForProject(
    ProjectType projectType,
    String dirName,
  ) {
    return switch (projectType) {
      ProjectType.flutterDart => const <String>{
          '.dart_tool',
          '.pub-cache',
          'build',
        }.contains(dirName),
      ProjectType.node => const <String>{
          'node_modules',
          'dist',
          'build',
          '.next',
          '.nuxt',
          '.output',
          '.turbo',
          '.parcel-cache',
          '.svelte-kit',
          '.angular',
          'coverage',
        }.contains(dirName),
      ProjectType.rust => dirName == 'target',
      ProjectType.java => const <String>{
          'target',
          'build',
          '.gradle',
        }.contains(dirName),
      ProjectType.python => const <String>{
          '.venv',
          'venv',
          '__pycache__',
          '.pytest_cache',
          '.mypy_cache',
          '.ruff_cache',
          '.tox',
          '.nox',
          'build',
          'dist',
        }.contains(dirName),
      ProjectType.go => const <String>{'build', 'dist', 'coverage'}.contains(dirName),
      ProjectType.other => isRegenerableDirectory(dirName),
    };
  }
}
