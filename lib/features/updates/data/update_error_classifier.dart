import 'package:storage_keeper/features/updates/data/update_command_runner.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// Classified error outcome with a clear user-facing explanation.
class ClassifiedUpdateError {
  /// Creates a [ClassifiedUpdateError].
  const ClassifiedUpdateError({
    required this.kind,
    required this.message,
  });

  /// Classified failure category.
  final UpdateFailureKind kind;

  /// Clear, actionable message for the user.
  final String message;
}

/// Pure-Dart classifier for package-manager installation and cleanup errors.
abstract final class UpdateErrorClassifier {
  /// Classifies a failed [CommandOutput] and optional streamed [logs].
  static ClassifiedUpdateError classify(
    CommandOutput output, {
    List<String> logs = const <String>[],
    bool usedPkexec = false,
  }) {
    final combined = <String>[
      output.stderr,
      output.stdout,
      ...logs,
    ].join('\n').toLowerCase();

    if (usedPkexec &&
        (output.exitCode == 126 ||
            combined.contains('dismissed') ||
            combined.contains('authentication failed') ||
            combined.contains('not authorized') ||
            combined.contains('request dismissed'))) {
      return const ClassifiedUpdateError(
        kind: UpdateFailureKind.authenticationCancelled,
        message:
            'Administrator authentication was cancelled. No system changes were made.',
      );
    }

    if (_isLockedPackageSystem(combined)) {
      return const ClassifiedUpdateError(
        kind: UpdateFailureKind.lockedPackageSystem,
        message:
            'The package system is currently locked by another installer or background update. Wait a moment for it to finish, then click Retry.',
      );
    }

    if (_isInterruptedDownload(combined)) {
      return const ClassifiedUpdateError(
        kind: UpdateFailureKind.interruptedDownload,
        message:
            'A package download was interrupted or could not reach the repository. Check your internet connection and click Retry.',
      );
    }

    final detail = _firstMeaningfulLine(output.stderr) ??
        _firstMeaningfulLine(output.stdout) ??
        (logs.isNotEmpty ? logs.last.trim() : null);

    return ClassifiedUpdateError(
      kind: UpdateFailureKind.commandFailed,
      message: detail != null && detail.isNotEmpty
          ? 'Operation failed (exit ${output.exitCode}): $detail'
          : 'Operation failed with exit code ${output.exitCode}.',
    );
  }

  static bool _isLockedPackageSystem(String lower) {
    return lower.contains('could not get lock') ||
        lower.contains('unable to lock directory') ||
        lower.contains('unable to acquire the dpkg frontend lock') ||
        lower.contains('dpkg frontend lock') ||
        lower.contains('is held by process') ||
        lower.contains('resource temporarily unavailable') ||
        lower.contains('has changes in progress') ||
        lower.contains('snap-change-in-progress');
  }

  static bool _isInterruptedDownload(String lower) {
    return lower.contains('unable to fetch some archives') ||
        lower.contains('failed to fetch') ||
        lower.contains('hash sum mismatch') ||
        lower.contains('connection timed out') ||
        lower.contains('temporary failure resolving') ||
        lower.contains('could not resolve') ||
        lower.contains('network is unreachable') ||
        lower.contains('unexpected eof') ||
        lower.contains('download interrupted') ||
        lower.contains('partial file');
  }

  static String? _firstMeaningfulLine(String text) {
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isNotEmpty) {
        return line;
      }
    }
    return null;
  }
}
