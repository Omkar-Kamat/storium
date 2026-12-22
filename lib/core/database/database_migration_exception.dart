/// Exception thrown when upgrading the local SQLite database schema fails.
class DatabaseMigrationException implements Exception {
  /// Creates a [DatabaseMigrationException].
  const DatabaseMigrationException({
    required this.message,
    required this.fromVersion,
    required this.toVersion,
    this.databasePath,
    this.backupPath,
    this.cause,
  });

  /// Plain-language summary of the migration failure.
  final String message;

  /// Schema version of the database before the migration started.
  final int fromVersion;

  /// Target schema version that the migration attempted to reach.
  final int toVersion;

  /// Path to the database file on disk, if applicable.
  final String? databasePath;

  /// Path to the pre-migration backup file, if one was created.
  final String? backupPath;

  /// Underlying error that caused the migration to fail.
  final Object? cause;

  @override
  String toString() {
    final buffer = StringBuffer(
      'DatabaseMigrationException(v$fromVersion -> v$toVersion): $message',
    );
    if (backupPath != null) {
      buffer.write(' [backup: $backupPath]');
    }
    if (cause != null) {
      buffer.write(' ($cause)');
    }
    return buffer.toString();
  }
}
