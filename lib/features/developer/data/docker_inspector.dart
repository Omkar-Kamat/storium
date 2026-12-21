import 'dart:async';
import 'dart:io';

import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';

/// Result of running a local Docker CLI command.
class DockerCommandResult {
  /// Creates a [DockerCommandResult].
  const DockerCommandResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  /// Exit code returned by the `docker` process.
  final int exitCode;

  /// Standard output.
  final String stdout;

  /// Standard error.
  final String stderr;
}

/// Abstraction over `docker` CLI execution for unit testing.
abstract interface class DockerCommandRunner {
  /// Runs `docker` with [args] and returns the result.
  Future<DockerCommandResult> run(List<String> args);
}

/// Default [DockerCommandRunner] backed by `Process.run('docker', args)`.
class LocalDockerCommandRunner implements DockerCommandRunner {
  /// Creates a [LocalDockerCommandRunner].
  const LocalDockerCommandRunner();

  @override
  Future<DockerCommandResult> run(List<String> args) async {
    try {
      final result =
          await Process.run('docker', args).timeout(const Duration(seconds: 30));
      return DockerCommandResult(
        exitCode: result.exitCode,
        stdout: result.stdout as String? ?? '',
        stderr: result.stderr as String? ?? '',
      );
    } on TimeoutException {
      return const DockerCommandResult(
        exitCode: -1,
        stdout: '',
        stderr: 'Docker command timed out.',
      );
    }
  }
}

/// Inspects and parses local Docker containers, images, and volumes using
/// Docker's own CLI commands.
class DockerInspector {
  /// Creates a [DockerInspector].
  const DockerInspector({
    DockerCommandRunner? runner,
  }) : _runner = runner ?? const LocalDockerCommandRunner();

  final DockerCommandRunner _runner;

  /// Runs read-only Docker inspection commands and returns a [DockerSummary].
  Future<DockerSummary> inspect() async {
    try {
      final versionResult = await _runner.run(<String>[
        'version',
        '--format',
        '{{.Server.Version}}',
      ]);
      if (versionResult.exitCode != 0) {
        final msg = versionResult.stderr.trim();
        return DockerSummary(
          isInstalled: true,
          isDaemonRunning: false,
          items: const <GlobalCacheItem>[],
          errorMessage: msg.isEmpty
              ? 'Docker daemon is not running.'
              : msg,
        );
      }
    } on ProcessException {
      return const DockerSummary(
        isInstalled: false,
        isDaemonRunning: false,
        items: <GlobalCacheItem>[],
        errorMessage: 'Docker is not installed on this system.',
      );
    }

    final items = <GlobalCacheItem>[];

    // 1. Stopped / exited containers.
    final psResult = await _runner.run(<String>[
      'ps',
      '-a',
      '--filter',
      'status=exited',
      '--filter',
      'status=created',
      '--format',
      '{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Size}}',
    ]);
    if (psResult.exitCode == 0) {
      items.addAll(parseContainers(psResult.stdout));
    }

    // 2. Local Docker images.
    final imagesResult = await _runner.run(<String>[
      'images',
      '--format',
      '{{.ID}}\t{{.Repository}}:{{.Tag}}\t{{.Size}}',
    ]);
    if (imagesResult.exitCode == 0) {
      items.addAll(parseImages(imagesResult.stdout));
    }

    // 3. Dangling / unused Docker volumes.
    final volumesResult = await _runner.run(<String>[
      'volume',
      'ls',
      '--filter',
      'dangling=true',
      '--format',
      '{{.Name}}',
    ]);
    if (volumesResult.exitCode == 0) {
      items.addAll(parseVolumes(volumesResult.stdout));
    }

    return DockerSummary(
      isInstalled: true,
      isDaemonRunning: true,
      items: items,
    );
  }

  /// Executes Docker's own removal command for [item].
  Future<DockerCommandResult> removeItem(GlobalCacheItem item) async {
    if (!item.isDocker || item.dockerCommand != 'docker') {
      throw ArgumentError('Item ${item.id} is not a Docker resource.');
    }
    if (item.dockerArgs.isEmpty ||
        item.dockerArgs.any((arg) => arg.startsWith('-'))) {
      throw ArgumentError('Invalid Docker arguments for ${item.id}.');
    }
    return _runner.run(item.dockerArgs);
  }

