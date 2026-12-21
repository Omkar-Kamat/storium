import 'dart:convert';

import 'package:storage_keeper/features/updates/data/update_command_validator.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// Pure-Dart parsers for `apt`, `snap`, and `flatpak` command outputs.
abstract final class UpdateParsers {
  static final RegExp _aptLinePattern = RegExp(
    r'^([^/\s]+)/([^\s]+)\s+([^\s]+)\s+([^\s]+)\s+\[upgradable from:\s*([^\]]+)\]',
  );

  static final RegExp _sizePattern = RegExp(
    r'^([\d.,]+)\s*([a-zA-Z]+)?$',
  );

  static final RegExp _whitespacePattern = RegExp(r'\s+');

  /// Parses `apt list --upgradable` stdout into [PendingUpdate] items.
  static List<PendingUpdate> parseAptUpgradable(
    String output, {
    Set<String> rebootRequiredPackages = const <String>{},
  }) {
    final results = <PendingUpdate>[];
    for (final rawLine in output.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('Listing')) {
        continue;
      }
      final match = _aptLinePattern.firstMatch(line);
      if (match == null) {
        continue;
      }
      final packageName = match.group(1)!;
      final suites = match.group(2)!;
      final newVersion = match.group(3)!;
      final currentVersion = match.group(5)!.trim();

      final isSecurity = suites
          .split(',')
          .any((suite) => suite.trim().toLowerCase().contains('security'));
      final needsRestart = requiresRestart(
        packageName,
        UpdateSource.system,
        rebootRequiredPackages: rebootRequiredPackages,
      );

      results.add(
        PendingUpdate(
          id: 'system:$packageName',
          name: packageName,
          packageName: packageName,
          source: UpdateSource.system,
          currentVersion: currentVersion,
          newVersion: newVersion,
          isSecurity: isSecurity,
          requiresRestart: needsRestart,
          notes: suites,
        ),
      );
    }
    return results;
  }

  /// Parses `apt-cache show <pkg...>` stdout into a map of package -> byte size.
  static Map<String, int> parseAptCacheSizes(String output) {
    final sizes = <String, int>{};
    String? currentPackage;

    for (final rawLine in output.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        currentPackage = null;
        continue;
      }
      if (line.startsWith('Package:')) {
        currentPackage = line.substring('Package:'.length).trim();
      } else if (line.startsWith('Size:') && currentPackage != null) {
        final rawSize = line.substring('Size:'.length).trim();
        final parsed = int.tryParse(rawSize);
        if (parsed != null && parsed >= 0) {
          sizes.putIfAbsent(currentPackage, () => parsed);
        }
      }
    }
    return sizes;
  }

  /// Parses `snap list` stdout into a map of snap name -> installed version.
  static Map<String, String> parseSnapList(String output) {
    final installed = <String, String>{};
    for (final rawLine in output.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('Name ')) {
        continue;
      }
      final parts = line.split(_whitespacePattern);
      if (parts.length < 2) {
        continue;
      }
      installed[parts[0]] = parts[1];
    }
    return installed;
  }

  /// Parses `snap refresh --list` stdout into [PendingUpdate] items.
  static List<PendingUpdate> parseSnapRefreshList(
    String output, {
    Map<String, String> installedVersions = const <String, String>{},
    Set<String> rebootRequiredPackages = const <String>{},
  }) {
    final results = <PendingUpdate>[];
    for (final rawLine in output.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty ||
          line.startsWith('Name ') ||
          line.toLowerCase().startsWith('all snaps up to date')) {
        continue;
      }
      final parts = line.split(_whitespacePattern);
      if (parts.length < 4) {
        continue;
      }
      final packageName = parts[0];
      final newVersion = parts[1];
      final sizeBytes = parseSizeToBytes(parts[3]);
      final publisher = parts.length >= 5 ? parts[4] : null;
      final currentVersion = installedVersions[packageName] ?? 'Installed';

      results.add(
        PendingUpdate(
          id: 'snap:$packageName',
          name: packageName,
          packageName: packageName,
          source: UpdateSource.snap,
          currentVersion: currentVersion,
          newVersion: newVersion,
          sizeBytes: sizeBytes,
          requiresRestart: requiresRestart(
            packageName,
            UpdateSource.snap,
            rebootRequiredPackages: rebootRequiredPackages,
          ),
          notes: publisher == null || publisher == '-' ? null : publisher,
        ),
      );
    }
    return results;
  }

  /// Parses `flatpak list --columns=application,version,branch` stdout into
  /// a map of application ID -> installed version.
  static Map<String, String> parseFlatpakList(String output) {
    final installed = <String, String>{};
    for (final rawLine in output.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final parts = line.split('\t');
      if (parts.isEmpty) {
        continue;
      }
      final appId = parts[0].trim();
      if (appId.isEmpty) {
        continue;
      }
      final version = parts.length > 1 ? parts[1].trim() : '';
      final branch = parts.length > 2 ? parts[2].trim() : '';
      installed[appId] = version.isNotEmpty
          ? version
          : (branch.isNotEmpty ? branch : 'Installed');
    }
    return installed;
  }

  /// Parses `flatpak remote-ls --updates --columns=application,name,version,branch,download-size,installed-size`
  /// stdout into [PendingUpdate] items.
  static List<PendingUpdate> parseFlatpakUpdates(
    String output, {
    Map<String, String> installedVersions = const <String, String>{},
  }) {
    final results = <PendingUpdate>[];
    for (final rawLine in output.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final parts = line.split('\t');
      if (parts.length < 2) {
        continue;
      }
      final appId = parts[0].trim();
      if (appId.isEmpty) {
        continue;
      }
      final displayName = parts[1].trim().isEmpty ? appId : parts[1].trim();
      final version = parts.length > 2 ? parts[2].trim() : '';
      final branch = parts.length > 3 ? parts[3].trim() : '';
      final downloadSizeRaw = parts.length > 4 ? parts[4].trim() : '';
      final newVersion = version.isNotEmpty
          ? version
          : (branch.isNotEmpty ? branch : 'Available');

      results.add(
        PendingUpdate(
          id: 'flatpak:$appId${branch.isNotEmpty ? ':$branch' : ''}',
          name: displayName,
          packageName: appId,
          source: UpdateSource.flatpak,
          currentVersion: installedVersions[appId] ?? 'Installed',
          newVersion: newVersion,
          sizeBytes: parseSizeToBytes(downloadSizeRaw),
          notes: branch.isNotEmpty ? 'Branch: $branch' : null,
        ),
      );
    }
    return results;
  }

  /// Parses human-readable sizes such as `253.1\u00A0MB`, `70.1MB`, or `1.93GB`.
  static int? parseSizeToBytes(String raw) {
    final normalized = raw.replaceAll('\u00A0', ' ').trim();
    if (normalized.isEmpty || normalized == '-' || normalized == '?') {
      return null;
    }
    final match = _sizePattern.firstMatch(normalized);
    if (match == null) {
      return null;
    }
    final numberText = match.group(1)!.replaceAll(',', '');
    final value = double.tryParse(numberText);
    if (value == null || value < 0) {
      return null;
    }
    final unit = (match.group(2) ?? 'B').toLowerCase();
    final multiplier = switch (unit) {
      'b' || 'bytes' => 1.0,
      'kb' || 'k' => 1000.0,
      'kib' => 1024.0,
      'mb' || 'm' => 1000.0 * 1000.0,
      'mib' => 1024.0 * 1024.0,
      'gb' || 'g' => 1000.0 * 1000.0 * 1000.0,
      'gib' => 1024.0 * 1024.0 * 1024.0,
      'tb' || 't' => 1000.0 * 1000.0 * 1000.0 * 1000.0,
      'tib' => 1024.0 * 1024.0 * 1024.0 * 1024.0,
      _ => 0.0,
    };
    if (multiplier == 0.0) {
      return null;
    }
    return (value * multiplier).round();
  }

  /// Returns `true` if updating [packageName] from [source] typically requires a restart.
  static bool requiresRestart(
    String packageName,
    UpdateSource source, {
    Set<String> rebootRequiredPackages = const <String>{},
  }) {
    final lower = packageName.toLowerCase();
    if (rebootRequiredPackages.contains(packageName) ||
        rebootRequiredPackages.contains(lower)) {
      return true;
    }
    if (source == UpdateSource.system) {
      return lower.startsWith('linux-image') ||
          lower.startsWith('linux-headers') ||
          lower.startsWith('linux-generic') ||
          lower.startsWith('linux-modules') ||
          lower == 'linux-base' ||
          lower == 'systemd' ||
          lower.startsWith('systemd-') ||
          lower == 'libc6' ||
          lower == 'dbus' ||
          lower == 'udev' ||
          lower == 'initramfs-tools' ||
          lower.startsWith('nvidia-driver');
    }
    if (source == UpdateSource.snap) {
      return lower == 'snapd' ||
          lower == 'bare' ||
          RegExp(r'^core\d*$').hasMatch(lower) ||
          lower.endsWith('-kernel');
    }
    return false;
  }

  /// Parses `snap list --all` stdout for disabled older Snap revisions.
  static List<SnapRevisionTarget> parseDisabledSnapRevisions(String stdout) {
    final targets = <SnapRevisionTarget>[];
    for (final rawLine in const LineSplitter().convert(stdout)) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('Name ')) {
        continue;
      }
      final columns = line.split(RegExp(r'\s+'));
      if (columns.length < 6) {
        continue;
      }
      final name = columns[0];
      final revision = columns[2];
      final notes = columns[5].toLowerCase();
      if (!notes.contains('disabled')) {
        continue;
      }
      if (UpdateCommandValidator.isValidSnapName(name) &&
          UpdateCommandValidator.isValidSnapRevision(revision)) {
        targets.add(SnapRevisionTarget(name: name, revision: revision));
      }
    }
    return targets;
  }
}
