import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/app.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/dashboard/data/isolate_storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/ui/dashboard_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  final database = AppDatabase.open();
  final scanCacheRepository = SqliteScanCacheRepository(database);
  final settingsRepository = SqliteSettingsRepository(database);
  final settingsService = DefaultSettingsService(settingsRepository);

  final storageScanner = IsolateStorageScanner(
    scanCacheRepository: scanCacheRepository,
    settingsService: settingsService,
  );
  final dashboardController = DashboardController(scanner: storageScanner);

  runApp(StorageKeeperApp(dashboardController: dashboardController));
}
