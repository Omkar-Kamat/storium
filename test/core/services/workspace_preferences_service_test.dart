import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/services/workspace_preferences_service.dart';

void main() {
  group('DefaultWorkspacePreferencesService (UI-05)', () {
    late AppDatabase db;
    late DefaultWorkspacePreferencesService service;

    setUp(() {
      db = AppDatabase.openInMemory();
      final settings = DefaultSettingsService(SqliteSettingsRepository(db));
      service = DefaultWorkspacePreferencesService(settings);
    });

    tearDown(() {
      db.close();
    });

    test('loads sensible defaults when nothing is persisted', () async {
      final prefs = await service.load();

      expect(prefs.sidebarCollapsed, isFalse);
      expect(prefs.windowGeometry.width, WindowGeometry.defaultWidth);
      expect(prefs.windowGeometry.height, WindowGeometry.defaultHeight);
      expect(prefs.windowGeometry.isMaximized, isFalse);
      expect(prefs.panelRatioFor('storage_preview'), 0.30);
      expect(
        prefs.viewPreferenceFor('storage').layoutMode,
        WorkspaceViewLayoutMode.list,
      );
    });

    test('persists sidebar collapse, clamped window geometry, panel ratios, and view prefs', () async {
      await service.setSidebarCollapsed(collapsed: true);
      await service.setWindowGeometry(
        const WindowGeometry(width: 400, height: 300, isMaximized: true),
      );
      await service.setPanelRatio('storage_preview', 0.42);
      await service.setPanelRatio('clamped_high', 0.99);
      await service.setViewPreference(
        'storage',
        const WorkspaceViewPreference(
          layoutMode: WorkspaceViewLayoutMode.grid,
          sortBy: 'size',
          sortAscending: false,
          showDetails: false,
        ),
      );

      final loaded = await service.load();
      expect(loaded.sidebarCollapsed, isTrue);
      expect(loaded.windowGeometry.width, WindowGeometry.minWidth);
      expect(loaded.windowGeometry.height, WindowGeometry.minHeight);
      expect(loaded.windowGeometry.isMaximized, isTrue);
      expect(loaded.panelRatioFor('storage_preview'), closeTo(0.42, 0.001));
      expect(loaded.panelRatioFor('clamped_high'), closeTo(0.85, 0.001));

      final storageView = loaded.viewPreferenceFor('storage');
      expect(storageView.layoutMode, WorkspaceViewLayoutMode.grid);
      expect(storageView.sortBy, 'size');
      expect(storageView.sortAscending, isFalse);
      expect(storageView.showDetails, isFalse);
    });
  });
}
