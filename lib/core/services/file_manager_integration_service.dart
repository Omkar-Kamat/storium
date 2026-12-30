import 'dart:io';

import '../database/models/action_log_entry.dart';
import '../database/models/trash_index_entry.dart';
import '../database/repositories/action_log_repository.dart';
import '../database/repositories/operation_journal_repository.dart';
import '../database/repositories/trash_index_repository.dart';
import '../operations/operation_file_system.dart';
import '../operations/operation_models.dart';
import '../operations/operation_pipeline.dart';
import '../operations/operation_scheduler.dart';
import '../safety/safety_models.dart';
import '../safety/safety_policy.dart';
import 'settings_service.dart';

/// Status of Storage Keeper's Ubuntu file manager (Nautilus) integration.
class FileManagerIntegrationStatus {
  /// Creates a [FileManagerIntegrationStatus].
  const FileManagerIntegrationStatus({
    required this.isSupported,
    required this.isInstalled,
    required this.nautilusScriptPath,
    required this.desktopEntryPath,
    required this.statusMessage,
  });

  /// Whether a supported Linux file manager (Ubuntu Files / Nautilus) is available.
  final bool isSupported;

  /// Whether the "Open in Storage Keeper" integration is currently installed.
  final bool isInstalled;

  /// Path to the Nautilus user script.
  final String nautilusScriptPath;

  /// Path to the folder `Open With` desktop entry.
  final String desktopEntryPath;

  /// Plain-language status explanation for Settings UI.
  final String statusMessage;
}

/// Manages user-level integration with Ubuntu's file manager (Nautilus).
abstract interface class FileManagerIntegrationService {
  /// Inspects whether file manager integration is supported and installed.
  Future<FileManagerIntegrationStatus> getStatus();

  /// Installs the "Open in Storage Keeper" folder action for the current user.
  Future<FileManagerIntegrationStatus> install();

  /// Removes the "Open in Storage Keeper" folder action for the current user.
  Future<FileManagerIntegrationStatus> uninstall();
}

