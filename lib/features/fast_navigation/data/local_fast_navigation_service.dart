import 'dart:convert';
import 'dart:io';

import 'package:storage_keeper/core/database/models/scan_cache_entry.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/favourite_folders_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_cache_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/services/protected_location_checker.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/dashboard/domain/attention_feed_engine.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_repo_service.dart';
import 'package:storage_keeper/features/fast_navigation/data/installed_apps_catalog.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_models.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_service.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fuzzy_matcher.dart';
import 'package:storage_keeper/features/fast_navigation/domain/natural_language_search_parser.dart';

/// Local-only [FastNavigationService] indexing actions, screens, settings,
/// recommendations, favourite folders, projects, apps, and indexed files/folders
/// without any network calls or document-content indexing.
class LocalFastNavigationService implements FastNavigationService {
  /// Creates a [LocalFastNavigationService].
  LocalFastNavigationService({
    this.scanCacheRepository,
    this.unifiedIndexRepository,
    this.indexVolumeRepository,
    this.favouriteFoldersRepository,
    this.protectedLocationsRepository,
    this.settingsService,
    this.attentionFeedEngine,
    this.recommendationsLoader,
    this.developerRepoService,
    this.projectsLoader,
    this.installedAppsCatalog,
    this.homeDirectoryPath,
    this.clock,
    this.maxFileResults = 12,
    this.maxFolderResults = 8,
  });

  /// Local SQLite scan cache used for legacy fallback search.
  final ScanCacheRepository? scanCacheRepository;

  /// Shared V3 unified index repository used for fast FTS5 file and folder search.
  final UnifiedIndexRepository? unifiedIndexRepository;

  /// Optional volume repository for drive filters and offline drive labels.
  final IndexVolumeRepository? indexVolumeRepository;

  /// Optional repository of user favourite folders with numbered shortcuts.
  final FavouriteFoldersRepository? favouriteFoldersRepository;

  /// Optional repository of user-protected locations (`SRC-09`).
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Optional settings service for `never_touch_folders` and `media_excluded_folders` (`SRC-09`).
  final SettingsService? settingsService;

  /// Optional Attention Feed engine used when [recommendationsLoader] is omitted.
  final AttentionFeedEngine? attentionFeedEngine;

  /// Optional fast loader for currently active recommendations.
  final Future<List<RecommendationItem>> Function()? recommendationsLoader;

  /// Optional developer repository service for searching discovered projects (`SRC-01`).
  final DeveloperRepoService? developerRepoService;

  /// Optional fast loader for cached developer projects (`SRC-01`).
  final Future<List<GitRepoInfo>> Function()? projectsLoader;

  /// Optional catalog of locally installed `.desktop` applications (`SRC-01`).
  final InstalledAppsCatalog? installedAppsCatalog;

  /// Optional override for user's home directory (used for location filters).
  final String? homeDirectoryPath;

  /// Optional clock override for deterministic date filter parsing.
  final DateTime Function()? clock;

  /// Maximum number of file results returned per query when paginating.
  final int maxFileResults;

  /// Maximum number of folder results returned per query.
  final int maxFolderResults;

  static const String _excludedFoldersSettingKey = 'media_excluded_folders';

