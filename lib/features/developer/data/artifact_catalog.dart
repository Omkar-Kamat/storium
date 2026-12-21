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
}
