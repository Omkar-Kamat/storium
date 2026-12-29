import 'dart:convert';

import '../domain/bulk_rename_models.dart';

/// Pure-Dart engine that computes proposed filenames, validates names, and
/// detects collisions, case-sensitivity issues, and cycles (`REN-02`–`REN-06`).
class RenameRuleEngine {
  /// Creates a [RenameRuleEngine].
  const RenameRuleEngine({this.clock});

  /// Optional clock override for deterministic date-based naming.
  final DateTime Function()? clock;

  /// Available metadata template tokens shown in the UI (`REN-04`).
  static const List<({String token, String label})> supportedTokens =
      <({String token, String label})>[
    (token: '{stem}', label: 'Original name'),
    (token: '{ext}', label: 'Extension'),
    (token: '{parent}', label: 'Folder'),
    (token: '{date}', label: 'Date'),
    (token: '{seq}', label: 'Sequence'),
    (token: '{resolution}', label: 'Resolution'),
    (token: '{duration}', label: 'Duration'),
    (token: '{category}', label: 'Type'),
    (token: '{size}', label: 'Size'),
  ];

  /// Computes a [BulkRenamePreview] for [items] under [config].
  ///
  /// [existingSiblingsByDir] maps each parent directory path to the set of
  /// existing entry names in that directory. [caseInsensitiveDirs] contains
  /// parent directories detected as residing on a case-insensitive filesystem.
  BulkRenamePreview buildPreview({
    required List<BulkRenameItemInput> items,
    required BulkRenameRuleConfig config,
    Map<String, Set<String>> existingSiblingsByDir = const <String, Set<String>>{},
    Set<String> caseInsensitiveDirs = const <String>{},
  }) {
    RegExp? compiledRegex;
    String? regexError;
    if (config.useRegex && config.findText.isNotEmpty) {
      try {
        compiledRegex = RegExp(
          config.findText,
          caseSensitive: config.caseSensitiveFind,
        );
      } on FormatException catch (error) {
        regexError = 'Invalid regular expression: ${error.message}';
      }
    }

    final rawProposals = <_RawProposal>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final parentDir = _parentDirectory(item.path);
      final originalName = _basename(item.path);
      final proposedName = regexError != null
          ? originalName
          : _computeProposedName(
              item: item,
              index: i,
              originalName: originalName,
              parentDir: parentDir,
              config: config,
              compiledRegex: compiledRegex,
            );
      final proposedPath = _joinPath(parentDir, proposedName);
      rawProposals.add(
        _RawProposal(
          item: item,
          parentDir: parentDir,
          originalName: originalName,
          proposedName: proposedName,
          proposedPath: proposedPath,
        ),
      );
    }

    // Track all source paths in this batch that are actually moving away.
    final vacatedSourcePaths = <String>{
      for (final p in rawProposals)
        if (p.originalName != p.proposedName) p.item.path,
    };
    final vacatedSourcePathsLower = <String>{
      for (final p in rawProposals)
        if (p.originalName != p.proposedName) p.item.path.toLowerCase(),
    };

    // Detect intra-batch exact and case-insensitive target collisions.
    final exactTargetCounts = <String, int>{};
    final lowerTargetCounts = <String, int>{};
    for (final p in rawProposals) {
      exactTargetCounts[p.proposedPath] =
          (exactTargetCounts[p.proposedPath] ?? 0) + 1;
      final lower = p.proposedPath.toLowerCase();
      lowerTargetCounts[lower] = (lowerTargetCounts[lower] ?? 0) + 1;
    }

    // Detect cycles and chains among changed items.
    final cycleMembers = _findCycleAndChainMembers(rawProposals);

