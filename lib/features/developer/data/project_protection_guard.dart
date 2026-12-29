import 'dart:io';

import 'package:storage_keeper/features/developer/data/project_type_detector.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// Pure-Dart safety guard enforcing `DEV-03` and `DEV-04` for Project
/// Hibernation: only verified regenerable items may be touched, while source
/// code, configuration, secrets, manifests, lockfiles, and repository data
/// are strictly protected.
abstract final class ProjectProtectionGuard {
  /// Human-readable categories always preserved during Project Hibernation.
  static const List<String> protectedCategories = <String>[
    'Source code (src, lib, app, test, docs, assets)',
    'Repository data (.git, .gitmodules, .hg, .svn)',
    'Configuration & manifests (pubspec.yaml, package.json, Cargo.toml, lockfiles, tsconfig, Dockerfile)',
    'Secrets & credentials (.env, *.pem, *.key, *.p12, credentials, SSH keys)',
  ];

  static const Set<String> _protectedDirNames = <String>{
    '.git',
    '.hg',
    '.svn',
    '.vscode',
    '.idea',
    '.github',
    '.gitlab',
    'src',
    'lib',
    'app',
    'cmd',
    'pkg',
    'internal',
    'test',
    'tests',
    'spec',
    'docs',
    'assets',
    'public',
    'resources',
    'config',
    'scripts',
  };

  static const Set<String> _protectedFileNames = <String>{
    // Manifests & lockfiles
    'pubspec.yaml',
    'pubspec.lock',
    'package.json',
    'package-lock.json',
    'yarn.lock',
    'pnpm-lock.yaml',
    'cargo.toml',
    'cargo.lock',
    'go.mod',
    'go.sum',
    'pom.xml',
    'build.gradle',
    'build.gradle.kts',
    'settings.gradle',
    'settings.gradle.kts',
    'pyproject.toml',
    'requirements.txt',
    'poetry.lock',
    'uv.lock',
    'pipfile',
    'pipfile.lock',
    'gemfile',
    'gemfile.lock',
    // Repository & config files
    '.gitignore',
    '.gitattributes',
    '.gitmodules',
    'tsconfig.json',
    'analysis_options.yaml',
    'makefile',
    'dockerfile',
    'docker-compose.yml',
    'docker-compose.yaml',
    '.editorconfig',
    // Secrets & credentials
    '.env',
    '.npmrc',
    '.pypirc',
    '.netrc',
    'id_rsa',
    'id_ed25519',
    'id_ecdsa',
    'credentials.json',
    'secrets.json',
    'secrets.yaml',
    'secrets.yml',
  };

  static const List<String> _secretExtensions = <String>[
    '.pem',
    '.key',
    '.p12',
    '.pfx',
    '.jks',
    '.keystore',
    '.crt',
    '.cer',
  ];

  /// Returns `true` if [path] points to protected repository data, source code,
  /// configuration, manifests/lockfiles, or secrets.
  static bool isProtectedPath(String path) {
    final normalized = path.replaceAll('\\', '/');
    final segments = normalized
        .split('/')
        .where((s) => s.isNotEmpty)
        .map((s) => s.toLowerCase())
        .toList(growable: false);
    if (segments.isEmpty) {
      return true;
    }

    for (final segment in segments) {
      if (_isProtectedSegment(segment)) {
        return true;
      }
    }

    final base = segments.last;
    if (_protectedFileNames.contains(base)) {
      return true;
    }
    if (base.startsWith('.env.') ||
        base.startsWith('secrets.') ||
        base.startsWith('credentials.') ||
        base.startsWith('service-account')) {
      return true;
    }
    for (final ext in _secretExtensions) {
      if (base.endsWith(ext)) {
        return true;
      }
    }
    return false;
  }

  static bool _isProtectedSegment(String segment) {
    if (_protectedDirNames.contains(segment)) {
      return true;
    }
    return false;
  }

  /// Validates that [dirPath] with [dirName] inside [projectType] is a
  /// verified, non-symlink regenerable directory that contains no protected
  /// secrets, source, config, or repository data.
  static bool isSafeRegenerableArtifact({
    required ProjectType projectType,
    required String dirName,
    required String dirPath,
    bool inspectContents = true,
  }) {
    if (isProtectedPath(dirPath) || isProtectedPath(dirName)) {
      return false;
    }
    if (!ProjectTypeDetector.isVerifiedRegenerableForProject(
      projectType,
      dirName,
    )) {
      return false;
    }

    if (!inspectContents) {
      return true;
    }

    final link = Link(dirPath);
    if (link.existsSync()) {
      return false;
    }

    final dir = Directory(dirPath);
    if (!dir.existsSync()) {
      return false;
    }

    // Check top-level and immediate entries inside the artifact directory for
    // accidental `.git` or secret files (e.g. `.env`, `.pem`, `.key`).
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        final base = entity.path.replaceAll('\\', '/').split('/').last;
        final lower = base.toLowerCase();
        if (lower == '.git' ||
            lower == '.env' ||
            lower.startsWith('.env.') ||
            lower.startsWith('secrets.') ||
            lower.startsWith('credentials.') ||
            _secretExtensions.any(lower.endsWith)) {
          return false;
        }
      }
    } on FileSystemException {
      return false;
    }
    return true;
  }
}
