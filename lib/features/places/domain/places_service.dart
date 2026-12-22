import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/database/models/protected_location_entry.dart';
import 'places_models.dart';

/// Contract for managing favourite filing folders and protected locations.
abstract interface class PlacesService {
  /// Loads all favourite folders, user-protected locations, and default
  /// protection summaries.
  Future<PlacesSnapshot> loadPlaces();

  /// Adds an existing directory at [path] as a favourite folder.
  Future<FavouriteFolderEntry> addFavouriteFolder({
    required String path,
    String? label,
  });

  /// Creates a new subfolder [folderName] inside [parentPath] and adds it as a
  /// favourite folder.
  Future<FavouriteFolderEntry> createAndAddFavouriteFolder({
    required String parentPath,
    required String folderName,
  });

  /// Renames the display label of the favourite folder at [path].
  Future<void> renameFavouriteFolder({
    required String path,
    required String label,
  });

  /// Reorders the favourite folder at [path] by [delta] (`-1` up, `+1` down).
  Future<void> moveFavouriteFolder({
    required String path,
    required int delta,
  });

  /// Removes the favourite folder at [path] from the list without deleting it
  /// from disk.
  Future<void> removeFavouriteFolder(String path);

  /// Adds a folder at [path] to the protected locations list.
  Future<ProtectedLocationEntry> addProtectedLocation({
    required String path,
    String? label,
    String? reason,
  });

  /// Removes a user-added protected location at [path].
  Future<void> removeProtectedLocation(String path);

  /// Opens a native folder picker dialog and returns the selected path, or `null`.
  Future<String?> pickFolder({String? initialPath});
}