  @override
  Future<FastNavigationSearchResults> search(
    String query, {
    bool includeLabs = false,
    bool includeHibernation = false,
    FastNavigationCategory? categoryFilter,
    SearchFilters? filters,
    bool parseNaturalLanguage = true,
    int offset = 0,
    int limit = 30,
  }) async {
    final trimmed = query.trim();
    final safeOffset = offset < 0 ? 0 : offset;
    final safeLimit = limit < 1 ? 1 : limit;

    final volumes = await _loadVolumes();
    final availableDrives = volumes
        .where((v) => v.id != null)
        .map(
          (v) => SearchDriveOption(
            volumeId: v.id!,
            label: v.label.isNotEmpty ? v.label : v.mountPath,
            mountPath: v.mountPath,
            isOnline: v.isOnline,
          ),
        )
        .toList(growable: false);
    final volumeById = <int, IndexVolume>{
      for (final v in volumes)
        if (v.id != null) v.id!: v,
    };

    final resolvedHome = _resolveHomeDirectory();
    final parsed = parseNaturalLanguage && trimmed.isNotEmpty
        ? NaturalLanguageSearchParser(
            homeDirectoryPath: resolvedHome,
            clock: clock,
          ).parse(trimmed, availableDrives: availableDrives)
        : ParsedSearchQuery(
            originalQuery: query,
            remainingText: trimmed,
            filters: SearchFilters.empty,
          );

    final effectiveFilters = filters != null
        ? parsed.filters.merge(filters)
        : parsed.filters;
    final textQuery = parsed.remainingText;
    final lowerTextQuery = textQuery.toLowerCase();

    final isSubsequentPage = safeOffset > 0;
    final nonIndexedItems = <FastNavigationItem>[];

    // Non-indexed categories only appear on the first page and when no
    // file-specific structured filters (size/date/type/location/drive) are active.
    final hasFileSpecificFilter = effectiveFilters.minSizeBytes != null ||
        effectiveFilters.maxSizeBytes != null ||
        effectiveFilters.minModifiedAtMs != null ||
        effectiveFilters.maxModifiedAtMs != null ||
        effectiveFilters.fileCategory != null ||
        effectiveFilters.extensionFilter != null ||
        effectiveFilters.locationPrefix != null ||
        effectiveFilters.volumeId != null ||
        effectiveFilters.onlineOnly != null;

    if (!isSubsequentPage && !hasFileSpecificFilter) {
      final actions = _buildActions();
      final screens = _buildScreens(
        includeLabs: includeLabs,
        includeHibernation: includeHibernation,
      );
      final settings = _buildSettings(includeLabs: includeLabs);
      final favourites = await _loadFavourites();
      final recommendations = await _loadRecommendations();
      final projects = await _loadProjects();
      final apps = await _loadApps(
        loadWhenEmpty: categoryFilter == FastNavigationCategory.app,
        hasTextQuery: lowerTextQuery.isNotEmpty,
      );

      nonIndexedItems.addAll(<FastNavigationItem>[
        ...favourites,
        ...actions,
        ...screens,
        ...settings,
        ...recommendations,
        ...projects,
        ...apps,
      ]);
    }

    final scoredNonIndexed = <({FastNavigationItem item, int score})>[];
    for (final item in nonIndexedItems) {
      if (categoryFilter != null && item.category != categoryFilter) {
        continue;
      }
      if (lowerTextQuery.isEmpty) {
        scoredNonIndexed.add((item: item, score: _categoryPriority(item.category)));
      } else {
        final score = _scoreItem(item, lowerTextQuery);
        if (score > 0) {
          scoredNonIndexed.add((item: item, score: score));
        }
      }
    }

    if (lowerTextQuery.isNotEmpty) {
      scoredNonIndexed.sort((a, b) => b.score.compareTo(a.score));
    }

    final shouldSearchIndex = trimmed.isNotEmpty ||
        effectiveFilters.isNotEmpty ||
        categoryFilter == FastNavigationCategory.file ||
        categoryFilter == FastNavigationCategory.folder;

    var indexedItems = <FastNavigationItem>[];
    var hasMore = false;

    if (shouldSearchIndex &&
        (categoryFilter == null ||
            categoryFilter == FastNavigationCategory.file ||
            categoryFilter == FastNavigationCategory.folder)) {
      final indexPage = await _searchFilesAndFolders(
        textQuery: textQuery,
        filters: effectiveFilters,
        categoryFilter: categoryFilter ?? parsed.targetCategory,
        volumeById: volumeById,
        offset: safeOffset,
        limit: safeLimit,
      );
      indexedItems = indexPage.items;
      hasMore = indexPage.hasMore;
    }

    final combined = <FastNavigationItem>[
      ...scoredNonIndexed.map((e) => e.item),
      ...indexedItems,
    ];

    return FastNavigationSearchResults(
      query: query,
      items: List<FastNavigationItem>.unmodifiable(combined),
      parsedQuery: parsed,
      appliedFilters: effectiveFilters,
      hasMore: hasMore,
      nextOffset: hasMore ? safeOffset + indexedItems.length : safeOffset,
      availableDrives: availableDrives,
    );
  }

