import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/updates/data/update_parsers.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

void main() {
  group('UpdateParsers.parseAptUpgradable', () {
    test('parses packages, security flags, versions, and restart markers', () {
      const sample = '''
Listing...
curl/resolute-updates,resolute-security 8.18.0-1ubuntu2.9 amd64 [upgradable from: 8.18.0-1ubuntu2.8]
google-chrome-stable/stable 159.0.8154.112-1 amd64 [upgradable from: 159.0.8154.107-1]
linux-image-6.14.0-15-generic/resolute-updates,resolute-security 6.14.0-15.15 amd64 [upgradable from: 6.14.0-14.14]
vim/resolute-updates 2:9.1.0-1ubuntu1 amd64 [upgradable from: 2:9.1.0-1]
''';

      final updates = UpdateParsers.parseAptUpgradable(
        sample,
        rebootRequiredPackages: const {'vim'},
      );

      expect(updates, hasLength(4));

      expect(updates[0].packageName, 'curl');
      expect(updates[0].source, UpdateSource.system);
      expect(updates[0].currentVersion, '8.18.0-1ubuntu2.8');
      expect(updates[0].newVersion, '8.18.0-1ubuntu2.9');
      expect(updates[0].isSecurity, isTrue);
      expect(updates[0].requiresRestart, isFalse);

      expect(updates[1].packageName, 'google-chrome-stable');
      expect(updates[1].isSecurity, isFalse);
      expect(updates[1].requiresRestart, isFalse);

      expect(updates[2].packageName, 'linux-image-6.14.0-15-generic');
      expect(updates[2].isSecurity, isTrue);
      expect(updates[2].requiresRestart, isTrue);

      expect(updates[3].packageName, 'vim');
      expect(updates[3].requiresRestart, isTrue);
    });

    test('returns empty list for header-only or empty output', () {
      expect(UpdateParsers.parseAptUpgradable('Listing... Done\n'), isEmpty);
      expect(UpdateParsers.parseAptUpgradable(''), isEmpty);
    });
  });

  group('UpdateParsers.parseAptCacheSizes', () {
    test('extracts candidate byte sizes and skips installed-only stanzas', () {
      const sample = '''
Package: curl
Version: 8.18.0-1ubuntu2.9
Size: 272434

Package: curl
Version: 8.18.0-1ubuntu2.8
Status: install ok installed

Package: vim
Version: 2:9.1.0-1ubuntu1
Size: 1843200
''';

      final sizes = UpdateParsers.parseAptCacheSizes(sample);
      expect(sizes['curl'], 272434);
      expect(sizes['vim'], 1843200);
    });
  });

  group('UpdateParsers Snap parsing', () {
    test('parses snap list and snap refresh --list outputs', () {
      const snapListSample = '''
Name                     Version                         Rev   Tracking       Publisher     Notes
core24                   20261001                        2300  latest/stable  canonical**   base
firefox                  161.0.0-1                       9300  latest/stable  mozilla**     -
''';
      const snapRefreshSample = '''
Name                     Version                         Rev   Size    Publisher    Notes
core24                   20261106                        2322  70.1MB  canonical**  base
firefox                  162.0.1-1                       9362  313MB   mozilla**    -
''';

      final installed = UpdateParsers.parseSnapList(snapListSample);
      final updates = UpdateParsers.parseSnapRefreshList(
        snapRefreshSample,
        installedVersions: installed,
      );

      expect(updates, hasLength(2));

      expect(updates[0].packageName, 'core24');
      expect(updates[0].source, UpdateSource.snap);
      expect(updates[0].currentVersion, '20261001');
      expect(updates[0].newVersion, '20261106');
      expect(updates[0].sizeBytes, 70100000);
      expect(updates[0].requiresRestart, isTrue);

      expect(updates[1].packageName, 'firefox');
      expect(updates[1].currentVersion, '161.0.0-1');
      expect(updates[1].newVersion, '162.0.1-1');
      expect(updates[1].sizeBytes, 313000000);
      expect(updates[1].requiresRestart, isFalse);
      expect(updates[1].notes, 'mozilla**');
    });

    test('handles All snaps up to date message', () {
      expect(
        UpdateParsers.parseSnapRefreshList('All snaps up to date.\n'),
        isEmpty,
      );
    });
  });

  group('UpdateParsers Flatpak parsing', () {
    test('parses flatpak list and remote-ls --updates with NBSP sizes', () {
      const flatpakListSample =
          'com.discordapp.Discord\t0.0.88\tstable\n'
          'org.freedesktop.Platform\t\t25.08\n';
      const flatpakUpdatesSample =
          'com.discordapp.Discord\tDiscord\t0.0.89\tstable\t253.1\u00A0MB\t598.7\u00A0MB\n'
          'org.freedesktop.Platform\tfreedesktop platform\t\t25.08\t260.3\u00A0MB\t671.2\u00A0MB\n';

      final installed = UpdateParsers.parseFlatpakList(flatpakListSample);
      final updates = UpdateParsers.parseFlatpakUpdates(
        flatpakUpdatesSample,
        installedVersions: installed,
      );

      expect(updates, hasLength(2));

      expect(updates[0].name, 'Discord');
      expect(updates[0].packageName, 'com.discordapp.Discord');
      expect(updates[0].source, UpdateSource.flatpak);
      expect(updates[0].currentVersion, '0.0.88');
      expect(updates[0].newVersion, '0.0.89');
      expect(updates[0].sizeBytes, 253100000);
      expect(updates[0].notes, 'Branch: stable');

      expect(updates[1].name, 'freedesktop platform');
      expect(updates[1].currentVersion, '25.08');
      expect(updates[1].newVersion, '25.08');
      expect(updates[1].sizeBytes, 260300000);
    });
  });

  group('UpdateParsers.parseSizeToBytes', () {
    test('parses decimal and binary units and rejects invalid inputs', () {
      expect(UpdateParsers.parseSizeToBytes('512 B'), 512);
      expect(UpdateParsers.parseSizeToBytes('83.6\u00A0kB'), 83600);
      expect(UpdateParsers.parseSizeToBytes('1.93GB'), 1930000000);
      expect(UpdateParsers.parseSizeToBytes('10 MiB'), 10 * 1024 * 1024);
      expect(UpdateParsers.parseSizeToBytes('-'), isNull);
      expect(UpdateParsers.parseSizeToBytes('?'), isNull);
      expect(UpdateParsers.parseSizeToBytes(''), isNull);
    });
  });
}
