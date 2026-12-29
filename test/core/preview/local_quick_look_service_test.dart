import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/preview/data/local_quick_look_service.dart';
import 'package:storage_keeper/core/preview/data/native_open_with_service.dart';
import 'package:storage_keeper/core/preview/data/shared_thumbnail_cache.dart';
import 'package:storage_keeper/core/preview/domain/quick_look_models.dart';
import 'package:storage_keeper/features/media_review/data/media_thumbnail_generator.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('storium_quick_look_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('SharedThumbnailCache (QLK-05)', () {
    test('evicts least recently used entries when maxEntries is exceeded', () {
      final cache = SharedThumbnailCache(
        maxEntries: 2,
        maxTotalBytes: 1024 * 1024,
        thumbnailGenerator: MediaThumbnailGenerator(
          cacheRootPath: '${tempDir.path}/cache',
        ),
      );

      final a = Uint8List.fromList(<int>[1, 2, 3]);
      final b = Uint8List.fromList(<int>[4, 5, 6]);
      final c = Uint8List.fromList(<int>[7, 8, 9]);

      cache.put('/tmp/a.png', a, sizeBytes: 3);
      cache.put('/tmp/b.png', b, sizeBytes: 3);
      // Touch /tmp/a.png so /tmp/b.png becomes LRU.
      expect(cache.get('/tmp/a.png', sizeBytes: 3), equals(a));

      cache.put('/tmp/c.png', c, sizeBytes: 3);

      expect(cache.entryCount, 2);
      expect(cache.get('/tmp/b.png', sizeBytes: 3), isNull);
      expect(cache.get('/tmp/a.png', sizeBytes: 3), equals(a));
      expect(cache.get('/tmp/c.png', sizeBytes: 3), equals(c));
    });

    test('deduplicates concurrent loads and caches result lazily', () async {
      final imgFile = File('${tempDir.path}/sample.png');
      final pngBytes = Uint8List.fromList(<int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D,
      ]);
      await imgFile.writeAsBytes(pngBytes);

      final cache = SharedThumbnailCache(
        thumbnailGenerator: MediaThumbnailGenerator(
          ffmpegExecutable: '/nonexistent/ffmpeg',
          cacheRootPath: '${tempDir.path}/cache',
        ),
      );

      final item = QuickLookItem(
        path: imgFile.path,
        displayName: 'sample.png',
        sizeBytes: pngBytes.length,
        modifiedAt: DateTime(2026),
      );

      expect(cache.entryCount, 0);
      final results = await Future.wait(<Future<Uint8List?>>[
        cache.getOrLoad(item, QuickLookMediaKind.image),
        cache.getOrLoad(item, QuickLookMediaKind.image),
      ]);

      expect(results[0], equals(pngBytes));
      expect(results[1], equals(pngBytes));
      expect(cache.entryCount, 1);
    });
  });

  group('LinuxOpenWithService (QLK-03)', () {
    test('discovers default and registered desktop apps and launches them', () async {
      final appsDir = Directory('${tempDir.path}/applications');
      await appsDir.create(recursive: true);
      await File('${appsDir.path}/org.gnome.Loupe.desktop').writeAsString(
        '[Desktop Entry]\nName=Image Viewer\nExec=loupe %U\n',
      );
      await File('${appsDir.path}/gimp.desktop').writeAsString(
        '[Desktop Entry]\nName=GNU Image Manipulation Program\nExec=gimp %U\n',
      );

      final calls = <String>[];
      final openWith = LinuxOpenWithService(
        desktopSearchDirs: <String>[appsDir.path],
        commandRunner: (exe, args) async {
          calls.add('$exe ${args.join(' ')}');
          if (exe == 'gio' && args.first == 'info') {
            return ProcessResult(
              0,
              0,
              'standard::content-type: image/png\n',
              '',
            );
          }
          if (exe == 'gio' && args.first == 'mime') {
            return ProcessResult(
              0,
              0,
              '''
Default application for “image/png”: org.gnome.Loupe.desktop
Registered applications:
\torg.gnome.Loupe.desktop
\tgimp.desktop
''',
              '',
            );
          }
          return ProcessResult(0, 0, '', '');
        },
      );

      final apps = await openWith.listAppsForFile('${tempDir.path}/photo.png');
      expect(apps.length, 2);
      expect(apps[0].name, 'Image Viewer');
      expect(apps[0].isDefault, isTrue);
      expect(apps[1].name, 'GNU Image Manipulation Program');
      expect(apps[1].isDefault, isFalse);

      expect(await openWith.openDefault('${tempDir.path}/photo.png'), isTrue);
      expect(
        await openWith.openWithApp('${tempDir.path}/photo.png', apps[1]),
        isTrue,
      );
      expect(
        calls.any((c) => c.startsWith('xdg-open ${tempDir.path}/photo.png')),
        isTrue,
      );
      expect(
        calls.any((c) => c.contains('gio launch ${appsDir.path}/gimp.desktop')),
        isTrue,
      );
    });
  });

  group('LocalQuickLookService (QLK-02, QLK-07, QLK-08)', () {
    test('loads image, PDF, and text previews safely', () async {
      final pngFile = File('${tempDir.path}/photo.png');
      await pngFile.writeAsBytes(<int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00,
      ]);

      final pdfFile = File('${tempDir.path}/report.pdf');
      await pdfFile.writeAsString(
        '%PDF-1.4\n1 0 obj\n<<>>\nstream\nBT (Quarterly Report) Tj ET\nendstream\n',
      );

      final scriptFile = File('${tempDir.path}/install.sh');
      await scriptFile.writeAsString('#!/bin/bash\nrm -rf /\n');

      final executedCommands = <String>[];
      final service = LocalQuickLookService(
        thumbnailCache: SharedThumbnailCache(
          thumbnailGenerator: MediaThumbnailGenerator(
            ffmpegExecutable: '/nonexistent/ffmpeg',
            cacheRootPath: '${tempDir.path}/cache',
          ),
        ),
        openWithService: _FakeOpenWithService(),
        pdftotextExecutable: '/nonexistent/pdftotext',
        commandRunner: (exe, args) async {
          executedCommands.add('$exe ${args.join(' ')}');
          return ProcessResult(0, 1, '', '');
        },
      );

      final imgPayload = await service.loadPreview(
        QuickLookItem(path: pngFile.path, displayName: 'photo.png', sizeBytes: 10),
      );
      expect(imgPayload.kind, QuickLookMediaKind.image);
      expect(imgPayload.imageBytes, isNotNull);
      expect(imgPayload.isCorrupt, isFalse);

      final pdfPayload = await service.loadPreview(
        QuickLookItem(path: pdfFile.path, displayName: 'report.pdf', sizeBytes: 70),
      );
      expect(pdfPayload.kind, QuickLookMediaKind.pdf);
      expect(pdfPayload.textContent, contains('Quarterly Report'));

      // QLK-08: Scripts and HTML/SVG must be previewed strictly as read-only text.
      final scriptPayload = await service.loadPreview(
        QuickLookItem(path: scriptFile.path, displayName: 'install.sh', sizeBytes: 24),
      );
      expect(scriptPayload.kind, QuickLookMediaKind.text);
      expect(scriptPayload.textContent, contains('#!/bin/bash'));
      expect(
        executedCommands.any((c) => c.contains('install.sh')),
        isFalse,
      );
    });

    test('handles disconnected, corrupt, and unsupported files gracefully', () async {
      final corruptPng = File('${tempDir.path}/broken.png');
      await corruptPng.writeAsBytes(<int>[0x00, 0x01, 0x02, 0x03, 0x04]);

      final emptyPdf = File('${tempDir.path}/empty.pdf');
      await emptyPdf.writeAsBytes(<int>[]);

      final binaryFile = File('${tempDir.path}/archive.bin');
      await binaryFile.writeAsBytes(<int>[0xDE, 0xAD, 0xBE, 0xEF]);

      final service = LocalQuickLookService(
        openWithService: _FakeOpenWithService(),
      );

      final offlinePayload = await service.loadPreview(
        const QuickLookItem(
          path: '/mnt/usb/missing.jpg',
          displayName: 'missing.jpg',
          isOffline: true,
        ),
      );
      expect(offlinePayload.isDisconnected, isTrue);
      expect(offlinePayload.errorMessage, isNotEmpty);

      final missingPayload = await service.loadPreview(
        QuickLookItem(
          path: '${tempDir.path}/does_not_exist.txt',
          displayName: 'does_not_exist.txt',
        ),
      );
      expect(missingPayload.isDisconnected, isTrue);

      final corruptPayload = await service.loadPreview(
        QuickLookItem(path: corruptPng.path, displayName: 'broken.png', sizeBytes: 5),
      );
      expect(corruptPayload.isCorrupt, isTrue);
      expect(corruptPayload.errorMessage, contains('corrupted'));

      final emptyPdfPayload = await service.loadPreview(
        QuickLookItem(path: emptyPdf.path, displayName: 'empty.pdf'),
      );
      expect(emptyPdfPayload.isCorrupt, isTrue);

      final unsupportedPayload = await service.loadPreview(
        QuickLookItem(path: binaryFile.path, displayName: 'archive.bin', sizeBytes: 4),
      );
      expect(unsupportedPayload.kind, QuickLookMediaKind.unsupported);
      expect(unsupportedPayload.isUnsupported, isTrue);
      expect(unsupportedPayload.errorMessage, contains('.bin'));
    });
  });
}

class _FakeOpenWithService implements NativeOpenWithService {
  @override
  Future<String?> detectMimeType(String path) async => 'application/octet-stream';

  @override
  Future<List<QuickLookOpenWithApp>> listAppsForFile(String path) async =>
      const <QuickLookOpenWithApp>[
        QuickLookOpenWithApp(id: 'test.desktop', name: 'Test App', isDefault: true),
      ];

  @override
  Future<bool> openDefault(String path) async => true;

  @override
  Future<bool> openWithApp(String path, QuickLookOpenWithApp app) async => true;

  @override
  Future<bool> showInFolder(String path) async => true;
}
