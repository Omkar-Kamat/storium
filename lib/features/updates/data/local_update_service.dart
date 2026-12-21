import 'dart:convert';

import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';
import 'package:storage_keeper/features/updates/data/update_parsers.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

/// Read-only [UpdateService] checking APT, Snap, and Flatpak on Linux.
class LocalUpdateService implements UpdateService {
  /// Creates a [LocalUpdateService].
  LocalUpdateService({
    required this._settingsService,
    this._commandRunner = const ProcessUpdateCommandRunner(),
    this._rebootStatusReader = const LinuxRebootStatusReader(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Settings key storing the last update check UTC timestamp.
  static const String lastCheckedAtKey = 'updates_last_checked_at';

  /// Settings key storing the serialized [UpdateCheckSnapshot].
  static const String cachedSnapshotKey = 'updates_cached_snapshot';

  final SettingsService _settingsService;
  final UpdateCommandRunner _commandRunner;
  final RebootStatusReader _rebootStatusReader;
  final DateTime Function() _clock;

  @override
  Future<DateTime?> getLastCheckedAt() {
    return _settingsService.getDateTime(lastCheckedAtKey);
  }

  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async {
    final raw = await _settingsService.getString(cachedSnapshotKey);
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) {
        return null;
      }
      return UpdateCheckSnapshot.fromJson(decoded);
    } on FormatException {
      return null;
    }
  }

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async {
    final rebootStatus = await _rebootStatusReader.readRebootStatus();
    final results = await Future.wait<_SourceCheckResult>([
      _checkApt(rebootStatus.packages),
      _checkSnap(rebootStatus.packages),
      _checkFlatpak(),
    ]);

    final updates = <PendingUpdate>[
      for (final result in results) ...result.updates,
    ]..sort(_compareUpdates);

    final statuses = results
        .map((result) => result.status)
        .toList(growable: false);
    final checkedAt = _clock().toUtc();

    final snapshot = UpdateCheckSnapshot(
      updates: updates,
      sourceStatuses: statuses,
      checkedAt: checkedAt,
      systemRebootRequired: rebootStatus.rebootRequired,
    );

    await _settingsService.setDateTime(lastCheckedAtKey, checkedAt);
    await _settingsService.setString(
      cachedSnapshotKey,
      jsonEncode(snapshot.toJson()),
    );

    return snapshot;
  }

  Future<_SourceCheckResult> _checkApt(
    Set<String> rebootRequiredPackages,
  ) async {
    final output = await _commandRunner.run(
      'apt',
      const <String>['list', '--upgradable'],
    );
    if (output.executableMissing) {
      return const _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.system,
          status: PackageManagerStatus.missing,
          message: 'APT is not installed on this system.',
        ),
      );
    }
    if (output.exitCode != 0) {
      return _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.system,
          status: PackageManagerStatus.error,
          message: _errorMessage('APT check failed', output),
        ),
      );
    }

    var updates = UpdateParsers.parseAptUpgradable(
      output.stdout,
      rebootRequiredPackages: rebootRequiredPackages,
    );

    if (updates.isNotEmpty) {
      final sizes = await _fetchAptPackageSizes(
        updates.map((u) => u.packageName).toList(growable: false),
      );
      if (sizes.isNotEmpty) {
        updates = updates
            .map(
              (update) => sizes.containsKey(update.packageName)
                  ? update.copyWith(sizeBytes: sizes[update.packageName])
                  : update,
            )
            .toList(growable: false);
      }
    }

    return _SourceCheckResult(
      updates: updates,
      status: SourceCheckStatus(
        source: UpdateSource.system,
        status: PackageManagerStatus.available,
        updateCount: updates.length,
      ),
    );
  }

  Future<Map<String, int>> _fetchAptPackageSizes(
    List<String> packageNames,
  ) async {
    final sizes = <String, int>{};
    const chunkSize = 50;
    for (var i = 0; i < packageNames.length; i += chunkSize) {
      final end = (i + chunkSize < packageNames.length)
          ? i + chunkSize
          : packageNames.length;
      final chunk = packageNames.sublist(i, end);
      final output = await _commandRunner.run(
        'apt-cache',
        <String>['show', ...chunk],
      );
      if (output.executableMissing || output.exitCode != 0) {
        continue;
      }
      sizes.addAll(UpdateParsers.parseAptCacheSizes(output.stdout));
    }
    return sizes;
  }

  Future<_SourceCheckResult> _checkSnap(
    Set<String> rebootRequiredPackages,
  ) async {
    final refreshOutput = await _commandRunner.run(
      'snap',
      const <String>['refresh', '--list'],
    );
    if (refreshOutput.executableMissing) {
      return const _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.snap,
          status: PackageManagerStatus.missing,
          message: 'Snap is not installed on this system.',
        ),
      );
    }
    if (refreshOutput.exitCode != 0) {
      return _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.snap,
          status: PackageManagerStatus.error,
          message: _errorMessage('Snap check failed', refreshOutput),
        ),
      );
    }

    var installedVersions = const <String, String>{};
    final listOutput = await _commandRunner.run(
      'snap',
      const <String>['list'],
    );
    if (!listOutput.executableMissing && listOutput.exitCode == 0) {
      installedVersions = UpdateParsers.parseSnapList(listOutput.stdout);
    }

    final updates = UpdateParsers.parseSnapRefreshList(
      refreshOutput.stdout,
      installedVersions: installedVersions,
      rebootRequiredPackages: rebootRequiredPackages,
    );

    return _SourceCheckResult(
      updates: updates,
      status: SourceCheckStatus(
        source: UpdateSource.snap,
        status: PackageManagerStatus.available,
        updateCount: updates.length,
      ),
    );
  }

  Future<_SourceCheckResult> _checkFlatpak() async {
    final updatesOutput = await _commandRunner.run(
      'flatpak',
      const <String>[
        'remote-ls',
        '--updates',
        '--columns=application,name,version,branch,download-size,installed-size',
      ],
    );
    if (updatesOutput.executableMissing) {
      return const _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.flatpak,
          status: PackageManagerStatus.missing,
          message: 'Flatpak is not installed on this system.',
        ),
      );
    }
    if (updatesOutput.exitCode != 0) {
      return _SourceCheckResult(
        status: SourceCheckStatus(
          source: UpdateSource.flatpak,
          status: PackageManagerStatus.error,
          message: _errorMessage('Flatpak check failed', updatesOutput),
        ),
      );
    }

    var installedVersions = const <String, String>{};
    final listOutput = await _commandRunner.run(
      'flatpak',
      const <String>['list', '--columns=application,version,branch'],
    );
    if (!listOutput.executableMissing && listOutput.exitCode == 0) {
      installedVersions = UpdateParsers.parseFlatpakList(listOutput.stdout);
    }

    final updates = UpdateParsers.parseFlatpakUpdates(
      updatesOutput.stdout,
      installedVersions: installedVersions,
    );

    return _SourceCheckResult(
      updates: updates,
      status: SourceCheckStatus(
        source: UpdateSource.flatpak,
        status: PackageManagerStatus.available,
        updateCount: updates.length,
      ),
    );
  }

  static int _compareUpdates(PendingUpdate a, PendingUpdate b) {
    if (a.isSecurity != b.isSecurity) {
      return a.isSecurity ? -1 : 1;
    }
    if (a.requiresRestart != b.requiresRestart) {
      return a.requiresRestart ? -1 : 1;
    }
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (byName != 0) {
      return byName;
    }
    return a.source.index.compareTo(b.source.index);
  }

  static String _errorMessage(String prefix, CommandOutput output) {
    final detail = output.stderr.trim().isNotEmpty
        ? output.stderr.trim().split('\n').first.trim()
        : 'Exit code ${output.exitCode}';
    return '$prefix: $detail';
  }
}

class _SourceCheckResult {
  const _SourceCheckResult({
    required this.status,
    this.updates = const <PendingUpdate>[],
  });

  final SourceCheckStatus status;
  final List<PendingUpdate> updates;
}
