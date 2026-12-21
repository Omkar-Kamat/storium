/// Parsed output from `git status --porcelain=v2 --branch`.
class ParsedGitStatus {
  /// Creates a [ParsedGitStatus].
  const ParsedGitStatus({
    required this.branch,
    required this.uncommittedCount,
    required this.unpushedCommits,
    required this.commitsBehind,
  });

  /// Checked-out branch name, or a descriptive `HEAD` state.
  final String branch;

  /// Number of modified, staged, or untracked entries.
  final int uncommittedCount;

  /// Commits ahead of upstream.
  final int unpushedCommits;

  /// Commits behind upstream.
  final int commitsBehind;
}

/// Parsed primary remote information from `git remote -v`.
class ParsedGitRemote {
  /// Creates a [ParsedGitRemote].
  const ParsedGitRemote({
    required this.name,
    required this.url,
  });

  /// Remote name (e.g. `origin`).
  final String name;

  /// Remote URL or local path.
  final String url;
}

/// Pure-Dart parsers for local `git` CLI output.
abstract final class GitStatusParser {
  /// Parses the stdout of `git status --porcelain=v2 --branch`.
  static ParsedGitStatus parseStatusPorcelainV2(String stdout) {
    var branch = 'HEAD';
    var uncommittedCount = 0;
    var ahead = 0;
    var behind = 0;

    final lines = stdout.split('\n');
    for (final rawLine in lines) {
      final line = rawLine.trimRight();
      if (line.isEmpty) {
        continue;
      }
      if (line.startsWith('# ')) {
        if (line.startsWith('# branch.head ')) {
          final rawHead = line.substring('# branch.head '.length).trim();
          if (rawHead == '(detached)') {
            branch = 'HEAD (detached)';
          } else if (rawHead == '(initial)') {
            branch = 'HEAD (unborn)';
          } else if (rawHead.isNotEmpty) {
            branch = rawHead;
          }
        } else if (line.startsWith('# branch.ab ')) {
          final abPart = line.substring('# branch.ab '.length).trim();
          for (final token in abPart.split(RegExp(r'\s+'))) {
            if (token.startsWith('+')) {
              ahead = int.tryParse(token.substring(1)) ?? 0;
            } else if (token.startsWith('-')) {
              behind = int.tryParse(token.substring(1)) ?? 0;
            }
          }
        }
        continue;
      }
      uncommittedCount += 1;
    }

    return ParsedGitStatus(
      branch: branch,
      uncommittedCount: uncommittedCount,
      unpushedCommits: ahead,
      commitsBehind: behind,
    );
  }

  /// Parses `git log -1 --format=%ct` into a local [DateTime], or `null`.
  static DateTime? parseLastCommitTimestamp(String stdout) {
    final trimmed = stdout.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final seconds = int.tryParse(trimmed);
    if (seconds == null || seconds <= 0) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(
      seconds * 1000,
      isUtc: true,
    ).toLocal();
  }

  /// Parses `git remote -v` and returns `origin` if present, or the first remote.
  static ParsedGitRemote? parsePrimaryRemote(String stdout) {
    ParsedGitRemote? firstRemote;
    for (final rawLine in stdout.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final match = RegExp(r'^(\S+)\s+(\S+)(?:\s+\((fetch|push)\))?$')
          .firstMatch(line);
      if (match == null) {
        continue;
      }
      final name = match.group(1)!;
      final url = match.group(2)!;
      final candidate = ParsedGitRemote(name: name, url: url);
      firstRemote ??= candidate;
      if (name == 'origin') {
        return candidate;
      }
    }
    return firstRemote;
  }
}