  List<FastNavigationItem> _buildActions() {
    return <FastNavigationItem>[
      const FastNavigationItem(
        id: 'action:clean_now',
        title: 'Clean now',
        subtitle: 'Review safe clutter, caches, and duplicates to move to Recovery',
        category: FastNavigationCategory.action,
        icon: FastNavigationIcon.clean,
        keywords: <String>['clean', 'cleanup', 'junk', 'cache', 'duplicates', 'free space'],
        actionKind: FastNavigationActionKind.cleanNow,
      ),
      const FastNavigationItem(
        id: 'action:start_quick_review',
        title: 'Start quick review',
        subtitle: 'Open File Inbox and review files with keyboard or swipe',
        category: FastNavigationCategory.action,
        icon: FastNavigationIcon.review,
        keywords: <String>['review', 'swipe', 'inbox', 'organise', 'sort', 'photos', 'triage'],
        actionKind: FastNavigationActionKind.startQuickReview,
      ),
      const FastNavigationItem(
        id: 'action:check_updates',
        title: 'Check updates',
        subtitle: 'Check system, Snap, and Flatpak updates now',
        category: FastNavigationCategory.action,
        icon: FastNavigationIcon.updates,
        keywords: <String>['update', 'updates', 'maintain', 'apt', 'snap', 'flatpak', 'security'],
        actionKind: FastNavigationActionKind.checkUpdates,
      ),
      const FastNavigationItem(
        id: 'action:scan_storage',
        title: 'Scan storage now',
        subtitle: 'Refresh folder sizes and local file index',
        category: FastNavigationCategory.action,
        icon: FastNavigationIcon.storage,
        keywords: <String>['scan', 'rescan', 'disk', 'storage', 'refresh'],
        actionKind: FastNavigationActionKind.scanStorage,
      ),
      const FastNavigationItem(
        id: 'action:open_recovery',
        title: 'Open Recovery',
        subtitle: 'Restore or permanently clear items held in Recovery',
        category: FastNavigationCategory.action,
        icon: FastNavigationIcon.recovery,
        keywords: <String>['recovery', 'trash', 'restore', 'undo', 'empty'],
        actionKind: FastNavigationActionKind.openRecovery,
      ),
      const FastNavigationItem(
        id: 'action:open_timeline',
        title: 'Where space went',
        subtitle: 'Compare storage growth over 7, 30, or 90 days',
        category: FastNavigationCategory.action,
        icon: FastNavigationIcon.timeline,
        keywords: <String>['timeline', 'history', 'growth', 'where space went'],
        actionKind: FastNavigationActionKind.openTimeline,
      ),
      const FastNavigationItem(
        id: 'action:open_auto_care',
        title: 'Configure Auto Care',
        subtitle: 'Toggle automatic background checks and safe cleanup',
        category: FastNavigationCategory.action,
        icon: FastNavigationIcon.autoCare,
        keywords: <String>['auto care', 'automation', 'schedule', 'background'],
        actionKind: FastNavigationActionKind.openAutoCare,
      ),
      const FastNavigationItem(
        id: 'action:refresh_current',
        title: 'Refresh current view',
        subtitle: 'Reload data in the active destination',
        category: FastNavigationCategory.action,
        icon: FastNavigationIcon.storage,
        shortcutHint: 'F5',
        keywords: <String>['refresh', 'reload', 'sync', 'update'],
        actionKind: FastNavigationActionKind.refreshCurrent,
      ),
      const FastNavigationItem(
        id: 'action:toggle_sidebar',
        title: 'Toggle navigation sidebar',
        subtitle: 'Collapse or expand the side navigation rail',
        category: FastNavigationCategory.action,
        icon: FastNavigationIcon.home,
        shortcutHint: 'Ctrl+B',
        keywords: <String>['sidebar', 'collapse', 'expand', 'navigation', 'rail'],
        actionKind: FastNavigationActionKind.toggleSidebar,
      ),
      const FastNavigationItem(
        id: 'action:open_activity',
        title: 'Open Activity & Operations',
        subtitle: 'Monitor active tasks, history, batch undo, and Recovery',
        category: FastNavigationCategory.action,
        icon: FastNavigationIcon.activity,
        shortcutHint: 'Alt+5',
        keywords: <String>['activity', 'operations', 'history', 'undo', 'tasks'],
        actionKind: FastNavigationActionKind.openActivity,
      ),
      const FastNavigationItem(
        id: 'action:open_settings',
        title: 'Open Settings',
        subtitle: 'Preferences, privacy, protection, and authentication',
        category: FastNavigationCategory.action,
        icon: FastNavigationIcon.settings,
        shortcutHint: 'Ctrl+,',
        keywords: <String>['settings', 'preferences', 'privacy', 'protection'],
        actionKind: FastNavigationActionKind.openSettings,
      ),
      const FastNavigationItem(
        id: 'action:open_places',
        title: 'Manage Favourite & Protected Folders',
        subtitle: 'Configure favourite shortcuts and protected locations',
        category: FastNavigationCategory.action,
        icon: FastNavigationIcon.favourite,
        keywords: <String>['places', 'favourites', 'protected', 'folders'],
        actionKind: FastNavigationActionKind.openPlaces,
      ),
    ];
  }

