import 'dart:io';

import 'package:storage_keeper/features/updates/data/developer_toolchain_parsers.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// Result of checking all developer toolchains.
class DeveloperToolchainCheckResult {
  /// Creates a [DeveloperToolchainCheckResult].
  const DeveloperToolchainCheckResult({
    required this.updates,
    required this.status,
  });

  /// Pending developer toolchain and global CLI updates.
  final List<PendingUpdate> updates;

  /// Aggregate status for [UpdateSource.developer].
  final SourceCheckStatus status;
}

/// Checks and safely updates local developer toolchains (Flutter/Dart SDK,
/// Node + nvm/fnm, Rust/rustup, and global CLI tools like npm globals) without
/// requiring root privileges.
class DeveloperToolchainService {
  /// Creates a [DeveloperToolchainService].
  const DeveloperToolchainService({
    this.commandRunner = const ProcessUpdateCommandRunner(),
  });

  /// Runner used to execute toolchain check and update commands.
  final UpdateCommandRunner commandRunner;

  static final RegExp _npmGlobalNamePattern =
      RegExp(r'^(@[a-zA-Z0-9._-]+/)?[a-zA-Z0-9._-]+$');
  static final RegExp _rustToolchainPattern =
      RegExp(r'^[a-zA-Z0-9._\-]+$');
  static final RegExp _versionPattern =
      RegExp(r'^[a-zA-Z0-9._+\-]+$');

  /// Checks Flutter/Dart, Node/nvm/fnm, Rust/rustup, and global npm CLI tools.
  Future<DeveloperToolchainCheckResult> checkForUpdates() async {
    final results = await Future.wait<List<PendingUpdate>>([
      _checkFlutterAndDart(),
      _checkNodeManager(),
      _checkRustup(),
      _checkNpmGlobals(),
    ]);

    final updates = <PendingUpdate>[
      for (final list in results) ...list,
    ];

    return DeveloperToolchainCheckResult(
      updates: updates,
      status: SourceCheckStatus(
        source: UpdateSource.developer,
        status: PackageManagerStatus.available,
        updateCount: updates.length,
        message: updates.isEmpty
            ? 'All detected developer toolchains are up to date.'
            : '${updates.length} developer toolchain update(s) available.',
      ),
    );
  }

  /// Installs a single developer toolchain [update] unprivileged, streaming
  /// live output lines via [onLine].
  Future<CommandOutput> installUpdate(
    PendingUpdate update, {
    void Function(String line)? onLine,
  }) async {
    final pkg = update.packageName;
    if (pkg == 'flutter-sdk') {
      final flutterExe = _resolveFlutterExecutable();
      return commandRunner.runStreaming(
        flutterExe,
        const <String>['upgrade'],
        onLine: onLine,
      );
    }

    if (pkg == 'node-nvm') {
      return commandRunner.runStreaming(
        'bash',
        const <String>[
          '-c',
          r'export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"; [ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" && nvm install --lts',
        ],
        onLine: onLine,
      );
    }

    if (pkg == 'node-fnm') {
      return commandRunner.runStreaming(
        'fnm',
        const <String>['install', '--lts'],
        onLine: onLine,
      );
    }

    if (pkg.startsWith('rustup:')) {
      final toolchain = pkg.substring('rustup:'.length);
      if (!_rustToolchainPattern.hasMatch(toolchain) ||
          toolchain.startsWith('-')) {
        throw FormatException('Invalid Rust toolchain name: $toolchain');
      }
      return commandRunner.runStreaming(
        'rustup',
        <String>['update', toolchain],
        onLine: onLine,
      );
    }

    if (pkg.startsWith('npm-global:')) {
      final name = pkg.substring('npm-global:'.length);
      final targetVersion = update.newVersion.trim();
      if (!_npmGlobalNamePattern.hasMatch(name) ||
          name.startsWith('-') ||
          !_versionPattern.hasMatch(targetVersion)) {
        throw FormatException('Invalid npm global package spec: $name@$targetVersion');
      }
      return commandRunner.runStreaming(
        'npm',
        <String>['install', '-g', '$name@$targetVersion'],
        onLine: onLine,
      );
    }

    return CommandOutput(
      exitCode: 1,
      stdout: '',
      stderr: 'Unsupported developer toolchain update: $pkg',
    );
  }

