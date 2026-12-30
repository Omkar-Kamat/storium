import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_shell.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/features/fast_navigation/data/local_fast_navigation_service.dart';
import 'package:storage_keeper/features/fast_navigation/domain/fast_navigation_models.dart';
import 'package:storage_keeper/features/fast_navigation/ui/command_palette_dialog.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';

class _FakeUpdateService implements UpdateService {
  int checkCount = 0;

  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async =>
      UpdateCheckSnapshot(
        checkedAt: DateTime.utc(2026, 12, 22),
        updates: const <PendingUpdate>[],
        sourceStatuses: const <SourceCheckStatus>[],
      );

  @override
  Future<DateTime?> getLastCheckedAt() async => null;

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async {
    checkCount++;
    return UpdateCheckSnapshot(
      checkedAt: DateTime.utc(2026, 12, 22),
      updates: const <PendingUpdate>[],
      sourceStatuses: const <SourceCheckStatus>[],
    );
  }

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    return UpdateInstallResult(
      outcome: UpdateHistoryOutcome.success,
      targetedUpdates: updates,
      succeededIds: const <String>[],
      failedIds: const <String>[],
      logs: const <String>[],
      completedAt: DateTime.utc(2026, 12, 22),
    );
  }

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() async =>
      const <PostUpdateCleanupOption>[];

  @override
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> options, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    return PostUpdateCleanupResult(
      outcome: UpdateHistoryOutcome.success,
      completedKinds: const <PostUpdateCleanupKind>[],
      failedKinds: const <PostUpdateCleanupKind>[],
      reclaimedBytesEstimate: 0,
      logs: const <String>[],
      completedAt: DateTime.utc(2026, 12, 22),
    );
  }

  @override
  Future<List<UpdateHistoryEntry>> loadHistory() async =>
      const <UpdateHistoryEntry>[];

  @override
  Future<void> requestSystemRestart() async {}
}

void main() {
  group('CommandPaletteDialog & AppShell Ctrl+K', () {
    testWidgets('supports ArrowDown, ArrowUp, Enter, and Escape', (tester) async {
      final service = LocalFastNavigationService();
      FastNavigationItem? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showCommandPaletteDialog(
                    context: context,
                    service: service,
                    includeLabs: false,
                    includeHibernation: false,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Clean now'), findsOneWidget);
      expect(find.text('Start quick review'), findsOneWidget);
      expect(find.text('Check updates'), findsOneWidget);

      // Move down to "Start quick review" and press Enter.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(result?.actionKind, FastNavigationActionKind.startQuickReview);

      // Re-open and close with Escape.
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets('Ctrl+K opens palette in AppShell and runs Check updates', (
      tester,
    ) async {
      final updateService = _FakeUpdateService();
      final updatesController = UpdatesController(
        service: updateService,
        enablePeriodicBackgroundChecks: false,
      );
      addTearDown(updatesController.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: AppShell(
            initialV2Destination: V2Destination.home,
            updatesController: updatesController,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open command palette with Ctrl+K.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(find.byType(CommandPaletteDialog), findsOneWidget);

      // Filter to "Check updates" and press Enter.
      await tester.enterText(find.byType(TextField), 'check updates');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(updateService.checkCount, greaterThanOrEqualTo(1));
      expect(find.text('Maintain'), findsWidgets);
    });

    testWidgets('Ctrl+K jumps to Settings section from universal search', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AppShell(
            initialV2Destination: V2Destination.home,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'tray');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.text('Settings'), findsWidgets);
    });

    testWidgets('shows favourite folders with numbered shortcuts and activates via Alt+1', (
      tester,
    ) async {
      final db = AppDatabase.openInMemory();
      addTearDown(db.close);
      final favRepo = SqliteFavouriteFoldersRepository(db);
      await favRepo.upsert(
        FavouriteFolderEntry(
          path: '/home/tester/Invoices',
          label: 'Invoices',
          createdAt: DateTime.utc(2026, 12, 22),
        ),
      );
      await favRepo.upsert(
        FavouriteFolderEntry(
          path: '/home/tester/Photos',
          label: 'Photos',
          sortOrder: 1,
          createdAt: DateTime.utc(2026, 12, 22),
        ),
      );

      FastNavigationItem? selected;
      final service = LocalFastNavigationService(
        favouriteFoldersRepository: favRepo,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  selected = await showCommandPaletteDialog(
                    context: context,
                    service: service,
                    includeLabs: false,
                    includeHibernation: false,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Invoices'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('Alt+1'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);

      // Press Alt+1 to jump straight to Invoices.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();

      expect(selected?.id, 'fav:/home/tester/Invoices');
    });

    testWidgets(
      'shows interpreted filter chips, unsupported query notice, offline badge, and structured filters',
      (tester) async {
        final db = AppDatabase.openInMemory();
        addTearDown(db.close);
        final indexRepo = SqliteUnifiedIndexRepository(db);
        final volumeRepo = SqliteIndexVolumeRepository(db);
        final nowMs = DateTime(2026, 12, 29, 10).millisecondsSinceEpoch;
        final offlineVol = await volumeRepo.upsertVolume(
          IndexVolume(
            volumeKey: 'usb-1',
            mountPath: '/media/tester/BackupUSB',
            label: 'BackupUSB',
            isRemovable: true,
            isOnline: false,
            lastSeenAt: nowMs,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
        await indexRepo.upsertEntry(
          IndexEntry(
            volumeId: offlineVol.id!,
            path: '/media/tester/BackupUSB/movie_4k.mp4',
            name: 'movie_4k.mp4',
            entryKind: IndexEntryKind.file,
            category: 'video',
            logicalSizeBytes: 2400000000,
            modifiedAt: nowMs,
            freshnessState: IndexFreshnessState.offline,
            indexedAt: nowMs,
          ),
        );

        final service = LocalFastNavigationService(
          unifiedIndexRepository: indexRepo,
          indexVolumeRepository: volumeRepo,
          homeDirectoryPath: '/home/tester',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CommandPaletteDialog(service: service),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Projects and Apps category chips exist (SRC-01).
        expect(find.text('Projects'), findsOneWidget);
        expect(find.text('Apps'), findsOneWidget);

        // Toggle structured filters bar (SRC-04).
        await tester.tap(find.byIcon(Icons.tune));
        await tester.pumpAndSettle();
        expect(find.text('Any type'), findsOneWidget);
        expect(find.text('Any size'), findsOneWidget);

        // Natural-language query shows interpreted chips & offline badge (SRC-05, SRC-06, SRC-08).
        await tester.enterText(
          find.byType(TextField),
          'videos larger than 1 GB',
        );
        await tester.pumpAndSettle();

        expect(find.text('Interpreted:'), findsOneWidget);
        expect(find.text('Type: Video'), findsOneWidget);
        expect(find.text('Size: > 1.0 GB'), findsOneWidget);
        expect(find.text('movie_4k.mp4'), findsOneWidget);
        expect(find.text('Offline · BackupUSB'), findsOneWidget);

        // Unsupported query shows explicit notice without guessing (SRC-06).
        await tester.enterText(
          find.byType(TextField),
          'documents about tax return',
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Document-content and semantic qualifiers are not supported'),
          findsOneWidget,
        );
      },
    );
  });
}
