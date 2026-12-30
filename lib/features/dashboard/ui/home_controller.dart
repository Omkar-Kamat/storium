import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:storage_keeper/core/database/repositories/auto_care_settings_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/automation/domain/automation_service.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/data/recommendation_deduplicator.dart';
import 'package:storage_keeper/features/dashboard/domain/attention_feed_engine.dart';
import 'package:storage_keeper/features/dashboard/domain/home_models.dart';
import 'package:storage_keeper/features/dashboard/domain/quick_care_service.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scanner.dart';
import 'package:storage_keeper/features/external_drives/domain/external_drive_models.dart';
import 'package:storage_keeper/features/external_drives/domain/external_drive_service.dart';
import 'package:storage_keeper/features/storage/domain/storage_timeline_models.dart';
import 'package:storage_keeper/features/storage/domain/storage_timeline_service.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

/// View-model powering the V3 Home screen, connected-drive overview,
/// deduplicated Attention Feed, change summary, and Quick Care plan
/// (`HOM-01` to `HOM-08`, `UI-09`).
class HomeController extends ChangeNotifier {
  /// Creates a [HomeController].
  HomeController({
    this.attentionFeedEngine,
    this.storageScanner,
    this.updateService,
    this.automationService,
    this.autoCareSettingsRepository,
    this.safeTrashService,
    this.diskSpaceProvider,
    this.externalDriveService,
    this.storageTimelineService,
    this.settingsService,
    this.quickCareService,
    this.primaryVolumePath = '/',
    this.deduplicator = const RecommendationDeduplicator(),
    DateTime Function()? clock,
    this.maxVisibleCards = 4,
  }) : _clock = clock ?? DateTime.now;

  static const String _lastVisitAtKey = 'home_last_visit_at';
  static const String _lastVisitFreeBytesKey = 'home_last_visit_free_bytes';
  static const String _lastVisitUsedBytesKey = 'home_last_visit_used_bytes';
  static const int _meaningfulDeltaThresholdBytes = 50 * 1024 * 1024;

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

  /// Optional disk space provider for accurate live primary volume stats (`HOM-01`).
  final DiskSpaceProvider? diskSpaceProvider;

  /// Optional external drive service for connected removable drives (`HOM-01`).
  final ExternalDriveService? externalDriveService;

  /// Optional timeline service for meaningful storage change attribution (`HOM-06`).
  final StorageTimelineService? storageTimelineService;

  /// Optional settings service for recording last visit baseline (`HOM-06`).
  final SettingsService? settingsService;

  /// Optional Quick Care coordinator reusing existing feature engines (`HOM-04`).
  final QuickCareService? quickCareService;

  /// Primary volume path queried when [diskSpaceProvider] is configured.
  final String primaryVolumePath;

  /// Deduplicator used to compute honest non-inflated potential savings (`HOM-05`).
  final RecommendationDeduplicator deduplicator;

  /// Maximum number of recommendation cards shown in the Attention Feed.
  final int maxVisibleCards;

  final DateTime Function() _clock;

  List<RecommendationItem> _allActiveFeedItems = const <RecommendationItem>[];
  StorageScanSnapshot? _storageSnapshot;
  DiskVolumeStats? _primaryVolumeStats;
  List<ExternalDrive> _externalDrives = const <ExternalDrive>[];
  UpdateCheckSnapshot? _updateSnapshot;
  RecoverySpaceSummary? _recoveryStats;
  HomeChangeSummary _changeSummary = const HomeChangeSummary.none();
  QuickCareExecutionResult? _lastQuickCareResult;
  bool _autoCareActive = false;
  bool _isInitialLoading = false;
  bool _isRefreshingInBackground = false;
  bool _isBuildingQuickCare = false;
  bool _isExecutingQuickCare = false;
  bool _initialized = false;
  bool _visitBaselineRecorded = false;
  bool _disposed = false;
  String? _errorMessage;
  Future<void>? _activeRefresh;
  StreamSubscription<List<ExternalDrive>>? _drivesSubscription;

  DateTime? _previousVisitAt;
  int? _previousFreeBytes;
  int? _previousUsedBytes;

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

  /// All active recommendations before the card cap is applied.
  List<RecommendationItem> get allActiveFeedItems => _allActiveFeedItems;

  /// Total number of active recommendations before the card cap is applied.
  int get totalActiveCount => _allActiveFeedItems.length;

  /// Whether the Home screen is in a quiet all-clear state (`HOM-08`).
  bool get isAllClear =>
      !_isInitialLoading &&
      _errorMessage == null &&
      hasConnectedSources &&
      _allActiveFeedItems.isEmpty;

