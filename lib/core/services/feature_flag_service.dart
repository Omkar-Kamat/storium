import 'settings_service.dart';

/// Feature flags for gradually rolling out Version 2 screens and areas.
///
/// Each flag defaults to `false` so existing V1 screens remain active until
/// the corresponding V2 experience is ready and enabled in settings.
enum V2FeatureFlag {
  /// New V2 navigation shell (Home, Storage, Organise, Maintain + Activity, Settings).
  newNavigation('v2_flag_new_navigation'),

  /// New unified V2 Home screen.
  newHome('v2_flag_new_home'),

  /// New V2 Storage overview and Best Copy experience.
  newStorage('v2_flag_new_storage'),

  /// New V2 File Inbox triage workflow.
  fileInbox('v2_flag_file_inbox'),

  /// New V2 Recovery center for restoring or purging staged files.
  recovery('v2_flag_recovery'),

  /// New V2 Auto Care scheduled health and update experience.
  autoCare('v2_flag_auto_care'),

  /// New V2 Project Hibernation workflow for stale developer projects.
  hibernation('v2_flag_hibernation'),

  /// Experimental V2 Labs area for gated/advanced developer tools.
  labs('v2_flag_labs');

  const V2FeatureFlag(this.settingsKey);

  /// Key used to persist this flag in [SettingsService].
  final String settingsKey;

  /// Default state when no override is stored in settings.
  bool get defaultValue => false;
}

/// Service for reading and toggling V2 feature flags stored in settings.
abstract interface class FeatureFlagService {
  /// Returns whether [flag] is currently enabled.
  Future<bool> isEnabled(V2FeatureFlag flag);

  /// Persists whether [flag] is [enabled].
  Future<void> setEnabled(V2FeatureFlag flag, {required bool enabled});

  /// Returns a map of every [V2FeatureFlag] to its effective boolean state.
  Future<Map<V2FeatureFlag, bool>> getAll();

  /// Clears all persisted flag overrides so every flag reverts to its default.
  Future<void> resetAll();
}

/// Default [FeatureFlagService] implementation backed by [SettingsService].
class DefaultFeatureFlagService implements FeatureFlagService {
  /// Creates a feature-flag service backed by [settingsService].
  const DefaultFeatureFlagService(this._settingsService);

  final SettingsService _settingsService;

  @override
  Future<bool> isEnabled(V2FeatureFlag flag) async {
    final stored = await _settingsService.getBool(flag.settingsKey);
    return stored ?? flag.defaultValue;
  }

  @override
  Future<void> setEnabled(V2FeatureFlag flag, {required bool enabled}) {
    return _settingsService.setBool(flag.settingsKey, value: enabled);
  }

  @override
  Future<Map<V2FeatureFlag, bool>> getAll() async {
    final entries = <V2FeatureFlag, bool>{};
    for (final flag in V2FeatureFlag.values) {
      entries[flag] = await isEnabled(flag);
    }
    return Map<V2FeatureFlag, bool>.unmodifiable(entries);
  }

  @override
  Future<void> resetAll() async {
    for (final flag in V2FeatureFlag.values) {
      await _settingsService.remove(flag.settingsKey);
    }
  }
}
