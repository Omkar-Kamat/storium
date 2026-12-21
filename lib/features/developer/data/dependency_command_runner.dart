import 'dart:async';
import 'dart:io';

/// Result of executing an external ecosystem or Git CLI command.
class DependencyCommandResult {
  /// Creates a [DependencyCommandResult].
  const DependencyCommandResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    this.missingTool = false,
  });

  /// Process exit code (`-1` when the executable was not found).
  final int exitCode;

  /// Standard output string.
  final String stdout;

  /// Standard error string.
  final String stderr;

  /// `true` when the executable could not be found on `PATH`.
  final bool missingTool;
}

/// Injectable runner for executing ecosystem and Git CLI commands.
typedef DependencyProcessRunner = Future<DependencyCommandResult> Function(
  String executable,
  List<String> args, {
  required String workingDirectory,
  Map<String, String>? environment,
});

/// Default [DependencyProcessRunner] backed by `dart:io` [Process.run].
Future<DependencyCommandResult> defaultDependencyProcessRunner(
  String executable,
  List<String> args, {
  required String workingDirectory,
  Map<String, String>? environment,
  Duration timeout = const Duration(minutes: 5),
}) async {
  try {
    final result = await Process.run(
      executable,
      args,
      workingDirectory: workingDirectory,
      environment: <String, String>{
        'GIT_TERMINAL_PROMPT': '0',
        ...?environment,
      },
    ).timeout(timeout);
    return DependencyCommandResult(
      exitCode: result.exitCode,
      stdout: result.stdout is String ? result.stdout as String : '',
      stderr: result.stderr is String ? result.stderr as String : '',
    );
  } on TimeoutException {
    return const DependencyCommandResult(
      exitCode: -1,
      stdout: '',
      stderr: 'Command timed out.',
    );
  } on ProcessException catch (error) {
    return DependencyCommandResult(
      exitCode: -1,
      stdout: '',
      stderr: error.message,
      missingTool: true,
    );
  }
}