  /// Latest primary volume capacity and free-space statistics, if available.
  DiskVolumeStats? get volumeStats =>
      _primaryVolumeStats ?? _storageSnapshot?.volumeStats;

  /// Accurate list of connected primary and external drives (`HOM-01`).
  List<HomeDriveOverview> get connectedDrives {
    final drives = <HomeDriveOverview>[];
    final seenMounts = <String>{};

    final primary = volumeStats;
    if (primary != null && primary.totalBytes > 0) {
      seenMounts.add(primary.mountPath);
      drives.add(
        HomeDriveOverview(
          id: primary.mountPath,
          label: primary.mountPath == '/' ? 'System & Home' : primary.mountPath,
          mountPath: primary.mountPath,
          fileSystemType: 'local',
          totalBytes: primary.totalBytes,
          usedBytes: primary.usedBytes,
          freeBytes: primary.freeBytes,
          isPrimary: true,
        ),
      );
    }

    for (final ext in _externalDrives) {
      if (seenMounts.contains(ext.mountPath)) {
        continue;
      }
      seenMounts.add(ext.mountPath);
      drives.add(
        HomeDriveOverview(
          id: ext.mountPath,
          label: ext.label,
          mountPath: ext.mountPath,
          fileSystemType: ext.fileSystemType,
          totalBytes: ext.totalBytes,
          usedBytes: ext.usedBytes,
          freeBytes: ext.freeBytes,
          isRemovable: ext.isRemovable,
          isReadOnly: ext.isReadOnly,
          transport: ext.transport,
        ),
      );
    }

    return List<HomeDriveOverview>.unmodifiable(drives);
  }

  /// Total free space across all connected drives.
  int get totalConnectedFreeBytes {
    final drives = connectedDrives;
    if (drives.isEmpty) {
      return volumeStats?.freeBytes ?? 0;
    }
    return drives.fold<int>(0, (sum, d) => sum + d.freeBytes);
  }

  /// Total capacity across all connected drives.
  int get totalConnectedCapacityBytes {
    final drives = connectedDrives;
    if (drives.isEmpty) {
      return volumeStats?.totalBytes ?? 0;
    }
    return drives.fold<int>(0, (sum, d) => sum + d.totalBytes);
  }

  /// Formatted available storage value for the summary strip (`HOM-01`).
  String get availableStorageValue {
    final drives = connectedDrives;
    if (drives.isEmpty) {
      final volume = volumeStats;
      if (volume == null) {
        return _isInitialLoading ? 'Checking…' : 'Not scanned';
      }
      return '${ByteFormatter.format(volume.freeBytes)} free';
    }
    return '${ByteFormatter.format(totalConnectedFreeBytes)} free';
  }

  /// Supporting subtitle for the available storage metric (`HOM-01`).
  String get availableStorageSubtitle {
    final drives = connectedDrives;
    if (drives.isEmpty) {
      final volume = volumeStats;
      if (volume == null) {
        return 'Open Storage to scan';
      }
      return 'of ${ByteFormatter.format(volume.totalBytes)}';
    }
    if (drives.length == 1) {
      return 'of ${ByteFormatter.format(drives.first.totalBytes)}';
    }
    return 'across ${drives.length} drives';
  }

