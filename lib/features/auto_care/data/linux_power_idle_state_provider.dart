import 'dart:io';

import '../domain/auto_care_models.dart';
import '../domain/auto_care_service.dart';

/// Pure-Dart [PowerIdleStateProvider] reading Linux `/sys/class/power_supply`
/// and session idle hints.
class LinuxPowerIdleStateProvider implements PowerIdleStateProvider {
  /// Creates a [LinuxPowerIdleStateProvider].
  const LinuxPowerIdleStateProvider({
    this.powerSupplyPath = '/sys/class/power_supply',
  });

  /// Sysfs directory containing power supply entries.
  final String powerSupplyPath;

  @override
  Future<AutoCareSystemState> readSystemState() async {
    final onBattery = await _isOnBattery();
    final isIdle = await _isSessionIdle();
    return AutoCareSystemState(
      onBattery: onBattery,
      isIdle: isIdle,
    );
  }

  Future<bool> _isOnBattery() async {
    try {
      final dir = Directory(powerSupplyPath);
      if (!dir.existsSync()) {
        return false;
      }
      var hasBattery = false;
      var anyBatteryDischarging = false;
      var acOnline = false;

      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! Directory) {
          continue;
        }
        final typeFile = File('${entity.path}/type');
        if (!typeFile.existsSync()) {
          continue;
        }
        final type = typeFile.readAsStringSync().trim().toLowerCase();
        if (type == 'battery') {
          hasBattery = true;
          final statusFile = File('${entity.path}/status');
          if (statusFile.existsSync()) {
            final status = statusFile.readAsStringSync().trim().toLowerCase();
            if (status == 'discharging') {
              anyBatteryDischarging = true;
            }
          }
        } else if (type == 'mains') {
          final onlineFile = File('${entity.path}/online');
          if (onlineFile.existsSync() &&
              onlineFile.readAsStringSync().trim() == '1') {
            acOnline = true;
          }
        }
      }

      if (!hasBattery) {
        return false;
      }
      if (acOnline) {
        return false;
      }
      return anyBatteryDischarging;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _isSessionIdle() async {
    try {
      final result = await Process.run('loginctl', const <String>[
        'show-user',
        '--property=IdleHint',
        '--value',
      ]);
      if (result.exitCode == 0) {
        final raw = result.stdout.toString().trim().toLowerCase();
        if (raw == 'yes') {
          return true;
        }
        if (raw == 'no') {
          return false;
        }
      }
    } catch (_) {
      // Fall back to idle-friendly default when loginctl is unavailable.
    }
    return true;
  }
}
