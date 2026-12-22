/// Immutable record in the `favourite_folders` table.
class FavouriteFolderEntry {
  /// Creates a [FavouriteFolderEntry].
  const FavouriteFolderEntry({
    required this.path,
    required this.label,
    required this.createdAt,
    this.sortOrder = 0,
    this.dateSubfolderMode = 'none',
  });

  /// Destination folder path.
  final String path;

  /// Friendly display label.
  final String label;

  /// Display ordering (ascending).
  final int sortOrder;

  /// Date subfolder mode (`none`, `year`, `year_month`).
  final String dateSubfolderMode;

  /// UTC timestamp when the folder was favourited.
  final DateTime createdAt;

  /// Returns a copy of this entry with the given fields replaced.
  FavouriteFolderEntry copyWith({
    String? path,
    String? label,
    int? sortOrder,
    String? dateSubfolderMode,
    DateTime? createdAt,
  }) {
    return FavouriteFolderEntry(
      path: path ?? this.path,
      label: label ?? this.label,
      sortOrder: sortOrder ?? this.sortOrder,
      dateSubfolderMode: dateSubfolderMode ?? this.dateSubfolderMode,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