  List<FastNavigationItem> _buildScreens({
    required bool includeLabs,
    required bool includeHibernation,
  }) {
    return <FastNavigationItem>[
      const FastNavigationItem(
        id: 'screen:home',
        title: 'Home',
        subtitle: 'Storage health, available space, and attention feed',
        category: FastNavigationCategory.screen,
        icon: FastNavigationIcon.home,
        shortcutHint: 'Alt+1',
        keywords: <String>['dashboard', 'overview', 'feed'],
        screenTarget: FastNavigationScreenTarget.home,
      ),
      const FastNavigationItem(
        id: 'screen:storage',
        title: 'Storage Explorer',
        subtitle: 'Browse folders, sizes, and file categories',
        category: FastNavigationCategory.screen,
        icon: FastNavigationIcon.storage,
        shortcutHint: 'Alt+2',
        keywords: <String>['disk', 'folders', 'files', 'space'],
        screenTarget: FastNavigationScreenTarget.storage,
      ),
      const FastNavigationItem(
        id: 'screen:smart_cleanup',
        title: 'Smart Cleanup',
        subtitle: 'Clean regenerable caches, duplicates, and old files',
        category: FastNavigationCategory.screen,
        icon: FastNavigationIcon.clean,
        keywords: <String>['cleanup', 'duplicates', 'best copy', 'large files'],
        screenTarget: FastNavigationScreenTarget.smartCleanup,
      ),
      const FastNavigationItem(
        id: 'screen:timeline',
        title: 'Where space went',
        subtitle: 'Storage timeline across 7, 30, and 90 days',
        category: FastNavigationCategory.screen,
        icon: FastNavigationIcon.timeline,
        keywords: <String>['timeline', 'history', 'snapshots'],
        screenTarget: FastNavigationScreenTarget.timeline,
      ),
      const FastNavigationItem(
        id: 'screen:recovery',
        title: 'Recovery',
        subtitle: 'Restore or permanently clear deleted items',
        category: FastNavigationCategory.screen,
        icon: FastNavigationIcon.recovery,
        keywords: <String>['trash', 'restore', 'undo', 'deleted'],
        screenTarget: FastNavigationScreenTarget.recovery,
      ),
      if (includeHibernation)
        const FastNavigationItem(
          id: 'screen:hibernation',
          title: 'Project Hibernation',
          subtitle: 'Clean regenerable build outputs in inactive projects',
          category: FastNavigationCategory.screen,
          icon: FastNavigationIcon.clean,
          keywords: <String>['developer', 'projects', 'build', 'hibernate'],
          screenTarget: FastNavigationScreenTarget.hibernation,
        ),
      const FastNavigationItem(
        id: 'screen:organise',
        title: 'Organise (File Inbox)',
        subtitle: 'Sort downloads, photos, videos, audio, and documents',
        category: FastNavigationCategory.screen,
        icon: FastNavigationIcon.organise,
        shortcutHint: 'Alt+3',
        keywords: <String>['inbox', 'media', 'downloads', 'swipe', 'photos'],
        screenTarget: FastNavigationScreenTarget.organise,
      ),
      const FastNavigationItem(
        id: 'screen:maintain',
        title: 'Maintain (Updates)',
        subtitle: 'System, Snap, and Flatpak updates',
        category: FastNavigationCategory.screen,
        icon: FastNavigationIcon.updates,
        shortcutHint: 'Alt+4',
        keywords: <String>['updates', 'apt', 'snap', 'flatpak', 'security'],
        screenTarget: FastNavigationScreenTarget.maintain,
      ),
      const FastNavigationItem(
        id: 'screen:activity',
        title: 'Activity',
        subtitle: 'Recent actions, Auto Care history, and Undo',
        category: FastNavigationCategory.screen,
        icon: FastNavigationIcon.activity,
        shortcutHint: 'Alt+5',
        keywords: <String>['history', 'log', 'undo', 'weekly report'],
        screenTarget: FastNavigationScreenTarget.activity,
      ),
      const FastNavigationItem(
        id: 'screen:settings',
        title: 'Settings',
        subtitle: 'Notifications, tray, retention, Auto Care, and folders',
        category: FastNavigationCategory.screen,
        icon: FastNavigationIcon.settings,
        shortcutHint: 'Alt+6',
        keywords: <String>['preferences', 'options', 'config'],
        screenTarget: FastNavigationScreenTarget.settings,
      ),
      const FastNavigationItem(
        id: 'screen:places',
        title: 'Places (Favourites & Protected)',
        subtitle: 'Manage favourite filing folders and protected locations',
        category: FastNavigationCategory.screen,
        icon: FastNavigationIcon.favourite,
        keywords: <String>[
          'places',
          'favourites',
          'favorites',
          'protected',
          'never touch',
        ],
        screenTarget: FastNavigationScreenTarget.places,
      ),
      if (includeLabs)
        const FastNavigationItem(
          id: 'screen:labs',
          title: 'Labs',
          subtitle: 'Experimental tools, developer toolchains, and feature flags',
          category: FastNavigationCategory.screen,
          icon: FastNavigationIcon.labs,
          shortcutHint: 'Alt+Shift+L',
          keywords: <String>['experimental', 'flags', 'developer', 'docker'],
          screenTarget: FastNavigationScreenTarget.labs,
        ),
    ];
  }

