import 'dart:convert';

import 'package:storage_keeper/features/developer/domain/dependency_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// Pure-Dart parsers for dependency manifests, lockfiles, and ecosystem CLI
/// outputs. Contains zero `dart:io` or process-execution dependencies.
abstract final class DependencyParsers {
  static final RegExp _semverRegex = RegExp(
    r'^[^\d]*(\d+)\.(\d+)\.(\d+)(?:[-+].*)?$',
  );
  static final RegExp _twoPartVersionRegex = RegExp(r'^[^\d]*(\d+)\.(\d+)$');
  static final RegExp _mavenUpdateRegex = RegExp(
    r'^\s*(?:\[INFO\]\s+)?([A-Za-z0-9_.-]+:[A-Za-z0-9_.-]+)\s+\.+\s+([^\s]+)\s+->\s+([^\s]+)\s*$',
  );

  /// Detects manifest and lockfile metadata from a repository's top-level
  /// entry names.
  static DependencyFileInfo detectDependencyFiles({
    required ProjectType ecosystem,
    required Iterable<String> entryNames,
    bool isFlutterProject = false,
  }) {
    final names = entryNames.toSet();
    switch (ecosystem) {
      case ProjectType.flutterDart:
        return DependencyFileInfo(
          ecosystem: ProjectType.flutterDart,
          packageManagerLabel: isFlutterProject ? 'flutter pub' : 'dart pub',
          manifestFile: names.contains('pubspec.yaml') ? 'pubspec.yaml' : null,
          lockFile: names.contains('pubspec.lock') ? 'pubspec.lock' : null,
          isFlutterProject: isFlutterProject,
        );
      case ProjectType.node:
        String? lockFile;
        var pm = 'npm';
        if (names.contains('pnpm-lock.yaml')) {
          lockFile = 'pnpm-lock.yaml';
          pm = 'pnpm';
        } else if (names.contains('yarn.lock')) {
          lockFile = 'yarn.lock';
          pm = 'yarn';
        } else if (names.contains('package-lock.json')) {
          lockFile = 'package-lock.json';
          pm = 'npm';
        }
        return DependencyFileInfo(
          ecosystem: ProjectType.node,
          packageManagerLabel: pm,
          manifestFile: names.contains('package.json') ? 'package.json' : null,
          lockFile: lockFile,
        );
      case ProjectType.rust:
        return DependencyFileInfo(
          ecosystem: ProjectType.rust,
          packageManagerLabel: 'cargo',
          manifestFile: names.contains('Cargo.toml') ? 'Cargo.toml' : null,
          lockFile: names.contains('Cargo.lock') ? 'Cargo.lock' : null,
        );
      case ProjectType.go:
        return DependencyFileInfo(
          ecosystem: ProjectType.go,
          packageManagerLabel: 'go',
          manifestFile: names.contains('go.mod') ? 'go.mod' : null,
          lockFile: names.contains('go.sum') ? 'go.sum' : null,
        );
      case ProjectType.python:
        final manifest = <String>[
          'pyproject.toml',
          'requirements.txt',
          'Pipfile',
          'setup.py',
          'setup.cfg',
        ].cast<String?>().firstWhere(
              names.contains,
              orElse: () => null,
            );
        final lock = <String>[
          'uv.lock',
          'poetry.lock',
          'Pipfile.lock',
        ].cast<String?>().firstWhere(
              names.contains,
              orElse: () => null,
            );
        return DependencyFileInfo(
          ecosystem: ProjectType.python,
          packageManagerLabel: lock == 'uv.lock'
              ? 'uv'
              : lock == 'poetry.lock'
                  ? 'poetry'
                  : 'pip',
          manifestFile: manifest,
          lockFile: lock,
        );
      case ProjectType.java:
        final manifest = <String>[
          'pom.xml',
          'build.gradle.kts',
          'build.gradle',
        ].cast<String?>().firstWhere(
              names.contains,
              orElse: () => null,
            );
        final isMaven = manifest == 'pom.xml';
        return DependencyFileInfo(
          ecosystem: ProjectType.java,
          packageManagerLabel: isMaven ? 'maven' : 'gradle',
          manifestFile: manifest,
          lockFile: names.contains('gradle.lockfile') ? 'gradle.lockfile' : null,
        );
      case ProjectType.other:
        return const DependencyFileInfo(
          ecosystem: ProjectType.other,
          packageManagerLabel: 'unknown',
        );
    }
  }

