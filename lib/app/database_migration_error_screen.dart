import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/core/widgets/app_card.dart';
import 'package:storage_keeper/core/widgets/primary_button.dart';

/// Root fallback app shown when a database schema upgrade fails on startup.
class DatabaseMigrationErrorApp extends StatelessWidget {
  /// Creates a [DatabaseMigrationErrorApp].
  const DatabaseMigrationErrorApp({
    required this.errorMessage,
    this.technicalDetails,
    this.backupLabel,
    this.onRestoreBackup,
    this.onRetry,
    this.themeMode = ThemeMode.system,
    super.key,
  });

  /// Plain-language summary of what went wrong.
  final String errorMessage;

  /// Optional technical details shown in an expandable section.
  final String? technicalDetails;

  /// Optional display label/path for the pre-migration backup.
  final String? backupLabel;

  /// Callback invoked when the user chooses to restore the pre-migration
  /// backup. Returns `true` if restoration succeeded.
  final Future<bool> Function()? onRestoreBackup;

  /// Optional callback invoked when the user chooses to retry startup.
  final VoidCallback? onRetry;

  /// Theme mode used by [MaterialApp].
  final ThemeMode themeMode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Storium — Database Recovery',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: DatabaseMigrationErrorScreen(
        errorMessage: errorMessage,
        technicalDetails: technicalDetails,
        backupLabel: backupLabel,
        onRestoreBackup: onRestoreBackup,
        onRetry: onRetry,
      ),
    );
  }
}

/// Recovery screen displayed when upgrading the local database fails.
class DatabaseMigrationErrorScreen extends StatefulWidget {
  /// Creates a [DatabaseMigrationErrorScreen].
  const DatabaseMigrationErrorScreen({
    required this.errorMessage,
    this.technicalDetails,
    this.backupLabel,
    this.onRestoreBackup,
    this.onRetry,
    super.key,
  });

  /// Plain-language summary of what went wrong.
  final String errorMessage;

  /// Optional technical details shown in an expandable section.
  final String? technicalDetails;

  /// Optional display label/path for the pre-migration backup.
  final String? backupLabel;

  /// Callback invoked when the user chooses to restore the pre-migration
  /// backup. Returns `true` if restoration succeeded.
  final Future<bool> Function()? onRestoreBackup;

  /// Optional callback invoked when the user chooses to retry startup.
  final VoidCallback? onRetry;

  @override
  State<DatabaseMigrationErrorScreen> createState() =>
      _DatabaseMigrationErrorScreenState();
}

enum _RestoreState { idle, restoring, restored, failed }

class _DatabaseMigrationErrorScreenState
    extends State<DatabaseMigrationErrorScreen> {
  _RestoreState _restoreState = _RestoreState.idle;

  Future<void> _handleRestore() async {
    final restore = widget.onRestoreBackup;
    if (restore == null || _restoreState == _RestoreState.restoring) {
      return;
    }
    setState(() {
      _restoreState = _RestoreState.restoring;
    });
    var success = false;
    try {
      success = await restore();
    } catch (_) {
      success = false;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _restoreState = success ? _RestoreState.restored : _RestoreState.failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasBackup = widget.onRestoreBackup != null;

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: AppCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 32,
                        color: colors.error,
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Text(
                          "We couldn't update your Storium database",
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    widget.errorMessage,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    hasBackup
                        ? 'Your previous data was backed up before the update '
                              'started. You can restore that backup now so none '
                              'of your records are lost.'
                        : 'Your existing records were left untouched, and no '
                              'partial changes were saved.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (widget.backupLabel != null) ...<Widget>[
                    const SizedBox(height: AppSpacing.md),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            Icons.backup_outlined,
                            size: 20,
                            color: colors.primary,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              'Backup ready: ${widget.backupLabel}',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_restoreState == _RestoreState.restored) ...<Widget>[
                    const SizedBox(height: AppSpacing.md),
                    _StatusBanner(
                      icon: Icons.check_circle_outline,
                      color: colors.primary,
                      message:
                          'Backup restored successfully. Restart Storium to '
                          'continue using your previous database.',
                    ),
                  ] else if (_restoreState == _RestoreState.failed) ...<Widget>[
                    const SizedBox(height: AppSpacing.md),
                    _StatusBanner(
                      icon: Icons.error_outline,
                      color: colors.error,
                      message:
                          "Couldn't restore the backup. Please check folder "
                          'permissions and try again.',
                    ),
                  ],
                  const SizedBox(height: AppSpacing.lg),
                  Wrap(
                    spacing: AppSpacing.md,
                    runSpacing: AppSpacing.sm,
                    children: <Widget>[
                      if (hasBackup)
                        PrimaryButton(
                          label: _restoreState == _RestoreState.restored
                              ? 'Backup Restored'
                              : 'Restore Backup',
                          icon: Icons.restore_rounded,
                          isLoading: _restoreState == _RestoreState.restoring,
                          onPressed: _restoreState == _RestoreState.restored
                              ? null
                              : _handleRestore,
                        ),
                      if (widget.onRetry != null)
                        OutlinedButton.icon(
                          onPressed: _restoreState == _RestoreState.restoring
                              ? null
                              : widget.onRetry,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text('Try Again'),
                        ),
                    ],
                  ),
                  if (widget.technicalDetails != null &&
                      widget.technicalDetails!.isNotEmpty) ...<Widget>[
                    const SizedBox(height: AppSpacing.md),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(
                        'Technical details',
                        style: theme.textTheme.labelLarge,
                      ),
                      children: <Widget>[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: SelectableText(
                            widget.technicalDetails!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.icon,
    required this.color,
    required this.message,
  });

  final IconData icon;
  final Color color;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 20, color: color),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
