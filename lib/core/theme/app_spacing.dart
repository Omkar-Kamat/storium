import 'package:flutter/animation.dart';

/// Consistent spacing, sizing, corner-radius, and motion tokens for Storium.
abstract final class AppSpacing {
  /// Extra-small spacing (`4.0`).
  static const double xs = 4;

  /// Small spacing (`8.0`).
  static const double sm = 8;

  /// Compact spacing (`12.0`).
  static const double compact = 12;

  /// Medium spacing (`16.0`).
  static const double md = 16;

  /// Large spacing (`24.0`).
  static const double lg = 24;

  /// Extra-large spacing (`32.0`).
  static const double xl = 32;

  /// Standard corner radius for desktop cards and containers (`10.0`).
  static const double cardRadius = 10;

  /// Standard corner radius for buttons, inputs, and navigation items (`8.0`).
  static const double controlRadius = 8;

  /// Standard compact corner radius for badges and small chips (`6.0`).
  static const double badgeRadius = 6;

  /// Expanded width of the desktop navigation sidebar (`224.0`).
  static const double sidebarWidth = 224;

  /// Collapsed rail width of the desktop navigation sidebar (`68.0`).
  static const double sidebarCollapsedWidth = 68;

  /// Interactive hit width of a resizable split-pane divider (`8.0`).
  static const double dividerHitWidth = 8;

  /// Standard height of the desktop workspace toolbar (`48.0`).
  static const double toolbarHeight = 48;

  /// Minimum width of a desktop grid tile (`176.0`).
  static const double gridTileMinWidth = 176;

  /// Standard compact height for desktop file/list rows (`48.0`).
  static const double listRowHeight = 48;

  /// Standard subtle animation duration (`160ms`).
  static const Duration animDuration = Duration(milliseconds: 160);

  /// Standard subtle animation curve.
  static const Curve animCurve = Curves.easeOutCubic;
}