    final previewItems = <BulkRenamePreviewItem>[];
    for (final p in rawProposals) {
      final isCaseInsensitiveDir = caseInsensitiveDirs.contains(p.parentDir);
      final isChanged = p.originalName != p.proposedName;
      final isCaseOnly =
          isChanged && p.originalName.toLowerCase() == p.proposedName.toLowerCase();
      final isCycle = isChanged && cycleMembers.contains(p.item.path);

      if (p.item.isProtected && isChanged) {
        previewItems.add(
          BulkRenamePreviewItem(
            sourcePath: p.item.path,
            parentDirectory: p.parentDir,
            originalName: p.originalName,
            proposedName: p.proposedName,
            proposedPath: p.proposedPath,
            issue: RenameIssueKind.protectedPath,
            issueMessage: 'Protected location cannot be renamed.',
            isCycleMember: isCycle,
            isCaseOnlyChange: isCaseOnly,
          ),
        );
        continue;
      }

      if (!isChanged) {
        previewItems.add(
          BulkRenamePreviewItem(
            sourcePath: p.item.path,
            parentDirectory: p.parentDir,
            originalName: p.originalName,
            proposedName: p.proposedName,
            proposedPath: p.proposedPath,
            issue: RenameIssueKind.unchanged,
          ),
        );
        continue;
      }

      final invalidMsg = validateFilename(p.proposedName);
      if (invalidMsg != null) {
        previewItems.add(
          BulkRenamePreviewItem(
            sourcePath: p.item.path,
            parentDirectory: p.parentDir,
            originalName: p.originalName,
            proposedName: p.proposedName,
            proposedPath: p.proposedPath,
            issue: RenameIssueKind.invalidName,
            issueMessage: invalidMsg,
            isCycleMember: isCycle,
            isCaseOnlyChange: isCaseOnly,
          ),
        );
        continue;
      }

      if ((exactTargetCounts[p.proposedPath] ?? 0) > 1) {
        previewItems.add(
          BulkRenamePreviewItem(
            sourcePath: p.item.path,
            parentDirectory: p.parentDir,
            originalName: p.originalName,
            proposedName: p.proposedName,
            proposedPath: p.proposedPath,
            issue: RenameIssueKind.intraBatchCollision,
            issueMessage: 'Two or more files would have the same name.',
            isCycleMember: isCycle,
            isCaseOnlyChange: isCaseOnly,
          ),
        );
        continue;
      }

      final lowerPath = p.proposedPath.toLowerCase();
      if ((lowerTargetCounts[lowerPath] ?? 0) > 1) {
        previewItems.add(
          BulkRenamePreviewItem(
            sourcePath: p.item.path,
            parentDirectory: p.parentDir,
            originalName: p.originalName,
            proposedName: p.proposedName,
            proposedPath: p.proposedPath,
            issue: RenameIssueKind.caseSensitivityConflict,
            issueMessage: isCaseInsensitiveDir
                ? 'Name differs only by letter case on a case-insensitive drive.'
                : 'Name differs only by letter case from another file in this batch.',
            isCycleMember: isCycle,
            isCaseOnlyChange: isCaseOnly,
            isWarningOnly: !isCaseInsensitiveDir,
          ),
        );
        continue;
      }

      // Check existing siblings on disk that are not vacated by this batch.
      final siblings = existingSiblingsByDir[p.parentDir] ?? const <String>{};
      final exactDiskConflict =
          siblings.contains(p.proposedName) &&
          !vacatedSourcePaths.contains(p.proposedPath);
      if (exactDiskConflict) {
        previewItems.add(
          BulkRenamePreviewItem(
            sourcePath: p.item.path,
            parentDirectory: p.parentDir,
            originalName: p.originalName,
            proposedName: p.proposedName,
            proposedPath: p.proposedPath,
            issue: RenameIssueKind.diskCollision,
            issueMessage: 'A file with this name already exists in the folder.',
            isCycleMember: isCycle,
            isCaseOnlyChange: isCaseOnly,
          ),
        );
        continue;
      }

      // Check case-insensitive disk conflict with another non-vacated sibling.
      final lowerProposedName = p.proposedName.toLowerCase();
      final caseDiskMatch = siblings.any((s) {
        if (s.toLowerCase() != lowerProposedName) {
          return false;
        }
        final siblingPath = _joinPath(p.parentDir, s);
        if (siblingPath == p.item.path) {
          return false;
        }
        return !vacatedSourcePathsLower.contains(siblingPath.toLowerCase());
      });
      if (caseDiskMatch) {
        previewItems.add(
          BulkRenamePreviewItem(
            sourcePath: p.item.path,
            parentDirectory: p.parentDir,
            originalName: p.originalName,
            proposedName: p.proposedName,
            proposedPath: p.proposedPath,
            issue: RenameIssueKind.caseSensitivityConflict,
            issueMessage: isCaseInsensitiveDir
                ? 'Conflicts with an existing file differing only by letter case.'
                : 'An existing file in this folder differs only by letter case.',
            isCycleMember: isCycle,
            isCaseOnlyChange: isCaseOnly,
            isWarningOnly: !isCaseInsensitiveDir,
          ),
        );
        continue;
      }

      previewItems.add(
        BulkRenamePreviewItem(
          sourcePath: p.item.path,
          parentDirectory: p.parentDir,
          originalName: p.originalName,
          proposedName: p.proposedName,
          proposedPath: p.proposedPath,
          isCycleMember: isCycle,
          isCaseOnlyChange: isCaseOnly,
        ),
      );
    }

