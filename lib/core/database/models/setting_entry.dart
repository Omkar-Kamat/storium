/// Supported value types stored in the `settings` table.
enum SettingValueType {
  /// Boolean stored as `'true'` or `'false'`.
  boolType('bool'),

  /// Integer stored as base-10 string.
  intType('int'),

  /// Floating-point number stored as string.
  doubleType('double'),

  /// Plain string value.
  stringType('string'),

  /// UTC timestamp stored as epoch milliseconds string.
  dateTimeType('datetime');

  const SettingValueType(this.storageValue);

  /// String representation persisted in SQLite.
  final String storageValue;

  /// Parses a stored [storageValue] into a [SettingValueType].
  static SettingValueType fromStorage(String storageValue) {
    for (final valueType in SettingValueType.values) {
      if (valueType.storageValue == storageValue) {
        return valueType;
      }
    }
    throw ArgumentError.value(
      storageValue,
      'storageValue',
      'Unknown SettingValueType',
    );
  }
}

/// Immutable key-value record in the `settings` table.
class SettingEntry {
  /// Creates a [SettingEntry].
  const SettingEntry({
    required this.key,
    required this.value,
    required this.valueType,
    required this.updatedAt,
  });

  /// Unique setting key.
  final String key;

  /// Serialized setting value.
  final String value;

  /// Type tag used for typed decoding.
  final SettingValueType valueType;

  /// UTC timestamp when the setting was last updated.
  final DateTime updatedAt;
}
