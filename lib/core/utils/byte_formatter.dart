/// Formats byte counts into human-readable decimal or binary size strings.
abstract final class ByteFormatter {
  static const List<String> _units = <String>['B', 'KB', 'MB', 'GB', 'TB', 'PB'];

  /// Formats [bytes] using base-1000 units (matching Ubuntu/GNOME Disks & Files).
  static String format(int bytes, {int decimals = 1}) {
    if (bytes <= 0) {
      return '0 B';
    }
    if (bytes < 1000) {
      return '$bytes B';
    }

    var value = bytes.toDouble();
    var unitIndex = 0;
    while (value >= 1000 && unitIndex < _units.length - 1) {
      value /= 1000;
      unitIndex++;
    }

    final formatted = value >= 100
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(decimals);
    return '$formatted ${_units[unitIndex]}';
  }
}
