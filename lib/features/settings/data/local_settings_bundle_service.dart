import 'dart:convert';
import 'dart:io';

import '../../../core/database/models/auto_care_setting_entry.dart';
import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/database/models/filing_preference_entry.dart';
import '../../../core/database/models/protected_location_entry.dart';
import '../../../core/database/repositories/auto_care_settings_repository.dart';
import '../../../core/database/repositories/favourite_folders_repository.dart';
import '../../../core/database/repositories/filing_preferences_repository.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../domain/settings_bundle_models.dart';
import '../domain/settings_bundle_service.dart';

/// Pure-Dart implementation of [SettingsBundleService] using SQLite repositories.
class LocalSettingsBundleService implements SettingsBundleService {
  /// Creates a [LocalSettingsBundleService].
  LocalSettingsBundleService({
    required this.protectedLocationsRepository,
    required this.favouriteFoldersRepository,
    required this.filingPreferencesRepository,
    required this.autoCareSettingsRepository,
    DateTime Function()? clock,
    bool Function(String path)? directoryExists,
  })  : _clock = clock ?? DateTime.now,
        _directoryExists = directoryExists ?? _defaultDirectoryExists;

  /// Current bundle format version.
  static const int currentSchemaVersion = 1;

  /// Repository for protected locations.
  final ProtectedLocationsRepository protectedLocationsRepository;

  /// Repository for favourite destination folders.
  final FavouriteFoldersRepository favouriteFoldersRepository;

  /// Repository for learned filing preferences.
  final FilingPreferencesRepository filingPreferencesRepository;

  /// Repository for Auto Care choices.
  final AutoCareSettingsRepository autoCareSettingsRepository;

  final DateTime Function() _clock;
  final bool Function(String path) _directoryExists;

  @override
  Future<String> exportToJson() async {
    final protected = await protectedLocationsRepository.getAll();
    final favourites = await favouriteFoldersRepository.getAll();
    final learned = await filingPreferencesRepository.getAll();
    final autoCare = await autoCareSettingsRepository.getAll();

    final payload = <String, Object?>{
      'schemaVersion': currentSchemaVersion,
      'app': 'storage_keeper',
      'exportedAt': _clock().toUtc().toIso8601String(),
      'protectedLocations': protected
          .map(
            (e) => <String, Object?>{
              'path': e.path,
              'label': e.label,
              'reason': e.reason,
              'isSystemDefault': e.isSystemDefault,
              'createdAt': e.createdAt.toUtc().toIso8601String(),
            },
          )
          .toList(growable: false),
      'favouriteFolders': favourites
          .map(
            (e) => <String, Object?>{
              'path': e.path,
              'label': e.label,
              'sortOrder': e.sortOrder,
              'dateSubfolderMode': e.dateSubfolderMode,
              'createdAt': e.createdAt.toUtc().toIso8601String(),
            },
          )
          .toList(growable: false),
      'learnedPreferences': learned
          .map(
            (e) => <String, Object?>{
              'pattern': e.pattern,
              'patternType': e.patternType,
              'destinationPath': e.destinationPath,
              'usageCount': e.usageCount,
              'lastUsedAt': e.lastUsedAt.toUtc().toIso8601String(),
              'createdAt': e.createdAt.toUtc().toIso8601String(),
            },
          )
          .toList(growable: false),
      'autoCareChoices': autoCare
          .map(
            (e) => <String, Object?>{
              'key': e.key,
              'isEnabled': e.isEnabled,
              'schedule': e.schedule,
              'configJson': e.configJson,
              'lastRunAt': e.lastRunAt?.toUtc().toIso8601String(),
              'updatedAt': e.updatedAt.toUtc().toIso8601String(),
            },
          )
          .toList(growable: false),
    };

    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  @override
  Future<SettingsBundleSummary> exportToFile(String filePath) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty) {
      throw const SettingsBundleException('Please choose a file path to export.');
    }

