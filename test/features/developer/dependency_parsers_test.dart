import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/developer/data/dependency_parsers.dart';
import 'package:storage_keeper/features/developer/domain/dependency_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

void main() {
  group('DependencyParsers.detectDependencyFiles', () {
    test('detects Flutter, Node (pnpm/yarn/npm), Rust, Go, Python, and Java', () {
      final flutter = DependencyParsers.detectDependencyFiles(
        ecosystem: ProjectType.flutterDart,
        entryNames: const ['pubspec.yaml', 'pubspec.lock'],
        isFlutterProject: true,
      );
      expect(flutter.manifestFile, 'pubspec.yaml');
      expect(flutter.lockFile, 'pubspec.lock');
      expect(flutter.packageManagerLabel, 'flutter pub');

      final pnpm = DependencyParsers.detectDependencyFiles(
        ecosystem: ProjectType.node,
        entryNames: const ['package.json', 'pnpm-lock.yaml'],
      );
      expect(pnpm.manifestFile, 'package.json');
      expect(pnpm.lockFile, 'pnpm-lock.yaml');
      expect(pnpm.packageManagerLabel, 'pnpm');

      final rust = DependencyParsers.detectDependencyFiles(
        ecosystem: ProjectType.rust,
        entryNames: const ['Cargo.toml', 'Cargo.lock'],
      );
      expect(rust.manifestFile, 'Cargo.toml');
      expect(rust.lockFile, 'Cargo.lock');
      expect(rust.packageManagerLabel, 'cargo');

      final go = DependencyParsers.detectDependencyFiles(
        ecosystem: ProjectType.go,
        entryNames: const ['go.mod', 'go.sum'],
      );
      expect(go.manifestFile, 'go.mod');
      expect(go.lockFile, 'go.sum');

      final uv = DependencyParsers.detectDependencyFiles(
        ecosystem: ProjectType.python,
        entryNames: const ['pyproject.toml', 'uv.lock'],
      );
      expect(uv.manifestFile, 'pyproject.toml');
      expect(uv.lockFile, 'uv.lock');
      expect(uv.packageManagerLabel, 'uv');

      final maven = DependencyParsers.detectDependencyFiles(
        ecosystem: ProjectType.java,
        entryNames: const ['pom.xml'],
      );
      expect(maven.manifestFile, 'pom.xml');
      expect(maven.packageManagerLabel, 'maven');
    });
  });

  group('DependencyParsers.classifyVersionChange', () {
    test('classifies patch, minor, major, none, and unknown', () {
      expect(
        DependencyParsers.classifyVersionChange('1.2.3', '1.2.4'),
        UpdateSeverity.patch,
      );
      expect(
        DependencyParsers.classifyVersionChange('1.2.3', '1.3.0'),
        UpdateSeverity.minor,
      );
      expect(
        DependencyParsers.classifyVersionChange('1.2.3', '2.0.0'),
        UpdateSeverity.major,
      );
      expect(
        DependencyParsers.classifyVersionChange('v1.2.3', 'v1.2.3'),
        UpdateSeverity.none,
      );
      expect(
        DependencyParsers.classifyVersionChange('invalid', '2.0.0'),
        UpdateSeverity.unknown,
      );
    });
  });

  group('Saved sample CLI output parsers', () {
    test('parses pub outdated --json sample output', () {
      const sample = '''
{
  "packages": [
    {
      "package": "http",
      "kind": "direct",
      "current": {"version": "0.13.6"},
      "upgradable": {"version": "0.13.6"},
      "resolvable": {"version": "1.2.2"},
      "latest": {"version": "1.2.2"}
    },
    {
      "package": "path",
      "kind": "transitive",
      "current": {"version": "1.9.0"},
      "upgradable": {"version": "1.9.1"},
      "resolvable": {"version": "1.9.1"},
      "latest": {"version": "1.9.1"}
    }
  ]
}
''';
      final deps = DependencyParsers.parsePubOutdatedJson(sample);
      expect(deps, hasLength(2));
      expect(deps[0].name, 'http');
      expect(deps[0].currentVersion, '0.13.6');
      expect(deps[0].wantedVersion, '0.13.6');
      expect(deps[0].latestVersion, '1.2.2');
      expect(deps[0].updateSeverity, UpdateSeverity.major);
      expect(deps[0].isDirect, isTrue);

      expect(deps[1].name, 'path');
      expect(deps[1].updateSeverity, UpdateSeverity.patch);
      expect(deps[1].isDirect, isFalse);
    });

    test('parses npm outdated --json, npm audit --json, and npm ls --json', () {
      const outdatedSample = '''
{
  "lodash": {
    "current": "4.17.20",
    "wanted": "4.17.21",
    "latest": "4.17.21",
    "type": "dependencies"
  },
  "express": {
    "current": "4.18.2",
    "wanted": "4.19.2",
    "latest": "5.0.0",
    "type": "dependencies"
  }
}
''';
      final outdated = DependencyParsers.parseNpmOutdatedJson(outdatedSample);
      expect(outdated, hasLength(2));
      expect(outdated[0].updateSeverity, UpdateSeverity.patch);
      expect(outdated[1].updateSeverity, UpdateSeverity.major);

      const auditSample = '''
{
  "vulnerabilities": {
    "lodash": {
      "name": "lodash",
      "severity": "high",
      "fixAvailable": {"name": "lodash", "version": "4.17.21"},
      "via": [
        {
          "source": 1065,
          "name": "lodash",
          "title": "Command Injection in lodash",
          "url": "https://github.com/advisories/GHSA-35jh-r3h4-6jhm",
          "severity": "high",
          "range": "<4.17.21"
        }
      ]
    }
  }
}
''';
      final advisories = DependencyParsers.parseNpmAuditJson(auditSample);
      expect(advisories, hasLength(1));
      expect(advisories.first.id, 'NPM-1065');
      expect(advisories.first.packageName, 'lodash');
      expect(advisories.first.severity, AdvisorySeverity.high);
      expect(advisories.first.patchedVersion, '4.17.21');

      const lsSample = '''
{
  "dependencies": {
    "lodash": {"version": "4.17.20", "license": "MIT"},
    "express": {"version": "4.18.2", "license": "MIT"}
  }
}
''';
      final licenses = DependencyParsers.parseNpmLsJson(lsSample);
      expect(licenses['lodash']?.license, 'MIT');
      expect(licenses['express']?.version, '4.18.2');
    });

    test('parses cargo outdated, cargo audit, and cargo metadata samples', () {
      const outdatedSample = '''
{
  "crate_name": "fast-indexer",
  "dependencies": [
    {
      "name": "serde",
      "project": "1.0.190",
      "compat": "1.0.210",
      "latest": "1.0.210"
    },
    {
      "name": "tokio",
      "project": "1.35.0",
      "compat": "1.40.0",
      "latest": "1.40.0"
    }
  ]
}
''';
      final deps = DependencyParsers.parseCargoOutdatedJson(outdatedSample);
      expect(deps, hasLength(2));
      expect(deps[0].updateSeverity, UpdateSeverity.patch);
      expect(deps[1].updateSeverity, UpdateSeverity.minor);

      const auditSample = '''
{
  "vulnerabilities": {
    "list": [
      {
        "advisory": {
          "id": "RUSTSEC-2024-0001",
          "package": "tokio",
          "title": "Use-after-free in runtime",
          "severity": "critical",
          "url": "https://rustsec.org/advisories/RUSTSEC-2024-0001"
        },
        "package": {"name": "tokio", "version": "1.35.0"},
        "versions": {"patched": [">=1.36.0"]}
      }
    ]
  }
}
''';
      final advisories = DependencyParsers.parseCargoAuditJson(auditSample);
      expect(advisories, hasLength(1));
      expect(advisories.first.id, 'RUSTSEC-2024-0001');
      expect(advisories.first.severity, AdvisorySeverity.critical);
      expect(advisories.first.patchedVersion, '>=1.36.0');

      const metadataSample = '''
{
  "packages": [
    {"name": "serde", "version": "1.0.190", "license": "MIT OR Apache-2.0"}
  ]
}
''';
      final meta = DependencyParsers.parseCargoMetadataJson(metadataSample);
      expect(meta['serde']?.license, 'MIT OR Apache-2.0');
    });

    test('parses go list -m -u -json and govulncheck -json samples', () {
      const goListSample = '''
{
  "Path": "example.com/metrics-collector",
  "Main": true
}
{
  "Path": "github.com/gin-gonic/gin",
  "Version": "v1.9.1",
  "Update": {"Path": "github.com/gin-gonic/gin", "Version": "v1.10.0"}
}
{
  "Path": "golang.org/x/net",
  "Version": "v0.21.0",
  "Indirect": true
}
''';
      final deps = DependencyParsers.parseGoListOutdatedJson(goListSample);
      expect(deps, hasLength(2));
      expect(deps[0].name, 'github.com/gin-gonic/gin');
      expect(deps[0].updateSeverity, UpdateSeverity.minor);
      expect(deps[0].isDirect, isTrue);
      expect(deps[1].isDirect, isFalse);
      expect(deps[1].updateSeverity, UpdateSeverity.none);

      const vulnSample = '''
{
  "osv": {
    "id": "GO-2024-2687",
    "summary": "HTTP/2 CONTINUATION flood",
    "affected": [{"package": {"name": "golang.org/x/net"}}]
  }
}
{
  "finding": {"osv": "GO-2024-2687"}
}
''';
      final vulns = DependencyParsers.parseGovulncheckJson(vulnSample);
      expect(vulns, hasLength(1));
      expect(vulns.first.id, 'GO-2024-2687');
      expect(vulns.first.packageName, 'golang.org/x/net');
    });

    test('parses pip outdated, pip-audit, and maven updates samples', () {
      const pipSample = '''
[
  {"name": "requests", "version": "2.31.0", "latest_version": "2.32.3"},
  {"name": "urllib3", "version": "1.26.18", "latest_version": "2.2.2"}
]
''';
      final pipDeps = DependencyParsers.parsePipOutdatedJson(pipSample);
      expect(pipDeps, hasLength(2));
      expect(pipDeps[0].updateSeverity, UpdateSeverity.minor);
      expect(pipDeps[1].updateSeverity, UpdateSeverity.major);

      const pipAuditSample = '''
{
  "dependencies": [
    {
      "name": "requests",
      "version": "2.31.0",
      "vulns": [
        {
          "id": "PYSEC-2024-123",
          "description": "Cert verification issue",
          "severity": "moderate",
          "fix_versions": ["2.32.0"]
        }
      ]
    }
  ]
}
''';
      final pipVulns = DependencyParsers.parsePipAuditJson(pipAuditSample);
      expect(pipVulns, hasLength(1));
      expect(pipVulns.first.id, 'PYSEC-2024-123');
      expect(pipVulns.first.severity, AdvisorySeverity.moderate);

      const mavenSample = '''
[INFO] The following dependencies in Dependencies have newer versions:
[INFO]   com.google.guava:guava ........................ 32.1.3-jre -> 33.2.1-jre
''';
      final mavenDeps = DependencyParsers.parseMavenOutdatedOutput(mavenSample);
      expect(mavenDeps, hasLength(1));
      expect(mavenDeps.first.name, 'com.google.guava:guava');
      expect(mavenDeps.first.updateSeverity, UpdateSeverity.major);
    });

    test('checks dirty status and builds sanitized update branch names', () {
      expect(DependencyParsers.isWorkingTreeDirty(''), isFalse);
      expect(DependencyParsers.isWorkingTreeDirty(' M pubspec.yaml\n'), isTrue);
      expect(
        DependencyParsers.buildUpdateBranchName('@scope/pkg', '1.2.3'),
        'chore/update-scope-pkg-1.2.3',
      );
    });
  });
}
