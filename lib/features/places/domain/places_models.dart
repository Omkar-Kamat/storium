import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/database/models/protected_location_entry.dart';
import '../../../core/services/protected_location_checker.dart';

/// Combined snapshot of the user's favourite folders, custom protected
/// locations, and built-in default protection groups.
class PlacesSnapshot {
  /// Creates a [PlacesSnapshot].
  const PlacesSnapshot({
    required this.favouriteFolders,
    required this.userProtectedLocations,
    required this.defaultProtections,
  });

  /// Ordered favourite folders used as filing targets and palette shortcuts.
  final List<FavouriteFolderEntry> favouriteFolders;

  /// User-configured protected locations that all features must respect.
  final List<ProtectedLocationEntry> userProtectedLocations;

  /// Built-in default protection groups (system folders, hidden config, source code).
  final List<DefaultProtectionGroup> defaultProtections;
}