    final jsonText = await exportToJson();
    final file = File(trimmed);
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonText);

    final decoded = jsonDecode(jsonText) as Map<String, dynamic>;
    return SettingsBundleSummary(
      protectedLocationsCount:
          (decoded['protectedLocations'] as List).length,
      favouriteFoldersCount: (decoded['favouriteFolders'] as List).length,
      learnedPreferencesCount:
          (decoded['learnedPreferences'] as List).length,
      autoCareChoicesCount: (decoded['autoCareChoices'] as List).length,
      filePath: trimmed,
    );
  }

  @override
  Future<SettingsBundleSummary> importFromJson(String jsonContent) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(jsonContent);
    } catch (_) {
      throw const SettingsBundleException(
        'This file is not valid JSON and cannot be imported.',
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw const SettingsBundleException(
        'This settings file has an unexpected format.',
      );
    }

    final version = decoded['schemaVersion'];
    if (version is! int || version != currentSchemaVersion) {
      throw SettingsBundleException(
        'Unsupported settings bundle version ($version).',
      );
    }

    final now = _clock().toUtc();
    final warnings = <String>[];

    final protectedList = _asMapList(decoded['protectedLocations']);
    var protectedCount = 0;
    for (final item in protectedList) {
      final path = (item['path'] as String?)?.trim() ?? '';
      if (path.isEmpty) {
        continue;
      }
      await protectedLocationsRepository.upsert(
        ProtectedLocationEntry(
          path: path,
          label: (item['label'] as String?) ?? '',
          reason: item['reason'] as String?,
          isSystemDefault: item['isSystemDefault'] == true,
          createdAt: _parseDate(item['createdAt']) ?? now,
        ),
      );
      protectedCount++;
      if (!_directoryExists(path) && !File(path).existsSync()) {
        warnings.add(
          'Protected path "$path" does not exist on this computer yet.',
        );
      }
    }

    final favouritesList = _asMapList(decoded['favouriteFolders']);
    var favouritesCount = 0;
    for (final item in favouritesList) {
      final path = (item['path'] as String?)?.trim() ?? '';
      if (path.isEmpty) {
        continue;
      }
      await favouriteFoldersRepository.upsert(
        FavouriteFolderEntry(
          path: path,
          label: (item['label'] as String?)?.trim().isNotEmpty == true
              ? (item['label'] as String).trim()
              : _basename(path),
          sortOrder: (item['sortOrder'] as num?)?.toInt() ?? favouritesCount,
          dateSubfolderMode:
              (item['dateSubfolderMode'] as String?) ?? 'none',
          createdAt: _parseDate(item['createdAt']) ?? now,
        ),
      );
      favouritesCount++;
      if (!_directoryExists(path)) {
        warnings.add(
          'Favourite folder "$path" does not exist on this computer yet.',
        );
      }
    }

    final learnedList = _asMapList(decoded['learnedPreferences']);
    final existingLearned = await filingPreferencesRepository.getAll();
    var learnedCount = 0;
    for (final item in learnedList) {
      final pattern = (item['pattern'] as String?)?.trim() ?? '';
      final destinationPath =
          (item['destinationPath'] as String?)?.trim() ?? '';
      if (pattern.isEmpty || destinationPath.isEmpty) {
        continue;
      }
      final patternType = (item['patternType'] as String?) ?? 'keyword';
      final usageCount = (item['usageCount'] as num?)?.toInt() ?? 1;
      final lastUsedAt = _parseDate(item['lastUsedAt']) ?? now;
      final createdAt = _parseDate(item['createdAt']) ?? now;

      final existingMatch = existingLearned.where(
        (e) =>
            e.pattern == pattern &&
            e.patternType == patternType &&
            e.destinationPath == destinationPath,
      );
      if (existingMatch.isNotEmpty) {
        final existing = existingMatch.first;
        await filingPreferencesRepository.update(
          existing.copyWith(
            usageCount: usageCount > existing.usageCount
                ? usageCount
                : existing.usageCount,
            lastUsedAt: lastUsedAt,
          ),
        );
      } else {
        await filingPreferencesRepository.recordUsage(
          FilingPreferenceEntry(
            pattern: pattern,
            patternType: patternType,
            destinationPath: destinationPath,
            usageCount: usageCount,
            lastUsedAt: lastUsedAt,
            createdAt: createdAt,
          ),
        );
      }
      learnedCount++;
    }

    final autoCareList = _asMapList(decoded['autoCareChoices']);
    var autoCareCount = 0;
    for (final item in autoCareList) {
      final key = (item['key'] as String?)?.trim() ?? '';
      if (key.isEmpty) {
        continue;
      }
      await autoCareSettingsRepository.upsert(
        AutoCareSettingEntry(
          key: key,
          isEnabled: item['isEnabled'] == true,
          schedule: (item['schedule'] as String?) ?? 'weekly',
          configJson: (item['configJson'] as String?) ?? '{}',
          lastRunAt: _parseDate(item['lastRunAt']),
          updatedAt: _parseDate(item['updatedAt']) ?? now,
        ),
      );
      autoCareCount++;
    }

    return SettingsBundleSummary(
      protectedLocationsCount: protectedCount,
      favouriteFoldersCount: favouritesCount,
      learnedPreferencesCount: learnedCount,
      autoCareChoicesCount: autoCareCount,
      warnings: warnings,
    );
  }

  @override
  Future<SettingsBundleSummary> importFromFile(String filePath) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty) {
      throw const SettingsBundleException('Please choose a settings file.');
    }
    final file = File(trimmed);
    if (!file.existsSync()) {
      throw SettingsBundleException('File not found: $trimmed');
    }
    final contents = await file.readAsString();
    final summary = await importFromJson(contents);
    return SettingsBundleSummary(
      protectedLocationsCount: summary.protectedLocationsCount,
      favouriteFoldersCount: summary.favouriteFoldersCount,
      learnedPreferencesCount: summary.learnedPreferencesCount,
      autoCareChoicesCount: summary.autoCareChoicesCount,
      filePath: trimmed,
      warnings: summary.warnings,
    );
  }

  @override
  Future<String?> pickExportFile({String? suggestedFileName}) async {
    final defaultName = suggestedFileName ?? 'storage-keeper-settings.json';
    final home = Platform.environment['HOME'] ?? Directory.current.path;
    final initial = '$home/$defaultName';
    try {
      final zenity = await Process.run('zenity', <String>[
        '--file-selection',
        '--save',
        '--confirm-overwrite',
        '--title=Export Storage Keeper Settings',
        '--filename=$initial',
        '--file-filter=JSON files (*.json)|*.json',
      ]);
      if (zenity.exitCode == 0) {
        final out = (zenity.stdout as String).trim();
        return out.isEmpty ? null : out;
      }
      if (zenity.exitCode == 1) {
        return null;
      }
    } catch (_) {
      // Fall back to kdialog.
    }
    try {
      final kdialog = await Process.run('kdialog', <String>[
        '--getsavefilename',
        initial,
        '*.json|JSON files',
      ]);
      if (kdialog.exitCode == 0) {
        final out = (kdialog.stdout as String).trim();
        return out.isEmpty ? null : out;
      }
    } catch (_) {
      // No desktop file dialog available.
    }
    return null;
  }

  @override
  Future<String?> pickImportFile() async {
    final home = Platform.environment['HOME'] ?? Directory.current.path;
    try {
      final zenity = await Process.run('zenity', <String>[
        '--file-selection',
        '--title=Import Storage Keeper Settings',
        '--filename=$home/',
        '--file-filter=JSON files (*.json)|*.json',
      ]);
      if (zenity.exitCode == 0) {
        final out = (zenity.stdout as String).trim();
        return out.isEmpty ? null : out;
      }
      if (zenity.exitCode == 1) {
        return null;
      }
    } catch (_) {
      // Fall back to kdialog.
    }
    try {
      final kdialog = await Process.run('kdialog', <String>[
        '--getopenfilename',
        home,
        '*.json|JSON files',
      ]);
      if (kdialog.exitCode == 0) {
        final out = (kdialog.stdout as String).trim();
        return out.isEmpty ? null : out;
      }
    } catch (_) {
      // No desktop file dialog available.
    }
    return null;
  }

  static List<Map<String, dynamic>> _asMapList(Object? raw) {
    if (raw is! List) {
      return const <Map<String, dynamic>>[];
    }
    return raw.whereType<Map<String, dynamic>>().toList(growable: false);
  }

  static DateTime? _parseDate(Object? raw) {
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim())?.toUtc();
    }
    return null;
  }

  static String _basename(String path) {
    final parts = path.split('/').where((p) => p.isNotEmpty).toList();
    return parts.isEmpty ? path : parts.last;
  }

  static bool _defaultDirectoryExists(String path) {
    try {
      return Directory(path).existsSync();
    } catch (_) {
      return false;
    }
  }
}