/// Pure-Dart implementation installing a Nautilus script and XDG desktop entry.
class LocalFileManagerIntegrationService
    implements FileManagerIntegrationService {
  /// Creates a [LocalFileManagerIntegrationService].
  LocalFileManagerIntegrationService({
    this.dataHomeOverride,
    this.executablePathOverride,
    Future<bool> Function()? checkNautilusInstalled,
    this.operationPipeline,
    this.operationScheduler,
    this.safetyPolicy,
  }) : _checkNautilusInstalled =
           checkNautilusInstalled ?? _defaultCheckNautilusInstalled;

  /// Optional shared [OperationPipeline] for file removal.
  final OperationPipeline? operationPipeline;

  /// Optional shared [OperationScheduler].
  final OperationScheduler? operationScheduler;

  /// Optional central [SafetyPolicy].
  final SafetyPolicy? safetyPolicy;

  /// Optional override for `$XDG_DATA_HOME` (primarily for tests).
  final String? dataHomeOverride;

  /// Optional override for the app executable path (primarily for tests).
  final String? executablePathOverride;

  final Future<bool> Function() _checkNautilusInstalled;

  static const String _scriptFileName = 'Open in Storium';
  static const String _desktopFileName = 'storium-folder.desktop';
  static const String _legacyScriptFileName = 'Open in Storage Keeper';
  static const String _legacyDesktopFileName = 'storage-keeper-folder.desktop';

  @override
  Future<FileManagerIntegrationStatus> getStatus() async {
    final supported = await _checkNautilusInstalled();
    final scriptPath = _resolveScriptPath();
    final desktopPath = _resolveDesktopPath();
    final scriptExists = File(scriptPath).existsSync();
    final desktopExists = File(desktopPath).existsSync();
    final installed = scriptExists && desktopExists;

    final String message;
    if (!supported) {
      message =
          'Ubuntu Files (Nautilus) was not detected on this system. '
          'You can still open folders from the command line with --open-folder.';
    } else if (installed) {
      message =
          'Installed. Right-click any folder in Files and choose '
          'Scripts -> Open in Storium or Open With -> Open in Storium.';
    } else {
      message =
          'Not installed. Add "Open in Storium" to Ubuntu Files '
          'for one-click folder analysis.';
    }

    return FileManagerIntegrationStatus(
      isSupported: supported,
      isInstalled: installed,
      nautilusScriptPath: scriptPath,
      desktopEntryPath: desktopPath,
      statusMessage: message,
    );
  }

  @override
  Future<FileManagerIntegrationStatus> install() async {
    final scriptPath = _resolveScriptPath();
    final desktopPath = _resolveDesktopPath();
    final executable = _resolveExecutablePath();

    final scriptFile = File(scriptPath);
    await scriptFile.parent.create(recursive: true);
    await scriptFile.writeAsString(buildNautilusScript(executable));
    if (!Platform.isWindows) {
      await Process.run('chmod', <String>['+x', scriptPath]);
    }

    final desktopFile = File(desktopPath);
    await desktopFile.parent.create(recursive: true);
    await desktopFile.writeAsString(buildDesktopEntry(executable));

    // Remove any legacy Storage Keeper integration files so there are no duplicates.
    final dataHome = _resolveDataHome();
    for (final legacyPath in <String>[
      '$dataHome/nautilus/scripts/$_legacyScriptFileName',
      '$dataHome/applications/$_legacyDesktopFileName',
    ]) {
      final legacyFile = File(legacyPath);
      if (legacyFile.existsSync()) {
        try {
          legacyFile.deleteSync();
        } catch (_) {
          // Best-effort cleanup of legacy file.
        }
      }
    }

    return getStatus();
  }

  @override
  Future<FileManagerIntegrationStatus> uninstall() async {
    final pathsToRemove = <String>[];
    final dataHome = _resolveDataHome();
    for (final candidate in <String>[
      _resolveScriptPath(),
      _resolveDesktopPath(),
      '$dataHome/nautilus/scripts/$_legacyScriptFileName',
      '$dataHome/applications/$_legacyDesktopFileName',
    ]) {
      if (File(candidate).existsSync()) {
        pathsToRemove.add(candidate);
      }
    }
    if (pathsToRemove.isNotEmpty) {
      final pipeline = operationPipeline ??
          DefaultOperationPipeline(
            safetyPolicy: safetyPolicy ??
                DefaultSafetyPolicy(settingsService: _NoopIntegrationSettings()),
            fileSystem: LocalOperationFileSystem(),
            journalRepository: InMemoryOperationJournalRepository(),
            actionLogRepository: _NoopIntegrationActionLog(),
            trashIndexRepository: _NoopIntegrationTrashIndex(),
            holdingDirectoryPath: Directory.systemTemp.path,
          );
      final scheduler =
          operationScheduler ?? DefaultOperationScheduler(pipeline: pipeline);
      final plan = await pipeline.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.purge,
          entryPoint: SafetyEntryPoint.ui,
          items: pathsToRemove
              .map((p) => OperationRequestItem(sourcePath: p))
              .toList(growable: false),
        ),
      );
      final handle = scheduler.submitPlan(
        plan,
        approval: const OperationApproval(userApproved: true),
        priority: OperationPriority.userImmediate,
      );
      await handle.result;
    }
    return getStatus();
  }

  /// Generates the Nautilus user script contents for [executablePath].
  static String buildNautilusScript(String executablePath) {
    final escapedExec = _shellEscape(executablePath);
    return '''#!/usr/bin/env bash
set -euo pipefail

TARGET=""
if [ -n "\${NAUTILUS_SCRIPT_SELECTED_FILE_PATHS:-}" ]; then
  TARGET="\$(printf '%s\\n' "\$NAUTILUS_SCRIPT_SELECTED_FILE_PATHS" | head -n 1)"
elif [ "\$#" -ge 1 ]; then
  TARGET="\$1"
elif [ -n "\${NAUTILUS_SCRIPT_CURRENT_URI:-}" ]; then
  TARGET="\${NAUTILUS_SCRIPT_CURRENT_URI#file://}"
fi

if [ -z "\$TARGET" ]; then
  exit 0
fi

if [ -f "\$TARGET" ]; then
  TARGET="\$(dirname "\$TARGET")"
fi

if [ -d "\$TARGET" ]; then
  nohup $escapedExec --open-folder="\$TARGET" >/dev/null 2>&1 &
fi
''';
  }

  /// Generates the XDG `.desktop` entry contents for [executablePath].
  static String buildDesktopEntry(String executablePath) {
    final quotedExec = '"${executablePath.replaceAll('"', '\\"')}"';
    return '''[Desktop Entry]
Type=Application
Name=Open in Storium
Comment=Analyse or organise this folder in Storium
Exec=$quotedExec --open-folder=%f
Icon=drive-harddisk
Terminal=false
NoDisplay=true
MimeType=inode/directory;
Categories=Utility;FileManager;
''';
  }

  String _resolveDataHome() {
    final override = dataHomeOverride;
    if (override != null && override.trim().isNotEmpty) {
      return override.trim();
    }
    final xdg = Platform.environment['XDG_DATA_HOME'];
    if (xdg != null && xdg.trim().isNotEmpty) {
      return xdg.trim();
    }
    final home = Platform.environment['HOME'] ?? Directory.current.path;
    return '$home/.local/share';
  }

  String _resolveScriptPath() {
    return '${_resolveDataHome()}/nautilus/scripts/$_scriptFileName';
  }

  String _resolveDesktopPath() {
    return '${_resolveDataHome()}/applications/$_desktopFileName';
  }

  String _resolveExecutablePath() {
    final override = executablePathOverride;
    if (override != null && override.trim().isNotEmpty) {
      return override.trim();
    }
    return Platform.resolvedExecutable;
  }

  static String _shellEscape(String value) {
    return "'${value.replaceAll("'", "'\\''")}'";
  }

  static Future<bool> _defaultCheckNautilusInstalled() async {
    try {
      final result = await Process.run('which', const <String>['nautilus']);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}

class _NoopIntegrationSettings implements SettingsService {
  @override
  Future<bool> containsKey(String key) async => false;

  @override
  Future<bool?> getBool(String key) async => null;

  @override
  Future<DateTime?> getDateTime(String key) async => null;

  @override
  Future<double?> getDouble(String key) async => null;

  @override
  Future<int?> getInt(String key) async => null;

  @override
  Future<String?> getString(String key) async => null;

  @override
  Future<void> remove(String key) async {}

  @override
  Future<void> setBool(String key, {required bool value}) async {}

  @override
  Future<void> setDateTime(String key, DateTime value) async {}

  @override
  Future<void> setDouble(String key, double value) async {}

  @override
  Future<void> setInt(String key, int value) async {}

  @override
  Future<void> setString(String key, String value) async {}
}

class _NoopIntegrationActionLog implements ActionLogRepository {
  int _id = 1;

  @override
  Future<ActionLogEntry?> getById(int id) async => null;

  @override
  Future<List<ActionLogEntry>> getByTargetPath(String targetPath) async =>
      const <ActionLogEntry>[];

  @override
  Future<List<ActionLogEntry>> getRecent({
    int limit = 50,
    ActionLogStatus? status,
  }) async =>
      const <ActionLogEntry>[];

  @override
  Future<ActionLogEntry> insert(ActionLogEntry entry) async =>
      entry.copyWith(id: _id++);

  @override
  Future<void> markUndone(int id, {DateTime? undoneAt}) async {}

  @override
  Future<void> updateStatus(
    int id,
    ActionLogStatus status, {
    DateTime? undoneAt,
  }) async {}
}

class _NoopIntegrationTrashIndex implements TrashIndexRepository {
  @override
  Future<void> deleteById(int id) async {}

  @override
  Future<List<TrashIndexEntry>> getActive() async => const <TrashIndexEntry>[];

  @override
  Future<TrashIndexEntry?> getByHoldingPath(String holdingPath) async => null;

  @override
  Future<TrashIndexEntry?> getById(int id) async => null;

  @override
  Future<List<TrashIndexEntry>> getExpired(DateTime asOf) async =>
      const <TrashIndexEntry>[];

  @override
  Future<int> getTotalActiveBytes() async => 0;

  @override
  Future<TrashIndexEntry> insert(TrashIndexEntry entry) async => entry;

  @override
  Future<void> markRestored(int id, {DateTime? restoredAt}) async {}

  @override
  Future<void> updateHoldingPath(int id, String newHoldingPath) async {}
}
