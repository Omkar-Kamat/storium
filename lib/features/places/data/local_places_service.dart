import 'dart:io';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/database/models/protected_location_entry.dart';
import '../../../core/database/repositories/favourite_folders_repository.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/services/protected_location_checker.dart';
import '../domain/places_models.dart';
import '../domain/places_service.dart';

/// Callback signature for picking a directory path on desktop.
typedef PlacesFolderPicker = Future<String?> Function({String? initialPath});

/// Pure-Dart [PlacesService] backed by [FavouriteFoldersRepository] and
/// [ProtectedLocationsRepository].
class LocalPlacesService implements PlacesService {
  /// Creates a [LocalPlacesService].
  LocalPlacesService({
    required this.favouriteFoldersRepository,
    required this.protectedLocationsRepository,
    this.folderPicker,
    DateTime Function()? clock,
    this.homeDirectoryPath,
  }) : _clock = clock ?? DateTime.now;

  /// Repository persisting favourite folders.
  final FavouriteFoldersRepository favouriteFoldersRepository;

  /// Repository persisting protected locations.
  final ProtectedLocationsRepository protectedLocationsRepository;

  /// Optional folder picker callback for desktop directory selection.
  final PlacesFolderPicker? folderPicker;

  /// Optional home directory override used in default protection summaries.
  final String? homeDirectoryPath;

  final DateTime Function() _clock;

  @override
  Future<PlacesSnapshot> loadPlaces() async {
    final favourites = await favouriteFoldersRepository.getAll();
    final protected = await protectedLocationsRepository.getAll();
    final userProtected = protected
        .where((entry) => !entry.isSystemDefault)
        .toList(growable: false);

    return PlacesSnapshot(
      favouriteFolders: favourites,
      userProtectedLocations: userProtected,
      defaultProtections: ProtectedLocationChecker.defaultGroupSummaries(
        homeDirectoryPath: homeDirectoryPath,
      ),
    );
  }

  @override
  Future<FavouriteFolderEntry> addFavouriteFolder({
    required String path,
    String? label,
  }) async {
    final normalized = ProtectedLocationChecker.normalizePath(path);
    if (normalized.isEmpty) {
      throw ArgumentError('Folder path cannot be empty.');
    }
    final dir = Directory(normalized);
    if (!await dir.exists()) {
      throw ArgumentError('Folder does not exist: $normalized');
    }

    final existing = await favouriteFoldersRepository.getAll();
    for (final item in existing) {
      if (ProtectedLocationChecker.normalizePath(item.path) == normalized) {
        return item;
      }
    }

    final nextOrder = existing.isEmpty
        ? 0
        : existing.map((e) => e.sortOrder).reduce((a, b) => a > b ? a : b) + 1;
    final resolvedLabel = _resolveLabel(normalized, label);
    final entry = FavouriteFolderEntry(
      path: normalized,
      label: resolvedLabel,
      sortOrder: nextOrder,
      createdAt: _clock().toUtc(),
    );
    await favouriteFoldersRepository.upsert(entry);
    return entry;
  }

  @override
  Future<FavouriteFolderEntry> createAndAddFavouriteFolder({
    required String parentPath,
    required String folderName,
  }) async {
    final trimmedName = folderName.trim();
    if (trimmedName.isEmpty ||
        trimmedName.contains('/') ||
        trimmedName.contains('\\') ||
        trimmedName == '.' ||
        trimmedName == '..') {
      throw ArgumentError('Please enter a valid folder name.');
    }
    final normalizedParent = ProtectedLocationChecker.normalizePath(parentPath);
    if (normalizedParent.isEmpty) {
      throw ArgumentError('Parent folder cannot be empty.');
    }
    final newPath = normalizedParent == '/'
        ? '/$trimmedName'
        : '$normalizedParent/$trimmedName';
    final dir = Directory(newPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return addFavouriteFolder(path: newPath, label: trimmedName);
  }

  @override
  Future<void> renameFavouriteFolder({
    required String path,
    required String label,
  }) async {
    final trimmed = label.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Folder label cannot be empty.');
    }
    final normalized = ProtectedLocationChecker.normalizePath(path);
    final existing = await favouriteFoldersRepository.getAll();
    for (final entry in existing) {
      if (ProtectedLocationChecker.normalizePath(entry.path) == normalized) {
        await favouriteFoldersRepository.upsert(
          FavouriteFolderEntry(
            path: entry.path,
            label: trimmed,
            sortOrder: entry.sortOrder,
            dateSubfolderMode: entry.dateSubfolderMode,
            createdAt: entry.createdAt,
          ),
        );
        return;
      }
    }
  }

