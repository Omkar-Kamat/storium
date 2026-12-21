import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/developer/data/docker_inspector.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';

class _FakeDockerRunner implements DockerCommandRunner {
  _FakeDockerRunner(this.responses);

  final Map<String, DockerCommandResult> responses;
  final List<List<String>> calls = <List<String>>[];

  @override
  Future<DockerCommandResult> run(List<String> args) async {
    calls.add(args);
    final key = args.isEmpty ? '' : args.first;
    return responses[key] ??
        const DockerCommandResult(exitCode: 0, stdout: '', stderr: '');
  }
}

void main() {
  group('DockerInspector parsers', () {
    test('parseDockerSize handles B, kB, MB, MiB, GB, GiB', () {
      expect(DockerInspector.parseDockerSize('0B'), 0);
      expect(DockerInspector.parseDockerSize('12.5kB'), 12500);
      expect(DockerInspector.parseDockerSize('100MB'), 100000000);
      expect(DockerInspector.parseDockerSize('1.5GB'), 1500000000);
      expect(DockerInspector.parseDockerSize('2GiB'), 2 * 1024 * 1024 * 1024);
    });

    test('parseContainers, parseImages, parseVolumes produce Docker CLI commands',
        () {
      final containers = DockerInspector.parseContainers(
        'abc123\told-web\tnginx:1.25\t24.5MB (virtual 180MB)\n',
      );
      expect(containers, hasLength(1));
      expect(containers.first.kind, DeveloperArtifactKind.dockerContainer);
      expect(containers.first.dockerCommandPreview, 'docker rm abc123');
      expect(containers.first.sizeBytes, 24500000);

      final images = DockerInspector.parseImages(
        'img1\tubuntu:22.04\t77.8MB\nimg1\tubuntu:latest\t77.8MB\n',
      );
      expect(images, hasLength(1));
      expect(images.first.dockerCommandPreview, 'docker rmi img1');

      final volumes = DockerInspector.parseVolumes('orphaned_vol_1\n');
      expect(volumes, hasLength(1));
      expect(
        volumes.first.dockerCommandPreview,
        'docker volume rm orphaned_vol_1',
      );
    });

    test('inspect returns daemon-stopped summary when version fails', () async {
      final runner = _FakeDockerRunner(<String, DockerCommandResult>{
        'version': const DockerCommandResult(
          exitCode: 1,
          stdout: '',
          stderr: 'Cannot connect to the Docker daemon',
        ),
      });
      final inspector = DockerInspector(runner: runner);

      final summary = await inspector.inspect();
      expect(summary.isInstalled, isTrue);
      expect(summary.isDaemonRunning, isFalse);
      expect(summary.items, isEmpty);
      expect(summary.errorMessage, contains('Cannot connect'));
    });

    test('inspect collects containers, images, and volumes and removes item',
        () async {
      final runner = _FakeDockerRunner(<String, DockerCommandResult>{
        'version': const DockerCommandResult(
          exitCode: 0,
          stdout: '27.3.1',
          stderr: '',
        ),
        'ps': const DockerCommandResult(
          exitCode: 0,
          stdout: 'c1\texited_app\tnode:20\t10MB\n',
          stderr: '',
        ),
        'images': const DockerCommandResult(
          exitCode: 0,
          stdout: 'i1\tnode:20\t1.1GB\n',
          stderr: '',
        ),
        'volume': const DockerCommandResult(
          exitCode: 0,
          stdout: 'unused_pgdata\n',
          stderr: '',
        ),
      });
      final inspector = DockerInspector(runner: runner);

      final summary = await inspector.inspect();
      expect(summary.isInstalled, isTrue);
      expect(summary.isDaemonRunning, isTrue);
      expect(summary.items, hasLength(3));

      await inspector.removeItem(summary.items.first);
      expect(runner.calls.last, <String>['rm', 'c1']);
    });
  });
}
