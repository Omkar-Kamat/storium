import 'dart:async';
import 'dart:convert';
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

/// Abstract runner for package-manager inspection and installation commands.
abstract interface class UpdateCommandRunner {
  /// Runs [executable] with [arguments] and returns its output.
  Future<CommandOutput> run(String executable, List<String> arguments);

  /// Runs [executable] with [arguments], streaming stdout/stderr lines via
  /// [onLine] as they arrive.
  Future<CommandOutput> runStreaming(
    String executable,
    List<String> arguments, {
    void Function(String line)? onLine,
    Duration timeout = const Duration(minutes: 20),
  });
}

/// Default [UpdateCommandRunner] backed by `dart:io` [Process].
class ProcessUpdateCommandRunner implements UpdateCommandRunner {
  /// Creates a [ProcessUpdateCommandRunner].
  const ProcessUpdateCommandRunner({
    this.timeout = const Duration(seconds: 30),
  });

  /// Maximum time to wait for a single inspection command.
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
      return _missingOrError(error);
    }
  }

  @override
  Future<CommandOutput> runStreaming(
    String executable,
    List<String> arguments, {
    void Function(String line)? onLine,
    Duration timeout = const Duration(minutes: 20),
  }) async {
    Process process;
    try {
      process = await Process.start(
        executable,
        arguments,
        environment: const <String, String>{'LC_ALL': 'C'},
      );
    } on ProcessException catch (error) {
      return _missingOrError(error);
    }

    final stdoutBuffer = StringBuffer();
    final stderrBuffer = StringBuffer();

    final stdoutDone = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      stdoutBuffer.writeln(line);
      onLine?.call(line);
    }).asFuture<void>();

    final stderrDone = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      stderrBuffer.writeln(line);
      onLine?.call(line);
    }).asFuture<void>();

    try {
      final exitCode = await process.exitCode.timeout(timeout);
      await Future.wait<void>([stdoutDone, stderrDone]);
      return CommandOutput(
        exitCode: exitCode,
        stdout: stdoutBuffer.toString(),
        stderr: stderrBuffer.toString(),
      );
    } on TimeoutException {
      process.kill();
      return CommandOutput(
        exitCode: -1,
        stdout: stdoutBuffer.toString(),
        stderr: '${stderrBuffer.toString()}\nCommand timed out.',
      );
    }
  }

  static CommandOutput _missingOrError(ProcessException error) {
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
