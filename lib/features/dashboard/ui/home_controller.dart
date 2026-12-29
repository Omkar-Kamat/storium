import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:storage_keeper/core/database/repositories/auto_care_settings_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/automation/domain/automation_service.dart';
import 'package:storage_keeper/features/dashboard/domain/attention_feed_engine.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scanner.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

/// View-model powering the V2 Home screen and its Attention Feed.
///
/// Hydrates cached storage, update, and recommendation state immediately and
/// refreshes in the background without clearing visible content or causing
/// layout jumps.
class HomeController extends ChangeNotifier {
  /// Creates a [HomeController].
  HomeController({
    this.attentionFeedEngine,
    this.storageScanner,
    this.updateService,
    this.automationService,
    this.autoCareSettingsRepository,
    this.safeTrashService,
    DateTime Function()? clock,
    this.maxVisibleCards = 4,
  }) : _clock = clock ?? DateTime.now;

  /// Engine supplying ranked Attention Feed recommendations.
  final AttentionFeedEngine? attentionFeedEngine;

  /// Optional scanner used to read cached disk space stats.
  final StorageScanner? storageScanner;

  /// Optional service used to read cached and live update status.
  final UpdateService? updateService;

  /// Optional automation service used to check scheduled Auto Care status.
  final AutomationService? automationService;

  /// Optional V2 Auto Care settings repository.
  final AutoCareSettingsRepository? autoCareSettingsRepository;

  /// Optional Recovery service for held and actually freed space accounting.
  final SafeTrashService? safeTrashService;

  /// Maximum number of recommendation cards shown in the Attention Feed.
  final int maxVisibleCards;

  final DateTime Function() _clock;

  List<RecommendationItem> _allActiveFeedItems = const <RecommendationItem>[];
  StorageScanSnapshot? _storageSnapshot;
  UpdateCheckSnapshot? _updateSnapshot;
  RecoverySpaceSummary? _recoveryStats;
  bool _autoCareActive = false;
  bool _isInitialLoading = false;
  bool _isRefreshingInBackground = false;
  bool _initialized = false;
  bool _disposed = false;
  String? _errorMessage;
  Future<void>? _activeRefresh;

  /// Time-appropriate calm greeting for the Home screen header.
  String get greeting {
    final hour = _clock().hour;
    if (hour < 12) {
      return 'Good morning';
    }
    if (hour < 17) {
      return 'Good afternoon';
    }
    return 'Good evening';
  }

  /// Up to [maxVisibleCards] ranked recommendations for the Attention Feed.
  List<RecommendationItem> get feedItems {
    if (_allActiveFeedItems.length <= maxVisibleCards) {
      return _allActiveFeedItems;
    }
    return List<RecommendationItem>.unmodifiable(
      _allActiveFeedItems.take(maxVisibleCards),
    );
  }

  /// Total number of active recommendations before the card cap is applied.
  int get totalActiveCount => _allActiveFeedItems.length;

  /// Latest volume capacity and free-space statistics, if available.
  DiskVolumeStats? get volumeStats => _storageSnapshot?.volumeStats;

  /// Formatted available storage value for the summary strip.
  String get availableStorageValue {
    final volume = volumeStats;
    if (volume == null) {
      return _isInitialLoading ? 'Checking…' : 'Not scanned';
    }
    return '${ByteFormatter.format(volume.freeBytes)} free';
  }

  /// Supporting subtitle for the available storage metric.
  String get availableStorageSubtitle {
    final volume = volumeStats;
    if (volume == null) {
      return 'Open Storage to scan';
    }
    return 'of ${ByteFormatter.format(volume.totalBytes)}';
  }

  /// Combined reclaimable bytes across all active recommendations.
  int get potentialSavingsBytes {
    return _allActiveFeedItems.fold<int>(
      0,
      (sum, item) => sum + item.sizeBytes,
    );
  }

  /// Formatted potential savings value for the summary strip.
  String get potentialSavingsValue {
    if (_isInitialLoading && _allActiveFeedItems.isEmpty) {
      return 'Checking…';
    }
    final bytes = potentialSavingsBytes;
    if (bytes <= 0) {
      return '0 B';
    }
    return ByteFormatter.format(bytes);
  }

  /// Supporting subtitle for the potential savings metric.
  String get potentialSavingsSubtitle {
    if (_allActiveFeedItems.isEmpty) {
      return 'Nothing to clean';
    }
    final count = _allActiveFeedItems.length;
    return count == 1 ? '1 suggestion' : '$count suggestions';
  }

