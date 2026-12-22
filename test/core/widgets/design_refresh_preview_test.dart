import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_sidebar.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

String _resolveMaterialFontsDir() {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null && flutterRoot.isNotEmpty) {
    final candidate =
        Directory('$flutterRoot/bin/cache/artifacts/material_fonts');
    if (candidate.existsSync()) {
      return candidate.path;
    }
  }

  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8; i++) {
    for (final relative in const [
      'bin/cache/artifacts/material_fonts',
      'cache/artifacts/material_fonts',
      'artifacts/material_fonts',
      'material_fonts',
    ]) {
      final candidate = Directory('${dir.path}/$relative');
      if (candidate.existsSync()) {
        return candidate.path;
      }
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      break;
    }
    dir = parent;
  }

  throw StateError(
    'Unable to locate Flutter material_fonts directory from FLUTTER_ROOT or '
    '${Platform.resolvedExecutable}.',
  );
}

Future<void> _loadPreviewFonts() async {
  final fontDir = _resolveMaterialFontsDir();
  final roboto = FontLoader('Roboto');
  final regularFile = File('$fontDir/Roboto-Regular.ttf');
  if (regularFile.existsSync()) {
    final bytes = regularFile.readAsBytesSync();
    roboto.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await roboto.load();

  final iconsFile = File('$fontDir/MaterialIcons-Regular.otf');
  if (iconsFile.existsSync()) {
    final icons = FontLoader('MaterialIcons');
    final bytes = iconsFile.readAsBytesSync();
    icons.addFont(Future.value(ByteData.sublistView(bytes)));
    await icons.load();
  }
}

Widget _buildPreviewApp(ThemeData theme) {
  final selected = <String>{'Downloads/ubuntu-24.04-desktop.iso'};

  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: 'Roboto'),
    ),
    home: Scaffold(
      body: Row(
        children: [
          V2Sidebar(
            selectedDestination: V2Destination.home,
            onDestinationSelected: (_) {},
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Home',
                              style: theme.textTheme.headlineMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Local-only overview of disk usage and recommendations.',
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                      const PrimaryButton(
                        label: 'Quick Scan',
                        icon: Icons.radar_outlined,
                        onPressed: null,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  const StatRow(
                    items: [
                      StatRowItem(
                        label: 'Free on disk',
                        value: '142.8 GB',
                        subtitle: 'of 512 GB total',
                        icon: Icons.storage_outlined,
                      ),
                      StatRowItem(
                        label: 'In Recovery',
                        value: '1.4 GB',
                        subtitle: '18 items (still on disk)',
                        icon: Icons.restore_from_trash_outlined,
                      ),
                      StatRowItem(
                        label: 'Updates',
                        value: '4 ready',
                        subtitle: '2 system · 2 apps',
                        icon: Icons.system_update_alt_outlined,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'Recommended',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  RecommendationCard(
                    title: 'Clean unused build files',
                    description:
                        '3 inactive projects have build folders you can regenerate anytime.',
                    impactLabel: '2.1 GB',
                    icon: Icons.layers_clear_outlined,
                    actionLabel: 'Review',
                    onAction: () {},
                    onSnooze: () {},
                    onIgnore: () {},
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  RecommendationCard(
                    title: 'Review 24 similar photos',
                    description:
                        'Keep the best quality copy and move extras to Recovery.',
                    impactLabel: '186 MB',
                    icon: Icons.compare_outlined,
                    actionLabel: 'Review',
                    onAction: () {},
                    onSnooze: () {},
                    onIgnore: () {},
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'Large files',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  SelectableListView<String>(
                    shrinkWrap: true,
                    items: const [
                      'Downloads/ubuntu-24.04-desktop.iso',
                      'Videos/screen-recording-2026.mkv',
                      'Documents/project-archive.tar.gz',
                    ],
                    selectedItems: selected,
                    primaryActionLabel: 'Move to Recovery',
                    onPrimaryAction: () {},
                    onSelectAll: () {},
                    onClearSelection: () {},
                    itemBuilder: (context, item, isSelected) {
                      return FileRow(
                        title: item.split('/').last,
                        subtitle: '~/${item.split('/').first}',
                        sizeText: item.endsWith('.iso')
                            ? '4.7 GB'
                            : item.endsWith('.mkv')
                                ? '1.2 GB'
                                : '640 MB',
                        icon: item.endsWith('.mkv')
                            ? Icons.movie_outlined
                            : Icons.insert_drive_file_outlined,
                        showCheckbox: true,
                        isSelected: isSelected,
                        onSelectedChanged: (_) {},
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

void main() {
  testWidgets('Render V2 design refresh preview in light and dark themes',
      (tester) async {
    await tester.runAsync(_loadPreviewFonts);
    tester.view.physicalSize = const Size(1180, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_buildPreviewApp(AppTheme.light()));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/v2_design_light.png'),
    );

    await tester.pumpWidget(_buildPreviewApp(AppTheme.dark()));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/v2_design_dark.png'),
    );
  });
}
