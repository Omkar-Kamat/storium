import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// Metadata describing a known regenerable per-project directory.
class ArtifactSpec {
  /// Creates an [ArtifactSpec].
  const ArtifactSpec({
    required this.kind,
    required this.rebuildCommand,
  });

  /// Classification of the folder.
  final DeveloperArtifactKind kind;

  /// Command that rebuilds or restores this folder.
  final String rebuildCommand;
}

/// Descriptor for a global package manager or language toolchain cache.
class GlobalCacheDescriptor {
  /// Creates a [GlobalCacheDescriptor].
  const GlobalCacheDescriptor({
    required this.id,
    required this.name,
    required this.categoryLabel,
    required this.relativePath,
    required this.kind,
    required this.rebuildCommand,
    this.isVersionCollection = false,
  });

  /// Unique identifier.
  final String id;

  /// Display name.
  final String name;

  /// Grouping label.
  final String categoryLabel;

  /// Path relative to `$HOME`.
  final String relativePath;

  /// Artifact classification.
  final DeveloperArtifactKind kind;

  /// Command that rebuilds or re-downloads this cache.
  final String rebuildCommand;

  /// When `true`, each subdirectory under [relativePath] is inspected as an
  /// individual SDK/runtime version (e.g. `~/.nvm/versions/node/*`).
  final bool isVersionCollection;
}

/// Pure-Dart catalog of regenerable project folders and global developer caches.
abstract final class ArtifactCatalog {
  /// Known global package manager caches, toolchain caches, and SDK stores.
  static const List<GlobalCacheDescriptor> globalCaches =
      <GlobalCacheDescriptor>[
    GlobalCacheDescriptor(
      id: 'npm-cache',
      name: 'npm cache',
      categoryLabel: 'Package Manager Caches',
      relativePath: '.npm',
      kind: DeveloperArtifactKind.globalPackageCache,
      rebuildCommand: 'Re-populated automatically on next `npm install`',
    ),
    GlobalCacheDescriptor(
      id: 'yarn-cache',
      name: 'Yarn cache',
      categoryLabel: 'Package Manager Caches',
      relativePath: '.cache/yarn',
      kind: DeveloperArtifactKind.globalPackageCache,
      rebuildCommand: 'Re-populated automatically on next `yarn install`',
    ),
    GlobalCacheDescriptor(
      id: 'pnpm-store',
      name: 'pnpm content-addressable store',
      categoryLabel: 'Package Manager Caches',
      relativePath: '.local/share/pnpm/store',
      kind: DeveloperArtifactKind.globalPackageCache,
      rebuildCommand: 'Re-populated automatically on next `pnpm install`',
    ),
    GlobalCacheDescriptor(
      id: 'pip-cache',
      name: 'pip wheel & HTTP cache',
      categoryLabel: 'Package Manager Caches',
      relativePath: '.cache/pip',
      kind: DeveloperArtifactKind.globalPackageCache,
      rebuildCommand: 'Re-populated automatically on next `pip install`',
    ),
    GlobalCacheDescriptor(
      id: 'uv-cache',
      name: 'uv Python package cache',
      categoryLabel: 'Package Manager Caches',
      relativePath: '.cache/uv',
      kind: DeveloperArtifactKind.globalPackageCache,
      rebuildCommand: 'Re-populated automatically on next `uv sync`',
    ),
    GlobalCacheDescriptor(
      id: 'pub-cache',
      name: 'Dart / Flutter pub cache',
      categoryLabel: 'Package Manager Caches',
      relativePath: '.pub-cache',
      kind: DeveloperArtifactKind.globalPackageCache,
      rebuildCommand: 'Run `dart pub get` or `flutter pub get` in projects',
    ),
    GlobalCacheDescriptor(
      id: 'cargo-cache',
      name: 'Cargo registry cache',
      categoryLabel: 'Package Manager Caches',
      relativePath: '.cargo/registry/cache',
      kind: DeveloperArtifactKind.globalPackageCache,
      rebuildCommand: 'Re-populated automatically on next `cargo build`',
    ),
    GlobalCacheDescriptor(
      id: 'go-build-cache',
      name: 'Go build cache',
      categoryLabel: 'Language Toolchain Caches',
      relativePath: '.cache/go-build',
      kind: DeveloperArtifactKind.globalToolchainCache,
      rebuildCommand: 'Re-populated automatically on next `go build ./...`',
    ),
    GlobalCacheDescriptor(
      id: 'gradle-caches',
      name: 'Gradle caches',
      categoryLabel: 'Language Toolchain Caches',
      relativePath: '.gradle/caches',
      kind: DeveloperArtifactKind.globalToolchainCache,
      rebuildCommand: 'Re-populated automatically on next `./gradlew build`',
    ),
    GlobalCacheDescriptor(
      id: 'maven-repo',
      name: 'Maven local repository',
      categoryLabel: 'Language Toolchain Caches',
      relativePath: '.m2/repository',
      kind: DeveloperArtifactKind.globalToolchainCache,
      rebuildCommand: 'Re-populated automatically on next `mvn compile`',
    ),
    GlobalCacheDescriptor(
      id: 'nvm-versions',
      name: 'nvm Node.js version',
      categoryLabel: 'Old SDK Versions',
      relativePath: '.nvm/versions/node',
      kind: DeveloperArtifactKind.oldSdkVersion,
      rebuildCommand: 'Run `nvm install <version>` to reinstall',
      isVersionCollection: true,
    ),
    GlobalCacheDescriptor(
      id: 'rustup-toolchains',
      name: 'rustup toolchain',
      categoryLabel: 'Old SDK Versions',
      relativePath: '.rustup/toolchains',
      kind: DeveloperArtifactKind.oldSdkVersion,
      rebuildCommand: 'Run `rustup toolchain install <name>` to reinstall',
      isVersionCollection: true,
    ),
    GlobalCacheDescriptor(
      id: 'pyenv-versions',
      name: 'pyenv Python version',
      categoryLabel: 'Old SDK Versions',
      relativePath: '.pyenv/versions',
      kind: DeveloperArtifactKind.oldSdkVersion,
      rebuildCommand: 'Run `pyenv install <version>` to reinstall',
      isVersionCollection: true,
    ),
  ];

