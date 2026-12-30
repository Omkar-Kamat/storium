import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/auth/auth.dart';
import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/applications/data/local_application_service.dart';
import 'package:storage_keeper/features/applications/domain/application_models.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';

void main() {
  group('LocalApplicationService', () {
    test(
      'inventories APT, Snap, Flatpak, and indexed AppImages and flags multi-format apps (APP-01..APP-03)',
      () async {
        final settings = _InMemorySettingsService();
        final adminSession = _FakeAdminSessionService();
        final indexRepo = _FakeUnifiedIndexRepository([
          _makeIndexEntry(
            id: 1,
            name: 'Obsidian-1.7.7.AppImage',
            path: '/home/user/Apps/Obsidian-1.7.7.AppImage',
            sizeBytes: 120 * 1024 * 1024,
          ),
        ]);
        final runner = _FakeCommandRunner({
          'apt-mark showmanual': const CommandOutput(
            exitCode: 0,
            stdout: 'firefox\nvlc\n',
            stderr: '',
          ),
          r'dpkg-query -W -f=${Package}\t${Version}\t${Installed-Size}\t${Status}\t${Section}\t${binary:Summary}\n':
              const CommandOutput(
            exitCode: 0,
            stdout:
                'firefox\t134.0-1\t250000\tinstall ok installed\tweb\tMozilla Firefox web browser\n'
                'libssl3t64\t3.0.13\t6000\tinstall ok installed\tlibs\tSecure Sockets Layer\n',
            stderr: '',
          ),
          'snap list': const CommandOutput(
            exitCode: 0,
            stdout: 'Name     Version   Rev   Tracking       Publisher  Notes\n'
                'firefox  134.0-1   5437  latest/stable  mozilla*   -\n'
                'core24   20261106  2322  latest/stable  canonical* base\n',
            stderr: '',
          ),
          'flatpak list --app --columns=application,name,version,origin,installation,size':
              const CommandOutput(
            exitCode: 0,
            stdout:
                'md.obsidian.Obsidian\tObsidian\t1.7.7\tflathub\tsystem\t650.0\u00A0MB\n'
                'org.videolan.VLC\tVLC\t3.0.21\tflathub\tuser\t180.0\u00A0MB\n',
            stderr: '',
          ),
        });

        final service = LocalApplicationService(
          settingsService: settings,
          adminSessionService: adminSession,
          unifiedIndexRepository: indexRepo,
          commandRunner: runner,
          snapFileSizeReader: () => {'firefox': 260 * 1024 * 1024},
        );

        final snapshot = await service.loadInventory();
        expect(snapshot.apps, hasLength(7));

        final aptFirefox = snapshot.apps.firstWhere((a) => a.id == 'apt:firefox');
        expect(aptFirefox.version, '134.0-1');
        expect(aptFirefox.attributableBytes, 250000 * 1024);
        expect(aptFirefox.hasMultipleFormats, isTrue);
        expect(aptFirefox.duplicateFormats, [AppPackageSource.snap]);

        final snapFirefox =
            snapshot.apps.firstWhere((a) => a.id == 'snap:firefox');
        expect(snapFirefox.attributableBytes, 260 * 1024 * 1024);
        expect(snapFirefox.hasMultipleFormats, isTrue);
        expect(snapFirefox.duplicateFormats, [AppPackageSource.apt]);

        final flatpakObsidian = snapshot.apps
            .firstWhere((a) => a.id == 'flatpak:system:md.obsidian.Obsidian');
        expect(flatpakObsidian.hasMultipleFormats, isTrue);
        expect(flatpakObsidian.duplicateFormats, [AppPackageSource.appimage]);

        final appImageObsidian = snapshot.apps.firstWhere(
          (a) => a.id == 'appimage:/home/user/Apps/Obsidian-1.7.7.AppImage',
        );
        expect(appImageObsidian.name, 'Obsidian');
        expect(appImageObsidian.version, '1.7.7');
        expect(appImageObsidian.requiresAdminForRemoval, isFalse);

        final userVlc = snapshot.apps
            .firstWhere((a) => a.id == 'flatpak:user:org.videolan.VLC');
        expect(userVlc.isFlatpakUserInstall, isTrue);
        expect(userVlc.requiresAdminForRemoval, isFalse);

        expect(snapshot.multiFormatGroups, hasLength(2));
      },
    );

    test(
      'previewRemoval parses APT reverse dependencies and never promises package rollback (APP-05)',
      () async {
        final service = LocalApplicationService(
          settingsService: _InMemorySettingsService(),
          adminSessionService: _FakeAdminSessionService(),
          commandRunner: _FakeCommandRunner({
            'apt-get remove --simulate -- vlc': const CommandOutput(
              exitCode: 0,
              stdout: 'Reading package lists...\n'
                  'Remv vlc [3.0.21-1]\n'
                  'Remv vlc-plugin-base [3.0.21-1]\n'
                  'After this operation, 145 MB disk space will be freed.\n',
              stderr: '',
            ),
          }),
        );

        const aptApp = InstalledApplication(
          id: 'apt:vlc',
          name: 'vlc',
          packageName: 'vlc',
          version: '3.0.21-1',
          source: AppPackageSource.apt,
          sourceDetail: 'APT',
          normalizedKey: 'vlc',
        );

        final preview = await service.previewRemoval(aptApp);
        expect(preview.affectedPackages, ['vlc', 'vlc-plugin-base']);
        expect(preview.estimatedFreedBytes, 145000000);
        expect(
          preview.rollbackNotice.toLowerCase(),
          contains('cannot be automatically rolled back'),
        );
      },
    );

    test(
      'checkPrerequisites detects read-only mode, low space, and package locks (APP-07)',
      () async {
        final settings = _InMemorySettingsService();
        final safety = _FakeSafetyPolicy(readOnly: true);
        final runner = _FakeCommandRunner({
          'df -Pk /': const CommandOutput(
            exitCode: 0,
            stdout: 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
                '/dev/nvme0n1p2 1000000 980000 20000 98% /\n',
            stderr: '',
          ),
          'fuser /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/lib/apt/lists/lock /var/cache/apt/archives/lock':
              const CommandOutput(exitCode: 0, stdout: '1234', stderr: ''),
        });

        final service = LocalApplicationService(
          settingsService: settings,
          adminSessionService: _FakeAdminSessionService(),
          safetyPolicy: safety,
          commandRunner: runner,
        );

        const aptApp = InstalledApplication(
          id: 'apt:vlc',
          name: 'vlc',
          packageName: 'vlc',
          version: '3.0.21',
          source: AppPackageSource.apt,
          sourceDetail: 'APT',
          normalizedKey: 'vlc',
        );

        final prereq = await service.checkPrerequisites([aptApp]);
        expect(prereq.canProceed, isFalse);
        expect(prereq.isReadOnlyMode, isTrue);
        expect(prereq.hasSufficientSpace, isFalse);
        expect(prereq.isPackageSystemLocked, isTrue);
        expect(prereq.blockingReasons, hasLength(3));
      },
    );

    test(
      'removeApplications batches privileged removals into one MaintenancePlan, keeps user Flatpak/AppImage password-free, and detects reboot (APP-04, APP-08..APP-10)',
      () async {
        final adminSession = _FakeAdminSessionService();
        final trash = _FakeSafeTrashService();
        final runner = _FakeCommandRunner({
          'flatpak uninstall --user -y --noninteractive -- org.videolan.VLC':
              const CommandOutput(exitCode: 0, stdout: '', stderr: ''),
        });

        final service = LocalApplicationService(
          settingsService: _InMemorySettingsService(),
          adminSessionService: adminSession,
          safeTrashService: trash,
          commandRunner: runner,
          rebootStatusReader: const _FakeRebootStatusReader(
            RebootStatus(rebootRequired: true, packages: {'linux-image'}),
          ),
        );

        const apps = <InstalledApplication>[
          InstalledApplication(
            id: 'apt:vlc',
            name: 'vlc',
            packageName: 'vlc',
            version: '3.0.21',
            source: AppPackageSource.apt,
            sourceDetail: 'APT',
            normalizedKey: 'vlc',
          ),
          InstalledApplication(
            id: 'snap:firefox',
            name: 'firefox',
            packageName: 'firefox',
            version: '134.0',
            source: AppPackageSource.snap,
            sourceDetail: 'Snap',
            normalizedKey: 'firefox',
          ),
          InstalledApplication(
            id: 'flatpak:user:org.videolan.VLC',
            name: 'VLC',
            packageName: 'org.videolan.VLC',
            version: '3.0.21',
            source: AppPackageSource.flatpak,
            sourceDetail: 'Flatpak (user)',
            normalizedKey: 'vlc',
            isFlatpakUserInstall: true,
          ),
          InstalledApplication(
            id: 'appimage:/home/user/Apps/Obsidian-1.7.7.AppImage',
            name: 'Obsidian',
            packageName: 'Obsidian-1.7.7.AppImage',
            version: '1.7.7',
            source: AppPackageSource.appimage,
            sourceDetail: 'AppImage',
            normalizedKey: 'obsidian',
            installPath: '/home/user/Apps/Obsidian-1.7.7.AppImage',
          ),
        ];

        final result = await service.removeApplications(apps);

        expect(result.cancelled, isFalse);
        expect(result.succeededCount, 4);
        expect(result.failedCount, 0);
        expect(result.rebootRequired, isTrue);

        // Privileged ops grouped into one plan with apt.remove + snap.remove.
        expect(adminSession.capturedPlans, hasLength(2));
        expect(
          adminSession.capturedPlans.first.planDigest,
          adminSession.capturedPlans.last.planDigest,
        );
        expect(
          adminSession.capturedPlans.first.operationIds,
          {PrivilegedOperationId.aptRemove, PrivilegedOperationId.snapRemove},
        );
        expect(
          trash.movedPaths,
          ['/home/user/Apps/Obsidian-1.7.7.AppImage'],
        );
      },
    );

    test(
      'removeApplications handles auth cancellation and provides recovery guidance on lock errors (APP-09)',
      () async {
        final adminSession = _FakeAdminSessionService(
          resultsByOp: {
            PrivilegedOperationId.aptRemove: const PrivilegedExecutionResult(
              exitCode: 126,
              failureKind: AdminAuthFailureKind.cancelled,
              errorMessage: 'Authentication cancelled.',
            ),
          },
        );
        final service = LocalApplicationService(
          settingsService: _InMemorySettingsService(),
          adminSessionService: adminSession,
        );

        const apps = <InstalledApplication>[
          InstalledApplication(
            id: 'apt:vlc',
            name: 'vlc',
            packageName: 'vlc',
            version: '3.0.21',
            source: AppPackageSource.apt,
            sourceDetail: 'APT',
            normalizedKey: 'vlc',
          ),
          InstalledApplication(
            id: 'snap:firefox',
            name: 'firefox',
            packageName: 'firefox',
            version: '134.0',
            source: AppPackageSource.snap,
            sourceDetail: 'Snap',
            normalizedKey: 'firefox',
          ),
        ];

        final result = await service.removeApplications(apps);
        expect(result.cancelled, isTrue);
        expect(result.failedCount, 2);
        expect(result.outcomes.first.recoveryGuidance, contains('cancelled'));
      },
    );
  });
}

