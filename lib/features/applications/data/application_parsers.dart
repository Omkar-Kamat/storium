import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/features/applications/domain/application_models.dart';
import 'package:storage_keeper/features/updates/data/update_parsers.dart';

/// Pure-Dart parsers for APT, Snap, Flatpak, AppImage, and prerequisite checks.
abstract final class ApplicationParsers {
  static const Set<String> _systemSections = <String>{
    'libs',
    'oldlibs',
    'kernel',
    'introspection',
    'perl',
    'python',
    'ruby',
    'rust',
    'golang',
    'java',
    'fonts',
    'localization',
    'doc',
    'debug',
    'libdevel',
    'devel',
    'metapackages',
  };

  static final RegExp _aptRemvPattern = RegExp(r'^Remv\s+([^\s]+)');
  static final RegExp _aptFreedPattern = RegExp(
    r'After this operation,\s+([0-9.,]+\s*[KMGTPE]?B)\s+disk space will be freed',
    caseSensitive: false,
  );
  static final RegExp _appImageVersionPattern = RegExp(
    r'^(.+?)[-_ ]v?(\d+(?:\.\d+){1,3}(?:[-+.~][A-Za-z0-9.]+)?)\.appimage$',
    caseSensitive: false,
  );

  /// Normalizes a package/app name into a cross-format comparison key (`APP-03`).
  static String normalizeAppKey({
    required String name,
    required String packageName,
    required AppPackageSource source,
  }) {
    var candidate = name.trim().toLowerCase();
    if (source == AppPackageSource.flatpak && packageName.contains('.')) {
      final lastSegment = packageName.split('.').last.trim().toLowerCase();
      if (candidate.isEmpty) {
        candidate = lastSegment;
      }
    }
    if (candidate.isEmpty) {
      candidate = packageName.trim().toLowerCase();
    }
    candidate = candidate
        .replaceAll(RegExp(r'\.appimage$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\b(desktop|client|app|bin)\b'), '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), '');
    if (candidate.isEmpty) {
      return packageName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    }
    return candidate;
  }

  /// Parses `dpkg-query -W -f=${Package}\t${Version}\t${Installed-Size}\t${Status}\t${Section}\t${binary:Summary}\n`.
  static List<InstalledApplication> parseDpkgQuery(
    String stdout, {
    Set<String> manualPackages = const <String>{},
  }) {
    final apps = <InstalledApplication>[];
    for (final rawLine in stdout.split('\n')) {
      final line = rawLine.trimRight();
      if (line.isEmpty) {
        continue;
      }
      final cols = line.split('\t');
      if (cols.length < 4) {
        continue;
      }
      final pkg = cols[0].trim();
      final version = cols[1].trim();
      final sizeKiB = int.tryParse(cols[2].trim());
      final status = cols[3].trim();
      final section = cols.length > 4 ? cols[4].trim().toLowerCase() : '';
      final summary = cols.length > 5 ? cols[5].trim() : '';

      if (pkg.isEmpty || status != 'install ok installed') {
        continue;
      }

      final baseSection =
          section.contains('/') ? section.split('/').last : section;
      final isManual =
          manualPackages.isEmpty || manualPackages.contains(pkg);
      final isSystem = _systemSections.contains(baseSection) ||
          pkg.startsWith('lib') ||
          !isManual;

      apps.add(
        InstalledApplication(
          id: 'apt:$pkg',
          name: pkg,
          packageName: pkg,
          version: version.isEmpty ? 'Unknown' : version,
          source: AppPackageSource.apt,
          sourceDetail: 'APT',
          normalizedKey: normalizeAppKey(
            name: pkg,
            packageName: pkg,
            source: AppPackageSource.apt,
          ),
          attributableBytes: sizeKiB != null ? sizeKiB * 1024 : null,
          storageNote:
              'Package installed size; shared dependencies or user config may remain.',
          description: summary,
          isSystemPackage: isSystem,
          isManuallyInstalled: isManual,
        ),
      );
    }
    return apps;
  }

  /// Parses `snap list` output.
  static List<InstalledApplication> parseSnapList(
    String stdout, {
    Map<String, int> snapFileSizes = const <String, int>{},
  }) {
    final apps = <InstalledApplication>[];
    final lines = stdout.split('\n');
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('Name ')) {
        continue;
      }
      final cols = line.split(RegExp(r'\s+'));
      if (cols.length < 3) {
        continue;
      }
      final name = cols[0];
      final version = cols[1];
      final notes = cols.length >= 6 ? cols[5].toLowerCase() : '';
      final isSystem = notes.contains('base') ||
          notes.contains('snapd') ||
          name == 'snapd' ||
          name == 'bare' ||
          name.startsWith('core') ||
          name.startsWith('gnome-') ||
          name.startsWith('gtk-common-themes') ||
          name.startsWith('mesa-');

      final sizeBytes = snapFileSizes[name];
      apps.add(
        InstalledApplication(
          id: 'snap:$name',
          name: name,
          packageName: name,
          version: version.isEmpty ? 'Unknown' : version,
          source: AppPackageSource.snap,
          sourceDetail: 'Snap',
          normalizedKey: normalizeAppKey(
            name: name,
            packageName: name,
            source: AppPackageSource.snap,
          ),
          attributableBytes: sizeBytes,
          storageNote: sizeBytes != null
              ? 'Squashfs snap package size; user data or snapshots may use extra space.'
              : 'Snap package size unavailable without direct snap file access.',
          isSystemPackage: isSystem,
          isManuallyInstalled: !isSystem,
        ),
      );
    }
    return apps;
  }

  /// Parses `flatpak list --app --columns=application,name,version,origin,installation,size`.
  static List<InstalledApplication> parseFlatpakList(String stdout) {
    final apps = <InstalledApplication>[];
    for (final rawLine in stdout.split('\n')) {
      final line = rawLine.trimRight();
      if (line.isEmpty) {
        continue;
      }
      final cols = line.split('\t');
      if (cols.length < 2) {
        continue;
      }
      final appId = cols[0].trim();
      final name = cols[1].trim().isEmpty ? appId : cols[1].trim();
      final version = cols.length > 2 ? cols[2].trim() : '';
      final origin = cols.length > 3 ? cols[3].trim() : '';
      final installation =
          cols.length > 4 ? cols[4].trim().toLowerCase() : 'system';
      final rawSize = cols.length > 5 ? cols[5].trim() : '';

      if (appId.isEmpty) {
        continue;
      }
      final isUser = installation == 'user';
      final sizeBytes = UpdateParsers.parseSizeToBytes(rawSize);
      apps.add(
        InstalledApplication(
          id: 'flatpak:${isUser ? 'user' : 'system'}:$appId',
          name: name,
          packageName: appId,
          version: version.isEmpty ? 'Unknown' : version,
          source: AppPackageSource.flatpak,
          sourceDetail: isUser ? 'Flatpak (user)' : 'Flatpak (system)',
          normalizedKey: normalizeAppKey(
            name: name,
            packageName: appId,
            source: AppPackageSource.flatpak,
          ),
          attributableBytes: sizeBytes,
          storageNote:
              'Reported Flatpak app size; shared runtimes may remain if used by other apps.',
          description: origin.isEmpty ? '' : 'Remote: $origin',
          isFlatpakUserInstall: isUser,
        ),
      );
    }
    return apps;
  }

  /// Converts an indexed `.AppImage` file into an [InstalledApplication].
  static InstalledApplication parseAppImageEntry(IndexEntry entry) {
    final fileName = entry.name;
    var displayName =
        fileName.replaceAll(RegExp(r'\.appimage$', caseSensitive: false), '');
    var version = 'Unknown';
    final match = _appImageVersionPattern.firstMatch(fileName);
    if (match != null) {
      displayName = match.group(1)!.replaceAll(RegExp(r'[-_]+'), ' ').trim();
      version = match.group(2)!.trim();
    } else {
      displayName = displayName.replaceAll(RegExp(r'[-_]+'), ' ').trim();
    }
    if (displayName.isEmpty) {
      displayName = fileName;
    }

    return InstalledApplication(
      id: 'appimage:${entry.path}',
      name: displayName,
      packageName: fileName,
      version: version,
      source: AppPackageSource.appimage,
      sourceDetail: 'AppImage',
      normalizedKey: normalizeAppKey(
        name: displayName,
        packageName: fileName,
        source: AppPackageSource.appimage,
      ),
      attributableBytes: entry.logicalSizeBytes,
      storageNote:
          'Self-contained AppImage file size; moving to Recovery keeps a restorable copy.',
      installPath: entry.path,
      description: entry.path,
    );
  }

  /// Cross-references [apps] to flag applications installed in >1 format (`APP-03`).
  static ({
    List<InstalledApplication> apps,
    List<MultiFormatAppGroup> groups,
  }) detectMultiFormatApps(List<InstalledApplication> apps) {
    final byKey = <String, List<InstalledApplication>>{};
    for (final app in apps) {
      if (app.isSystemPackage) {
        continue;
      }
      byKey.putIfAbsent(app.normalizedKey, () => <InstalledApplication>[]).add(app);
    }

    final multiKeys = <String, Set<AppPackageSource>>{};
    final groups = <MultiFormatAppGroup>[];
    for (final entry in byKey.entries) {
      final formats = entry.value.map((a) => a.source).toSet();
      if (formats.length > 1) {
        multiKeys[entry.key] = formats;
        groups.add(
          MultiFormatAppGroup(
            normalizedKey: entry.key,
            displayName: entry.value.first.name,
            apps: List<InstalledApplication>.unmodifiable(entry.value),
          ),
        );
      }
    }

    final updated = apps.map((app) {
      final formats = multiKeys[app.normalizedKey];
      if (formats == null || app.isSystemPackage) {
        return app;
      }
      final others = formats
          .where((source) => source != app.source)
          .toList(growable: false);
      return app.copyWith(duplicateFormats: others);
    }).toList(growable: false);

    return (
      apps: updated,
      groups: List<MultiFormatAppGroup>.unmodifiable(groups),
    );
  }

  /// Parses `apt-get remove --simulate -- <pkg>` output (`APP-05`).
  static ({List<String> affectedPackages, int? freedBytes}) parseAptSimulateRemove(
    String stdout,
  ) {
    final affected = <String>[];
    int? freedBytes;
    for (final rawLine in stdout.split('\n')) {
      final line = rawLine.trim();
      final remvMatch = _aptRemvPattern.firstMatch(line);
      if (remvMatch != null) {
        affected.add(remvMatch.group(1)!);
        continue;
      }
      final freedMatch = _aptFreedPattern.firstMatch(line);
      if (freedMatch != null) {
        freedBytes = UpdateParsers.parseSizeToBytes(freedMatch.group(1)!);
      }
    }
    return (
      affectedPackages: List<String>.unmodifiable(affected),
      freedBytes: freedBytes,
    );
  }

  /// Parses `df -Pk /` output and returns available bytes on `/`.
  static int? parseDfAvailableBytes(String stdout) {
    final lines = stdout
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList(growable: false);
    if (lines.length < 2) {
      return null;
    }
    final cols = lines[1].split(RegExp(r'\s+'));
    if (cols.length < 4) {
      return null;
    }
    final availableKiB = int.tryParse(cols[3]);
    return availableKiB != null ? availableKiB * 1024 : null;
  }
}