  List<FastNavigationItem> _buildSettings({required bool includeLabs}) {
    return <FastNavigationItem>[
      const FastNavigationItem(
        id: 'setting:notifications',
        title: 'Desktop Notifications',
        subtitle: 'Settings · Quiet-companion alert toggles and test notification',
        category: FastNavigationCategory.setting,
        icon: FastNavigationIcon.settings,
        keywords: <String>['alerts', 'notifications', 'quiet companion'],
        settingsSection: SettingsSection.notifications,
      ),
      const FastNavigationItem(
        id: 'setting:tray_startup',
        title: 'System Tray & Startup',
        subtitle: 'Settings · Show tray icon and start minimised',
        category: FastNavigationCategory.setting,
        icon: FastNavigationIcon.settings,
        keywords: <String>['tray', 'startup', 'minimised', 'minimized', 'background'],
        settingsSection: SettingsSection.trayAndStartup,
      ),
      const FastNavigationItem(
        id: 'setting:recovery_retention',
        title: 'Safe Trash & Recovery Retention',
        subtitle: 'Settings · How long trashed items and build artifacts are kept',
        category: FastNavigationCategory.setting,
        icon: FastNavigationIcon.settings,
        keywords: <String>['retention', 'days', 'trash', 'recovery', 'expiry'],
        settingsSection: SettingsSection.recoveryRetention,
      ),
      const FastNavigationItem(
        id: 'setting:auto_care',
        title: 'Auto Care Switches',
        subtitle: 'Settings · Automatic clutter scan, updates, and temp cleanup',
        category: FastNavigationCategory.setting,
        icon: FastNavigationIcon.autoCare,
        keywords: <String>['auto care', 'schedule', 'automatic', 'battery', 'idle'],
        settingsSection: SettingsSection.autoCare,
      ),
      const FastNavigationItem(
        id: 'setting:learned_preferences',
        title: 'Learned Filing Preferences',
        subtitle: 'Settings · View, edit, or remove remembered filing destinations',
        category: FastNavigationCategory.setting,
        icon: FastNavigationIcon.settings,
        keywords: <String>['filing', 'rules', 'learned', 'habits', 'destinations'],
        settingsSection: SettingsSection.learnedPreferences,
      ),
      const FastNavigationItem(
        id: 'setting:places',
        title: 'Places (Favourites & Protected Locations)',
        subtitle: 'Settings · Manage filing target favourites and protected folders',
        category: FastNavigationCategory.setting,
        icon: FastNavigationIcon.favourite,
        keywords: <String>[
          'places',
          'favourites',
          'favorites',
          'protected',
          'never touch',
        ],
        settingsSection: SettingsSection.places,
      ),
      const FastNavigationItem(
        id: 'setting:development_folders',
        title: 'Development Folders',
        subtitle: 'Settings · Choose project folders for Project Hibernation',
        category: FastNavigationCategory.setting,
        icon: FastNavigationIcon.folder,
        keywords: <String>['dev', 'development', 'repos', 'hibernation', 'folders'],
        settingsSection: SettingsSection.developmentFolders,
      ),
      if (includeLabs || true)
        const FastNavigationItem(
          id: 'setting:labs',
          title: 'Labs & Experimental Tools',
          subtitle: 'Settings · Open Labs, developer tools, and feature flags',
          category: FastNavigationCategory.setting,
          icon: FastNavigationIcon.labs,
          keywords: <String>['labs', 'experimental', 'feature flags', 'developer'],
          settingsSection: SettingsSection.labs,
        ),
    ];
  }

  Future<List<FastNavigationItem>> _loadFavourites() async {
    final repo = favouriteFoldersRepository;
    if (repo == null) {
      return const <FastNavigationItem>[];
    }
    try {
      final entries = await repo.getAll();
      final items = <FastNavigationItem>[];
      for (var i = 0; i < entries.length; i++) {
        final entry = entries[i];
        final shortcutNumber = i < 9 ? i + 1 : null;
        items.add(
          FastNavigationItem(
            id: 'fav:${entry.path}',
            title: entry.label,
            subtitle: entry.path,
            category: FastNavigationCategory.favourite,
            icon: FastNavigationIcon.favourite,
            shortcutNumber: shortcutNumber,
            shortcutHint: shortcutNumber != null ? 'Alt+$shortcutNumber' : null,
            keywords: <String>[
              'favourite',
              'favorite',
              'place',
              'target',
              entry.label,
              entry.path,
            ],
            path: entry.path,
          ),
        );
      }
      return items;
    } catch (_) {
      return const <FastNavigationItem>[];
    }
  }

  Future<List<FastNavigationItem>> _loadRecommendations() async {
    var recs = const <RecommendationItem>[];
    try {
      if (recommendationsLoader != null) {
        recs = await recommendationsLoader!();
      } else if (attentionFeedEngine != null) {
        recs = await attentionFeedEngine!.getActiveFeed();
      }
    } catch (_) {
      return const <FastNavigationItem>[];
    }

    return recs
        .map(
          (rec) => FastNavigationItem(
            id: 'rec:${rec.key}',
            title: rec.title,
            subtitle: 'Recommendation · ${rec.action.label} · ${rec.candidate.explanation}',
            category: FastNavigationCategory.recommendation,
            icon: FastNavigationIcon.recommendation,
            keywords: <String>[
              rec.candidate.explanation,
              rec.action.label,
              rec.candidate.source.storageKey,
            ],
            recommendationAction: rec.action,
          ),
        )
        .toList(growable: false);
  }

  Future<List<IndexVolume>> _loadVolumes() async {
    final repo = indexVolumeRepository;
    if (repo == null) {
      return const <IndexVolume>[];
    }
    try {
      return await repo.listAll();
    } catch (_) {
      return const <IndexVolume>[];
    }
  }

