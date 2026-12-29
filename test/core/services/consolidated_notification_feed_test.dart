import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

void main() {
  test('consolidates repeated notifications by type with actionable targets (OPS-09)', () async {
    final db = AppDatabase.openInMemory();
    addTearDown(db.close);
    final settings = DefaultSettingsService(SqliteSettingsRepository(db));
    final service = LocalDesktopNotificationService(
      settingsService: settings,
      commandRunner: (_, _) async => ProcessResult(0, 0, '', ''),
    );

    await service.notify(
      type: NotificationType.updatesReady,
      title: 'Software updates available',
      body: '2 updates ready.',
      ignoreCooldown: true,
    );
    await service.notify(
      type: NotificationType.updatesReady,
      title: 'Software updates available',
      body: '4 updates ready (1 security).',
      ignoreCooldown: true,
    );
    await service.notify(
      type: NotificationType.lowSpace,
      title: 'Low disk space',
      body: 'Only 2.5 GB free.',
      ignoreCooldown: true,
    );

    expect(service.activeNotifications, hasLength(2));
    final updatesNotif = service.activeNotifications.firstWhere(
      (n) => n.type == NotificationType.updatesReady,
    );
    expect(updatesNotif.occurrenceCount, 2);
    expect(updatesNotif.body, '4 updates ready (1 security).');
    expect(updatesNotif.actionLabel, 'Open Maintain');
    expect(updatesNotif.actionTarget, NotificationActionTarget.openMaintain);

    service.dismissNotification(updatesNotif.id);
    expect(service.activeNotifications, hasLength(1));

    service.clearNotifications();
    expect(service.activeNotifications, isEmpty);
  });
}
