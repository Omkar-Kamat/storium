import 'package:flutter/foundation.dart';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/database/models/protected_location_entry.dart';
import '../../../core/services/protected_location_checker.dart';
import '../domain/places_service.dart';

/// UI controller for managing favourite folders and protected locations.
class PlacesController extends ChangeNotifier {
  /// Creates a [PlacesController].
  PlacesController(this.service);

  /// Backing Places service.
  final PlacesService service;

  bool _isLoading = false;
  bool _isBusy = false;
  String? _errorMessage;
  String? _statusMessage;
  List<FavouriteFolderEntry> _favouriteFolders = const <FavouriteFolderEntry>[];
  List<ProtectedLocationEntry> _userProtectedLocations =
      const <ProtectedLocationEntry>[];
  List<DefaultProtectionGroup> _defaultProtections =
      ProtectedLocationChecker.defaultGroupSummaries();

  /// Whether initial load is in progress.
  bool get isLoading => _isLoading;

  /// Whether a mutation is in progress.
  bool get isBusy => _isBusy;

  /// Latest user-friendly error message, if any.
  String? get errorMessage => _errorMessage;

  /// Latest confirmation message, if any.
  String? get statusMessage => _statusMessage;

  /// Ordered favourite folders used as filing targets and palette shortcuts.
  List<FavouriteFolderEntry> get favouriteFolders => _favouriteFolders;

  /// User-configured protected locations.
  List<ProtectedLocationEntry> get userProtectedLocations =>
      _userProtectedLocations;

  /// Built-in default protection groups.
  List<DefaultProtectionGroup> get defaultProtections => _defaultProtections;

  /// Loads favourite folders and protected locations from [service].
  Future<void> initialize() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _reload();
    } catch (error) {
      _errorMessage = 'Could not load Places: $error';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Refreshes both lists without showing the full loading state.
  Future<void> refresh() async {
    try {
      await _reload();
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not refresh Places: $error';
      notifyListeners();
    }
  }

  /// Picks an existing folder and adds it to favourites.
  Future<FavouriteFolderEntry?> pickAndAddFavouriteFolder() async {
    final picked = await service.pickFolder();
    if (picked == null || picked.trim().isEmpty) {
      return null;
    }
    return addFavouriteFolder(path: picked);
  }

  /// Adds an existing folder at [path] to favourites.
  Future<FavouriteFolderEntry?> addFavouriteFolder({
    required String path,
    String? label,
  }) async {
    return _runBusy(() async {
      final added = await service.addFavouriteFolder(path: path, label: label);
      await _reload();
      _statusMessage = 'Added "${added.label}" to favourite folders.';
      return added;
    });
  }

  /// Creates a new subfolder and adds it to favourites.
  Future<FavouriteFolderEntry?> createAndAddFavouriteFolder({
    required String parentPath,
    required String folderName,
  }) async {
    return _runBusy(() async {
      final added = await service.createAndAddFavouriteFolder(
        parentPath: parentPath,
        folderName: folderName,
      );
      await _reload();
      _statusMessage = 'Created and favourited "${added.label}".';
      return added;
    });
  }

  /// Renames a favourite folder's display label.
  Future<void> renameFavouriteFolder({
    required String path,
    required String label,
  }) async {
    await _runBusy(() async {
      await service.renameFavouriteFolder(path: path, label: label);
      await _reload();
      _statusMessage = 'Updated folder label to "$label".';
    });
  }

  /// Moves a favourite folder up (`-1`) or down (`+1`) in shortcut order.
  Future<void> moveFavouriteFolder({
    required String path,
    required int delta,
  }) async {
    await _runBusy(() async {
      await service.moveFavouriteFolder(path: path, delta: delta);
      await _reload();
    });
  }

  /// Removes a favourite folder shortcut without touching disk files.
  Future<void> removeFavouriteFolder(String path) async {
    await _runBusy(() async {
      await service.removeFavouriteFolder(path);
      await _reload();
      _statusMessage = 'Removed favourite folder shortcut.';
    });
  }

  /// Picks a folder and adds it to user-protected locations.
  Future<ProtectedLocationEntry?> pickAndAddProtectedLocation() async {
    final picked = await service.pickFolder();
    if (picked == null || picked.trim().isEmpty) {
      return null;
    }
    return addProtectedLocation(path: picked);
  }

  /// Adds [path] to protected locations.
  Future<ProtectedLocationEntry?> addProtectedLocation({
    required String path,
    String? label,
    String? reason,
  }) async {
    return _runBusy(() async {
      final added = await service.addProtectedLocation(
        path: path,
        label: label,
        reason: reason,
      );
      await _reload();
      _statusMessage = 'Protected "${added.label}".';
      return added;
    });
  }

  /// Removes a user-added protected location.
  Future<void> removeProtectedLocation(String path) async {
    await _runBusy(() async {
      await service.removeProtectedLocation(path);
      await _reload();
      _statusMessage = 'Removed folder from protected locations.';
    });
  }

  /// Clears transient feedback messages.
  void clearMessages() {
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();
  }

  Future<void> _reload() async {
    final snapshot = await service.loadPlaces();
    _favouriteFolders = snapshot.favouriteFolders;
    _userProtectedLocations = snapshot.userProtectedLocations;
    _defaultProtections = snapshot.defaultProtections;
  }

  Future<T?> _runBusy<T>(Future<T> Function() action) async {
    _isBusy = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();
    try {
      return await action();
    } catch (error) {
      _errorMessage = error.toString().replaceFirst('Invalid argument(s): ', '');
      return null;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }
}
