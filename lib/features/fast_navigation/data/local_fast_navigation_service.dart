import 'package:storage_keeper/core/database/models/scan_cache_entry.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/favourite_folders_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_cache_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/dashboard/domain/attention_feed_engine.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_models.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_service.dart';

/// Local-only [FastNavigationService] indexing actions, screens, settings,
/// recommendations, favourite folders, and cached files/folders without any
/// network calls.
class LocalFastNavigationService implements FastNavigationService {
  /// Creates a [LocalFastNavigationService].
  LocalFastNavigationService({
    this.scanCacheRepository,
    this.unifiedIndexRepository,
    this.favouriteFoldersRepository,
    this.attentionFeedEngine,
    this.recommendationsLoader,
    this.maxFileResults = 12,
    this.maxFolderResults = 8,
  });

  /// Local SQLite scan cache used for legacy fallback search.
  final ScanCacheRepository? scanCacheRepository;

  /// Shared V3 unified index repository used for fast file and folder search.
  final UnifiedIndexRepository? unifiedIndexRepository;

  /// Optional repository of user favourite folders with numbered shortcuts.
  final FavouriteFoldersRepository? favouriteFoldersRepository;

  /// Optional Attention Feed engine used when [recommendationsLoader] is omitted.
  final AttentionFeedEngine? attentionFeedEngine;

  /// Optional fast loader for currently active recommendations.
  final Future<List<RecommendationItem>> Function()? recommendationsLoader;

  /// Maximum number of file results returned per query.
  final int maxFileResults;

  /// Maximum number of folder results returned per query.
  final int maxFolderResults;

