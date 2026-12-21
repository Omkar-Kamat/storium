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
      expect(snapshot.sourceStatuses, hasLength(4));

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

    test('installs selected APT, Snap, and Flatpak updates with live logs and history',
        () async {
      final settings = _InMemorySettingsService();
      final runner = _FakeCommandRunner({
        'pkexec env DEBIAN_FRONTEND=noninteractive apt-get update':
            const CommandOutput(
          exitCode: 0,
          stdout: 'Hit:1 http://archive.ubuntu.com noble InRelease\n',
          stderr: '',
        ),
        'pkexec env DEBIAN_FRONTEND=noninteractive apt-get install -y --only-upgrade -- curl':
            const CommandOutput(
          exitCode: 0,
          stdout: 'Unpacking curl (8.18.0-2)...\nSetting up curl...\n',
          stderr: '',
        ),
        'pkexec snap refresh -- core24': const CommandOutput(
          exitCode: 0,
          stdout: 'core24 20261106 from Canonical refreshed\n',
          stderr: '',
        ),
        'flatpak update -y --noninteractive -- md.obsidian.Obsidian':
            const CommandOutput(
          exitCode: 0,
          stdout: 'Updating md.obsidian.Obsidian...\n',
          stderr: '',
        ),
      });

      final service = LocalUpdateService(
        settingsService: settings,
        commandRunner: runner,
        rebootStatusReader: const _FakeRebootStatusReader(
          RebootStatus(rebootRequired: true, packages: {'core24'}),
        ),
        clock: () => DateTime.utc(2026, 12, 21, 19),
      );

      final progressEvents = <UpdateInstallProgress>[];
      final result = await service.installUpdates(
        const <PendingUpdate>[
          PendingUpdate(
            id: 'system:curl',
            name: 'curl',
            packageName: 'curl',
            source: UpdateSource.system,
            currentVersion: '8.18.0-1',
            newVersion: '8.18.0-2',
          ),
          PendingUpdate(
            id: 'snap:core24',
            name: 'core24',
            packageName: 'core24',
            source: UpdateSource.snap,
            currentVersion: '20261001',
            newVersion: '20261106',
            requiresRestart: true,
          ),
          PendingUpdate(
            id: 'flatpak:md.obsidian.Obsidian:stable',
            name: 'Obsidian',
            packageName: 'md.obsidian.Obsidian',
            source: UpdateSource.flatpak,
            currentVersion: '1.7.7',
            newVersion: '1.8.0',
          ),
        ],
        onProgress: progressEvents.add,
      );

      expect(result.isSuccess, isTrue);
      expect(result.succeededIds, hasLength(3));
      expect(result.failedIds, isEmpty);
      expect(result.rebootRequired, isTrue);
      expect(progressEvents, isNotEmpty);
      expect(
        result.logs.any((l) => l.contains('Setting up curl')),
        isTrue,
      );

      final history = await service.loadHistory();
      expect(history, hasLength(1));
      expect(history.first.outcome, UpdateHistoryOutcome.success);
      expect(history.first.succeededCount, 3);
      expect(history.first.kind, UpdateHistoryKind.install);
    });

    test('handles pkexec authentication cancellation cleanly', () async {
      final settings = _InMemorySettingsService();
      final runner = _FakeCommandRunner({
        'pkexec env DEBIAN_FRONTEND=noninteractive apt-get update':
            const CommandOutput(
          exitCode: 126,
          stdout: '',
          stderr: 'Error executing command as another user: Request dismissed',
        ),
      });

      final service = LocalUpdateService(
        settingsService: settings,
        commandRunner: runner,
        rebootStatusReader: const _FakeRebootStatusReader(
          RebootStatus(rebootRequired: false),
        ),
      );

      final result = await service.installUpdates(const <PendingUpdate>[
        PendingUpdate(
          id: 'system:curl',
          name: 'curl',
          packageName: 'curl',
          source: UpdateSource.system,
          currentVersion: '8.18.0-1',
          newVersion: '8.18.0-2',
        ),
      ]);

      expect(result.outcome, UpdateHistoryOutcome.cancelled);
      expect(result.failureKind, UpdateFailureKind.authenticationCancelled);
      expect(result.errorMessage, contains('authentication was cancelled'));
    });

    test('classifies locked package system and interrupted downloads', () async {
      final settings = _InMemorySettingsService();
      final lockedRunner = _FakeCommandRunner({
        'pkexec env DEBIAN_FRONTEND=noninteractive apt-get update':
            const CommandOutput(
          exitCode: 100,
          stdout: '',
          stderr:
              'E: Could not get lock /var/lib/apt/lists/lock. It is held by process 4321 (unattended-upgr)',
        ),
      });

      final lockedService = LocalUpdateService(
        settingsService: settings,
        commandRunner: lockedRunner,
        rebootStatusReader: const _FakeRebootStatusReader(
          RebootStatus(rebootRequired: false),
        ),
      );

      final lockedResult = await lockedService.installUpdates(
        const <PendingUpdate>[
          PendingUpdate(
            id: 'system:curl',
            name: 'curl',
            packageName: 'curl',
            source: UpdateSource.system,
            currentVersion: '1.0',
            newVersion: '2.0',
          ),
        ],
      );
      expect(lockedResult.outcome, UpdateHistoryOutcome.failed);
      expect(lockedResult.failureKind, UpdateFailureKind.lockedPackageSystem);
      expect(lockedResult.errorMessage, contains('locked'));

      final netRunner = _FakeCommandRunner({
        'pkexec env DEBIAN_FRONTEND=noninteractive apt-get update':
            const CommandOutput(exitCode: 0, stdout: '', stderr: ''),
        'pkexec env DEBIAN_FRONTEND=noninteractive apt-get install -y --only-upgrade -- curl':
            const CommandOutput(
          exitCode: 100,
          stdout: '',
          stderr: 'E: Unable to fetch some archives, maybe run apt-get update?',
        ),
      });
      final netService = LocalUpdateService(
        settingsService: settings,
        commandRunner: netRunner,
        rebootStatusReader: const _FakeRebootStatusReader(
          RebootStatus(rebootRequired: false),
        ),
      );
      final netResult = await netService.installUpdates(const <PendingUpdate>[
        PendingUpdate(
          id: 'system:curl',
          name: 'curl',
          packageName: 'curl',
          source: UpdateSource.system,
          currentVersion: '1.0',
          newVersion: '2.0',
        ),
      ]);
      expect(netResult.failureKind, UpdateFailureKind.interruptedDownload);
      expect(netResult.errorMessage, contains('interrupted'));
    });

    test('scans and executes post-update and Prompt 14 admin cleanup', () async {
      final settings = _InMemorySettingsService();
      final runner = _FakeCommandRunner({
        'apt-get -s autoremove': const CommandOutput(
          exitCode: 0,
          stdout: 'Remv linux-headers-6.8.0-1 [6.8.0-1]\n',
          stderr: '',
        ),
        'snap list --all': const CommandOutput(
          exitCode: 0,
          stdout: 'Name   Version  Rev  Tracking      Publisher   Notes\n'
              'core24 20261001 2300 latest/stable canonical*  disabled\n'
              'core24 20261106 2322 latest/stable canonical*  base\n',
          stderr: '',
        ),
        'flatpak --version': const CommandOutput(
          exitCode: 0,
          stdout: 'Flatpak 1.14.6\n',
          stderr: '',
        ),
        'pkexec env DEBIAN_FRONTEND=noninteractive apt-get autoremove --purge -y':
            const CommandOutput(
          exitCode: 0,
          stdout: 'Removing linux-headers-6.8.0-1...\n',
          stderr: '',
        ),
        'pkexec env DEBIAN_FRONTEND=noninteractive apt-get clean':
            const CommandOutput(exitCode: 0, stdout: '', stderr: ''),
        'pkexec snap remove core24 --revision=2300': const CommandOutput(
          exitCode: 0,
          stdout: 'core24 (revision 2300) removed\n',
          stderr: '',
        ),
      });

      final service = LocalUpdateService(
        settingsService: settings,
        commandRunner: runner,
        rebootStatusReader: const _FakeRebootStatusReader(
          RebootStatus(rebootRequired: false),
        ),
      );

      final options = await service.scanPostUpdateCleanup();
      expect(
        options.map((o) => o.kind),
        containsAll(<PostUpdateCleanupKind>[
          PostUpdateCleanupKind.autoremoveOldPackages,
          PostUpdateCleanupKind.oldSnapRevisions,
          PostUpdateCleanupKind.unusedFlatpakRuntimes,
          PostUpdateCleanupKind.aptPackageCache,
          PostUpdateCleanupKind.oldSystemLogs,
          PostUpdateCleanupKind.systemCrashReports,
        ]),
      );

      final cleanupResult = await service.runPostUpdateCleanup(
        options
            .where((o) =>
                o.kind == PostUpdateCleanupKind.autoremoveOldPackages ||
                o.kind == PostUpdateCleanupKind.aptPackageCache ||
                o.kind == PostUpdateCleanupKind.oldSnapRevisions)
            .toList(),
      );
      expect(cleanupResult.isSuccess, isTrue);
      expect(cleanupResult.completedKinds, hasLength(3));

      final history = await service.loadHistory();
      expect(history, hasLength(1));
      expect(history.first.kind, UpdateHistoryKind.cleanup);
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

  @override
  Future<CommandOutput> runStreaming(
    String executable,
    List<String> arguments, {
    void Function(String line)? onLine,
    Duration timeout = const Duration(minutes: 20),
  }) async {
    final output = await run(executable, arguments);
    for (final line in output.stdout.split('\n')) {
      if (line.isNotEmpty) {
        onLine?.call(line);
      }
    }
    for (final line in output.stderr.split('\n')) {
      if (line.isNotEmpty) {
        onLine?.call(line);
      }
    }
    return output;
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