  /// Returns the [ArtifactSpec] for [dirName] within [projectType].
  static ArtifactSpec describeProjectDir(
    ProjectType projectType,
    String dirName,
  ) {
    switch (dirName) {
      case '.dart_tool':
        return const ArtifactSpec(
          kind: DeveloperArtifactKind.projectCache,
          rebuildCommand: 'flutter pub get (or dart pub get)',
        );
      case '.pub-cache':
        return const ArtifactSpec(
          kind: DeveloperArtifactKind.projectDependency,
          rebuildCommand: 'flutter pub get',
        );
      case 'node_modules':
        return const ArtifactSpec(
          kind: DeveloperArtifactKind.projectDependency,
          rebuildCommand: 'npm install',
        );
      case 'dist':
        return const ArtifactSpec(
          kind: DeveloperArtifactKind.projectBuild,
          rebuildCommand: 'npm run build',
        );
      case '.next':
      case '.nuxt':
      case '.output':
      case '.turbo':
      case '.parcel-cache':
      case '.svelte-kit':
      case '.angular':
        return const ArtifactSpec(
          kind: DeveloperArtifactKind.projectCache,
          rebuildCommand: 'npm run build',
        );
      case 'coverage':
        return const ArtifactSpec(
          kind: DeveloperArtifactKind.projectBuild,
          rebuildCommand: 'npm test -- --coverage',
        );
      case 'target':
        return ArtifactSpec(
          kind: DeveloperArtifactKind.projectBuild,
          rebuildCommand: projectType == ProjectType.rust
              ? 'cargo build'
              : 'mvn compile',
        );
      case '.gradle':
        return const ArtifactSpec(
          kind: DeveloperArtifactKind.projectCache,
          rebuildCommand: './gradlew build',
        );
      case 'build':
        return ArtifactSpec(
          kind: DeveloperArtifactKind.projectBuild,
          rebuildCommand: switch (projectType) {
            ProjectType.flutterDart => 'flutter build linux --debug',
            ProjectType.java => './gradlew build',
            ProjectType.python => 'python -m build',
            _ => 'Rebuild project',
          },
        );
      case '.venv':
      case 'venv':
        return const ArtifactSpec(
          kind: DeveloperArtifactKind.projectDependency,
          rebuildCommand: 'python -m venv .venv && pip install -r requirements.txt',
        );
      case '__pycache__':
      case '.pytest_cache':
      case '.mypy_cache':
      case '.ruff_cache':
      case '.tox':
      case '.nox':
        return const ArtifactSpec(
          kind: DeveloperArtifactKind.projectCache,
          rebuildCommand: 'Regenerated automatically when running Python / tests',
        );
      default:
        return const ArtifactSpec(
          kind: DeveloperArtifactKind.projectCache,
          rebuildCommand: 'Rebuild project',
        );
    }
  }

