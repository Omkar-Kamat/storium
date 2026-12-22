import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/external_drives/data/linux_external_drive_service.dart';
import 'package:storage_keeper/features/external_drives/ui/external_drives_controller.dart';

void main() {
  group('LinuxExternalDriveService', () {
    const sampleProcMounts = '''
/dev/nvme0n1p2 / ext4 rw,relatime 0 0
/dev/nvme0n1p1 /boot/efi vfat rw,relatime 0 0
/dev/nvme0n1p3 /home ext4 rw,relatime 0 0
tmpfs /run tmpfs rw,nosuid,nodev 0 0
/dev/loop0 /snap/core22/123 squashfs ro,nodev,relatime 0 0
/dev/sdb1 /media/rythm/My\\040USB exfat rw,nosuid,nodev,relatime 0 0
/dev/sdc1 /mnt/backup ext4 ro,relatime 0 0
''';

    final sampleLsblk = jsonEncode(<String, Object?>{
      'blockdevices': <Object?>[
        <String, Object?>{
          'name': 'nvme0n1',
          'path': '/dev/nvme0n1',
          'rm': false,
          'ro': false,
          'tran': 'nvme',
          'children': <Object?>[
            <String, Object?>{
              'name': 'nvme0n1p2',
              'path': '/dev/nvme0n1p2',
              'mountpoint': '/',
              'fstype': 'ext4',
              'size': 500000000000,
              'fsavail': 200000000000,
            },
          ],
        },
        <String, Object?>{
          'name': 'sdb',
          'path': '/dev/sdb',
          'rm': true,
          'ro': false,
          'tran': 'usb',
          'children': <Object?>[
            <String, Object?>{
              'name': 'sdb1',
              'path': '/dev/sdb1',
              'mountpoint': '/media/rythm/My USB',
              'label': 'Photos Backup',
              'fstype': 'exfat',
              'size': 64000000000,
              'fsavail': 16000000000,
              'rm': true,
              'ro': false,
            },
          ],
        },
        <String, Object?>{
          'name': 'sdc1',
          'path': '/dev/sdc1',
          'mountpoint': '/mnt/backup',
          'label': '',
          'fstype': 'ext4',
          'size': 128000000000,
          'fsavail': 64000000000,
          'rm': false,
          'ro': true,
        },
      ],
    });

    test('lists only external/removable drives and ignores system mounts', () async {
      final service = LinuxExternalDriveService(
        readProcMounts: () async => sampleProcMounts,
        runLsblk: () async => sampleLsblk,
        directoryExists: (_) => true,
      );

      final drives = await service.listConnectedDrives();
      expect(drives, hasLength(2));

      expect(drives[0].label, 'backup');
      expect(drives[0].mountPath, '/mnt/backup');
      expect(drives[0].isReadOnly, isTrue);

      expect(drives[1].label, 'Photos Backup');
      expect(drives[1].mountPath, '/media/rythm/My USB');
      expect(drives[1].fileSystemType, 'exfat');
      expect(drives[1].totalBytes, 64000000000);
      expect(drives[1].freeBytes, 16000000000);
      expect(drives[1].isReadOnly, isFalse);

      await service.dispose();
    });

    test('checkMountAvailable detects mid-operation disconnect', () async {
      var isMounted = true;
      final service = LinuxExternalDriveService(
        readProcMounts: () async => isMounted ? sampleProcMounts : '/dev/nvme0n1p2 / ext4 rw 0 0\n',
        runLsblk: () async => sampleLsblk,
        directoryExists: (_) => isMounted,
      );

      final ok = await service.checkMountAvailable('/media/rythm/My USB/DCIM');
      expect(ok.isAvailable, isTrue);

      isMounted = false;
      final disconnected = await service.checkMountAvailable('/media/rythm/My USB/DCIM');
      expect(disconnected.isAvailable, isFalse);
      expect(disconnected.reason, isNotNull);

      await service.dispose();
    });

    test('ExternalDrivesController pauses safely when active drive disappears', () async {
      var isMounted = true;
      final service = LinuxExternalDriveService(
        readProcMounts: () async => isMounted ? sampleProcMounts : '/dev/nvme0n1p2 / ext4 rw 0 0\n',
        runLsblk: () async => sampleLsblk,
        directoryExists: (_) => isMounted,
      );
      final controller = ExternalDrivesController(service: service);

      await controller.initialize();
      expect(controller.drives, hasLength(2));

      final usb = controller.drives.firstWhere((d) => d.label == 'Photos Backup');
      controller.setActiveDrive(usb);
      expect(await controller.verifyActiveDriveConnected(), isTrue);
      expect(controller.disconnectedWarning, isNull);

      isMounted = false;
      expect(await controller.verifyActiveDriveConnected(), isFalse);
      expect(controller.disconnectedWarning, contains('Photos Backup'));
      expect(controller.disconnectedWarning, contains('paused safely'));

      controller.clearActiveDrive();
      expect(controller.activeDrive, isNull);
      expect(controller.disconnectedWarning, isNull);

      controller.dispose();
      await service.dispose();
    });
  });
}