  /// Classifies the SemVer delta between [current] and [latest].
  static UpdateSeverity classifyVersionChange(String? current, String? latest) {
    final cur = _parseSemver(current);
    final lat = _parseSemver(latest);
    if (cur == null || lat == null) {
      if (current != null && latest != null && current.trim() == latest.trim()) {
        return UpdateSeverity.none;
      }
      return UpdateSeverity.unknown;
    }
    if (lat.$1 > cur.$1) {
      return UpdateSeverity.major;
    }
    if (lat.$1 < cur.$1) {
      return UpdateSeverity.none;
    }
    if (lat.$2 > cur.$2) {
      return UpdateSeverity.minor;
    }
    if (lat.$2 < cur.$2) {
      return UpdateSeverity.none;
    }
    if (lat.$3 > cur.$3) {
      return UpdateSeverity.patch;
    }
    return UpdateSeverity.none;
  }

  static (int, int, int)? _parseSemver(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final match = _semverRegex.firstMatch(trimmed);
    if (match != null) {
      return (
        int.parse(match.group(1)!),
        int.parse(match.group(2)!),
        int.parse(match.group(3)!),
      );
    }
    final twoPart = _twoPartVersionRegex.firstMatch(trimmed);
    if (twoPart != null) {
      return (
        int.parse(twoPart.group(1)!),
        int.parse(twoPart.group(2)!),
        0,
      );
    }
    return null;
  }

  /// Parses `dart pub outdated --json` or `flutter pub outdated --json`.
  static List<ProjectDependency> parsePubOutdatedJson(String rawJson) {
    final decoded = _tryDecodeJsonMap(rawJson);
    if (decoded == null) {
      return const <ProjectDependency>[];
    }
    final packages = decoded['packages'];
    if (packages is! List) {
      return const <ProjectDependency>[];
    }
    final results = <ProjectDependency>[];
    for (final entry in packages) {
      if (entry is! Map) {
        continue;
      }
      final name = entry['package'] as String?;
      if (name == null || name.isEmpty) {
        continue;
      }
      final current = _nestedVersion(entry['current']);
      final wanted = _nestedVersion(entry['upgradable']) ??
          _nestedVersion(entry['resolvable']);
      final latest = _nestedVersion(entry['latest']) ?? wanted ?? current;
      final kind = entry['kind'] as String? ?? 'direct';
      results.add(
        ProjectDependency(
          name: name,
          currentVersion: current,
          wantedVersion: wanted,
          latestVersion: latest,
          updateSeverity: classifyVersionChange(current, latest),
          isDirect: kind != 'transitive',
        ),
      );
    }
    return results;
  }

  static String? _nestedVersion(Object? node) {
    if (node is Map) {
      final v = node['version'];
      if (v is String && v.isNotEmpty) {
        return v;
      }
    }
    return null;
  }

  /// Parses `npm outdated --json` output.
  static List<ProjectDependency> parseNpmOutdatedJson(String rawJson) {
    final decoded = _tryDecodeJsonMap(rawJson);
    if (decoded == null) {
      return const <ProjectDependency>[];
    }
    final results = <ProjectDependency>[];
    for (final entry in decoded.entries) {
      final value = entry.value;
      if (value is! Map) {
        continue;
      }
      final current = value['current'] as String?;
      final wanted = value['wanted'] as String?;
      final latest = value['latest'] as String?;
      final type = value['type'] as String?;
      results.add(
        ProjectDependency(
          name: entry.key,
          currentVersion: current,
          wantedVersion: wanted,
          latestVersion: latest,
          updateSeverity: classifyVersionChange(current, latest),
          isDirect: type != 'transitive',
        ),
      );
    }
    return results;
  }