  Future<List<PendingUpdate>> _checkFlutterAndDart() async {
    final flutterExe = _resolveFlutterExecutable();
    final versionOutput = await commandRunner.run(
      flutterExe,
      const <String>['--version', '--machine'],
    );
    if (versionOutput.executableMissing || versionOutput.exitCode != 0) {
      return const <PendingUpdate>[];
    }
    final info = DeveloperToolchainParsers.parseFlutterVersionMachine(
      versionOutput.stdout,
    );
    if (info == null) {
      return const <PendingUpdate>[];
    }

    final remoteOutput = await commandRunner.run(
      'git',
      <String>[
        '-C',
        info.flutterRoot,
        'ls-remote',
        'origin',
        'refs/heads/${info.channel}',
      ],
    );
    if (remoteOutput.executableMissing || remoteOutput.exitCode != 0) {
      return const <PendingUpdate>[];
    }
    final remoteHash = DeveloperToolchainParsers.parseGitLsRemoteHash(
      remoteOutput.stdout,
    );
    if (remoteHash == null) {
      return const <PendingUpdate>[];
    }
    final update = DeveloperToolchainParsers.buildFlutterUpdate(
      info,
      remoteHash: remoteHash,
    );
    return update == null ? const <PendingUpdate>[] : <PendingUpdate>[update];
  }

  Future<List<PendingUpdate>> _checkNodeManager() async {
    // Check nvm first, then fnm.
    final nvmOutput = await commandRunner.run(
      'bash',
      const <String>[
        '-c',
        r'export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"; '
            r'if [ -s "$NVM_DIR/nvm.sh" ]; then '
            r'. "$NVM_DIR/nvm.sh" >/dev/null 2>&1; '
            r'echo "MANAGER=nvm"; '
            r'echo "CURRENT=$(nvm current 2>/dev/null || echo none)"; '
            r'echo "REMOTE=$(nvm version-remote --lts 2>/dev/null || echo N/A)"; '
            r'fi',
      ],
    );
    if (!nvmOutput.executableMissing &&
        nvmOutput.exitCode == 0 &&
        nvmOutput.stdout.trim().isNotEmpty) {
      final parsed = DeveloperToolchainParsers.parseNodeManagerCheck(
        nvmOutput.stdout,
      );
      if (parsed != null) {
        return <PendingUpdate>[parsed];
      }
      return const <PendingUpdate>[];
    }

    final fnmOutput = await commandRunner.run(
      'bash',
      const <String>[
        '-c',
        r'if command -v fnm >/dev/null 2>&1; then '
            r'echo "MANAGER=fnm"; '
            r'echo "CURRENT=$(node -v 2>/dev/null || echo none)"; '
            r'echo "REMOTE=$(fnm list-remote --lts 2>/dev/null | tail -n 1 | awk "{print \$1}")"; '
            r'fi',
      ],
    );
    if (!fnmOutput.executableMissing &&
        fnmOutput.exitCode == 0 &&
        fnmOutput.stdout.trim().isNotEmpty) {
      final parsed = DeveloperToolchainParsers.parseNodeManagerCheck(
        fnmOutput.stdout,
      );
      if (parsed != null) {
        return <PendingUpdate>[parsed];
      }
    }
    return const <PendingUpdate>[];
  }

  Future<List<PendingUpdate>> _checkRustup() async {
    final output = await commandRunner.run(
      'rustup',
      const <String>['check'],
    );
    if (output.executableMissing || output.exitCode != 0) {
      return const <PendingUpdate>[];
    }
    return DeveloperToolchainParsers.parseRustupCheck(output.stdout);
  }

  Future<List<PendingUpdate>> _checkNpmGlobals() async {
    final output = await commandRunner.run(
      'npm',
      const <String>['outdated', '-g', '--json'],
    );
    // `npm outdated` exits with 1 when outdated packages exist.
    if (output.executableMissing ||
        (output.exitCode != 0 && output.exitCode != 1)) {
      return const <PendingUpdate>[];
    }
    return DeveloperToolchainParsers.parseNpmGlobalOutdated(output.stdout);
  }

  static String _resolveFlutterExecutable() {
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      final candidate = '$home/flutter/bin/flutter';
      if (File(candidate).existsSync()) {
        return candidate;
      }
    }
    return 'flutter';
  }
}
