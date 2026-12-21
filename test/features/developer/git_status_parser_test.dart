import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/developer/data/git_status_parser.dart';
import 'package:storage_keeper/features/developer/data/project_type_detector.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

void main() {
  group('GitStatusParser', () {
    test('parses branch, ahead/behind, and uncommitted entries', () {
      const output = '''
# branch.oid abcdef123456
# branch.head feature/test
# branch.upstream origin/feature/test
# branch.ab +3 -2
1 .M N... 100644 100644 100644 hash1 hash2 lib/main.dart
? untracked.txt
''';

      final parsed = GitStatusParser.parseStatusPorcelainV2(output);
      expect(parsed.branch, 'feature/test');
      expect(parsed.unpushedCommits, 3);
      expect(parsed.commitsBehind, 2);
      expect(parsed.uncommittedCount, 2);
    });

    test('parses detached and unborn HEAD states', () {
      const detached = '# branch.head (detached)\n';
      const unborn = '# branch.head (initial)\n';

      expect(
        GitStatusParser.parseStatusPorcelainV2(detached).branch,
        'HEAD (detached)',
      );
      expect(
        GitStatusParser.parseStatusPorcelainV2(unborn).branch,
        'HEAD (unborn)',
      );
    });

    test('parses last commit epoch timestamp', () {
      final parsed = GitStatusParser.parseLastCommitTimestamp('1700000000\n');
      expect(parsed, isNotNull);
      expect(
        parsed!.toUtc(),
        DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000, isUtc: true),
      );
      expect(GitStatusParser.parseLastCommitTimestamp(''), isNull);
    });

    test('prefers origin remote or falls back to first remote', () {
      const withOrigin = '''
upstream\thttps://example.com/up.git (fetch)
upstream\thttps://example.com/up.git (push)
origin\tgit@github.com:user/repo.git (fetch)
origin\tgit@github.com:user/repo.git (push)
''';
      final origin = GitStatusParser.parsePrimaryRemote(withOrigin);
      expect(origin?.name, 'origin');
      expect(origin?.url, 'git@github.com:user/repo.git');

      const withoutOrigin = 'backup\t/tmp/backup.git (fetch)\n';
      final backup = GitStatusParser.parsePrimaryRemote(withoutOrigin);
      expect(backup?.name, 'backup');
      expect(backup?.url, '/tmp/backup.git');
    });
  });

  group('ProjectTypeDetector', () {
    test('detects Flutter/Dart, Node, Rust, Go, Java, Python, and Other', () {
      expect(
        ProjectTypeDetector.detectFromEntries(['pubspec.yaml', 'lib']),
        ProjectType.flutterDart,
      );
      expect(
        ProjectTypeDetector.detectFromEntries(['package.json', 'src']),
        ProjectType.node,
      );
      expect(
        ProjectTypeDetector.detectFromEntries(['Cargo.toml', 'src']),
        ProjectType.rust,
      );
      expect(
        ProjectTypeDetector.detectFromEntries(['go.mod', 'main.go']),
        ProjectType.go,
      );
      expect(
        ProjectTypeDetector.detectFromEntries(['build.gradle.kts', 'src']),
        ProjectType.java,
      );
      expect(
        ProjectTypeDetector.detectFromEntries(['pyproject.toml', 'app']),
        ProjectType.python,
      );
      expect(
        ProjectTypeDetector.detectFromEntries(['README.md']),
        ProjectType.other,
      );
    });
  });
}
