import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/updates/data/developer_toolchain_parsers.dart';
import 'package:storage_keeper/features/updates/data/developer_toolchain_service.dart';
import 'package:storage_keeper/features/updates/data/local_update_service.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/ui/update_list_tile.dart';

class _FakeUpdateCommandRunner implements UpdateCommandRunner {
  final List<String> executedCommands = <String>[];

  @override
  Future<CommandOutput> run(String executable, List<String> arguments) async {
    final cmd = '$executable ${arguments.join(' ')}';
    executedCommands.add(cmd);

    if (executable.endsWith('flutter') &&
        arguments.contains('--version')) {
      return const CommandOutput(
        exitCode: 0,
        stdout: '{"frameworkVersion":"3.50.3","channel":"stable","dartSdkVersion":"3.11.0","flutterRoot":"/opt/flutter","frameworkRevision":"aaaa1111"}',
        stderr: '',
      );
    }
    if (executable == 'git' && arguments.contains('ls-remote')) {
      return const CommandOutput(
        exitCode: 0,
        stdout: 'bbbb222233334444\trefs/heads/stable\n',
        stderr: '',
      );
    }
    if (executable == 'bash' &&
        arguments.any((a) => a.contains('NVM_DIR'))) {
      return const CommandOutput(
        exitCode: 0,
        stdout: 'MANAGER=nvm\nCURRENT=v20.18.0\nREMOTE=v22.11.0\n',
        stderr: '',
      );
    }
    if (executable == 'rustup' && arguments.contains('check')) {
      return const CommandOutput(
        exitCode: 0,
        stdout:
            'stable-x86_64-unknown-linux-gnu - Update available : 1.82.0 (f6e511eec 2024-10-15) -> 1.83.0 (90b35a623 2024-11-26)\n',
        stderr: '',
      );
    }
    if (executable == 'npm' && arguments.contains('outdated')) {
      return const CommandOutput(
        exitCode: 1,
        stdout: '{"typescript":{"current":"5.6.2","wanted":"5.7.2","latest":"5.7.2"}}',
        stderr: '',
      );
    }
    return const CommandOutput(
      exitCode: 1,
      stdout: '',
      stderr: '',
      executableMissing: true,
    );
  }

  @override
  Future<CommandOutput> runStreaming(
    String executable,
    List<String> arguments, {
    void Function(String line)? onLine,
    Duration timeout = const Duration(minutes: 20),
  }) async {
    final cmd = '$executable ${arguments.join(' ')}';
    executedCommands.add(cmd);
    onLine?.call('Updating via $cmd');
    return const CommandOutput(
      exitCode: 0,
      stdout: 'Updated successfully',
      stderr: '',
    );
  }
}

void main() {
  test('DeveloperToolchainParsers parses Flutter, Node/nvm, Rust, and npm globals with release & rollback notes', () {
    final flutterInfo = DeveloperToolchainParsers.parseFlutterVersionMachine(
      '{"frameworkVersion":"3.50.3","channel":"stable","dartSdkVersion":"3.11.0 (stable)","flutterRoot":"/home/dev/flutter","frameworkRevision":"1111aaaa"}',
    );
    expect(flutterInfo, isNotNull);
    final flutterUpdate = DeveloperToolchainParsers.buildFlutterUpdate(
      flutterInfo!,
      remoteHash: '2222bbbb3333cccc',
    );
    expect(flutterUpdate, isNotNull);
    expect(flutterUpdate!.source, UpdateSource.developer);
    expect(flutterUpdate.releaseNotes, contains('Flutter framework'));
    expect(flutterUpdate.rollbackNote, contains('git -C "/home/dev/flutter" checkout'));

    final nodeUpdate = DeveloperToolchainParsers.parseNodeManagerCheck(
      'MANAGER=nvm\nCURRENT=v20.18.0\nREMOTE=v22.11.0\n',
    );
    expect(nodeUpdate, isNotNull);
    expect(nodeUpdate!.packageName, 'node-nvm');
    expect(nodeUpdate.rollbackNote, contains('nvm use v20.18.0'));

    final rustUpdates = DeveloperToolchainParsers.parseRustupCheck(
      'stable-x86_64-unknown-linux-gnu - Update available : 1.82.0 -> 1.83.0',
    );
    expect(rustUpdates, hasLength(1));
    expect(rustUpdates.first.packageName, 'rustup:stable-x86_64-unknown-linux-gnu');
    expect(rustUpdates.first.rollbackNote, contains('rustup toolchain install 1.82.0'));

    final npmUpdates = DeveloperToolchainParsers.parseNpmGlobalOutdated(
      '{"typescript":{"current":"5.6.2","latest":"5.7.2"}}',
    );
    expect(npmUpdates, hasLength(1));
    expect(npmUpdates.first.packageName, 'npm-global:typescript');
    expect(npmUpdates.first.rollbackNote, contains('npm install -g typescript@5.6.2'));
  });

  test('LocalUpdateService checks and installs developer toolchains without pkexec', () async {
    final db = AppDatabase.openInMemory();
    addTearDown(db.close);
    final settings = DefaultSettingsService(SqliteSettingsRepository(db));
    final runner = _FakeUpdateCommandRunner();
    final service = LocalUpdateService(
      settingsService: settings,
      commandRunner: runner,
      developerToolchainService: DeveloperToolchainService(commandRunner: runner),
    );

    final snapshot = await service.checkForUpdates();
    final devUpdates = snapshot.updates
        .where((u) => u.source == UpdateSource.developer)
        .toList();
    expect(devUpdates, hasLength(4));

    final result = await service.installUpdates(devUpdates);
    expect(result.isSuccess, isTrue);
    expect(result.succeededIds, hasLength(4));
    expect(runner.executedCommands.any((c) => c.startsWith('pkexec')), isFalse);
    expect(runner.executedCommands.any((c) => c.contains('rustup update')), isTrue);
    expect(runner.executedCommands.any((c) => c.contains('npm install -g typescript@5.7.2')), isTrue);
  });

  testWidgets('UpdateListTile renders Dev Toolchain badge, release notes, and rollback note', (tester) async {
    const update = PendingUpdate(
      id: 'developer:rustup:stable',
      name: 'Rust Toolchain (stable)',
      packageName: 'rustup:stable',
      source: UpdateSource.developer,
      currentVersion: '1.82.0',
      newVersion: '1.83.0',
      releaseNotes: 'Rust compiler and Cargo update.',
      releaseNotesUrl: 'https://releases.rs/',
      rollbackNote: 'Safe rollback: rustup toolchain install 1.82.0',
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: UpdateListTile(update: update),
        ),
      ),
    );

    expect(find.text('Dev Toolchain'), findsOneWidget);
    expect(find.textContaining('Release notes: Rust compiler'), findsOneWidget);
    expect(find.textContaining('Safe rollback: rustup toolchain install 1.82.0'), findsOneWidget);
  });
}