  /// Returns structured, deduplicated [RestorationCommand]s for [dirNames]
  /// within a [projectType] project.
  static List<RestorationCommand> restorationCommandsForProject(
    ProjectType projectType,
    Iterable<String> dirNames,
  ) {
    final seen = <String>{};
    final commands = <RestorationCommand>[];
    for (final dirName in dirNames) {
      final cmd = restorationCommandForDir(projectType, dirName);
      if (cmd != null && seen.add(cmd.id)) {
        commands.add(cmd);
      }
    }
    return commands;
  }

  /// Returns a [RestorationCommand] for a single regenerable [dirName] in
  /// [projectType], marking directly runnable commands with [executable].
  static RestorationCommand? restorationCommandForDir(
    ProjectType projectType,
    String dirName,
  ) {
    switch (dirName) {
      case '.dart_tool':
      case '.pub-cache':
        return const RestorationCommand(
          id: 'flutter_pub_get',
          displayCommand: 'flutter pub get',
          description: 'Re-downloads Dart and Flutter packages from pubspec.lock.',
          executable: 'flutter',
          args: <String>['pub', 'get'],
        );
      case 'node_modules':
        return const RestorationCommand(
          id: 'npm_install',
          displayCommand: 'npm install',
          description: 'Re-installs Node dependencies from package-lock.json / package.json.',
          executable: 'npm',
          args: <String>['install'],
        );
      case 'dist':
      case '.next':
      case '.nuxt':
      case '.output':
      case '.turbo':
      case '.parcel-cache':
      case '.svelte-kit':
      case '.angular':
        return const RestorationCommand(
          id: 'npm_run_build',
          displayCommand: 'npm run build',
          description: 'Rebuilds frontend/Node production output.',
          executable: 'npm',
          args: <String>['run', 'build'],
        );
      case 'coverage':
        return const RestorationCommand(
          id: 'npm_test_coverage',
          displayCommand: 'npm test -- --coverage',
          description: 'Regenerates test coverage reports.',
          executable: 'npm',
          args: <String>['test', '--', '--coverage'],
        );
      case 'target':
        if (projectType == ProjectType.rust) {
          return const RestorationCommand(
            id: 'cargo_build',
            displayCommand: 'cargo build',
            description: 'Re-fetches crates and rebuilds the Rust target.',
            executable: 'cargo',
            args: <String>['build'],
          );
        }
        return const RestorationCommand(
          id: 'mvn_compile',
          displayCommand: 'mvn compile',
          description: 'Recompiles Maven project artifacts.',
          executable: 'mvn',
          args: <String>['compile'],
        );
      case '.gradle':
        return const RestorationCommand(
          id: 'gradle_build',
          displayCommand: './gradlew build',
          description: 'Re-populates Gradle caches and builds the project.',
          executable: './gradlew',
          args: <String>['build'],
        );
      case 'build':
        return switch (projectType) {
          ProjectType.flutterDart => const RestorationCommand(
              id: 'flutter_build_debug',
              displayCommand: 'flutter build linux --debug',
              description: 'Rebuilds Flutter Linux debug output.',
              executable: 'flutter',
              args: <String>['build', 'linux', '--debug'],
            ),
          ProjectType.java => const RestorationCommand(
              id: 'gradle_build',
              displayCommand: './gradlew build',
              description: 'Rebuilds Gradle project output.',
              executable: './gradlew',
              args: <String>['build'],
            ),
          ProjectType.python => const RestorationCommand(
              id: 'python_build',
              displayCommand: 'python3 -m build',
              description: 'Rebuilds Python distribution artifacts.',
              executable: 'python3',
              args: <String>['-m', 'build'],
            ),
          _ => const RestorationCommand(
              id: 'manual_rebuild',
              displayCommand: 'Rebuild project with its configured build tool',
              description: 'Run your project build script manually.',
            ),
        };
      case '.venv':
      case 'venv':
        return const RestorationCommand(
          id: 'python_venv_restore',
          displayCommand:
              'python3 -m venv .venv && .venv/bin/pip install -r requirements.txt',
          description:
              'Recreates the virtual environment and reinstalls Python packages.',
        );
      case '__pycache__':
      case '.pytest_cache':
      case '.mypy_cache':
      case '.ruff_cache':
      case '.tox':
      case '.nox':
        return const RestorationCommand(
          id: 'python_cache_auto',
          displayCommand: 'Regenerated automatically when running Python or tests',
          description: 'No manual restore needed; recreated on next run.',
        );
      default:
        return null;
    }
  }
}