  /// Bytes currently held in Recovery (still occupying disk space).
  int get heldInRecoveryBytes => _recoveryStats?.heldInRecoveryBytes ?? 0;

  /// Number of active items currently held in Recovery.
  int get heldInRecoveryCount => _recoveryStats?.activeItemCount ?? 0;

  /// Formatted held-in-Recovery value for the summary strip.
  String get heldInRecoveryValue => ByteFormatter.format(heldInRecoveryBytes);

  /// Supporting subtitle for the held-in-Recovery metric.
  String get heldInRecoverySubtitle {
    final count = heldInRecoveryCount;
    if (count == 0) {
      return 'Recovery is empty';
    }
    return count == 1 ? '1 item (still on disk)' : '$count items (still on disk)';
  }

  /// Bytes actually freed on disk via permanent clearing.
  int get actuallyRecoveredBytes => _recoveryStats?.actuallyRecoveredBytes ?? 0;

  /// Formatted actually-freed value for the summary strip.
  String get actuallyRecoveredValue =>
      ByteFormatter.format(actuallyRecoveredBytes);

  /// Supporting subtitle for the actually-freed metric.
  String get actuallyRecoveredSubtitle => 'Permanently cleared';

  /// Latest update check snapshot, if available.
  UpdateCheckSnapshot? get updateSnapshot => _updateSnapshot;

  /// Plain-language update status value for the summary strip.
  String get updateStatusValue {
    final snapshot = _updateSnapshot;
    if (snapshot == null) {
      return _isInitialLoading ? 'Checking…' : 'Not checked';
    }
    if (snapshot.systemRebootRequired) {
      return 'Restart needed';
    }
    final count = snapshot.totalCount;
    if (count == 0) {
      return 'Up to date';
    }
    return count == 1 ? '1 update ready' : '$count updates ready';
  }

  /// Supporting subtitle for the update status metric.
  String get updateStatusSubtitle {
    final snapshot = _updateSnapshot;
    if (snapshot == null) {
      return 'Open Maintain to check';
    }
    if (snapshot.securityCount > 0) {
      final count = snapshot.securityCount;
      return count == 1
          ? '1 security update'
          : '$count security updates';
    }
    if (snapshot.systemRebootRequired) {
      return 'Save work and restart';
    }
    if (snapshot.totalCount == 0) {
      return 'All apps & system current';
    }
    return 'Ready to review';
  }

  /// Whether Auto Care (or scheduled automation) is currently active.
  bool get autoCareActive => _autoCareActive;

  /// Quiet footer message summarizing Auto Care and personal file safety.
  String get footerMessage {
    final careLabel =
        _autoCareActive ? 'Auto Care is active' : 'Auto Care is paused';
    return '$careLabel · Personal files are protected';
  }

  /// Whether the very first load is still in progress with no cached data yet.
  bool get isInitialLoading => _isInitialLoading;

  /// Whether a background refresh is currently running.
  bool get isRefreshingInBackground => _isRefreshingInBackground;

  /// Plain-language error message if the last refresh failed.
  String? get errorMessage => _errorMessage;

  /// Whether at least one local data source (feed, scanner, or updates) is connected.
  bool get hasConnectedSources =>
      attentionFeedEngine != null ||
      storageScanner != null ||
      updateService != null;

  /// Clears any transient error message.
  void clearError() {
    if (_errorMessage != null) {
      _errorMessage = null;
      _notify();
    }
  }

  /// Hydrates cached data immediately and triggers a quiet background refresh.
  Future<void> initialize() async {
    if (_initialized || _disposed) {
      return;
    }
    _initialized = true;
    _isInitialLoading = true;
    _notify();

    await _hydrateCachedState();
    _isInitialLoading = false;
    _notify();

    unawaited(refreshInBackground());
  }

  /// Refreshes the Attention Feed and summary metrics in the background without
  /// clearing existing cards or causing the screen to jump.
  Future<void> refreshInBackground() {
    if (_disposed) {
      return Future<void>.value();
    }
    final existing = _activeRefresh;
    if (existing != null) {
      return existing;
    }

    final future = _performBackgroundRefresh();
    _activeRefresh = future;
    return future;
  }

  /// Marks [item] as reviewed in the Attention Feed.
  Future<RecommendationDecisionResult?> reviewItem(
    RecommendationItem item,
  ) async {
    return _applyDecision(item, RecommendationDecision.review);
  }

