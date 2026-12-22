/// Immutable record in the `protected_locations` table.
class ProtectedLocationEntry {
  /// Creates a [ProtectedLocationEntry].
  const ProtectedLocationEntry({
    required this.path,
    required this.createdAt,
    this.label = '',
    this.reason,
    this.isSystemDefault = false,
  });

  /// Protected folder or path.
  final String path;

  /// Friendly display label for the location.
  final String label;

  /// Optional explanation of why the location is protected.
  final String? reason;

  /// Whether this entry is a built-in safety default.
  final bool isSystemDefault;

  /// UTC timestamp when the location was protected.
  final DateTime createdAt;

  /// Returns a copy of this entry with the given fields replaced.
  ProtectedLocationEntry copyWith({
    String? path,
    String? label,
    String? reason,
    bool? isSystemDefault,
    DateTime? createdAt,
  }) {
    return ProtectedLocationEntry(
      path: path ?? this.path,
      label: label ?? this.label,
      reason: reason ?? this.reason,
      isSystemDefault: isSystemDefault ?? this.isSystemDefault,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
