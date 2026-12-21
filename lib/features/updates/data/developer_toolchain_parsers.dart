import 'dart:convert';

import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// Parsed metadata from `flutter --version --machine`.
class FlutterVersionInfo {
  /// Creates a [FlutterVersionInfo].
  const FlutterVersionInfo({
    required this.frameworkVersion,
    required this.channel,
    required this.dartSdkVersion,
    required this.flutterRoot,
    required this.frameworkRevision,
  });

  /// Current Flutter framework version (e.g., `3.50.3`).
  final String frameworkVersion;

  /// Active Flutter channel (e.g., `stable`).
  final String channel;

  /// Bundled Dart SDK version (e.g., `3.11.0`).
  final String dartSdkVersion;

  /// Local path to the Flutter SDK root directory.
  final String flutterRoot;

  /// Git commit hash of the currently checked-out framework revision.
  final String frameworkRevision;
}

/// Pure-Dart parsers for developer toolchain update checks (`flutter`, `nvm`,
/// `fnm`, `rustup`, and global CLI tools like `npm -g`).
abstract final class DeveloperToolchainParsers {
  static final RegExp _rustupUpdateLine = RegExp(
    r'^([^\s]+)\s+-\s+Update available\s*:\s*([^\s(]+).*?->\s*([^\s(]+)',
  );