  /// Honest, deduplicated reclaimable bytes across active recommendations (`HOM-05`).
  int get potentialSavingsBytes =>
      deduplicator.computeHonestSavingsBytes(_allActiveFeedItems);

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
    final reclaimableCount = _allActiveFeedItems
        .where((item) => item.isReclaimableSavings && item.sizeBytes > 0)
        .length;
    if (reclaimableCount == 0) {
      return 'Nothing to clean';
    }
    return reclaimableCount == 1
        ? '1 cleanup suggestion'
        : '$reclaimableCount cleanup suggestions';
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
    return count == 1
        ? '1 item (still on disk)'
        : '$count items (still on disk)';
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
      return count == 1 ? '1 security update' : '$count security updates';
    }
    if (snapshot.systemRebootRequired) {
      return 'Save work and restart';
    }
    if (snapshot.totalCount == 0) {
      return 'All apps & system current';
    }
    return 'Ready to review';
  }

  /// Meaningful storage changes since the user's last Home visit (`HOM-06`).
  HomeChangeSummary get changeSummary => _changeSummary;

  /// Whether Quick Care is available to build a reviewable plan (`HOM-04`).
  bool get canOpenQuickCare =>
      quickCareService != null &&
      _allActiveFeedItems.isNotEmpty &&
      !_isInitialLoading;

  /// Whether a Quick Care plan is currently being built.
  bool get isBuildingQuickCare => _isBuildingQuickCare;

  /// Whether a Quick Care plan is currently executing.
  bool get isExecutingQuickCare => _isExecutingQuickCare;

  /// Most recent Quick Care execution outcome, if any.
  QuickCareExecutionResult? get lastQuickCareResult => _lastQuickCareResult;

  /// Clears the recent Quick Care result banner.
  void clearLastQuickCareResult() {
    if (_lastQuickCareResult != null) {
      _lastQuickCareResult = null;
      _notify();
    }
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

  /// Whether at least one local data source is connected.
  bool get hasConnectedSources =>
      attentionFeedEngine != null ||
      storageScanner != null ||
      updateService != null ||
      diskSpaceProvider != null ||
      externalDriveService != null;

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

    if (externalDriveService != null) {
      _drivesSubscription = externalDriveService!.watchDrives().listen(
        (drives) {
          if (_disposed) {
            return;
          }
          _externalDrives = List<ExternalDrive>.unmodifiable(drives);
          _notify();
        },
      );
    }

    await _loadPreviousVisitBaseline();
    await _hydrateCachedState();
    _isInitialLoading = false;
    _notify();

    unawaited(refreshInBackground());
  }

  /// Refreshes the Attention Feed, connected drives, and summary metrics in
  /// the background without clearing existing cards or causing the screen to jump.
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

  /// Builds a reviewable Quick Care plan from active recommendations (`HOM-04`).
  Future<QuickCarePlan?> buildQuickCarePlan() async {
    final service = quickCareService;
    if (service == null || _disposed) {
      return null;
    }
    _isBuildingQuickCare = true;
    _notify();
    try {
      return await service.buildPlan(_allActiveFeedItems);
    } finally {
      _isBuildingQuickCare = false;
      _notify();
    }
  }

  /// Updates step selection inside a [QuickCarePlan].
  QuickCarePlan? toggleQuickCareStep(
    QuickCarePlan plan, {
    required String stepId,
    required bool isSelected,
  }) {
    final service = quickCareService;
    if (service == null) {
      return null;
    }
    return service.toggleStep(plan, stepId: stepId, isSelected: isSelected);
  }

  /// Executes an explicitly confirmed [QuickCarePlan] and refreshes Home (`HOM-04`).
  Future<QuickCareExecutionResult?> executeQuickCarePlan(
    QuickCarePlan plan, {
    required bool userApproved,
  }) async {
    final service = quickCareService;
    if (service == null || _disposed) {
      return null;
    }
    _isExecutingQuickCare = true;
    _notify();
    try {
      final result = await service.executePlan(plan, userApproved: userApproved);
      if (!_disposed) {
        _lastQuickCareResult = result;
      }
      await refreshInBackground();
      return result;
    } finally {
      _isExecutingQuickCare = false;
      _notify();
    }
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

  Future<void> _loadPreviousVisitBaseline() async {
    final settings = settingsService;
    if (settings == null) {
      return;
    }
    _previousVisitAt = await _safeLoad(() => settings.getDateTime(_lastVisitAtKey));
    _previousFreeBytes =
        await _safeLoad(() => settings.getInt(_lastVisitFreeBytesKey));
    _previousUsedBytes =
        await _safeLoad(() => settings.getInt(_lastVisitUsedBytesKey));
  }

  Future<void> _hydrateCachedState() async {
    final results = await Future.wait<Object?>(<Future<Object?>>[
      _safeLoad(() => storageScanner?.loadCachedSnapshot()),
      _safeLoad(() => updateService?.loadCachedSnapshot()),
      _safeLoad(() => attentionFeedEngine?.getActiveFeed()),
      _safeLoad(_loadAutoCareActive),
      _safeLoad(() => safeTrashService?.getRecoveryStats()),
      _safeLoad(() => diskSpaceProvider?.getVolumeStats(primaryVolumePath)),
      _safeLoad(() => externalDriveService?.listConnectedDrives()),
    ]);

    if (_disposed) {
      return;
    }

    final storage = results[0] as StorageScanSnapshot?;
    final updates = results[1] as UpdateCheckSnapshot?;
    final feed = results[2] as List<RecommendationItem>?;
    final autoCare = results[3] as bool?;
    final recoveryStats = results[4] as RecoverySpaceSummary?;
    final primaryVolume = results[5] as DiskVolumeStats?;
    final externalDrives = results[6] as List<ExternalDrive>?;

    if (storage != null) {
      _storageSnapshot = storage;
    }
    if (primaryVolume != null && primaryVolume.totalBytes > 0) {
      _primaryVolumeStats = primaryVolume;
    }
    if (externalDrives != null) {
      _externalDrives = List<ExternalDrive>.unmodifiable(externalDrives);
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
        _safeLoad(() => diskSpaceProvider?.getVolumeStats(primaryVolumePath)),
        _safeLoad(() => externalDriveService?.listConnectedDrives()),
        _safeLoad(() => storageTimelineService?.loadReport(TimelinePeriod.days7)),
      ]);

      if (_disposed) {
        return;
      }

      final feed = results[0] as List<RecommendationItem>?;
      final storage = results[1] as StorageScanSnapshot?;
      final updates = results[2] as UpdateCheckSnapshot?;
      final autoCare = results[3] as bool?;
      final recoveryStats = results[4] as RecoverySpaceSummary?;
      final primaryVolume = results[5] as DiskVolumeStats?;
      final externalDrives = results[6] as List<ExternalDrive>?;
      final timelineReport = results[7] as StorageTimelineReport?;

      if (feed != null) {
        _allActiveFeedItems = List<RecommendationItem>.unmodifiable(feed);
      }
      if (storage != null) {
        _storageSnapshot = storage;
      }
      if (primaryVolume != null && primaryVolume.totalBytes > 0) {
        _primaryVolumeStats = primaryVolume;
      }
      if (externalDrives != null) {
        _externalDrives = List<ExternalDrive>.unmodifiable(externalDrives);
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

      _changeSummary = _computeChangeSummary(timelineReport);
      await _recordCurrentVisitBaseline();
    } finally {
      _activeRefresh = null;
      _isRefreshingInBackground = false;
      _notify();
    }
  }

  HomeChangeSummary _computeChangeSummary(StorageTimelineReport? timeline) {
    final details = <String>[];
    var freeDelta = 0;
    var usedDelta = 0;

    final currentVolume = volumeStats;
    if (currentVolume != null &&
        currentVolume.totalBytes > 0 &&
        _previousFreeBytes != null) {
      freeDelta = currentVolume.freeBytes - _previousFreeBytes!;
      if (_previousUsedBytes != null) {
        usedDelta = currentVolume.usedBytes - _previousUsedBytes!;
      }
      if (freeDelta >= _meaningfulDeltaThresholdBytes) {
        details.add(
          'Available space increased by ${ByteFormatter.format(freeDelta)} since your last visit.',
        );
      } else if (freeDelta <= -_meaningfulDeltaThresholdBytes) {
        details.add(
          'Available space decreased by ${ByteFormatter.format(freeDelta.abs())} since your last visit.',
        );
      }
    }

    if (timeline != null &&
        timeline.historyStatus == TimelineHistoryStatus.ready &&
        timeline.largestContributors.isNotEmpty) {
      final top = timeline.largestContributors.first;
      if (top.deltaBytes.abs() >= _meaningfulDeltaThresholdBytes) {
        final direction = top.deltaBytes > 0 ? 'grew' : 'shrank';
        details.add(
          '${top.title} $direction by ${ByteFormatter.format(top.deltaBytes.abs())} recently.',
        );
      }
    }

    final updates = _updateSnapshot;
    if (updates != null && updates.securityCount > 0) {
      final count = updates.securityCount;
      details.add(
        count == 1
            ? '1 security update is waiting for review.'
            : '$count security updates are waiting for review.',
      );
    }

    if (details.isEmpty) {
      return HomeChangeSummary.none(lastVisitAt: _previousVisitAt);
    }

    final headline = freeDelta >= _meaningfulDeltaThresholdBytes
        ? 'More space available since your last visit'
        : freeDelta <= -_meaningfulDeltaThresholdBytes
            ? 'Storage usage changed since your last visit'
            : 'Changes since your last visit';

    return HomeChangeSummary(
      lastVisitAt: _previousVisitAt,
      freeSpaceDeltaBytes: freeDelta,
      usedSpaceDeltaBytes: usedDelta,
      headline: headline,
      details: List<String>.unmodifiable(details),
      hasMeaningfulChanges: true,
    );
  }

  Future<void> _recordCurrentVisitBaseline() async {
    if (_visitBaselineRecorded) {
      return;
    }
    final settings = settingsService;
    final volume = volumeStats;
    if (settings == null || volume == null || volume.totalBytes <= 0) {
      return;
    }
    _visitBaselineRecorded = true;
    await _safeLoad(() => settings.setDateTime(_lastVisitAtKey, _clock().toUtc()));
    await _safeLoad(
      () => settings.setInt(_lastVisitFreeBytesKey, volume.freeBytes),
    );
    await _safeLoad(
      () => settings.setInt(_lastVisitUsedBytesKey, volume.usedBytes),
    );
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
    unawaited(_drivesSubscription?.cancel());
    super.dispose();
  }
}
