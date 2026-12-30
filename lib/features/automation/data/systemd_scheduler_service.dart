import 'dart:io';

import '../../auto_care/domain/auto_care_models.dart';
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
/// under `~/.config/systemd/user/` for both unified Auto Care and legacy
/// automation tasks (`AUT-01`, `CON-04`).
class SystemdSchedulerService implements AutomationSchedulerService {
  /// Creates a [SystemdSchedulerService].
  SystemdSchedulerService({
    String? systemdUserDirectory,
    String? executablePath,
    SystemdCommandRunner? commandRunner,
  })  : _explicitUserDir = systemdUserDirectory,
        _explicitExecutablePath = executablePath,
        _commandRunner = commandRunner ?? _defaultCommandRunner;

  /// Base unit name for the single unified Auto Care timer/service.
  static const String autoCareUnitBaseName = 'storium-auto-care';

  /// Legacy base unit name for Storage Keeper Auto Care.
  static const String legacyAutoCareUnitBaseName = 'storage-keeper-auto-care';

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
      'storium-${task.unitName}';

  /// Legacy base unit name (without `.service` or `.timer`) for [task].
  static String legacyUnitBaseName(AutomationTaskKind task) =>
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
  Future<bool> isAutoCareRegistered() async {
    final timerFile = File(
      '$systemdUserDirectoryPath/$autoCareUnitBaseName.timer',
    );
    if (!timerFile.existsSync()) {
      return false;
    }
    try {
      final result = await _commandRunner('systemctl', const <String>[
        '--user',
        'is-enabled',
        '$autoCareUnitBaseName.timer',
      ]);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> syncAutoCare({
    required bool enabled,
    AutoCarePreferences? preferences,
  }) async {
    final userDir = Directory(systemdUserDirectoryPath);
    if (!userDir.existsSync()) {
      userDir.createSync(recursive: true);
    }

    final systemctlAvailable = await isAvailable();
    await _removeLegacyUnits(systemctlAvailable);

    // Ensure no duplicate legacy per-task or Storage Keeper timers remain active
    // alongside the unified Storium Auto Care timer (`CON-04`, `CON-09`).
    await _removeLegacyUnits(systemctlAvailable);
    for (final task in AutomationTaskKind.values) {
      await _removeUnit(unitBaseName(task), systemctlAvailable);
    }

    final serviceFile = File(
      '$systemdUserDirectoryPath/$autoCareUnitBaseName.service',
    );
    final timerFile = File(
      '$systemdUserDirectoryPath/$autoCareUnitBaseName.timer',
    );

    if (enabled) {
      final escapedExe = _executablePath.replaceAll('"', '\\"');
      serviceFile.writeAsStringSync(
        '[Unit]\n'
        'Description=Storium Auto Care\n\n'
        '[Service]\n'
        'Type=oneshot\n'
        'Nice=19\n'
        'IOSchedulingClass=idle\n'
        'ExecStart="$escapedExe" --headless --task=auto-care\n',
      );
      timerFile.writeAsStringSync(_buildAutoCareTimerUnit(preferences));
    } else {
      await _removeUnit(autoCareUnitBaseName, systemctlAvailable);
    }

    if (!systemctlAvailable) {
      return;
    }

    await _commandRunner('systemctl', const <String>[
      '--user',
      'daemon-reload',
    ]);

    if (enabled) {
      await _commandRunner('systemctl', const <String>[
        '--user',
        'enable',
        '--now',
        '$autoCareUnitBaseName.timer',
      ]);
    }
  }

  @override
  Future<void> syncJobs(List<AutomationJobConfig> jobs) async {
    final userDir = Directory(systemdUserDirectoryPath);
    if (!userDir.existsSync()) {
      userDir.createSync(recursive: true);
    }

    final systemctlAvailable = await isAvailable();
    await _removeLegacyUnits(systemctlAvailable);

    for (final job in jobs) {
      final base = unitBaseName(job.task);
      final serviceFile = File('$systemdUserDirectoryPath/$base.service');
      final timerFile = File('$systemdUserDirectoryPath/$base.timer');

      // Never schedule automatic Recovery purge (`AUT-10` / safety).
      final shouldEnable =
          job.isEnabled && job.task != AutomationTaskKind.purgeExpiredTrash;

      if (shouldEnable) {
        serviceFile.writeAsStringSync(_buildServiceUnit(job));
        timerFile.writeAsStringSync(_buildTimerUnit(job));
      } else {
        await _removeUnit(base, systemctlAvailable);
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
      if (!job.isEnabled ||
          job.task == AutomationTaskKind.purgeExpiredTrash) {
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

  /// Disables and removes any legacy `storage-keeper-*.{service,timer}` units.
  Future<int> cleanupLegacyUnits() async {
    final userDir = Directory(systemdUserDirectoryPath);
    if (!userDir.existsSync()) {
      return 0;
    }
    final systemctlAvailable = await isAvailable();
    final removed = await _removeLegacyUnits(systemctlAvailable);
    if (removed > 0 && systemctlAvailable) {
      await _commandRunner('systemctl', const <String>[
        '--user',
        'daemon-reload',
      ]);
    }
    return removed;
  }

  Future<int> _removeLegacyUnits(bool systemctlAvailable) async {
    final userDir = Directory(systemdUserDirectoryPath);
    if (!userDir.existsSync()) {
      return 0;
    }
    final bases = <String>{
      legacyAutoCareUnitBaseName,
      for (final task in AutomationTaskKind.values) legacyUnitBaseName(task),
    };
    for (final entity in userDir.listSync(followLinks: false)) {
      if (entity is File) {
        final name = entity.uri.pathSegments.last;
        if (name.startsWith('storage-keeper-') &&
            (name.endsWith('.service') || name.endsWith('.timer'))) {
          final base = name.endsWith('.service')
              ? name.substring(0, name.length - '.service'.length)
              : name.substring(0, name.length - '.timer'.length);
          bases.add(base);
        }
      }
    }
    var removedCount = 0;
    for (final base in bases) {
      final serviceFile = File('$systemdUserDirectoryPath/$base.service');
      final timerFile = File('$systemdUserDirectoryPath/$base.timer');
      if (serviceFile.existsSync() || timerFile.existsSync()) {
        await _removeUnit(base, systemctlAvailable);
        removedCount++;
      }
    }
    return removedCount;
  }

  Future<void> _removeUnit(String base, bool systemctlAvailable) async {
    final serviceFile = File('$systemdUserDirectoryPath/$base.service');
    final timerFile = File('$systemdUserDirectoryPath/$base.timer');
    if (systemctlAvailable && timerFile.existsSync()) {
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

  String _buildAutoCareTimerUnit(AutoCarePreferences? preferences) {
    final prefs = preferences ?? const AutoCarePreferences();
    final buffer = StringBuffer()
      ..writeln('[Unit]')
      ..writeln('Description=Storium Auto Care Timer')
      ..writeln()
      ..writeln('[Timer]');

    if (prefs.maintenanceWindowEnabled) {
      final hour = prefs.maintenanceWindowStartHour.clamp(0, 23);
      final hh = hour.toString().padLeft(2, '0');
      buffer
        ..writeln('OnCalendar=*-*-* $hh:00:00')
        ..writeln('RandomizedDelaySec=15m')
        ..writeln('Persistent=true');
    } else {
      buffer
        ..writeln('OnBootSec=15min')
        ..writeln('OnUnitActiveSec=1d')
        ..writeln('RandomizedDelaySec=2h')
        ..writeln('Persistent=true');
    }

    buffer
      ..writeln()
      ..writeln('[Install]')
      ..writeln('WantedBy=timers.target');

    return buffer.toString();
  }

  String _buildServiceUnit(AutomationJobConfig job) {
    final escapedExe = _executablePath.replaceAll('"', '\\"');
    final isIdle = job.schedule == AutomationSchedule.whenIdle;
    final buffer = StringBuffer()
      ..writeln('[Unit]')
      ..writeln('Description=Storium: ${job.task.title}')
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
      ..writeln('Description=Storium Timer: ${job.task.title}')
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