  /// Parses `npm audit --json` (both npm v7+ `vulnerabilities` and v6 `advisories`).
  static List<SecurityAdvisory> parseNpmAuditJson(String rawJson) {
    final decoded = _tryDecodeJsonMap(rawJson);
    if (decoded == null) {
      return const <SecurityAdvisory>[];
    }
    final advisories = <SecurityAdvisory>[];
    final vulns = decoded['vulnerabilities'];
    if (vulns is Map) {
      for (final entry in vulns.entries) {
        final data = entry.value;
        if (data is! Map) {
          continue;
        }
        final pkgName = data['name'] as String? ?? entry.key.toString();
        final pkgSeverity = _parseAdvisorySeverity(data['severity'] as String?);
        final fixAvailable = data['fixAvailable'];
        String? patched;
        if (fixAvailable is Map && fixAvailable['version'] is String) {
          patched = fixAvailable['version'] as String;
        }
        final via = data['via'];
        var addedFromVia = false;
        if (via is List) {
          for (final item in via) {
            if (item is Map) {
              addedFromVia = true;
              final source = item['source']?.toString() ??
                  item['url']?.toString() ??
                  pkgName;
              advisories.add(
                SecurityAdvisory(
                  id: 'NPM-$source',
                  packageName: item['name'] as String? ?? pkgName,
                  title: item['title'] as String? ?? 'Security vulnerability',
                  severity: _parseAdvisorySeverity(
                    item['severity'] as String? ?? data['severity'] as String?,
                  ),
                  url: item['url'] as String?,
                  vulnerableRange: item['range'] as String?,
                  patchedVersion: patched,
                ),
              );
            }
          }
        }
        if (!addedFromVia) {
          advisories.add(
            SecurityAdvisory(
              id: 'NPM-$pkgName',
              packageName: pkgName,
              title: 'Vulnerability in $pkgName',
              severity: pkgSeverity,
              vulnerableRange: data['range'] as String?,
              patchedVersion: patched,
            ),
          );
        }
      }
    }

    final legacy = decoded['advisories'];
    if (advisories.isEmpty && legacy is Map) {
      for (final entry in legacy.entries) {
        final data = entry.value;
        if (data is! Map) {
          continue;
        }
        advisories.add(
          SecurityAdvisory(
            id: 'NPM-${entry.key}',
            packageName: data['module_name'] as String? ?? 'unknown',
            title: data['title'] as String? ?? 'Security advisory',
            severity: _parseAdvisorySeverity(data['severity'] as String?),
            url: data['url'] as String?,
            vulnerableRange: data['vulnerable_versions'] as String?,
            patchedVersion: data['patched_versions'] as String?,
          ),
        );
      }
    }
    return advisories;
  }

  /// Parses `npm ls --json --long` output for installed versions and licenses.
  static Map<String, ({String? version, String? license})> parseNpmLsJson(
    String rawJson,
  ) {
    final decoded = _tryDecodeJsonMap(rawJson);
    if (decoded == null) {
      return const {};
    }
    final deps = decoded['dependencies'];
    if (deps is! Map) {
      return const {};
    }
    final result = <String, ({String? version, String? license})>{};
    for (final entry in deps.entries) {
      final value = entry.value;
      if (value is! Map) {
        continue;
      }
      final version = value['version'] as String?;
      final license = value['license'] is String
          ? value['license'] as String
          : null;
      result[entry.key.toString()] = (version: version, license: license);
    }
    return result;
  }

  /// Parses `cargo outdated --format json` output.
  static List<ProjectDependency> parseCargoOutdatedJson(String rawJson) {
    final decoded = _tryDecodeJsonMap(rawJson);
    if (decoded == null) {
      return const <ProjectDependency>[];
    }
    final deps = decoded['dependencies'];
    if (deps is! List) {
      return const <ProjectDependency>[];
    }
    final results = <ProjectDependency>[];
    for (final item in deps) {
      if (item is! Map) {
        continue;
      }
      final name = item['name'] as String?;
      if (name == null || name.isEmpty) {
        continue;
      }
      final current = item['project'] as String?;
      final wanted = item['compat'] as String?;
      final latest = item['latest'] as String?;
      results.add(
        ProjectDependency(
          name: name,
          currentVersion: current,
          wantedVersion: wanted,
          latestVersion: latest,
          updateSeverity: classifyVersionChange(current, latest),
        ),
      );
    }
    return results;
  }

