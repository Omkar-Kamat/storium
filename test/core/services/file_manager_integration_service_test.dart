import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/services/file_manager_integration_service.dart';
import 'package:storage_keeper/features/automation/data/headless_cli_parser.dart';

void main() {
  group('LocalFileManagerIntegrationService', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('storium_fm_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('installs and uninstalls Nautilus script and desktop entry', () async {
      final service = LocalFileManagerIntegrationService(
        dataHomeOverride: tempDir.path,
        executablePathOverride: '/usr/local/bin/storage_keeper',
        checkNautilusInstalled: () async => true,
      );

      final before = await service.getStatus();
      expect(before.isSupported, isTrue);
      expect(before.isInstalled, isFalse);

      final installed = await service.install();
      expect(installed.isInstalled, isTrue);

      final scriptFile = File(installed.nautilusScriptPath);
      final desktopFile = File(installed.desktopEntryPath);
      expect(scriptFile.existsSync(), isTrue);
      expect(desktopFile.existsSync(), isTrue);

      final scriptContents = scriptFile.readAsStringSync();
      expect(scriptContents, contains('--open-folder='));
      expect(scriptContents, contains('/usr/local/bin/storage_keeper'));

      final desktopContents = desktopFile.readAsStringSync();
      expect(desktopContents, contains('MimeType=inode/directory;'));
      expect(desktopContents, contains('--open-folder=%f'));

      final afterUninstall = await service.uninstall();
      expect(afterUninstall.isInstalled, isFalse);
      expect(scriptFile.existsSync(), isFalse);
      expect(desktopFile.existsSync(), isFalse);
    });
  });

  group('HeadlessCliParser.parseOpenFolder', () {
    test('parses --open-folder= and --open-folder and file:// URIs', () {
      expect(
        HeadlessCliParser.parseOpenFolder(
          const <String>['--open-folder=/home/rythm/Downloads'],
        ),
        '/home/rythm/Downloads',
      );
      expect(
        HeadlessCliParser.parseOpenFolder(
          const <String>['--open-folder', '/media/rythm/USB'],
        ),
        '/media/rythm/USB',
      );
      expect(
        HeadlessCliParser.parseOpenFolder(
          const <String>['--open-folder=file:///home/rythm/My%20Folder'],
        ),
        '/home/rythm/My Folder',
      );
      expect(
        HeadlessCliParser.parseOpenFolder(const <String>['--minimized']),
        isNull,
      );
    });
  });
}