  /// Parses `flutter --version --machine` JSON output.
  static FlutterVersionInfo? parseFlutterVersionMachine(String stdout) {
    final trimmed = stdout.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map<String, Object?>) {
        return null;
      }
      final frameworkVersion =
          (decoded['frameworkVersion'] as String?)?.trim() ?? '';
      final channel = (decoded['channel'] as String?)?.trim() ?? 'stable';
      final dartSdkVersion =
          (decoded['dartSdkVersion'] as String?)?.trim() ?? 'Unknown';
      final flutterRoot = (decoded['flutterRoot'] as String?)?.trim() ?? '';
      final revision =
          (decoded['frameworkRevision'] as String?)?.trim() ?? '';
      if (frameworkVersion.isEmpty || flutterRoot.isEmpty) {
        return null;
      }
      return FlutterVersionInfo(
        frameworkVersion: frameworkVersion,
        channel: channel,
        dartSdkVersion: dartSdkVersion.split(' ').first,
        flutterRoot: flutterRoot,
        frameworkRevision: revision,
      );
    } on FormatException {
      return null;
    }
  }

  /// Parses the commit hash from `git ls-remote origin refs/heads/<channel>`.
  static String? parseGitLsRemoteHash(String stdout) {
    for (final rawLine in stdout.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final parts = line.split(RegExp(r'\s+'));
      if (parts.isNotEmpty && parts.first.length >= 7) {
        return parts.first;
      }
    }
    return null;
  }

  /// Builds a [PendingUpdate] for Flutter & Dart SDK when a newer remote
  /// revision is available on the active channel.
  static PendingUpdate? buildFlutterUpdate(
    FlutterVersionInfo info, {
    required String remoteHash,
  }) {
    if (remoteHash.isEmpty || info.frameworkRevision.isEmpty) {
      return null;
    }
    final local = info.frameworkRevision.toLowerCase();
    final remote = remoteHash.toLowerCase();
    if (remote == local ||
        remote.startsWith(local) ||
        local.startsWith(remote)) {
      return null;
    }

    final shortRemote = remote.length > 8 ? remote.substring(0, 8) : remote;
    final shortLocal = local.length > 8 ? local.substring(0, 8) : local;

    return PendingUpdate(
      id: 'developer:flutter-sdk',
      name: 'Flutter & Dart SDK (${info.channel})',
      packageName: 'flutter-sdk',
      source: UpdateSource.developer,
      currentVersion: '${info.frameworkVersion} (Dart ${info.dartSdkVersion})',
      newVersion: '${info.channel} @ $shortRemote',
      notes: 'SDK root: ${info.flutterRoot}',
      releaseNotes:
          'Includes Flutter framework and bundled Dart SDK updates on the ${info.channel} channel.',
      releaseNotesUrl: 'https://docs.flutter.dev/release/release-notes',
      rollbackNote:
          'Safe rollback: run `git -C "${info.flutterRoot}" checkout $shortLocal && flutter --version` or `flutter downgrade`.',
    );
  }

  /// Parses `KEY=VALUE` output from Node version manager (`nvm` or `fnm`) check.
  static PendingUpdate? parseNodeManagerCheck(String stdout) {
    final values = <String, String>{};
    for (final rawLine in stdout.split('\n')) {
      final idx = rawLine.indexOf('=');
      if (idx <= 0) {
        continue;
      }
      final key = rawLine.substring(0, idx).trim();
      final value = rawLine.substring(idx + 1).trim();
      values[key] = value;
    }

    final manager = values['MANAGER'] ?? '';
    final current = values['CURRENT'] ?? '';
    final remote = values['REMOTE'] ?? '';
    if (manager.isEmpty ||
        current.isEmpty ||
        remote.isEmpty ||
        current == 'none' ||
        current == 'N/A' ||
        remote == 'N/A') {
      return null;
    }
    if (_normalizeVersion(current) == _normalizeVersion(remote)) {
      return null;
    }

    final packageName = manager == 'fnm' ? 'node-fnm' : 'node-nvm';
    return PendingUpdate(
      id: 'developer:$packageName',
      name: 'Node.js ($manager LTS)',
      packageName: packageName,
      source: UpdateSource.developer,
      currentVersion: current,
      newVersion: remote,
      notes: 'Managed via $manager',
      releaseNotes:
          'Node.js LTS release with V8, npm, and security fixes.',
      releaseNotesUrl: 'https://nodejs.org/en/blog/release/',
      rollbackNote:
          'Safe rollback: `$manager` keeps previous versions installed side-by-side. Switch back anytime with `$manager use $current`.',
    );
  }

  /// Parses `rustup check` output for toolchains with available updates.
  static List<PendingUpdate> parseRustupCheck(String stdout) {
    final updates = <PendingUpdate>[];
    for (final rawLine in stdout.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final match = _rustupUpdateLine.firstMatch(line);
      if (match == null) {
        continue;
      }
      final toolchain = match.group(1)!.trim();
      final current = match.group(2)!.trim();
      final latest = match.group(3)!.trim();
      if (toolchain.isEmpty || current == latest) {
        continue;
      }
      final packageName = 'rustup:$toolchain';
      updates.add(
        PendingUpdate(
          id: 'developer:$packageName',
          name: 'Rust Toolchain ($toolchain)',
          packageName: packageName,
          source: UpdateSource.developer,
          currentVersion: current,
          newVersion: latest,
          notes: 'Managed via rustup',
          releaseNotes:
              'Rust compiler (rustc), Cargo, and standard library update for $toolchain.',
          releaseNotesUrl: 'https://releases.rs/',
          rollbackNote:
              'Safe rollback: `rustup toolchain install $current && rustup default $current`.',
        ),
      );
    }
    return updates;
  }

  /// Parses `npm outdated -g --json` output for global Node CLI tools.
  static List<PendingUpdate> parseNpmGlobalOutdated(String stdout) {
    final trimmed = stdout.trim();
    if (trimmed.isEmpty) {
      return const <PendingUpdate>[];
    }
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map<String, Object?>) {
        return const <PendingUpdate>[];
      }
      final updates = <PendingUpdate>[];
      for (final entry in decoded.entries) {
        final name = entry.key.trim();
        final info = entry.value;
        if (name.isEmpty || info is! Map<String, Object?>) {
          continue;
        }
        final current = (info['current'] as String?)?.trim() ?? 'Unknown';
        final latest =
            (info['latest'] as String?)?.trim() ??
            (info['wanted'] as String?)?.trim() ??
            '';
        if (latest.isEmpty || current == latest) {
          continue;
        }
        final packageName = 'npm-global:$name';
        updates.add(
          PendingUpdate(
            id: 'developer:$packageName',
            name: '$name (npm global CLI)',
            packageName: packageName,
            source: UpdateSource.developer,
            currentVersion: current,
            newVersion: latest,
            notes: 'Global npm CLI tool',
            releaseNotes:
                'Global command-line tool update for $name ($current → $latest).',
            releaseNotesUrl: 'https://www.npmjs.com/package/$name',
            rollbackNote: current == 'Unknown'
                ? 'Safe rollback: uninstall with `npm uninstall -g $name` or pin a previous version.'
                : 'Safe rollback: `npm install -g $name@$current`.',
          ),
        );
      }
      return updates;
    } on FormatException {
      return const <PendingUpdate>[];
    }
  }

  static String _normalizeVersion(String raw) {
    final trimmed = raw.trim();
    return trimmed.startsWith('v') ? trimmed.substring(1) : trimmed;
  }
}