IndexEntry _makeIndexEntry({
  required int id,
  required String name,
  required String path,
  required int sizeBytes,
}) {
  return IndexEntry(
    id: id,
    volumeId: 1,
    path: path,
    name: name,
    entryKind: IndexEntryKind.file,
    logicalSizeBytes: sizeBytes,
    allocatedSizeBytes: sizeBytes,
    modifiedAt: 0,
    scanGeneration: 1,
    indexedAt: 0,
  );
}

class _InMemorySettingsService implements SettingsService {
  final Map<String, String> _values = <String, String>{};
  @override
  Future<bool?> getBool(String key) async => null;
  @override
  Future<DateTime?> getDateTime(String key) async => null;
  @override
  Future<double?> getDouble(String key) async => null;
  @override
  Future<int?> getInt(String key) async => null;
  @override
  Future<String?> getString(String key) async => _values[key];
  @override
  Future<bool> containsKey(String key) async => _values.containsKey(key);
  @override
  Future<void> remove(String key) async => _values.remove(key);
  @override
  Future<void> setBool(String key, {required bool value}) async {}
  @override
  Future<void> setDateTime(String key, DateTime value) async {}
  @override
  Future<void> setDouble(String key, double value) async {}
  @override
  Future<void> setInt(String key, int value) async {}
  @override
  Future<void> setString(String key, String value) async {
    _values[key] = value;
  }
}

