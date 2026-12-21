import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:storage_keeper/app/app.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/automation/data/headless_cli_parser.dart';
import 'package:storage_keeper/features/automation/data/headless_task_runner.dart';
import 'package:storage_keeper/features/automation/data/local_automation_service.dart';
import 'package:storage_keeper/features/automation/data/local_sorting_rule_service.dart';
import 'package:storage_keeper/features/automation/data/systemd_scheduler_service.dart';
import 'package:storage_keeper/features/automation/ui/automation_controller.dart';
import 'package:storage_keeper/features/cleanup/data/local_cleanup_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_duplicate_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_file_finder_service.dart';
import 'package:storage_keeper/features/cleanup/ui/cleanup_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/duplicate_controller.dart';
import 'package:storage_keeper/features/cleanup/ui/file_finder_controller.dart';
import 'package:storage_keeper/features/dashboard/data/isolate_storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/ui/dashboard_controller.dart';
import 'package:storage_keeper/features/media_review/data/local_audio_organizer_service.dart';
import 'package:storage_keeper/features/media_review/data/local_document_organizer_service.dart';
import 'package:storage_keeper/features/media_review/data/local_downloads_inbox_service.dart';
import 'package:storage_keeper/features/media_review/data/local_folder_target_service.dart';
import 'package:storage_keeper/features/media_review/data/local_media_index_service.dart';
import 'package:storage_keeper/features/media_review/data/local_smart_session_service.dart';
import 'package:storage_keeper/features/media_review/data/local_swipe_review_service.dart';
import 'package:storage_keeper/features/media_review/ui/audio_organizer_controller.dart';
import 'package:storage_keeper/features/media_review/ui/documents_organizer_controller.dart';
import 'package:storage_keeper/features/media_review/ui/downloads_inbox_controller.dart';
import 'package:storage_keeper/features/media_review/ui/folder_targets_controller.dart';
import 'package:storage_keeper/features/media_review/ui/media_library_controller.dart';
import 'package:storage_keeper/features/media_review/ui/smart_sessions_controller.dart';
import 'package:storage_keeper/features/updates/data/local_update_service.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';

Future<void> main(List<String> args) async {
  final cliOptions = HeadlessCliParser.parse(args);
  if (cliOptions.isHeadless) {
    final exitCode = await const HeadlessTaskRunner().run(cliOptions);
    exit(exitCode);
  }

  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  final database = AppDatabase.open();
  final scanCacheRepository = SqliteScanCacheRepository(database);
  final mediaIndexRepository = SqliteMediaIndexRepository(database);
  final settingsRepository = SqliteSettingsRepository(database);
  final trashIndexRepository = SqliteTrashIndexRepository(database);
  final actionLogRepository = SqliteActionLogRepository(database);
  final settingsService = DefaultSettingsService(settingsRepository);
  final safeTrashService = DefaultSafeTrashService(
    trashIndexRepository: trashIndexRepository,
    actionLogRepository: actionLogRepository,
    settingsService: settingsService,
  );

  final storageScanner = IsolateStorageScanner(
    scanCacheRepository: scanCacheRepository,
    settingsService: settingsService,
  );

  final cleanupService = LocalCleanupService(
    safeTrashService: safeTrashService,
  );
  final cleanupController = CleanupController(cleanupService: cleanupService);

  final updateService = LocalUpdateService(
    settingsService: settingsService,
    actionLogRepository: actionLogRepository,
    cleanupService: cleanupService,
  );
  final updatesController = UpdatesController(service: updateService);

  final schedulerService = SystemdSchedulerService();
  final automationService = LocalAutomationService(
    settingsService: settingsService,
    cleanupService: cleanupService,
    safeTrashService: safeTrashService,
    updateService: updateService,
    schedulerService: schedulerService,
    actionLogRepository: actionLogRepository,
  );

  final dashboardController = DashboardController(
    scanner: storageScanner,
    automationService: automationService,
  );

  final fileFinderService = LocalFileFinderService(
    safeTrashService: safeTrashService,
    settingsService: settingsService,
  );
  final fileFinderController = FileFinderController(
    service: fileFinderService,
  );

  final duplicateService = LocalDuplicateService(
    safeTrashService: safeTrashService,
    settingsService: settingsService,
  );
  final duplicateController = DuplicateController(
    service: duplicateService,
  );

  final mediaIndexService = LocalMediaIndexService(
    repository: mediaIndexRepository,
    settingsService: settingsService,
  );
  final mediaLibraryController = MediaLibraryController(
    service: mediaIndexService,
  );
  final swipeReviewService = LocalSwipeReviewService(
    mediaIndexService: mediaIndexService,
    mediaIndexRepository: mediaIndexRepository,
    safeTrashService: safeTrashService,
  );
  final folderTargetService = LocalFolderTargetService(
    settingsService: settingsService,
    actionLogRepository: actionLogRepository,
    mediaIndexRepository: mediaIndexRepository,
    mediaIndexService: mediaIndexService,
  );
  final folderTargetsController = FolderTargetsController(
    service: folderTargetService,
  );
  final smartSessionService = LocalSmartSessionService();
  final smartSessionsController = SmartSessionsController(
    service: smartSessionService,
  );

  final rulesRepository = SqliteRulesRepository(database);
  final fileMover = SafeFileMover(actionLogRepository: actionLogRepository);

  final sortingRuleService = LocalSortingRuleService(
    rulesRepository: rulesRepository,
    actionLogRepository: actionLogRepository,
    safeTrashService: safeTrashService,
    fileMover: fileMover,
  );
  final automationController = AutomationController(
    service: sortingRuleService,
    automationService: automationService,
  );

  final audioOrganizerService = LocalAudioOrganizerService(
    safeTrashService: safeTrashService,
    actionLogRepository: actionLogRepository,
    mediaIndexService: mediaIndexService,
    mediaIndexRepository: mediaIndexRepository,
    fileMover: fileMover,
  );
  final audioOrganizerController = AudioOrganizerController(
    service: audioOrganizerService,
  );

  final documentOrganizerService = LocalDocumentOrganizerService(
    safeTrashService: safeTrashService,
    actionLogRepository: actionLogRepository,
    mediaIndexService: mediaIndexService,
    fileMover: fileMover,
  );
  final documentsOrganizerController = DocumentsOrganizerController(
    service: documentOrganizerService,
  );

  final downloadsInboxService = LocalDownloadsInboxService(
    safeTrashService: safeTrashService,
    settingsService: settingsService,
    actionLogRepository: actionLogRepository,
    sortingRuleService: sortingRuleService,
    fileMover: fileMover,
  );
  final downloadsInboxController = DownloadsInboxController(
    service: downloadsInboxService,
  );

  runApp(
    StorageKeeperApp(
      dashboardController: dashboardController,
      cleanupController: cleanupController,
      fileFinderController: fileFinderController,
      duplicateController: duplicateController,
      mediaLibraryController: mediaLibraryController,
      swipeReviewService: swipeReviewService,
      folderTargetsController: folderTargetsController,
      smartSessionsController: smartSessionsController,
      audioOrganizerController: audioOrganizerController,
      documentsOrganizerController: documentsOrganizerController,
      downloadsInboxController: downloadsInboxController,
      automationController: automationController,
      updatesController: updatesController,
    ),
  );
}
