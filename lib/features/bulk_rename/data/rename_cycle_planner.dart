import '../domain/bulk_rename_models.dart';

/// Planned low-level filesystem step produced by [RenameCyclePlanner].
class PlannedRenameStep {
  /// Creates a [PlannedRenameStep].
  const PlannedRenameStep({
    required this.sourcePath,
    required this.destinationPath,
    this.vacatedSourcePath,
  });

  /// Source path for this step.
  final String sourcePath;

  /// Destination path for this step.
  final String destinationPath;

  /// Original path vacated by an earlier temporary step in the same batch,
  /// used on case-insensitive filesystems so pre-checks recognize case-only
  /// renames as non-conflicting.
  final String? vacatedSourcePath;
}

/// Orders rename operations topologically and breaks cycles and case-only
/// renames on case-insensitive filesystems using temporary staging names
/// (`REN-07`).
class RenameCyclePlanner {
  /// Creates a [RenameCyclePlanner].
  const RenameCyclePlanner();

  /// Converts [items] into an ordered list of collision-free
  /// [PlannedRenameStep]s.
  ///
  /// Only items with `isChanged && !isBlocking` are included.
  List<PlannedRenameStep> planSteps({
    required List<BulkRenamePreviewItem> items,
    required String batchId,
    Set<String> caseInsensitiveDirs = const <String>{},
    Map<String, Set<String>> existingSiblingsByDir =
        const <String, Set<String>>{},
  }) {
    final pending = <_PendingMove>[
      for (final item in items)
        if (item.isChanged && !item.isBlocking)
          _PendingMove(
            sourcePath: item.sourcePath,
            destinationPath: item.proposedPath,
            parentDir: item.parentDirectory,
            isCaseOnly: item.isCaseOnlyChange,
          ),
    ];

    if (pending.isEmpty) {
      return const <PlannedRenameStep>[];
    }

    final reservedPaths = <String>{
      for (final m in pending) m.sourcePath,
      for (final m in pending) m.destinationPath,
    };
    final steps = <PlannedRenameStep>[];
    var tempCounter = 0;

    String allocateTempPath(_PendingMove move) {
      while (true) {
        final candidateName = '.storium_rename_tmp_${batchId}_${tempCounter++}';
        final candidatePath = move.parentDir == '/'
            ? '/$candidateName'
            : '${move.parentDir}/$candidateName';
        final siblings =
            existingSiblingsByDir[move.parentDir] ?? const <String>{};
        if (!reservedPaths.contains(candidatePath) &&
            !siblings.contains(candidateName) &&
            !siblings.any(
              (s) => s.toLowerCase() == candidateName.toLowerCase(),
            )) {
          reservedPaths.add(candidatePath);
          return candidatePath;
        }
      }
    }

    bool isDestinationBlocked(_PendingMove move) {
      final isCi = caseInsensitiveDirs.contains(move.parentDir);
      final destLower = move.destinationPath.toLowerCase();
      for (final other in pending) {
        if (identical(other, move)) {
          continue;
        }
        if (other.sourcePath == move.destinationPath) {
          return true;
        }
        if (isCi && other.sourcePath.toLowerCase() == destLower) {
          return true;
        }
      }
      return false;
    }

    while (pending.isNotEmpty) {
      var progress = false;
      for (var i = 0; i < pending.length; i++) {
        final move = pending[i];
        if (isDestinationBlocked(move)) {
          continue;
        }

        final isCi = caseInsensitiveDirs.contains(move.parentDir);
        if (isCi && move.isCaseOnly && move.vacatedSourcePath == null) {
          // On case-insensitive filesystems, foo.txt -> FOO.TXT cannot be
          // renamed directly because destination already resolves to source.
          final tempPath = allocateTempPath(move);
          steps.add(
            PlannedRenameStep(
              sourcePath: move.sourcePath,
              destinationPath: tempPath,
            ),
          );
          steps.add(
            PlannedRenameStep(
              sourcePath: tempPath,
              destinationPath: move.destinationPath,
              vacatedSourcePath: move.sourcePath,
            ),
          );
        } else {
          steps.add(
            PlannedRenameStep(
              sourcePath: move.sourcePath,
              destinationPath: move.destinationPath,
              vacatedSourcePath: move.vacatedSourcePath,
            ),
          );
        }
        pending.removeAt(i);
        progress = true;
        break;
      }

      if (!progress) {
        // Every remaining move is part of a cycle; break the cycle by moving
        // the first pending item to a temporary name in the same directory.
        final cycleHead = pending.removeAt(0);
        final tempPath = allocateTempPath(cycleHead);
        steps.add(
          PlannedRenameStep(
            sourcePath: cycleHead.sourcePath,
            destinationPath: tempPath,
          ),
        );
        pending.add(
          _PendingMove(
            sourcePath: tempPath,
            destinationPath: cycleHead.destinationPath,
            parentDir: cycleHead.parentDir,
            isCaseOnly: false,
            vacatedSourcePath: cycleHead.sourcePath,
          ),
        );
      }
    }

    return List<PlannedRenameStep>.unmodifiable(steps);
  }
}

class _PendingMove {
  const _PendingMove({
    required this.sourcePath,
    required this.destinationPath,
    required this.parentDir,
    required this.isCaseOnly,
    this.vacatedSourcePath,
  });

  final String sourcePath;
  final String destinationPath;
  final String parentDir;
  final bool isCaseOnly;
  final String? vacatedSourcePath;
}
