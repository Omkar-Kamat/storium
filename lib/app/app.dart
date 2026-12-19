import 'package:material_ui/material_ui.dart';

/// Root widget for the Storage Keeper desktop application.
class StorageKeeperApp extends StatelessWidget {
  /// Creates the root [StorageKeeperApp] widget.
  const StorageKeeperApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Storage Keeper',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blueGrey),
      ),
      home: const Scaffold(),
    );
  }
}