  Future<List<FastNavigationItem>> _loadProjects() async {
    List<GitRepoInfo> repos;
    try {
      if (projectsLoader != null) {
        repos = await projectsLoader!();
      } else if (developerRepoService != null) {
        final cached = await developerRepoService!.loadCachedResult();
        repos = cached?.repositories ?? const <GitRepoInfo>[];
      } else {
        return const <FastNavigationItem>[];
      }
    } catch (_) {
      return const <FastNavigationItem>[];
    }

    return repos.map((repo) {
      final sizeLabel = ByteFormatter.format(repo.sizeBytes);
      final branchPart =
          repo.currentBranch.isNotEmpty ? ' · ${repo.currentBranch}' : '';
      return FastNavigationItem(
        id: 'project:${repo.path}',
        title: repo.name,
        subtitle: '${repo.projectType.label}$branchPart · $sizeLabel · ${repo.path}',
        category: FastNavigationCategory.project,
        icon: FastNavigationIcon.project,
        keywords: <String>[
          repo.projectType.label,
          repo.currentBranch,
          repo.path,
          if (repo.hasUncommittedChanges) 'dirty uncommitted',
        ],
        path: repo.path,
        parentFolderPath: _parentPath(repo.path),
        sizeBytes: repo.sizeBytes,
      );
    }).toList(growable: false);
  }

  Future<List<FastNavigationItem>> _loadApps({
    required bool loadWhenEmpty,
    required bool hasTextQuery,
  }) async {
    final catalog = installedAppsCatalog;
    if (catalog == null || (!hasTextQuery && !loadWhenEmpty)) {
      return const <FastNavigationItem>[];
    }
    List<InstalledAppEntry> apps;
    try {
      apps = await catalog.listInstalledApps();
    } catch (_) {
      return const <FastNavigationItem>[];
    }
    return apps
        .map(
          (app) => FastNavigationItem(
            id: 'app:${app.desktopId}',
            title: app.name,
            subtitle: app.comment.isNotEmpty
                ? app.comment
                : 'Installed application · ${app.desktopId}',
            category: FastNavigationCategory.app,
            icon: FastNavigationIcon.app,
            keywords: <String>[
              app.desktopId,
              ...app.categories,
              if (app.exec.isNotEmpty) app.exec,
            ],
            path: app.desktopFilePath.isEmpty ? null : app.desktopFilePath,
            appDesktopId: app.desktopId,
            appExec: app.exec.isEmpty ? null : app.exec,
          ),
        )
        .toList(growable: false);
  }

  Future<({List<FastNavigationItem> items, bool hasMore})>
      _searchFilesAndFolders({
    required String textQuery,
    required SearchFilters filters,
    required FastNavigationCategory? categoryFilter,
    required Map<int, IndexVolume> volumeById,
    required int offset,
    required int limit,
  }) async {
    final exclusionGuard = await _loadExclusionGuard();
    final indexRepo = unifiedIndexRepository;
    if (indexRepo != null) {
      return _searchUnifiedIndex(
        indexRepo: indexRepo,
        textQuery: textQuery,
        filters: filters,
        categoryFilter: categoryFilter,
        volumeById: volumeById,
        exclusionGuard: exclusionGuard,
        offset: offset,
        limit: limit,
      );
    }

    final repo = scanCacheRepository;
    if (repo == null) {
      return const (items: <FastNavigationItem>[], hasMore: false);
    }

    List<ScanCacheEntry> matches;
    try {
      matches = await repo.searchByPath(
        textQuery,
        limit: limit + 1,
      );
    } catch (_) {
      return const (items: <FastNavigationItem>[], hasMore: false);
    }

    if (matches.isEmpty) {
      return const (items: <FastNavigationItem>[], hasMore: false);
    }

    final lowerQuery = textQuery.toLowerCase();
    final seenFolders = <String>{};
    final folderItems = <FastNavigationItem>[];
    final fileItems = <FastNavigationItem>[];

    for (final entry in matches) {
      if (exclusionGuard.isExcluded(entry.path)) {
        continue;
      }
      final parent = _parentPath(entry.path);
      if (parent.isNotEmpty &&
          !exclusionGuard.isExcluded(parent) &&
          (lowerQuery.isEmpty || parent.toLowerCase().contains(lowerQuery)) &&
          seenFolders.add(parent) &&
          folderItems.length < maxFolderResults &&
          (categoryFilter == null ||
              categoryFilter == FastNavigationCategory.folder)) {
        final folderName = _basename(parent);
        folderItems.add(
          FastNavigationItem(
            id: 'folder:$parent',
            title: folderName.isEmpty ? parent : folderName,
            subtitle: parent,
            category: FastNavigationCategory.folder,
            icon: FastNavigationIcon.folder,
            path: parent,
            parentFolderPath: _parentPath(parent),
          ),
        );
      }

      if (fileItems.length < maxFileResults &&
          (categoryFilter == null ||
              categoryFilter == FastNavigationCategory.file)) {
        final fileName = _basename(entry.path);
        final formattedSize = ByteFormatter.format(entry.sizeBytes);
        fileItems.add(
          FastNavigationItem(
            id: 'file:${entry.path}',
            title: fileName.isEmpty ? entry.path : fileName,
            subtitle: '$formattedSize · ${parent.isEmpty ? entry.path : parent}',
            category: FastNavigationCategory.file,
            icon: FastNavigationIcon.file,
            path: entry.path,
            parentFolderPath: parent,
            sizeBytes: entry.sizeBytes,
            modifiedAtMs: entry.modifiedAt.millisecondsSinceEpoch,
          ),
        );
      }
    }

    final combined = <FastNavigationItem>[...folderItems, ...fileItems];
    final hasMore = matches.length > limit;
    return (items: combined, hasMore: hasMore);
  }

