/// Categories used to group scanned storage usage on the Dashboard.
enum StorageCategory {
  /// Raster and vector image files (for example `.png`, `.jpg`, `.webp`, `.svg`).
  images(label: 'Images', storageKey: 'images'),

  /// Video files (for example `.mp4`, `.mkv`, `.mov`, `.webm`).
  videos(label: 'Videos', storageKey: 'videos'),

  /// Audio and music files (for example `.mp3`, `.flac`, `.wav`, `.ogg`).
  audio(label: 'Audio', storageKey: 'audio'),

  /// Documents, spreadsheets, presentations, and plain text files.
  documents(label: 'Documents', storageKey: 'documents'),

  /// Compressed archives and disk images (for example `.zip`, `.tar.gz`, `.iso`).
  archives(label: 'Archives', storageKey: 'archives'),

  /// Installers, application bundles, build artifacts, and cache directories.
  appsAndCaches(label: 'Apps & Caches', storageKey: 'apps_and_caches'),

  /// Files that do not match any specific category above.
  other(label: 'Other', storageKey: 'other');

  const StorageCategory({
    required this.label,
    required this.storageKey,
  });

  /// Human-readable category label displayed in charts and legends.
  final String label;

  /// Stable string key persisted in `scan_cache.category`.
  final String storageKey;

  /// Resolves a [StorageCategory] from its persisted [storageKey].
  static StorageCategory fromStorageKey(String key) {
    for (final category in StorageCategory.values) {
      if (category.storageKey == key) {
        return category;
      }
    }
    return StorageCategory.other;
  }
}