  @override
  Future<void> moveFavouriteFolder({
    required String path,
    required int delta,
  }) async {
    if (delta == 0) {
      return;
    }
    final normalized = ProtectedLocationChecker.normalizePath(path);
    final items = List<FavouriteFolderEntry>.from(
      await favouriteFoldersRepository.getAll(),
    );
    final currentIndex = items.indexWhere(
      (entry) => ProtectedLocationChecker.normalizePath(entry.path) == normalized,
    );
    if (currentIndex == -1) {
      return;
    }
    final targetIndex = (currentIndex + delta).clamp(0, items.length - 1);
    if (targetIndex == currentIndex) {
      return;
    }
    final moved = items.removeAt(currentIndex);
    items.insert(targetIndex, moved);
    for (var i = 0; i < items.length; i++) {
      final entry = items[i];
      if (entry.sortOrder != i) {
        await favouriteFoldersRepository.upsert(
          FavouriteFolderEntry(
            path: entry.path,
            label: entry.label,
            sortOrder: i,
            dateSubfolderMode: entry.dateSubfolderMode,
            createdAt: entry.createdAt,
          ),
        );
      }
    }
  }

  @override
  Future<void> removeFavouriteFolder(String path) async {
    await favouriteFoldersRepository.remove(
      ProtectedLocationChecker.normalizePath(path),
    );
    final remaining = await favouriteFoldersRepository.getAll();
    for (var i = 0; i < remaining.length; i++) {
      final entry = remaining[i];
      if (entry.sortOrder != i) {
        await favouriteFoldersRepository.upsert(
          FavouriteFolderEntry(
            path: entry.path,
            label: entry.label,
            sortOrder: i,
            dateSubfolderMode: entry.dateSubfolderMode,
            createdAt: entry.createdAt,
          ),
        );
      }
    }
  }

  @override
  Future<ProtectedLocationEntry> addProtectedLocation({
    required String path,
    String? label,
    String? reason,
  }) async {
    final normalized = ProtectedLocationChecker.normalizePath(path);
    if (normalized.isEmpty || normalized == '/') {
      throw ArgumentError('Please choose a specific folder to protect.');
    }
    final entry = ProtectedLocationEntry(
      path: normalized,
      label: _resolveLabel(normalized, label),
      reason: (reason != null && reason.trim().isNotEmpty)
          ? reason.trim()
          : 'Protected by you',
      createdAt: _clock().toUtc(),
    );
    await protectedLocationsRepository.upsert(entry);
    return entry;
  }

  @override
  Future<void> removeProtectedLocation(String path) async {
    final normalized = ProtectedLocationChecker.normalizePath(path);
    await protectedLocationsRepository.remove(normalized);
  }

  @override
  Future<String?> pickFolder({String? initialPath}) async {
    if (folderPicker != null) {
      return folderPicker!(initialPath: initialPath);
    }
    final startDir = initialPath ?? Platform.environment['HOME'];
    for (final tool in const <_FolderPickerCommand>[
      _FolderPickerCommand('zenity', <String>['--file-selection', '--directory']),
      _FolderPickerCommand('kdialog', <String>['--getexistingdirectory']),
    ]) {
      try {
        final args = <String>[...tool.args];
        if (tool.executable == 'zenity' && startDir != null && startDir.isNotEmpty) {
          args.add('--filename=$startDir/');
        } else if (tool.executable == 'kdialog' &&
            startDir != null &&
            startDir.isNotEmpty) {
          args.add(startDir);
        }
        final result = await Process.run(tool.executable, args);
        if (result.exitCode == 0) {
          final selected = (result.stdout as String).trim();
          if (selected.isNotEmpty) {
            return selected;
          }
        }
        if (result.exitCode == 1 || result.exitCode == 5) {
          return null;
        }
      } on ProcessException {
        // Try next available desktop folder picker.
      }
    }
    return null;
  }

  String _resolveLabel(String normalizedPath, String? explicitLabel) {
    if (explicitLabel != null && explicitLabel.trim().isNotEmpty) {
      return explicitLabel.trim();
    }
    if (normalizedPath == '/') {
      return 'Root';
    }
    final slash = normalizedPath.lastIndexOf('/');
    if (slash == -1 || slash == normalizedPath.length - 1) {
      return normalizedPath;
    }
    return normalizedPath.substring(slash + 1);
  }
}

class _FolderPickerCommand {
  const _FolderPickerCommand(this.executable, this.args);

  final String executable;
  final List<String> args;
}
