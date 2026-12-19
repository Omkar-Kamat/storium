import 'storage_category.dart';

/// Pure-Dart classifier that assigns a [StorageCategory] to a file path.
abstract final class FileCategorizer {
  static const Set<String> _imageExtensions = <String>{
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
    'bmp',
    'tiff',
    'tif',
    'heic',
    'heif',
    'avif',
    'svg',
    'raw',
    'cr2',
    'nef',
    'arw',
    'dng',
    'ico',
  };

  static const Set<String> _videoExtensions = <String>{
    'mp4',
    'mkv',
    'avi',
    'mov',
    'wmv',
    'flv',
    'webm',
    'm4v',
    'mpg',
    'mpeg',
    '3gp',
    'ts',
    'mts',
    'ogv',
  };

  static const Set<String> _audioExtensions = <String>{
    'mp3',
    'wav',
    'flac',
    'aac',
    'ogg',
    'm4a',
    'wma',
    'opus',
    'aiff',
    'mid',
    'midi',
  };

  static const Set<String> _documentExtensions = <String>{
    'pdf',
    'doc',
    'docx',
    'xls',
    'xlsx',
    'ppt',
    'pptx',
    'odt',
    'ods',
    'odp',
    'txt',
    'md',
    'markdown',
    'rtf',
    'csv',
    'tsv',
    'epub',
    'tex',
    'pages',
    'numbers',
    'key',
  };

  static const Set<String> _archiveExtensions = <String>{
    'zip',
    'tar',
    'gz',
    'tgz',
    'bz2',
    'xz',
    '7z',
    'rar',
    'zst',
    'lz4',
    'iso',
    'img',
  };

  static const Set<String> _appAndCacheExtensions = <String>{
    'deb',
    'rpm',
    'appimage',
    'snap',
    'flatpak',
    'apk',
    'exe',
    'msi',
    'bin',
    'run',
    'so',
    'a',
    'o',
    'pyc',
    'class',
    'jar',
    'cache',
    'tmp',
    'log',
    'swp',
  };

  static const List<String> _appAndCachePathSegments = <String>[
    '/.cache/',
    '/cache/',
    '/caches/',
    '/node_modules/',
    '/.dart_tool/',
    '/.pub-cache/',
    '/.gradle/',
    '/.npm/',
    '/.cargo/',
    '/__pycache__/',
    '/snap/',
    '/.var/app/',
    '/.local/share/trash/',
  ];

  /// Categorizes [filePath] using directory hints first, then file extension.
  static StorageCategory categorize(String filePath) {
    final normalized = filePath.replaceAll('\\', '/').toLowerCase();

    for (final segment in _appAndCachePathSegments) {
      if (normalized.contains(segment)) {
        return StorageCategory.appsAndCaches;
      }
    }

    final fileName = normalized.split('/').last;
    final dotIndex = fileName.lastIndexOf('.');
    if (dotIndex <= 0 || dotIndex == fileName.length - 1) {
      return StorageCategory.other;
    }

    final ext = fileName.substring(dotIndex + 1);
    if (_imageExtensions.contains(ext)) {
      return StorageCategory.images;
    }
    if (_videoExtensions.contains(ext)) {
      return StorageCategory.videos;
    }
    if (_audioExtensions.contains(ext)) {
      return StorageCategory.audio;
    }
    if (_documentExtensions.contains(ext)) {
      return StorageCategory.documents;
    }
    if (_archiveExtensions.contains(ext)) {
      return StorageCategory.archives;
    }
    if (_appAndCacheExtensions.contains(ext)) {
      return StorageCategory.appsAndCaches;
    }

    return StorageCategory.other;
  }
}