  /// Parses tab-separated output of `docker ps -a --format ...`.
  static List<GlobalCacheItem> parseContainers(String output) {
    final items = <GlobalCacheItem>[];
    for (final rawLine in output.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final parts = line.split('\t');
      if (parts.length < 4) {
        continue;
      }
      final id = parts[0].trim();
      final name = parts[1].trim();
      final image = parts[2].trim();
      final sizeBytes = parseDockerSize(parts[3]);

      items.add(
        GlobalCacheItem(
          id: 'docker-container-$id',
          name: 'Container: $name ($image)',
          categoryLabel: 'Docker',
          path: id,
          kind: DeveloperArtifactKind.dockerContainer,
          sizeBytes: sizeBytes,
          lastActivity: null,
          rebuildCommand: 'Recreate container with `docker run $image`',
          dockerCommand: 'docker',
          dockerArgs: <String>['rm', id],
        ),
      );
    }
    return items;
  }

  /// Parses tab-separated output of `docker images --format ...`.
  static List<GlobalCacheItem> parseImages(String output) {
    final items = <GlobalCacheItem>[];
    final seenIds = <String>{};
    for (final rawLine in output.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final parts = line.split('\t');
      if (parts.length < 3) {
        continue;
      }
      final id = parts[0].trim();
      if (!seenIds.add(id)) {
        continue;
      }
      final tag = parts[1].trim();
      final sizeBytes = parseDockerSize(parts[2]);

      items.add(
        GlobalCacheItem(
          id: 'docker-image-$id',
          name: 'Image: $tag',
          categoryLabel: 'Docker',
          path: id,
          kind: DeveloperArtifactKind.dockerImage,
          sizeBytes: sizeBytes,
          lastActivity: null,
          rebuildCommand: tag.contains('<none>')
              ? 'Rebuild image with `docker build`'
              : 'Re-download with `docker pull $tag`',
          dockerCommand: 'docker',
          dockerArgs: <String>['rmi', id],
        ),
      );
    }
    return items;
  }

  /// Parses line-separated output of `docker volume ls --format {{.Name}}`.
  static List<GlobalCacheItem> parseVolumes(String output) {
    final items = <GlobalCacheItem>[];
    for (final rawLine in output.split('\n')) {
      final name = rawLine.trim();
      if (name.isEmpty) {
        continue;
      }
      items.add(
        GlobalCacheItem(
          id: 'docker-volume-$name',
          name: 'Unused volume: $name',
          categoryLabel: 'Docker',
          path: name,
          kind: DeveloperArtifactKind.dockerVolume,
          sizeBytes: 0,
          lastActivity: null,
          rebuildCommand: 'Recreated on next `docker compose up` or `docker volume create $name`',
          dockerCommand: 'docker',
          dockerArgs: <String>['volume', 'rm', name],
        ),
      );
    }
    return items;
  }

  /// Parses Docker size strings like `1.25GB`, `420MB`, `12.4kB`, `0B` into bytes.
  static int parseDockerSize(String raw) {
    final cleaned = raw.trim().split(' ').first;
    final match = RegExp(
      r'^([0-9]+(?:\.[0-9]+)?)\s*(B|kB|KB|KiB|MB|MiB|GB|GiB|TB|TiB)$',
    ).firstMatch(cleaned);
    if (match == null) {
      return 0;
    }
    final value = double.tryParse(match.group(1)!) ?? 0;
    final unit = match.group(2)!;
    final multiplier = switch (unit) {
      'B' => 1,
      'kB' || 'KB' => 1000,
      'KiB' => 1024,
      'MB' => 1000 * 1000,
      'MiB' => 1024 * 1024,
      'GB' => 1000 * 1000 * 1000,
      'GiB' => 1024 * 1024 * 1024,
      'TB' => 1000 * 1000 * 1000 * 1000,
      'TiB' => 1024 * 1024 * 1024 * 1024,
      _ => 1,
    };
    return (value * multiplier).round();
  }
}
