import '../domain/automation_models.dart';

/// Pure-Dart parser for Storage Keeper's headless CLI arguments.
class HeadlessCliParser {
  const HeadlessCliParser._();

  /// Parses [args] into [HeadlessCliOptions].
  ///
  /// When no headless flags are present, returns `isHeadless: false` so the
  /// normal desktop GUI boots.
  static HeadlessCliOptions parse(List<String> args) {
    if (args.isEmpty) {
      return const HeadlessCliOptions(isHeadless: false);
    }

    var isHeadless = false;
    var dryRun = false;
    var readOnly = false;
    var showHelp = false;
    var listTasks = false;
    String? rawTask;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i].trim();
      if (arg.isEmpty) {
        continue;
      }

      if (arg == '--headless') {
        isHeadless = true;
      } else if (arg == '--dry-run') {
        dryRun = true;
      } else if (arg == '--read-only') {
        readOnly = true;
      } else if (arg == '--help' || arg == '-h') {
        isHeadless = true;
        showHelp = true;
      } else if (arg == '--list-tasks') {
        isHeadless = true;
        listTasks = true;
      } else if (arg.startsWith('--task=')) {
        isHeadless = true;
        rawTask = arg.substring('--task='.length);
      } else if (arg == '--task') {
        isHeadless = true;
        if (i + 1 < args.length) {
          rawTask = args[++i];
        } else {
          return const HeadlessCliOptions(
            isHeadless: true,
            errorMessage: 'Missing task name after --task.',
          );
        }
      }
    }

    if (!isHeadless) {
      return const HeadlessCliOptions(isHeadless: false);
    }

    if (showHelp || listTasks) {
      return HeadlessCliOptions(
        isHeadless: true,
        showHelp: showHelp,
        listTasks: listTasks,
        dryRun: dryRun,
        readOnly: readOnly,
      );
    }

    if (rawTask == null || rawTask.trim().isEmpty) {
      return const HeadlessCliOptions(
        isHeadless: true,
        errorMessage:
            'No task specified. Pass --task=<name> or --list-tasks.',
      );
    }

    final normalized = rawTask.trim().toLowerCase().replaceAll('_', '-');
    if (normalized == 'auto-care') {
      return HeadlessCliOptions(
        isHeadless: true,
        isAutoCareTask: true,
        dryRun: dryRun,
        readOnly: readOnly,
      );
    }

    final taskKind = AutomationTaskKind.fromCliName(rawTask);
    if (taskKind == null) {
      return HeadlessCliOptions(
        isHeadless: true,
        errorMessage:
            'Unknown task "$rawTask". Run --list-tasks to see valid tasks.',
      );
    }

    return HeadlessCliOptions(
      isHeadless: true,
      taskKind: taskKind,
      dryRun: dryRun,
      readOnly: readOnly,
    );
  }

  /// Extracts an optional folder path passed via `--open-folder=<path>` or
  /// `--open-folder <path>` (including `file://` URIs from file managers).
  static String? parseOpenFolder(List<String> args) {
    for (var i = 0; i < args.length; i++) {
      final arg = args[i].trim();
      if (arg.startsWith('--open-folder=')) {
        return _normalizeOpenFolderArg(
          arg.substring('--open-folder='.length),
        );
      }
      if (arg == '--open-folder' && i + 1 < args.length) {
        return _normalizeOpenFolderArg(args[i + 1]);
      }
    }
    return null;
  }

  static String? _normalizeOpenFolderArg(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    if (trimmed.startsWith('file://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri != null && uri.scheme == 'file') {
        final path = uri.toFilePath();
        return path.isEmpty ? null : path;
      }
    }
    return trimmed;
  }

  /// Returns plain-text usage instructions for `--help`.
  static String usageText() {
    final buffer = StringBuffer()
      ..writeln('Storage Keeper — Headless Automation Mode')
      ..writeln()
      ..writeln('Usage:')
      ..writeln('  storage_keeper --task=<name> [--dry-run] [--read-only]')
      ..writeln('  storage_keeper --list-tasks')
      ..writeln('  storage_keeper --help')
      ..writeln()
      ..writeln('Available tasks:');
    for (final task in AutomationTaskKind.values) {
      buffer.writeln('  ${task.cliName.padRight(22)} ${task.title}');
    }
    return buffer.toString().trimRight();
  }
}
