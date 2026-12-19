import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_shell.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';

/// Root widget for the Storage Keeper desktop application.
class StorageKeeperApp extends StatelessWidget {
  /// Creates the root [StorageKeeperApp] widget.
  const StorageKeeperApp({
    this.themeMode = ThemeMode.system,
    super.key,
  });

  /// Theme mode used by [MaterialApp], defaulting to [ThemeMode.system].
  final ThemeMode themeMode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Storage Keeper',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: const AppShell(),
    );
  }
}