  /// Parses `cargo audit --json` output.
  static List<SecurityAdvisory> parseCargoAuditJson(String rawJson) {
    final decoded = _tryDecodeJsonMap(rawJson);
    if (decoded == null) {
      return const <SecurityAdvisory>[];
    }
    final vulns = decoded['vulnerabilities'];
    if (vulns is! Map) {
      return const <SecurityAdvisory>[];
    }
    final list = vulns['list'];
    if (list is! List) {
      return const <SecurityAdvisory>[];
    }
    final advisories = <SecurityAdvisory>[];
    for (final item in list) {
      if (item is! Map) {
        continue;
      }
      final adv = item['advisory'];
      final pkg = item['package'];
      final versions = item['versions'];
      if (adv is! Map) {
        continue;
      }
      final id = adv['id'] as String? ?? 'RUSTSEC';
      final title = adv['title'] as String? ?? 'Rust security advisory';
      final pkgName =
          (pkg is Map ? pkg['name'] as String? : null) ??
          (adv['package'] as String?) ??
          'unknown';
      final patchedList = versions is Map ? versions['patched'] : null;
      final patched = patchedList is List && patchedList.isNotEmpty
          ? patchedList.join(', ')
          : null;
      advisories.add(
        SecurityAdvisory(
          id: id,
          packageName: pkgName,
          title: title,
          severity: _parseAdvisorySeverity(adv['severity'] as String?),
          url: adv['url'] as String?,
          patchedVersion: patched,
        ),
      );
    }
    return advisories;
  }

  /// Parses `cargo metadata --format-version 1` for package versions & licenses.
  static Map<String, ({String? version, String? license})>
      parseCargoMetadataJson(String rawJson) {
    final decoded = _tryDecodeJsonMap(rawJson);
    if (decoded == null) {
      return const {};
    }
    final packages = decoded['packages'];
    if (packages is! List) {
      return const {};
    }
    final result = <String, ({String? version, String? license})>{};
    for (final item in packages) {
      if (item is! Map) {
        continue;
      }
      final name = item['name'] as String?;
      if (name == null || name.isEmpty) {
        continue;
      }
      result[name] = (
        version: item['version'] as String?,
        license: item['license'] as String?,
      );
    }
    return result;
  }

  /// Parses `go list -m -u -json all` concatenated JSON objects.
  static List<ProjectDependency> parseGoListOutdatedJson(String rawStream) {
    final objects = _parseConcatenatedJsonObjects(rawStream);
    final results = <ProjectDependency>[];
    for (final obj in objects) {
      if (obj['Main'] == true) {
        continue;
      }
      final path = obj['Path'] as String?;
      if (path == null || path.isEmpty) {
        continue;
      }
      final current = obj['Version'] as String?;
      final update = obj['Update'];
      final latest = update is Map ? update['Version'] as String? : current;
      final indirect = obj['Indirect'] == true;
      results.add(
        ProjectDependency(
          name: path,
          currentVersion: current,
          wantedVersion: latest,
          latestVersion: latest,
          updateSeverity: classifyVersionChange(current, latest),
          isDirect: !indirect,
        ),
      );
    }
    return results;
  }

  /// Parses `govulncheck -json ./...` concatenated JSON objects.
  static List<SecurityAdvisory> parseGovulncheckJson(String rawStream) {
    final objects = _parseConcatenatedJsonObjects(rawStream);
    final osvById = <String, Map<String, Object?>>{};
    final foundIds = <String>{};
    for (final obj in objects) {
      final osv = obj['osv'];
      if (osv is Map<String, Object?>) {
        final id = osv['id'] as String?;
        if (id != null) {
          osvById[id] = osv;
        }
      }
      final finding = obj['finding'];
      if (finding is Map) {
        final id = finding['osv'] as String?;
        if (id != null) {
          foundIds.add(id);
        }
      }
    }
    final targetIds = foundIds.isNotEmpty ? foundIds : osvById.keys.toSet();
    final advisories = <SecurityAdvisory>[];
    for (final id in targetIds) {
      final osv = osvById[id];
      if (osv == null) {
        continue;
      }
      var pkgName = 'go-module';
      final affected = osv['affected'];
      if (affected is List && affected.isNotEmpty) {
        final first = affected.first;
        if (first is Map && first['package'] is Map) {
          pkgName =
              (first['package'] as Map)['name'] as String? ?? pkgName;
        }
      }
      advisories.add(
        SecurityAdvisory(
          id: id,
          packageName: pkgName,
          title: osv['summary'] as String? ??
              osv['details'] as String? ??
              'Go vulnerability',
          severity: AdvisorySeverity.high,
        ),
      );
    }
    return advisories;
  }