  Future<({List<FastNavigationItem> items, bool hasMore})> _searchUnifiedIndex({
    required UnifiedIndexRepository indexRepo,
    required String textQuery,
    required SearchFilters filters,
    required FastNavigationCategory? categoryFilter,
    required Map<int, IndexVolume> volumeById,
    required _SearchExclusionGuard exclusionGuard,
    required int offset,
    required int limit,
  }) async {
    final entryKind = switch (categoryFilter) {
      FastNavigationCategory.folder => IndexEntryKind.directory,
      FastNavigationCategory.file => IndexEntryKind.file,
      _ => null,
    };

    final indexQuery = IndexEntryQuery(
      volumeId: filters.volumeId,
      onlineOnly: filters.onlineOnly,
      category: filters.fileCategory,
      entryKind: entryKind,
      minLogicalSizeBytes: filters.minSizeBytes,
      maxLogicalSizeBytes: filters.maxSizeBytes,
      minModifiedAt: filters.minModifiedAtMs,
      maxModifiedAt: filters.maxModifiedAtMs,
      pathPrefix: filters.locationPrefix,
      nameSuffix: filters.extensionFilter,
    );

    IndexPage<IndexEntry> page;
    try {
      page = await indexRepo.searchFts(
        textQuery,
        filters: indexQuery,
        offset: offset,
        limit: limit,
      );
    } catch (_) {
      return const (items: <FastNavigationItem>[], hasMore: false);
    }

    var matches = page.items;
    var hasMore = page.hasMore;

    // Fuzzy / mid-word substring fallback on first page when FTS5 prefix
    // search yields no hits for a non-empty text query (SRC-03).
    if (matches.isEmpty && offset == 0 && textQuery.isNotEmpty) {
      try {
        final substringPage = await indexRepo.queryEntriesKeyset(
          IndexEntryQuery(
            volumeId: filters.volumeId,
            onlineOnly: filters.onlineOnly,
            category: filters.fileCategory,
            entryKind: entryKind,
            minLogicalSizeBytes: filters.minSizeBytes,
            maxLogicalSizeBytes: filters.maxSizeBytes,
            minModifiedAt: filters.minModifiedAtMs,
            maxModifiedAt: filters.maxModifiedAtMs,
            pathPrefix: filters.locationPrefix,
            nameContains: textQuery,
            nameSuffix: filters.extensionFilter,
          ),
          limit: limit,
        );
        if (substringPage.items.isNotEmpty) {
          matches = substringPage.items;
          hasMore = substringPage.hasMore;
        } else {
          // Bounded candidate pool for typo-tolerant fuzzy matching.
          final candidatePage = await indexRepo.queryEntriesKeyset(
            indexQuery,
            limit: 150,
          );
          final scored = <({IndexEntry entry, int score})>[];
          for (final candidate in candidatePage.items) {
            final s = FuzzyMatcher.score(
              query: textQuery,
              candidate: candidate.name,
              path: candidate.path,
            );
            if (s > 0) {
              scored.add((entry: candidate, score: s));
            }
          }
          scored.sort((a, b) => b.score.compareTo(a.score));
          matches = scored.take(limit).map((e) => e.entry).toList(growable: false);
          hasMore = scored.length > limit;
        }
      } catch (_) {
        // Keep empty if fallback fails.
      }
    }

    if (matches.isEmpty) {
      return const (items: <FastNavigationItem>[], hasMore: false);
    }

    final seenFolders = <String>{};
    final items = <FastNavigationItem>[];

    for (final entry in matches) {
      if (exclusionGuard.isExcluded(entry.path)) {
        continue;
      }

      final volume = volumeById[entry.volumeId];
      final driveLabel = volume != null && volume.label.isNotEmpty
          ? volume.label
          : (volume?.mountPath ?? '');
      final isOffline = !entry.isVolumeOnline;
      final offlineSuffix = isOffline ? ' · Offline drive' : '';

      if (entry.entryKind == IndexEntryKind.directory) {
        if (seenFolders.add(entry.path)) {
          items.add(
            FastNavigationItem(
              id: 'folder:${entry.path}',
              title: entry.name.isEmpty ? entry.path : entry.name,
              subtitle: '${entry.path}$offlineSuffix',
              category: FastNavigationCategory.folder,
              icon: isOffline
                  ? FastNavigationIcon.offlineDrive
                  : FastNavigationIcon.folder,
              path: entry.path,
              parentFolderPath: _parentPath(entry.path),
              modifiedAtMs: entry.modifiedAt,
              isOfflineDrive: isOffline,
              driveLabel: driveLabel.isEmpty ? null : driveLabel,
            ),
          );
        }
        continue;
      }

      final parent = _parentPath(entry.path);
      final formattedSize = ByteFormatter.format(entry.logicalSizeBytes);
      items.add(
        FastNavigationItem(
          id: 'file:${entry.path}',
          title: entry.name.isEmpty ? entry.path : entry.name,
          subtitle:
              '$formattedSize · ${parent.isEmpty ? entry.path : parent}$offlineSuffix',
          category: FastNavigationCategory.file,
          icon: isOffline
              ? FastNavigationIcon.offlineDrive
              : FastNavigationIcon.file,
          path: entry.path,
          parentFolderPath: parent,
          sizeBytes: entry.logicalSizeBytes,
          modifiedAtMs: entry.modifiedAt,
          isOfflineDrive: isOffline,
          driveLabel: driveLabel.isEmpty ? null : driveLabel,
        ),
      );
    }

    return (items: items, hasMore: hasMore);
  }

