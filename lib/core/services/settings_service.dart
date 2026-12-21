import '../database/models/setting_entry.dart';
import '../database/repositories/settings_repository.dart';

/// Typed application settings service backed by [SettingsRepository].
abstract interface class SettingsService {
  /// Returns the boolean value for [key], or `null` if not set.
  Future<bool?> getBool(String key);

  /// Stores a boolean [value] for [key].
  Future<void> setBool(String key, {required bool value});

  /// Returns the integer value for [key], or `null` if not set.
  Future<int?> getInt(String key);

  /// Stores an integer [value] for [key].
  Future<void> setInt(String key, int value);

  /// Returns the double value for [key], or `null` if not set.
  Future<double?> getDouble(String key);

  /// Stores a double [value] for [key].
  Future<void> setDouble(String key, double value);

  /// Returns the string value for [key], or `null` if not set.
  Future<String?> getString(String key);

  /// Stores a string [value] for [key].
  Future<void> setString(String key, String value);

  /// Returns the UTC [DateTime] value for [key], or `null` if not set.
  Future<DateTime?> getDateTime(String key);

  /// Stores a [DateTime] [value] (normalized to UTC) for [key].
  Future<void> setDateTime(String key, DateTime value);

  /// Returns `true` if [key] has a stored value.
  Future<bool> containsKey(String key);

  /// Deletes the setting stored at [key].
  Future<void> remove(String key);
}

/// Default [SettingsService] implementation backed by [SettingsRepository].
class DefaultSettingsService implements SettingsService {
  /// Creates a settings service backed by [repository].
  const DefaultSettingsService(this._repository);

  final SettingsRepository _repository;

  @override
  Future<bool?> getBool(String key) async {
    final entry = await _getTypedEntry(key, SettingValueType.boolType);
    if (entry == null) {
      return null;
    }
    if (entry.value == 'true') {
      return true;
    }
    if (entry.value == 'false') {
      return false;
    }
    throw FormatException('Invalid boolean setting value for "$key".');
  }

  @override
  Future<void> setBool(String key, {required bool value}) {
    return _saveTypedValue(
      key,
      value ? 'true' : 'false',
      SettingValueType.boolType,
    );
  }

  @override
  Future<int?> getInt(String key) async {
    final entry = await _getTypedEntry(key, SettingValueType.intType);
    if (entry == null) {
      return null;
    }
    return int.parse(entry.value);
  }

  @override
  Future<void> setInt(String key, int value) {
    return _saveTypedValue(key, value.toString(), SettingValueType.intType);
  }

  @override
  Future<double?> getDouble(String key) async {
    final entry = await _getTypedEntry(key, SettingValueType.doubleType);
    if (entry == null) {
      return null;
    }
    return double.parse(entry.value);
  }

  @override
  Future<void> setDouble(String key, double value) {
    return _saveTypedValue(
      key,
      value.toString(),
      SettingValueType.doubleType,
    );
  }

  @override
  Future<String?> getString(String key) async {
    final entry = await _getTypedEntry(key, SettingValueType.stringType);
    return entry?.value;
  }

  @override
  Future<void> setString(String key, String value) {
    return _saveTypedValue(key, value, SettingValueType.stringType);
  }

  @override
  Future<DateTime?> getDateTime(String key) async {
    final entry = await _getTypedEntry(key, SettingValueType.dateTimeType);
    if (entry == null) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(
      int.parse(entry.value),
      isUtc: true,
    );
  }

  @override
  Future<void> setDateTime(String key, DateTime value) {
    return _saveTypedValue(
      key,
      value.toUtc().millisecondsSinceEpoch.toString(),
      SettingValueType.dateTimeType,
    );
  }

  @override
  Future<bool> containsKey(String key) async {
    return (await _repository.getByKey(key)) != null;
  }

  @override
  Future<void> remove(String key) {
    return _repository.deleteByKey(key);
  }

  Future<SettingEntry?> _getTypedEntry(
    String key,
    SettingValueType expectedType,
  ) async {
    final entry = await _repository.getByKey(key);
    if (entry == null) {
      return null;
    }
    if (entry.valueType != expectedType) {
      throw StateError(
        'Setting "$key" has type ${entry.valueType.storageValue}, '
        'expected ${expectedType.storageValue}.',
      );
    }
    return entry;
  }

  Future<void> _saveTypedValue(
    String key,
    String value,
    SettingValueType valueType,
  ) {
    return _repository.upsert(
      SettingEntry(
        key: key,
        value: value,
        valueType: valueType,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }
}
