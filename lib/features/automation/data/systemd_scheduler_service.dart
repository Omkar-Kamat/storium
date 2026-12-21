import 'dart:io';

import '../domain/automation_models.dart';
import '../domain/automation_scheduler_service.dart';

/// Result of running a `systemctl` command.
class SystemdCommandResult {
  /// Creates a [SystemdCommandResult].
  const SystemdCommandResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  /// Exit code of the command.
  final int exitCode;

  /// Standard output text.
  final String stdout;

  /// Standard error text.
  final String stderr;
}

/// Abstraction for executing `systemctl --user` commands (testable with fakes).
typedef SystemdCommandRunner = Future<SystemdCommandResult> Function(
  String executable,
  List<String> arguments,
);

/// Pure-Dart [AutomationSchedulerService] using Linux `systemd` user timers
/// under `~/.config/systemd/user/`.
class SystemdSchedulerService implements AutomationSchedulerService {
  /// Creates a [SystemdSchedulerService].
  SystemdSchedulerService({
    String? systemdUserDirectory,
    String? executablePath,
    SystemdCommandRunner? commandRunner,
  })  : _explicitUserDir = systemdUserDirectory,
        _explicitExecutablePath = executablePath,
        _commandRunner = commandRunner ?? _defaultCommandRunner;

  final String? _explicitUserDir;
  final String? _explicitExecutablePath;
  final SystemdCommandRunner _commandRunner;

  static Future<SystemdCommandResult> _defaultCommandRunner(
    String executable,
    List<String> arguments,
  ) async {
    final result = await Process.run(executable, arguments);
    return SystemdCommandResult(
      exitCode: result.exitCode,
      stdout: result.stdout.toString(),
      stderr: result.stderr.toString(),
    );
  }

  /// Resolves `$XDG_CONFIG_HOME/systemd/user` or `~/.config/systemd/user`.
  String get systemdUserDirectoryPath {
    final explicit = _explicitUserDir;
    if (explicit != null && explicit.trim().isNotEmpty) {
      return explicit.trim();
    }
    final xdgConfig = Platform.environment['XDG_CONFIG_HOME'];
    if (xdgConfig != null && xdgConfig.trim().isNotEmpty) {
      return '${xdgConfig.trim()}/systemd/user';
    }
    final home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/.config/systemd/user';
  }

  String get _executablePath {
    final explicit = _explicitExecutablePath;
    if (explicit != null && explicit.trim().isNotEmpty) {
      return explicit.trim();
    }
    return Platform.resolvedExecutable;
  }

  /// Base unit name (without `.service` or `.timer`) for [task].
  static String unitBaseName(AutomationTaskKind task) =>
      'storage-keeper-${task.unitName}';

  @override
  Future<bool> isAvailable() async {
    try {
      final result = await _commandRunner('systemctl', const <String>[
        '--user',
        '--version',
      ]);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isJobRegistered(AutomationTaskKind task) async {
    final timerFile = File(
      '$systemdUserDirectoryPath/${unitBaseName(task)}.timer',
    );
    if (!timerFile.existsSync()) {
      return false;
    }
    try {
      final result = await _commandRunner('systemctl', <String>[
        '--user',
        'is-enabled',
        '${unitBaseName(task)}.timer',
      ]);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> syncJobs(List<AutomationJobConfig> jobs) async {
    final userDir = Directory(systemdUserDirectoryPath);
    if (!userDir.existsSync()) {
      userDir.createSync(recursive: true);
    }

    final systemctlAvailable = await isAvailable();

    for (final job in jobs) {
      final base = unitBaseName(job.task);
      final serviceFile = File('$systemdUserDirectoryPath/$base.service');
      final timerFile = File('$systemdUserDirectoryPath/$base.timer');

      if (job.isEnabled) {
        serviceFile.writeAsStringSync(_buildServiceUnit(job));
        timerFile.writeAsStringSync(_buildTimerUnit(job));
      } else {
        if (systemctlAvailable) {
          await _commandRunner('systemctl', <String>[
            '--user',
            'disable',
            '--now',
            '$base.timer',
          ]);
        }
        if (serviceFile.existsSync()) {
          serviceFile.deleteSync();
        }
        if (timerFile.existsSync()) {
          timerFile.deleteSync();
        }
      }
    }

    if (!systemctlAvailable) {
      return;
    }

    await _commandRunner('systemctl', const <String>[
      '--user',
      'daemon-reload',
    ]);

    for (final job in jobs) {
      if (!job.isEnabled) {
        continue;
      }
      final base = unitBaseName(job.task);
      await _commandRunner('systemctl', <String>[
        '--user',
        'enable',
        '--now',
        '$base.timer',
      ]);
    }
  }

  String _buildServiceUnit(AutomationJobConfig job) {
    final escapedExe = _executablePath.replaceAll('"', '\\"');
    final isIdle = job.schedule == AutomationSchedule.whenIdle;
    final buffer = StringBuffer()
      ..writeln('[Unit]')
      ..writeln('Description=Storage Keeper: ${job.task.title}')
      ..writeln()
      ..writeln('[Service]')
      ..writeln('Type=oneshot')
      ..writeln('ExecStart="$escapedExe" --headless --task=${job.task.cliName}');
    if (isIdle) {
      buffer
        ..writeln('Nice=19')
        ..writeln('IOSchedulingClass=idle');
    }
    return buffer.toString();
  }

  String _buildTimerUnit(AutomationJobConfig job) {
    final buffer = StringBuffer()
      ..writeln('[Unit]')
      ..writeln('Description=Storage Keeper Timer: ${job.task.title}')
      ..writeln()
      ..writeln('[Timer]');

    switch (job.schedule) {
      case AutomationSchedule.daily:
        buffer
          ..writeln('OnCalendar=daily')
          ..writeln('Persistent=true')
          ..writeln('RandomizedDelaySec=15m');
      case AutomationSchedule.weekly:
        buffer
          ..writeln('OnCalendar=weekly')
          ..writeln('Persistent=true')
          ..writeln('RandomizedDelaySec=30m');
      case AutomationSchedule.monthly:
        buffer
          ..writeln('OnCalendar=monthly')
          ..writeln('Persistent=true')
          ..writeln('RandomizedDelaySec=1h');
      case AutomationSchedule.whenIdle:
        buffer
          ..writeln('OnBootSec=10min')
          ..writeln('OnUnitInactiveSec=1d')
          ..writeln('AccuracySec=1h')
          ..writeln('Persistent=true');
    }

    buffer
      ..writeln()
      ..writeln('[Install]')
      ..writeln('WantedBy=timers.target');

    return buffer.toString();
  }
}
