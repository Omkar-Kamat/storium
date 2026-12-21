import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/app.dart';
import 'package:storage_keeper/app/shell/app_destination.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';

double _linearize(double channel) {
  return channel <= 0.03928
      ? channel / 12.92
      : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
}

double _relativeLuminance(Color c) {
  final r = _linearize(c.r);
  final g = _linearize(c.g);
  final b = _linearize(c.b);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

double _contrastRatio(Color a, Color b) {
  final l1 = _relativeLuminance(a);
  final l2 = _relativeLuminance(b);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('Accessibility', () {
    test('light and dark themes meet WCAG AA contrast (>= 4.5:1)', () {
      for (final theme in [AppTheme.light(), AppTheme.dark()]) {
        final cs = theme.colorScheme;
        expect(
          _contrastRatio(cs.onSurface, cs.surface),
          greaterThanOrEqualTo(4.5),
          reason: 'onSurface vs surface in ${cs.brightness}',
        );
        expect(
          _contrastRatio(cs.onSurfaceVariant, cs.surface),
          greaterThanOrEqualTo(4.5),
          reason: 'onSurfaceVariant vs surface in ${cs.brightness}',
        );
        expect(
          _contrastRatio(cs.onSurface, theme.scaffoldBackgroundColor),
          greaterThanOrEqualTo(4.5),
          reason: 'onSurface vs scaffoldBackground in ${cs.brightness}',
        );
        expect(
          _contrastRatio(cs.onSurfaceVariant, theme.scaffoldBackgroundColor),
          greaterThanOrEqualTo(4.5),
          reason: 'onSurfaceVariant vs scaffoldBackground in ${cs.brightness}',
        );
        expect(
          _contrastRatio(cs.onPrimary, cs.primary),
          greaterThanOrEqualTo(4.5),
          reason: 'onPrimary vs primary in ${cs.brightness}',
        );
        expect(
          _contrastRatio(cs.onPrimaryContainer, cs.primaryContainer),
          greaterThanOrEqualTo(4.5),
          reason: 'onPrimaryContainer vs primaryContainer in ${cs.brightness}',
        );
        expect(
          _contrastRatio(cs.onError, cs.error),
          greaterThanOrEqualTo(4.5),
          reason: 'onError vs error in ${cs.brightness}',
        );
      }
    });

    testWidgets('supports Alt+1..8 keyboard navigation across destinations', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const StorageKeeperApp());
      await tester.pumpAndSettle();

      // Press Alt+2 to jump to Cleanup.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();

      expect(find.text(AppDestination.cleanup.label), findsWidgets);

      // Press Alt+8 to jump to Settings.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.digit8);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.digit8);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();

      expect(find.text(AppDestination.settings.label), findsWidgets);
    });

    testWidgets('renders shell without overflow at 2.0x text scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: StorageKeeperApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
