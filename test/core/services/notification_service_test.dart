import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

void main() {
  late AppDatabase db;
  late SettingsService settings;
  late List<(String, List<String>)> dispatchedCommands;
  late DateTime now;
  late LocalDesktopNotificationService service;

  setUp(() {
    db = AppDatabase.openInMemory();
    settings = DefaultSettingsService(SqliteSettingsRepository(db));
    dispatchedCommands = <(String, List<String>)>[];
    now = DateTime.utc(2026, 12, 21, 10);
    service = LocalDesktopNotificationService(
      settingsService: settings,
      clock: () => now,
      commandRunner: (executable, arguments) async {
        dispatchedCommands.add((executable, arguments));
        return ProcessResult(1, 0, '', '');
      },
    );
  });

  tearDown(() {
    db.close();
  });

  test('dispatches weekly review reminder with photo count and minutes', () async {
    final sent = await service.notifyWeeklyReview(
      newPhotoCount: 85,
      estimatedMinutes: 3,
    );

    expect(sent, isTrue);
    expect(dispatchedCommands, hasLength(1));
    final (exe, args) = dispatchedCommands.single;
    expect(exe, 'notify-send');
    expect(args, contains('Weekly media review ready'));
    expect(args, contains('85 new photos, about 3 minutes'));
  });

  test('respects per-type toggle preferences', () async {
    await service.setEnabled(NotificationType.updatesReady, enabled: false);

    final sent = await service.notifyUpdatesReady(
      updateCount: 4,
      securityCount: 2,
    );

    expect(sent, isFalse);
    expect(dispatchedCommands, isEmpty);

    final prefs = await service.loadPreferences();
    expect(prefs.updatesReady, isFalse);
    expect(prefs.weeklyReview, isTrue);
    expect(prefs.lowSpace, isTrue);
    expect(prefs.automaticRunSummary, isTrue);
  });

  test('enforces cooldown unless ignoreCooldown is true', () async {
    final first = await service.notifyLowSpace(freeSpaceLabel: '4.2 GB');
    final second = await service.notifyLowSpace(freeSpaceLabel: '4.1 GB');
    final forced = await service.notifyLowSpace(
      freeSpaceLabel: '4.1 GB',
      ignoreCooldown: true,
    );

    expect(first, isTrue);
    expect(second, isFalse);
    expect(forced, isTrue);
    expect(dispatchedCommands, hasLength(2));
  });

  test('dispatches automatic-run summary without cooldown blocking', () async {
    final first = await service.notifyAutomaticRunSummary(
      taskTitle: 'Clean safe junk',
      summary: 'Moved 12 items (120 MB) to Safe Trash.',
    );
    final second = await service.notifyAutomaticRunSummary(
      taskTitle: 'Purge expired Safe Trash',
      summary: 'Purged 2 expired items.',
    );

    expect(first, isTrue);
    expect(second, isTrue);
    expect(dispatchedCommands, hasLength(2));
  });

  test('dispatches developer security advisory and unpushed commit alerts', () async {
    final advisorySent = await service.notifySecurityAdvisories(
      projectCount: 2,
    );
    final unpushedSent = await service.notifyUnpushedCommits(
      repoCount: 3,
      ignoreCooldown: true,
    );

    expect(advisorySent, isTrue);
    expect(unpushedSent, isTrue);
    expect(dispatchedCommands[0].$2, contains('Security advisory found in 2 projects'));
    expect(dispatchedCommands[1].$2, contains('3 repositories have unpushed commits'));
  });
}
