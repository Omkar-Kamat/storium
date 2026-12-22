/// Immutable record in the `auto_care_settings` table.
class AutoCareSettingEntry {
  /// Creates an [AutoCareSettingEntry].
  const AutoCareSettingEntry({
    required this.key,
    required this.updatedAt,
    this.isEnabled = false,
    this.schedule = 'weekly',
    this.configJson = '{}',
    this.lastRunAt,
  });

  /// Unique Auto Care task or setting key (e.g. `safe_junk_cleanup`).
  final String key;

  /// Whether this Auto Care item is enabled.
  final bool isEnabled;

  /// Schedule cadence (`daily`, `weekly`, `when_idle`, `monthly`).
  final String schedule;

  /// JSON-encoded task-specific options.
  final String configJson;

  /// UTC timestamp of the last execution, or `null` if never run.
  final DateTime? lastRunAt;

  /// UTC timestamp when this setting was last updated.
  final DateTime updatedAt;

  /// Returns a copy of this entry with the given fields replaced.
  AutoCareSettingEntry copyWith({
    String? key,
    bool? isEnabled,
    String? schedule,
    String? configJson,
    DateTime? lastRunAt,
    DateTime? updatedAt,
  }) {
    return AutoCareSettingEntry(
      key: key ?? this.key,
      isEnabled: isEnabled ?? this.isEnabled,
      schedule: schedule ?? this.schedule,
      configJson: configJson ?? this.configJson,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