  /// Snoozes [item] so it reappears after [duration] (defaults to 24 hours).
  Future<RecommendationDecisionResult?> remindLater(
    RecommendationItem item, {
    Duration duration = const Duration(hours: 24),
  }) async {
    return _applyDecision(
      item,
      RecommendationDecision.remindLater,
      snoozeDuration: duration,
    );
  }

  /// Ignores [item] until something material changes.
  Future<RecommendationDecisionResult?> ignoreItem(
    RecommendationItem item,
  ) async {
    return _applyDecision(item, RecommendationDecision.ignore);
  }

  Future<void> _hydrateCachedState() async {
    final results = await Future.wait<Object?>(<Future<Object?>>[
      _safeLoad(() => storageScanner?.loadCachedSnapshot()),
      _safeLoad(() => updateService?.loadCachedSnapshot()),
      _safeLoad(() => attentionFeedEngine?.getActiveFeed()),
      _safeLoad(_loadAutoCareActive),
      _safeLoad(() => safeTrashService?.getRecoveryStats()),
    ]);

    if (_disposed) {
      return;
    }

    final storage = results[0] as StorageScanSnapshot?;
    final updates = results[1] as UpdateCheckSnapshot?;
    final feed = results[2] as List<RecommendationItem>?;
    final autoCare = results[3] as bool?;
    final recoveryStats = results[4] as RecoverySpaceSummary?;

    if (storage != null) {
      _storageSnapshot = storage;
    }
    if (updates != null) {
      _updateSnapshot = updates;
    }
    if (feed != null) {
      _allActiveFeedItems = List<RecommendationItem>.unmodifiable(feed);
    }
    if (autoCare != null) {
      _autoCareActive = autoCare;
    }
    if (recoveryStats != null) {
      _recoveryStats = recoveryStats;
    }
  }

  Future<void> _performBackgroundRefresh() async {
    _isRefreshingInBackground = true;
    _errorMessage = null;
    _notify();

    try {
      final results = await Future.wait<Object?>(<Future<Object?>>[
        _safeLoad(() => attentionFeedEngine?.refresh()),
        _safeLoad(() => storageScanner?.loadCachedSnapshot()),
        _safeLoad(() => updateService?.loadCachedSnapshot()),
        _safeLoad(_loadAutoCareActive),
        _safeLoad(() => safeTrashService?.getRecoveryStats()),
      ]);

      if (_disposed) {
        return;
      }

      final feed = results[0] as List<RecommendationItem>?;
      final storage = results[1] as StorageScanSnapshot?;
      final updates = results[2] as UpdateCheckSnapshot?;
      final autoCare = results[3] as bool?;
      final recoveryStats = results[4] as RecoverySpaceSummary?;

      if (feed != null) {
        _allActiveFeedItems = List<RecommendationItem>.unmodifiable(feed);
      }
      if (storage != null) {
        _storageSnapshot = storage;
      }
      if (updates != null) {
        _updateSnapshot = updates;
      }
      if (recoveryStats != null) {
        _recoveryStats = recoveryStats;
      }
      if (autoCare != null) {
        _autoCareActive = autoCare;
      }
    } finally {
      _activeRefresh = null;
      _isRefreshingInBackground = false;
      _notify();
    }
  }

  Future<RecommendationDecisionResult?> _applyDecision(
    RecommendationItem item,
    RecommendationDecision decision, {
    Duration? snoozeDuration,
  }) async {
    final engine = attentionFeedEngine;
    if (engine == null || _disposed) {
      return null;
    }

    if (_activeRefresh != null) {
      await _activeRefresh;
      if (_disposed) {
        return null;
      }
    }

    final result = await engine.decide(
      item.key,
      decision: decision,
      snoozeDuration: snoozeDuration,
    );

    if (_disposed) {
      return result;
    }

    final updatedFeed = await _safeLoad(engine.getActiveFeed);
    if (updatedFeed != null && !_disposed) {
      _allActiveFeedItems = List<RecommendationItem>.unmodifiable(updatedFeed);
      _notify();
    }
    return result;
  }

  Future<bool> _loadAutoCareActive() async {
    if (autoCareSettingsRepository != null) {
      final settings = await autoCareSettingsRepository!.getAll();
      if (settings.any((entry) => entry.isEnabled)) {
        return true;
      }
    }
    if (automationService != null) {
      final config = await automationService!.loadConfig();
      if (config.jobs.any((job) => job.isEnabled)) {
        return true;
      }
    }
    return false;
  }

  Future<T?> _safeLoad<T>(Future<T?>? Function() loader) async {
    try {
      return await loader();
    } catch (error) {
      _errorMessage ??= 'Some local data could not be loaded: $error';
      return null;
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