class _FakeCommandRunner implements UpdateCommandRunner {
  _FakeCommandRunner(this.responses);

  final Map<String, CommandOutput> responses;

  @override
  Future<CommandOutput> run(String executable, List<String> arguments) async {
    final key = '$executable ${arguments.join(' ')}';
    return responses[key] ??
        const CommandOutput(exitCode: 0, stdout: '', stderr: '');
  }

  @override
  Future<CommandOutput> runStreaming(
    String executable,
    List<String> arguments, {
    void Function(String line)? onLine,
    Duration timeout = const Duration(minutes: 20),
  }) {
    return run(executable, arguments);
  }
}

class _FakeRebootStatusReader implements RebootStatusReader {
  const _FakeRebootStatusReader(this.status);
  final RebootStatus status;
  @override
  Future<RebootStatus> readRebootStatus() async => status;
}

class _FakeSafetyPolicy implements SafetyPolicy {
  _FakeSafetyPolicy({this.readOnly = false});
  final bool readOnly;
  @override
  Future<bool> isReadOnlyMode() async => readOnly;
  @override
  Future<void> setReadOnlyMode(bool enabled) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAdminSessionService implements AdminSessionService {
  _FakeAdminSessionService({this.resultsByOp = const {}});

  final Map<PrivilegedOperationId, PrivilegedExecutionResult> resultsByOp;
  final List<MaintenancePlan> capturedPlans = <MaintenancePlan>[];
  final StreamController<AdminSessionStatus> _controller =
      StreamController<AdminSessionStatus>.broadcast();

  @override
  AdminSessionStatus get currentStatus => const AdminSessionStatus(
        state: AdminSessionState.locked,
      );

  @override
  Stream<AdminSessionStatus> get statusStream => _controller.stream;

  @override
  Future<AdminSessionPreferences> loadPreferences() async =>
      const AdminSessionPreferences();

  @override
  Future<void> savePreferences(AdminSessionPreferences preferences) async {}

  @override
  Future<AdminSessionStatus> unlockForPlan(
    MaintenancePlan plan, {
    bool isBackgroundAutomation = false,
  }) async =>
      currentStatus;

  @override
  Future<PrivilegedExecutionResult> executePlanStep({
    required MaintenancePlan plan,
    required PrivilegedOperationRequest request,
    void Function(String line)? onLogLine,
    bool unlockIfNeeded = true,
    bool isBackgroundAutomation = false,
  }) async {
    capturedPlans.add(plan);
    return resultsByOp[request.operationId] ??
        const PrivilegedExecutionResult(exitCode: 0);
  }

  @override
  Future<void> lockNow() async {}

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

class _FakeUnifiedIndexRepository implements UnifiedIndexRepository {
  _FakeUnifiedIndexRepository(this.entries);
  final List<IndexEntry> entries;

  @override
  Future<IndexPage<IndexEntry>> queryEntriesKeyset(
    IndexEntryQuery query, {
    IndexKeysetCursor? after,
    int limit = 100,
  }) async {
    return IndexPage<IndexEntry>(items: entries, hasMore: false);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSafeTrashService implements SafeTrashService {
  final List<String> movedPaths = <String>[];

  @override
  Future<TrashIndexEntry> moveToHolding(
    String filePath, {
    int? retentionDays,
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
  }) async {
    movedPaths.add(filePath);
    return TrashIndexEntry(
      id: 1,
      originalPath: filePath,
      holdingPath: '/tmp/holding/${filePath.split('/').last}',
      sizeBytes: 1024,
      deletedAt: DateTime.now().toUtc(),
      expiresAt: DateTime.now().toUtc().add(const Duration(days: 30)),
      actionLogId: 1,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
