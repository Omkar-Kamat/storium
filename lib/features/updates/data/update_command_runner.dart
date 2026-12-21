import 'dart:io';

/// Output of an executed OS command.
class CommandOutput {
  /// Creates a [CommandOutput].
  const CommandOutput({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    this.executableMissing = false,
  });

  /// Exit code returned by the process (`-1` when the executable is missing).
  final int exitCode;

  /// Standard output text.
  final String stdout;

  /// Standard error text.
  final String stderr;

  /// Whether the command failed because the executable was not found.
  final bool executableMissing;
}

/// Abstract runner for package-manager inspection commands.
abstract interface class UpdateCommandRunner {
  /// Runs [executable] with [arguments] and returns its output.
  Future<CommandOutput> run(String executable, List<String> arguments);
}

/// Default [UpdateCommandRunner] backed by `dart:io` [Process.run].
class ProcessUpdateCommandRunner implements UpdateCommandRunner {
  /// Creates a [ProcessUpdateCommandRunner].
  const ProcessUpdateCommandRunner({
    this.timeout = const Duration(seconds: 30),
  });

  /// Maximum time to wait for a single package manager command.
  final Duration timeout;

  @override
  Future<CommandOutput> run(String executable, List<String> arguments) async {
    try {
      final result = await Process.run(
        executable,
        arguments,
        environment: const <String, String>{'LC_ALL': 'C'},
      ).timeout(timeout);
      return CommandOutput(
        exitCode: result.exitCode,
        stdout: result.stdout is String ? result.stdout as String : '',
        stderr: result.stderr is String ? result.stderr as String : '',
      );
    } on ProcessException catch (error) {
      final lower = error.message.toLowerCase();
      final missing = error.errorCode == 2 ||
          lower.contains('no such file') ||
          lower.contains('not found');
      return CommandOutput(
        exitCode: -1,
        stdout: '',
        stderr: error.message,
        executableMissing: missing,
      );
    }
  }
}

/// Current OS reboot-required status read from `/var/run/reboot-required`.
class RebootStatus {
  /// Creates a [RebootStatus].
  const RebootStatus({
    required this.rebootRequired,
    this.packages = const <String>{},
  });

  /// Whether the OS currently indicates a reboot is required.
  final bool rebootRequired;

  /// Package names recorded in `/var/run/reboot-required.pkgs`.
  final Set<String> packages;
}

/// Reads whether the host OS currently requires a restart.
abstract interface class RebootStatusReader {
  /// Reads the current [RebootStatus].
  Future<RebootStatus> readRebootStatus();
}

/// Linux [RebootStatusReader] checking `/var/run/reboot-required(.pkgs)`.
class LinuxRebootStatusReader implements RebootStatusReader {
  /// Creates a [LinuxRebootStatusReader].
  const LinuxRebootStatusReader({
    this.flagPath = '/var/run/reboot-required',
    this.packagesPath = '/var/run/reboot-required.pkgs',
  });

  /// Path to the reboot-required marker file.
  final String flagPath;

  /// Path to the list of packages requiring reboot.
  final String packagesPath;

  @override
  Future<RebootStatus> readRebootStatus() async {
    final flagFile = File(flagPath);
    if (!await flagFile.exists()) {
      return const RebootStatus(rebootRequired: false);
    }
    final pkgsFile = File(packagesPath);
    if (!await pkgsFile.exists()) {
      return const RebootStatus(rebootRequired: true);
    }
    try {
      final lines = await pkgsFile.readAsLines();
      final packages = lines
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toSet();
      return RebootStatus(rebootRequired: true, packages: packages);
    } on FileSystemException {
      return const RebootStatus(rebootRequired: true);
    }
  }
}