  /// Parses `pip list --outdated --format=json` output.
  static List<ProjectDependency> parsePipOutdatedJson(String rawJson) {
    final decoded = _tryDecodeJsonList(rawJson);
    if (decoded == null) {
      return const <ProjectDependency>[];
    }
    final results = <ProjectDependency>[];
    for (final item in decoded) {
      if (item is! Map) {
        continue;
      }
      final name = item['name'] as String?;
      if (name == null || name.isEmpty) {
        continue;
      }
      final current = item['version'] as String?;
      final latest = item['latest_version'] as String?;
      results.add(
        ProjectDependency(
          name: name,
          currentVersion: current,
          wantedVersion: latest,
          latestVersion: latest,
          updateSeverity: classifyVersionChange(current, latest),
        ),
      );
    }
    return results;
  }

  /// Parses `pip-audit --format json` output.
  static List<SecurityAdvisory> parsePipAuditJson(String rawJson) {
    final decoded = _tryDecodeJsonMap(rawJson);
    final deps = decoded?['dependencies'];
    if (deps is! List) {
      return const <SecurityAdvisory>[];
    }
    final advisories = <SecurityAdvisory>[];
    for (final dep in deps) {
      if (dep is! Map) {
        continue;
      }
      final pkgName = dep['name'] as String? ?? 'unknown';
      final vulns = dep['vulns'];
      if (vulns is! List) {
        continue;
      }
      for (final vuln in vulns) {
        if (vuln is! Map) {
          continue;
        }
        final fixVersions = vuln['fix_versions'];
        final patched = fixVersions is List && fixVersions.isNotEmpty
            ? fixVersions.join(', ')
            : null;
        advisories.add(
          SecurityAdvisory(
            id: vuln['id'] as String? ?? 'PYSEC',
            packageName: pkgName,
            title: vuln['description'] as String? ?? 'Python vulnerability',
            severity: _parseAdvisorySeverity(vuln['severity'] as String?),
            patchedVersion: patched,
          ),
        );
      }
    }
    return advisories;
  }

  /// Parses `mvn versions:display-dependency-updates` text output.
  static List<ProjectDependency> parseMavenOutdatedOutput(String stdout) {
    final results = <ProjectDependency>[];
    for (final line in const LineSplitter().convert(stdout)) {
      final match = _mavenUpdateRegex.firstMatch(line);
      if (match == null) {
        continue;
      }
      final name = match.group(1)!;
      final current = match.group(2)!;
      final latest = match.group(3)!;
      results.add(
        ProjectDependency(
          name: name,
          currentVersion: current,
          wantedVersion: latest,
          latestVersion: latest,
          updateSeverity: classifyVersionChange(current, latest),
        ),
      );
    }
    return results;
  }

  /// Parses direct dependencies from `pubspec.yaml` when CLI output is absent.
  static List<ProjectDependency> parsePubspecYamlDependencies(String content) {
    final results = <ProjectDependency>[];
    var inDeps = false;
    var inDevDeps = false;
    for (final rawLine in const LineSplitter().convert(content)) {
      if (rawLine.trim().isEmpty || rawLine.trimLeft().startsWith('#')) {
        continue;
      }
      if (!rawLine.startsWith(' ') && !rawLine.startsWith('\t')) {
        final key = rawLine.split(':').first.trim();
        inDeps = key == 'dependencies';
        inDevDeps = key == 'dev_dependencies';
        continue;
      }
      if ((inDeps || inDevDeps) &&
          RegExp(r'^  [a-zA-Z0-9_]+:').hasMatch(rawLine)) {
        final idx = rawLine.indexOf(':');
        final name = rawLine.substring(0, idx).trim();
        if (name == 'flutter' || name == 'flutter_test') {
          continue;
        }
        final constraint = rawLine.substring(idx + 1).trim();
        results.add(
          ProjectDependency(
            name: name,
            currentVersion: constraint.isEmpty ? null : constraint,
          ),
        );
      }
    }
    return results;
  }

