import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/updates/data/local_update_service.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

void main() {
  group('LocalUpdateService', () {
    test('aggregates APT, Snap, and Flatpak updates and caches snapshot',
        () async {
      final settings = _InMemorySettingsService();
      final runner = _FakeCommandRunner({
        'apt list --upgradable': const CommandOutput(
          exitCode: 0,
          stdout: 'Listing...\n'
              'curl/resolute-security 8.18.0-2 amd64 [upgradable from: 8.18.0-1]\n',
          stderr: '',
        ),
        'apt-cache show curl': const CommandOutput(
          exitCode: 0,
          stdout: 'Package: curl\nVersion: 8.18.0-2\nSize: 272434\n',
          stderr: '',
        ),
        'snap refresh --list': const CommandOutput(
          exitCode: 0,
          stdout: 'Name   Version  Rev  Size   Publisher  Notes\n'
              'core24 20261106 2322 70.1MB canonical* base\n',
          stderr: '',
        ),
        'snap list': const CommandOutput(
          exitCode: 0,
          stdout: 'Name   Version  Rev  Tracking      Publisher  Notes\n'
              'core24 20261001 2300 latest/stable canonical* base\n',
          stderr: '',
        ),
        'flatpak remote-ls --updates --columns=application,name,version,branch,download-size,installed-size':
            const CommandOutput(
          exitCode: 0,
          stdout: 'md.obsidian.Obsidian\tObsidian\t1.8.0\tstable\t238.2\u00A0MB\t673.8\u00A0MB\n',
          stderr: '',
        ),
        'flatpak list --columns=application,version,branch':
            const CommandOutput(
          exitCode: 0,
          stdout: 'md.obsidian.Obsidian\t1.7.7\tstable\n',
          stderr: '',
        ),
      });

      final now = DateTime.utc(2026, 12, 21, 18);
      final service = LocalUpdateService(
        settingsService: settings,
        commandRunner: runner,
        rebootStatusReader: const _FakeRebootStatusReader(
          RebootStatus(rebootRequired: true, packages: {'linux-base'}),
        ),
        clock: () => now,
      );

      final snapshot = await service.checkForUpdates();

      expect(snapshot.checkedAt, now);
      expect(snapshot.systemRebootRequired, isTrue);
      expect(snapshot.updates, hasLength(3));
      // Security update sorted first, then restart-required, then alphabetical.
      expect(snapshot.updates[0].packageName, 'curl');
      expect(snapshot.updates[0].sizeBytes, 272434);
      expect(snapshot.updates[1].packageName, 'core24');
      expect(snapshot.updates[1].requiresRestart, isTrue);
      expect(snapshot.updates[2].name, 'Obsidian');
      expect(snapshot.updates[2].currentVersion, '1.7.7');

      final cached = await service.loadCachedSnapshot();
      expect(cached, isNotNull);
      expect(cached!.updates, hasLength(3));
      expect(await service.getLastCheckedAt(), now);
    });

    test('handles missing and failing package managers gracefully', () async {
      final settings = _InMemorySettingsService();
      final runner = _FakeCommandRunner({
        'apt list --upgradable': const CommandOutput(
          exitCode: 0,
          stdout: 'Listing...\n',
          stderr: '',
        ),
        'snap refresh --list': const CommandOutput(
          exitCode: -1,
          stdout: '',
          stderr: 'No such file or directory',
          executableMissing: true,
        ),
        'flatpak remote-ls --updates --columns=application,name,version,branch,download-size,installed-size':
            const CommandOutput(
          exitCode: 1,
          stdout: '',
          stderr: 'error: Unable to load summary from remote flathub',
        ),
      });

      final service = LocalUpdateService(
        settingsService: settings,
        commandRunner: runner,
        rebootStatusReader:
            const _FakeRebootStatusReader(RebootStatus(rebootRequired: false)),
      );

      final snapshot = await service.checkForUpdates();

      expect(snapshot.updates, isEmpty);
      expect(snapshot.sourceStatuses, hasLength(3));

      final aptStatus = snapshot.sourceStatuses
          .firstWhere((s) => s.source == UpdateSource.system);
      expect(aptStatus.status, PackageManagerStatus.available);

      final snapStatus = snapshot.sourceStatuses
          .firstWhere((s) => s.source == UpdateSource.snap);
      expect(snapStatus.status, PackageManagerStatus.missing);

      final flatpakStatus = snapshot.sourceStatuses
          .firstWhere((s) => s.source == UpdateSource.flatpak);
      expect(flatpakStatus.status, PackageManagerStatus.error);
      expect(flatpakStatus.message, contains('Flatpak check failed'));
    });
  });
}

class _FakeCommandRunner implements UpdateCommandRunner {
  _FakeCommandRunner(this._responses);

  final Map<String, CommandOutput> _responses;

  @override
  Future<CommandOutput> run(String executable, List<String> arguments) async {
    final key = '$executable ${arguments.join(' ')}';
    return _responses[key] ??
        const CommandOutput(
          exitCode: -1,
          stdout: '',
          stderr: 'Unexpected command',
          executableMissing: true,
        );
  }
}

class _FakeRebootStatusReader implements RebootStatusReader {
  const _FakeRebootStatusReader(this._status);

  final RebootStatus _status;

  @override
  Future<RebootStatus> readRebootStatus() async => _status;
}

class _InMemorySettingsService implements SettingsService {
  final Map<String, Object?> _store = <String, Object?>{};

  @override
  Future<bool> containsKey(String key) async => _store.containsKey(key);

  @override
  Future<bool?> getBool(String key) async => _store[key] as bool?;

  @override
  Future<DateTime?> getDateTime(String key) async => _store[key] as DateTime?;

  @override
  Future<double?> getDouble(String key) async => _store[key] as double?;

  @override
  Future<int?> getInt(String key) async => _store[key] as int?;

  @override
  Future<String?> getString(String key) async => _store[key] as String?;

  @override
  Future<void> remove(String key) async => _store.remove(key);

  @override
  Future<void> setBool(String key, {required bool value}) async {
    _store[key] = value;
  }

  @override
  Future<void> setDateTime(String key, DateTime value) async {
    _store[key] = value.toUtc();
  }

  @override
  Future<void> setDouble(String key, double value) async {
    _store[key] = value;
  }

  @override
  Future<void> setInt(String key, int value) async {
    _store[key] = value;
  }

  @override
  Future<void> setString(String key, String value) async {
    _store[key] = value;
  }
}
