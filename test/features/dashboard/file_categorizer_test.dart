import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/dashboard/domain/file_categorizer.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';

void main() {
  group('FileCategorizer', () {
    test('categorizes common media, document, archive, and app/cache files', () {
      expect(
        FileCategorizer.categorize('/home/user/Pictures/IMG_001.JPG'),
        StorageCategory.images,
      );
      expect(
        FileCategorizer.categorize('/home/user/Videos/clip.mp4'),
        StorageCategory.videos,
      );
      expect(
        FileCategorizer.categorize('/home/user/Music/track.flac'),
        StorageCategory.audio,
      );
      expect(
        FileCategorizer.categorize('/home/user/Documents/report.pdf'),
        StorageCategory.documents,
      );
      expect(
        FileCategorizer.categorize('/home/user/Downloads/backup.tar.gz'),
        StorageCategory.archives,
      );
      expect(
        FileCategorizer.categorize('/home/user/Downloads/app.deb'),
        StorageCategory.appsAndCaches,
      );
      expect(
        FileCategorizer.categorize('/home/user/.cache/thumbnails/thumb.png'),
        StorageCategory.appsAndCaches,
      );
      expect(
        FileCategorizer.categorize('/home/user/project/node_modules/pkg/index.js'),
        StorageCategory.appsAndCaches,
      );
      expect(
        FileCategorizer.categorize('/home/user/README'),
        StorageCategory.other,
      );
      expect(
        FileCategorizer.categorize('/home/user/data.xyz'),
        StorageCategory.other,
      );
    });
  });
}