  /// Parses direct dependencies from `package.json` when CLI output is absent.
  static List<ProjectDependency> parsePackageJsonDependencies(String content) {
    final decoded = _tryDecodeJsonMap(content);
    if (decoded == null) {
      return const <ProjectDependency>[];
    }
    final results = <ProjectDependency>[];
    for (final section in const ['dependencies', 'devDependencies']) {
      final map = decoded[section];
      if (map is! Map) {
        continue;
      }
      for (final entry in map.entries) {
        results.add(
          ProjectDependency(
            name: entry.key.toString(),
            currentVersion: entry.value?.toString(),
          ),
        );
      }
    }
    return results;
  }

  /// Parses direct dependencies from `Cargo.toml` when CLI output is absent.
  static List<ProjectDependency> parseCargoTomlDependencies(String content) {
    final results = <ProjectDependency>[];
    var inDeps = false;
    for (final rawLine in const LineSplitter().convert(content)) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) {
        continue;
      }
      if (line.startsWith('[')) {
        inDeps = line == '[dependencies]' || line == '[dev-dependencies]';
        continue;
      }
      if (inDeps && line.contains('=')) {
        final idx = line.indexOf('=');
        final name = line.substring(0, idx).trim();
        final rawVal = line.substring(idx + 1).trim().replaceAll('"', '');
        results.add(
          ProjectDependency(
            name: name,
            currentVersion: rawVal,
          ),
        );
      }
    }
    return results;
  }

  /// Parses `requirements.txt` lines when CLI output is absent.
  static List<ProjectDependency> parseRequirementsTxt(String content) {
    final results = <ProjectDependency>[];
    for (final rawLine in const LineSplitter().convert(content)) {
      final line = rawLine.split('#').first.trim();
      if (line.isEmpty || line.startsWith('-')) {
        continue;
      }
      final match = RegExp(r'^([A-Za-z0-9_.-]+)\s*([=<>!~]+.*)?$').firstMatch(line);
      if (match != null) {
        results.add(
          ProjectDependency(
            name: match.group(1)!,
            currentVersion: match.group(2)?.trim(),
          ),
        );
      }
    }
    return results;
  }

  /// Returns `true` if `git status --porcelain` output indicates uncommitted work.
  static bool isWorkingTreeDirty(String porcelainOutput) =>
      porcelainOutput.trim().isNotEmpty;

  /// Sanitizes a package name and version into a valid Git branch name.
  static String buildUpdateBranchName(String packageName, String? version) {
    final cleanPkg = packageName
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9._-]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final cleanVer = (version ?? 'latest')
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9._-]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return 'chore/update-${cleanPkg.isEmpty ? 'dep' : cleanPkg}-${cleanVer.isEmpty ? 'latest' : cleanVer}';
  }

  static AdvisorySeverity _parseAdvisorySeverity(String? raw) {
    switch (raw?.toLowerCase().trim()) {
      case 'critical':
        return AdvisorySeverity.critical;
      case 'high':
        return AdvisorySeverity.high;
      case 'moderate':
      case 'medium':
        return AdvisorySeverity.moderate;
      case 'low':
        return AdvisorySeverity.low;
      case 'info':
      case 'informational':
        return AdvisorySeverity.info;
      default:
        return AdvisorySeverity.unknown;
    }
  }

  static Map<String, Object?>? _tryDecodeJsonMap(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map<String, Object?>) {
        return decoded;
      }
      if (decoded is Map) {
        return decoded.cast<String, Object?>();
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  static List<Object?>? _tryDecodeJsonList(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is List<Object?>) {
        return decoded;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// Parses streams of back-to-back JSON objects such as `go list -json` or
  /// `govulncheck -json`.
  static List<Map<String, Object?>> _parseConcatenatedJsonObjects(String raw) {
    final objects = <Map<String, Object?>>[];
    var depth = 0;
    var inString = false;
    var escaped = false;
    var start = -1;

    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
        continue;
      }
      if (ch == '{') {
        if (depth == 0) {
          start = i;
        }
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0 && start != -1) {
          final slice = raw.substring(start, i + 1);
          final parsed = _tryDecodeJsonMap(slice);
          if (parsed != null) {
            objects.add(parsed);
          }
          start = -1;
        }
      }
    }
    return objects;
  }
}
