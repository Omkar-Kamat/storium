import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/media_review/domain/media_index_service.dart';
import 'package:storage_keeper/features/media_review/domain/media_models.dart';
import 'package:storage_keeper/features/media_review/ui/media_grid_tile.dart';
import 'package:storage_keeper/features/media_review/ui/media_library_controller.dart';
import 'package:storage_keeper/features/media_review/ui/media_review_page.dart';

class _FakeMediaIndexService implements MediaIndexService {
  _FakeMediaIndexService(this.items);

  final List<MediaItem> items;
  MediaLibraryConfig config = const MediaLibraryConfig(
    includedFolders: <String>['/sandbox/Pictures'],
    excludedFolders: <String>['/sandbox/Pictures/Private'],
  );
  int previewCalls = 0;

  @override
  Future<void> cancelIndexing() async {}

  @override
  Future<String?> generateVideoPreviewClip(
    MediaItem item, {
    int maxDurationSeconds = 4,
  }) async {
    previewCalls++;
    return '/cache/previews/clip_${item.name}.mp4';
  }

  @override
  Future<List<MediaItem>> getIndexedItems({MediaType? type}) async {
    if (type == null) {
      return items;
    }
    return items.where((i) => i.type == type).toList(growable: false);
  }

  @override
  Future<String?> getOrGenerateThumbnail(MediaItem item) async => null;

  @override
  Stream<MediaIndexProgress> indexLibrary({bool forceRefresh = false}) async* {
    yield MediaIndexProgress(
      scannedFiles: items.length,
      indexedItems: items.length,
      currentFolder: '/sandbox/Pictures',
      isComplete: true,
    );
  }

  @override
  Future<Uint8List?> loadThumbnailBytes(MediaItem item) async => null;

  @override
  Future<MediaLibraryConfig> loadConfig() async => config;

  @override
  Future<void> openInSystemViewer(String path) async {}

  @override
  Future<String?> pickFolder({String? initialPath}) async => '/sandbox/Music';

  @override
  Future<void> saveConfig(MediaLibraryConfig newConfig) async {
    config = newConfig;
  }
}

List<MediaItem> _generate10kMediaItems() {
  final baseDate = DateTime.utc(2026, 12, 19);
  return List<MediaItem>.generate(10000, (index) {
    final type = MediaType.values[index % 3];
    final ext = switch (type) {
      MediaType.photo => 'png',
      MediaType.video => 'mp4',
      MediaType.audio => 'mp3',
    };
    return MediaItem(
      path: '/sandbox/media/item_$index.$ext',
      name: 'item_$index.$ext',
      folder: '/sandbox/media',
      type: type,
      sizeBytes: 1024 * ((index % 50) + 1),
      modifiedAt: baseDate.subtract(Duration(minutes: index)),
      dateTaken: baseDate.subtract(Duration(minutes: index)),
      durationMs: type == MediaType.photo ? null : 15000 + (index % 120) * 1000,
      width: type == MediaType.audio ? null : 1920,
      height: type == MediaType.audio ? null : 1080,
      indexedAt: baseDate,
    );
  });
}

void main() {
  testWidgets('MediaReviewPage renders and scrolls 10,000 items smoothly', (
    tester,
  ) async {
    final fakeService = _FakeMediaIndexService(_generate10kMediaItems());
    final controller = MediaLibraryController(service: fakeService);
    addTearDown(controller.dispose);

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(body: MediaReviewPage(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('10000 indexed items'), findsOneWidget);
    expect(find.text('All (10000)'), findsOneWidget);
    expect(find.text('Photos (3334)'), findsOneWidget);
    expect(find.text('Videos (3333)'), findsOneWidget);
    expect(find.text('Audio (3333)'), findsOneWidget);
    expect(find.byIcon(Icons.graphic_eq_rounded), findsWidgets);

    // Scroll the virtualized grid down to verify 10k item scrolling.
    final gridFinder = find.byType(GridView);
    expect(gridFinder, findsOneWidget);
    await tester.drag(gridFinder, const Offset(0, -3000));
    await tester.pumpAndSettle();

    // Filter to Videos and open detail dialog to verify on-demand preview clip.
    await tester.tap(find.text('Videos (3333)'));
    await tester.pumpAndSettle();
    expect(controller.filteredItems, hasLength(3333));

    final targetTile = find.byType(MediaGridTile).at(6);
    await tester.ensureVisible(targetTile);
    await tester.tap(targetTile);
    await tester.pumpAndSettle();
    expect(find.text('Generate Preview Clip'), findsOneWidget);

    await tester.tap(find.text('Generate Preview Clip'));
    await tester.pumpAndSettle();
    expect(fakeService.previewCalls, 1);
    expect(find.text('Preview Clip Ready'), findsOneWidget);
  });

  testWidgets('MediaFoldersDialog manages included and never-touch folders', (
    tester,
  ) async {
    final fakeService = _FakeMediaIndexService(const <MediaItem>[]);
    final controller = MediaLibraryController(service: fakeService);
    addTearDown(controller.dispose);

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(body: MediaReviewPage(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Folders'));
    await tester.pumpAndSettle();

    expect(find.text('Included Folders'), findsOneWidget);
    expect(find.text('Never-Touch Folders'), findsOneWidget);
    expect(find.text('/sandbox/Pictures'), findsOneWidget);
    expect(find.text('/sandbox/Pictures/Private'), findsOneWidget);

    await tester.tap(find.text('Add Folder'));
    await tester.pumpAndSettle();
    expect(fakeService.config.includedFolders, contains('/sandbox/Music'));
  });
}