    return BulkRenamePreview(
      items: List<BulkRenamePreviewItem>.unmodifiable(previewItems),
      regexError: regexError,
    );
  }

  /// Validates a single proposed filename (basename only) for Linux/POSIX and
  /// cross-filesystem safety (`REN-06`). Returns `null` if valid.
  static String? validateFilename(String name) {
    if (name.isEmpty) {
      return 'Filename cannot be empty.';
    }
    if (name == '.' || name == '..') {
      return 'Filename cannot be "." or "..".';
    }
    if (name.contains('/')) {
      return 'Filename cannot contain "/".';
    }
    for (final codeUnit in name.codeUnits) {
      if (codeUnit == 0) {
        return 'Filename cannot contain null characters.';
      }
      if (codeUnit < 0x20) {
        return 'Filename cannot contain control characters.';
      }
    }
    if (utf8.encode(name).length > 255) {
      return 'Filename exceeds the 255-byte filesystem limit.';
    }
    return null;
  }

  /// Splits [filename] into `(stem, extensionWithDot)`.
  static ({String stem, String extension}) splitFilename(
    String filename, {
    bool isDirectory = false,
  }) {
    if (isDirectory || filename.isEmpty) {
      return (stem: filename, extension: '');
    }
    final lastDot = filename.lastIndexOf('.');
    // Treat leading-dot files without a second dot (e.g. `.gitignore`) as
    // extensionless stems.
    if (lastDot <= 0 || lastDot == filename.length - 1) {
      return (stem: filename, extension: '');
    }
    return (
      stem: filename.substring(0, lastDot),
      extension: filename.substring(lastDot),
    );
  }

  String _computeProposedName({
    required BulkRenameItemInput item,
    required int index,
    required String originalName,
    required String parentDir,
    required BulkRenameRuleConfig config,
    required RegExp? compiledRegex,
  }) {
    final split = splitFilename(originalName, isDirectory: item.isDirectory);
    var stem = split.stem;
    var ext = split.extension;

    final effectiveDate =
        (config.preferMediaDateTaken ? item.dateTaken : null) ??
        item.modifiedAt ??
        item.dateTaken ??
        (clock ?? DateTime.now)();
    final seqNumber = config.sequenceStart + (index * config.sequenceStep);
    final seqFormatted = seqNumber
        .toString()
        .padLeft(config.sequencePadding.clamp(1, 12), '0');

    // 1. Metadata template (REN-04) when provided.
    if (config.template.trim().isNotEmpty) {
      stem = _applyTemplate(
        template: config.template,
        item: item,
        stem: stem,
        ext: ext,
        parentName: _basename(parentDir),
        date: effectiveDate,
        dateFormat: config.dateFormat,
        seqFormatted: seqFormatted,
      );
    }

    // 2. Date-based naming (REN-03).
    if (config.datePosition != RenameDatePosition.none) {
      final formattedDate = formatDate(effectiveDate, config.dateFormat);
      switch (config.datePosition) {
        case RenameDatePosition.none:
          break;
        case RenameDatePosition.prefix:
          stem = '${formattedDate}_$stem';
        case RenameDatePosition.suffix:
          stem = '${stem}_$formattedDate';
        case RenameDatePosition.replace:
          stem = formattedDate;
      }
    }

    // 3. Text replacement (REN-02).
    if (config.findText.isNotEmpty) {
      stem = _applyFindReplace(
        input: stem,
        findText: config.findText,
        replaceText: config.replaceText,
        caseSensitive: config.caseSensitiveFind,
        compiledRegex: compiledRegex,
      );
      if (config.applyToExtension && ext.isNotEmpty) {
        final extBody = ext.substring(1);
        final replacedExt = _applyFindReplace(
          input: extBody,
          findText: config.findText,
          replaceText: config.replaceText,
          caseSensitive: config.caseSensitiveFind,
          compiledRegex: compiledRegex,
        );
        ext = replacedExt.isEmpty ? '' : '.$replacedExt';
      }
    }

    // 4. Prefix & Suffix (REN-02).
    if (config.prefix.isNotEmpty || config.suffix.isNotEmpty) {
      stem = '${config.prefix}$stem${config.suffix}';
    }

    // 5. Sequential numbering (REN-03).
    switch (config.sequencePosition) {
      case RenameSequencePosition.none:
        break;
      case RenameSequencePosition.prefix:
        stem = '$seqFormatted${config.sequenceSeparator}$stem';
      case RenameSequencePosition.suffix:
        stem = '$stem${config.sequenceSeparator}$seqFormatted';
    }

    // 6. Case conversion (REN-02).
    stem = applyCase(stem, config.caseMode);
    if (config.applyToExtension && ext.isNotEmpty) {
      ext = applyCase(ext, config.caseMode);
    }

    return '$stem$ext';
  }

  String _applyTemplate({
    required String template,
    required BulkRenameItemInput item,
    required String stem,
    required String ext,
    required String parentName,
    required DateTime date,
    required RenameDateFormat dateFormat,
    required String seqFormatted,
  }) {
    final extNoDot = ext.startsWith('.') ? ext.substring(1) : ext;
    final resolution = (item.width != null && item.height != null)
        ? '${item.width}x${item.height}'
        : '';
    final duration = item.durationMs != null
        ? '${(item.durationMs! / 1000).round()}s'
        : '';
    final tokens = <String, String>{
      '{name}': '$stem$ext',
      '{stem}': stem,
      '{ext}': ext,
      '{ext_no_dot}': extNoDot,
      '{parent}': parentName,
      '{date}': formatDate(date, dateFormat),
      '{year}': date.year.toString().padLeft(4, '0'),
      '{month}': date.month.toString().padLeft(2, '0'),
      '{day}': date.day.toString().padLeft(2, '0'),
      '{seq}': seqFormatted,
      '{width}': item.width?.toString() ?? '',
      '{height}': item.height?.toString() ?? '',
      '{resolution}': resolution,
      '{duration}': duration,
      '{category}': item.category ?? '',
      '{size}': _compactSize(item.sizeBytes),
    };

    var output = template;
    for (final entry in tokens.entries) {
      output = output.replaceAll(entry.key, entry.value);
    }
    return output;
  }

  String _applyFindReplace({
    required String input,
    required String findText,
    required String replaceText,
    required bool caseSensitive,
    required RegExp? compiledRegex,
  }) {
    if (compiledRegex != null) {
      return input.replaceAll(compiledRegex, replaceText);
    }
    if (caseSensitive) {
      return input.replaceAll(findText, replaceText);
    }
    return input.replaceAll(
      RegExp(RegExp.escape(findText), caseSensitive: false),
      replaceText,
    );
  }

  /// Formats [date] according to [format].
  static String formatDate(DateTime date, RenameDateFormat format) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return switch (format) {
      RenameDateFormat.isoDate => '$y-$m-$d',
      RenameDateFormat.compactDate => '$y$m$d',
      RenameDateFormat.dayMonthYear => '$d-$m-$y',
      RenameDateFormat.yearMonth => '$y-$m',
    };
  }

  /// Applies [mode] to [value].
  static String applyCase(String value, RenameCaseMode mode) {
    return switch (mode) {
      RenameCaseMode.none => value,
      RenameCaseMode.lowercase => value.toLowerCase(),
      RenameCaseMode.uppercase => value.toUpperCase(),
      RenameCaseMode.titleCase => _toTitleCase(value),
      RenameCaseMode.sentenceCase => _toSentenceCase(value),
    };
  }

  static String _toTitleCase(String value) {
    if (value.isEmpty) {
      return value;
    }
    final buffer = StringBuffer();
    var capitalizeNext = true;
    for (final rune in value.runes) {
      final ch = String.fromCharCode(rune);
      if (_isWordSeparator(ch)) {
        buffer.write(ch);
        capitalizeNext = true;
      } else if (capitalizeNext) {
        buffer.write(ch.toUpperCase());
        capitalizeNext = false;
      } else {
        buffer.write(ch.toLowerCase());
      }
    }
    return buffer.toString();
  }

  static String _toSentenceCase(String value) {
    if (value.isEmpty) {
      return value;
    }
    final lower = value.toLowerCase();
    return lower[0].toUpperCase() + lower.substring(1);
  }

  static bool _isWordSeparator(String ch) =>
      ch == ' ' || ch == '_' || ch == '-' || ch == '.';

  static String _compactSize(int bytes) {
    if (bytes < 1024) {
      return '${bytes}B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).round()}KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)}GB';
  }

  static Set<String> _findCycleAndChainMembers(List<_RawProposal> proposals) {
    final changed = proposals.where((p) => p.originalName != p.proposedName);
    final sourceSet = <String>{for (final p in changed) p.item.path};
    final targetSet = <String>{for (final p in changed) p.proposedPath};
    final involved = <String>{};
    for (final p in changed) {
      if (targetSet.contains(p.item.path) || sourceSet.contains(p.proposedPath)) {
        involved.add(p.item.path);
      }
    }
    return involved;
  }

  static String _parentDirectory(String path) {
    final idx = path.lastIndexOf('/');
    if (idx <= 0) {
      return '/';
    }
    return path.substring(0, idx);
  }

  static String _basename(String path) {
    final idx = path.lastIndexOf('/');
    if (idx < 0 || idx == path.length - 1) {
      return path;
    }
    return path.substring(idx + 1);
  }

  static String _joinPath(String dir, String name) {
    if (dir == '/') {
      return '/$name';
    }
    return '$dir/$name';
  }
}

class _RawProposal {
  const _RawProposal({
    required this.item,
    required this.parentDir,
    required this.originalName,
    required this.proposedName,
    required this.proposedPath,
  });

  final BulkRenameItemInput item;
  final String parentDir;
  final String originalName;
  final String proposedName;
  final String proposedPath;
}