  Future<_SearchExclusionGuard> _loadExclusionGuard() async {
    ProtectedLocationChecker? checker;
    if (protectedLocationsRepository != null || settingsService != null) {
      try {
        checker = await ProtectedLocationChecker.load(
          protectedLocationsRepository,
          settingsService: settingsService,
          homeDirectoryPath: _resolveHomeDirectory(),
        );
      } catch (_) {
        checker = null;
      }
    }

    final excludedFolders = <String>[];
    if (settingsService != null) {
      try {
        final raw = await settingsService!.getString(_excludedFoldersSettingKey);
        if (raw != null && raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is List) {
            for (final entry in decoded.whereType<String>()) {
              final normalized = ProtectedLocationChecker.normalizePath(entry);
              if (normalized.isNotEmpty) {
                excludedFolders.add(normalized);
              }
            }
          }
        }
      } catch (_) {
        // Ignore malformed exclusion list.
      }
    }

    return _SearchExclusionGuard(
      checker: checker,
      excludedFolders: excludedFolders,
    );
  }

  String _resolveHomeDirectory() {
    final explicit = homeDirectoryPath;
    if (explicit != null && explicit.trim().isNotEmpty) {
      return explicit.trim();
    }
    return Platform.environment['HOME'] ?? '';
  }

  int _scoreItem(FastNavigationItem item, String lowerQuery) {
    final baseScore = FuzzyMatcher.score(
      query: lowerQuery,
      candidate: item.title,
      path: item.path ?? item.subtitle,
      keywords: item.keywords,
    );
    if (baseScore <= 0) {
      return 0;
    }
    return baseScore + _categoryPriority(item.category);
  }

  int _categoryPriority(FastNavigationCategory category) {
    return switch (category) {
      FastNavigationCategory.action => 12,
      FastNavigationCategory.favourite => 11,
      FastNavigationCategory.screen => 10,
      FastNavigationCategory.setting => 8,
      FastNavigationCategory.recommendation => 6,
      FastNavigationCategory.project => 5,
      FastNavigationCategory.app => 5,
      FastNavigationCategory.folder => 4,
      FastNavigationCategory.file => 2,
    };
  }

  String _basename(String path) {
    final normalized = path.endsWith('/') && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
    final index = normalized.lastIndexOf('/');
    if (index < 0) {
      return normalized;
    }
    return normalized.substring(index + 1);
  }

  String _parentPath(String path) {
    final normalized = path.endsWith('/') && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
    final index = normalized.lastIndexOf('/');
    if (index <= 0) {
      return index == 0 ? '/' : '';
    }
    return normalized.substring(0, index);
  }
}

class _SearchExclusionGuard {
  const _SearchExclusionGuard({
    required this.checker,
    required this.excludedFolders,
  });

  final ProtectedLocationChecker? checker;
  final List<String> excludedFolders;

  bool isExcluded(String path) {
    final normalized = ProtectedLocationChecker.normalizePath(path);
    if (normalized.isEmpty) {
      return false;
    }
    for (final folder in excludedFolders) {
      if (normalized == folder || normalized.startsWith('$folder/')) {
        return true;
      }
    }
    if (checker != null &&
        checker!.isProtected(normalized, operation: ProtectedOperation.scan)) {
      return true;
    }
    return false;
  }
}