  @override
  Future<FastNavigationSearchResults> search(
    String query, {
    bool includeLabs = false,
    bool includeHibernation = false,
    FastNavigationCategory? categoryFilter,
  }) async {
    final trimmed = query.trim();
    final lowerQuery = trimmed.toLowerCase();

    final actions = _buildActions();
    final screens = _buildScreens(
      includeLabs: includeLabs,
      includeHibernation: includeHibernation,
    );
    final settings = _buildSettings(includeLabs: includeLabs);
    final favourites = await _loadFavourites();
    final recommendations = await _loadRecommendations();

    final allItems = <FastNavigationItem>[
      ...favourites,
      ...actions,
      ...screens,
      ...settings,
      ...recommendations,
    ];

    if (trimmed.isNotEmpty) {
      final fileAndFolderItems = await _searchFilesAndFolders(trimmed);
      allItems.addAll(fileAndFolderItems);
    }

    final filtered = <FastNavigationItem>[];
    for (final item in allItems) {
      if (categoryFilter != null && item.category != categoryFilter) {
        continue;
      }
      if (lowerQuery.isEmpty || _matchesQuery(item, lowerQuery)) {
        filtered.add(item);
      }
    }

    if (lowerQuery.isNotEmpty) {
      filtered.sort(
        (a, b) => _scoreItem(b, lowerQuery).compareTo(_scoreItem(a, lowerQuery)),
      );
    }

    return FastNavigationSearchResults(
      query: query,
      items: List<FastNavigationItem>.unmodifiable(filtered),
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

  Future<List<FastNavigationItem>> _searchFilesAndFolders(String query) async {
    final indexRepo = unifiedIndexRepository;
    if (indexRepo != null) {
      return _searchUnifiedIndex(indexRepo, query);
    }
    final repo = scanCacheRepository;
    if (repo == null) {
      return const <FastNavigationItem>[];
    }

    List<ScanCacheEntry> matches;
    try {
      matches = await repo.searchByPath(
        query,
        limit: maxFileResults + maxFolderResults * 2,
      );
    } catch (_) {
      return const <FastNavigationItem>[];
    }

    if (matches.isEmpty) {
      return const <FastNavigationItem>[];
    }

    final lowerQuery = query.toLowerCase();
    final seenFolders = <String>{};
    final folderItems = <FastNavigationItem>[];
    final fileItems = <FastNavigationItem>[];

    for (final entry in matches) {
      final parent = _parentPath(entry.path);
      if (parent.isNotEmpty &&
          parent.toLowerCase().contains(lowerQuery) &&
          seenFolders.add(parent) &&
          folderItems.length < maxFolderResults) {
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

      if (fileItems.length < maxFileResults) {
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
          ),
        );
      }
    }

    return <FastNavigationItem>[...folderItems, ...fileItems];
  }

  Future<List<FastNavigationItem>> _searchUnifiedIndex(
    UnifiedIndexRepository indexRepo,
    String query,
  ) async {
    List<IndexEntry> matches;
    try {
      final page = await indexRepo.queryEntriesKeyset(
        IndexEntryQuery(
          nameContains: query,
        ),
        limit: maxFileResults + maxFolderResults * 2,
      );
      matches = page.items;
    } catch (_) {
      return const <FastNavigationItem>[];
    }

    if (matches.isEmpty) {
      return const <FastNavigationItem>[];
    }

    final seenFolders = <String>{};
    final folderItems = <FastNavigationItem>[];
    final fileItems = <FastNavigationItem>[];

    for (final entry in matches) {
      final offlineSuffix = entry.isVolumeOnline ? '' : ' · Offline drive';
      if (entry.entryKind == IndexEntryKind.directory) {
        if (seenFolders.add(entry.path) &&
            folderItems.length < maxFolderResults) {
          folderItems.add(
            FastNavigationItem(
              id: 'folder:${entry.path}',
              title: entry.name.isEmpty ? entry.path : entry.name,
              subtitle: '${entry.path}$offlineSuffix',
              category: FastNavigationCategory.folder,
              icon: FastNavigationIcon.folder,
              path: entry.path,
              parentFolderPath: _parentPath(entry.path),
            ),
          );
        }
        continue;
      }

      final parent = _parentPath(entry.path);
      if (fileItems.length < maxFileResults) {
        final formattedSize = ByteFormatter.format(entry.logicalSizeBytes);
        fileItems.add(
          FastNavigationItem(
            id: 'file:${entry.path}',
            title: entry.name.isEmpty ? entry.path : entry.name,
            subtitle:
                '$formattedSize · ${parent.isEmpty ? entry.path : parent}$offlineSuffix',
            category: FastNavigationCategory.file,
            icon: FastNavigationIcon.file,
            path: entry.path,
            parentFolderPath: parent,
            sizeBytes: entry.logicalSizeBytes,
          ),
        );
      }
    }

    return <FastNavigationItem>[...folderItems, ...fileItems];
  }

  bool _matchesQuery(FastNavigationItem item, String lowerQuery) {
    if (item.title.toLowerCase().contains(lowerQuery)) {
      return true;
    }
    if (item.subtitle.toLowerCase().contains(lowerQuery)) {
      return true;
    }
    if (item.path != null && item.path!.toLowerCase().contains(lowerQuery)) {
      return true;
    }
    for (final keyword in item.keywords) {
      if (keyword.toLowerCase().contains(lowerQuery)) {
        return true;
      }
    }
    return false;
  }

  int _scoreItem(FastNavigationItem item, String lowerQuery) {
    final lowerTitle = item.title.toLowerCase();
    var score = 0;
    if (lowerTitle == lowerQuery) {
      score += 100;
    } else if (lowerTitle.startsWith(lowerQuery)) {
      score += 70;
    } else if (lowerTitle.contains(lowerQuery)) {
      score += 45;
    } else if (item.keywords.any((k) => k.toLowerCase().contains(lowerQuery))) {
      score += 30;
    } else {
      score += 15;
    }

    // Slight priority boost for actions, screens, settings, recommendations.
    score += switch (item.category) {
      FastNavigationCategory.action => 12,
      FastNavigationCategory.favourite => 11,
      FastNavigationCategory.screen => 10,
      FastNavigationCategory.setting => 8,
      FastNavigationCategory.recommendation => 6,
      FastNavigationCategory.folder => 4,
      FastNavigationCategory.file => 2,
    };

    return score;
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
