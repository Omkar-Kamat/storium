import 'package:storage_keeper/core/utils/byte_formatter.dart';

import 'duplicate_models.dart';

/// Builds plain-language Best Copy summaries from [DuplicateGroup] lists for
/// the recommendation engine and UI headers.
class BestCopySummaryBuilder {
  const BestCopySummaryBuilder._();

  /// Returns a concise title such as `"3 versions of one photo"` or
  /// `"3 versions of one photo · 2 more sets"` when [groups] is non-empty.
  static String buildTitle(List<DuplicateGroup> groups) {
    if (groups.isEmpty) {
      return 'No duplicate or similar files found';
    }

    final sorted = List<DuplicateGroup>.from(groups)
      ..sort((a, b) {
        final countCmp = b.items.length.compareTo(a.items.length);
        if (countCmp != 0) return countCmp;
        return b.defaultReclaimableBytes.compareTo(a.defaultReclaimableBytes);
      });

    final primary = sorted.first;
    final primaryCount = primary.items.length;
    final isPhotoGroup = primary.kind == DuplicateKind.similarPhoto ||
        primary.items.any((item) => item.isImage);
    final unit = isPhotoGroup ? 'versions of one photo' : 'copies of one file';

    if (sorted.length == 1) {
      return '$primaryCount $unit';
    }

    final remainingSets = sorted.length - 1;
    final setWord = remainingSets == 1 ? 'more set' : 'more sets';
    return '$primaryCount $unit · $remainingSets $setWord';
  }

  /// Returns a plain-language explanation describing potential savings and
  /// manual approval expectations.
  static String buildExplanation(List<DuplicateGroup> groups) {
    if (groups.isEmpty) {
      return 'All scanned files look unique.';
    }

    final extraBytes = groups.fold<int>(
      0,
      (sum, g) => sum + g.defaultReclaimableBytes,
    );
    final hasSimilar =
        groups.any((g) => g.kind == DuplicateKind.similarPhoto);
    final hasExact = groups.any((g) => g.kind == DuplicateKind.exact);

    final sizeLabel = ByteFormatter.format(extraBytes);
    if (hasSimilar && hasExact) {
      return 'Compare identical and similar photos side by side. Up to '
          '$sizeLabel of extra copies can move to Recovery after your approval.';
    }
    if (hasSimilar) {
      return 'Compare similar photos side by side and pick which to keep '
          '(up to $sizeLabel can move to Recovery with your approval).';
    }
    return 'Keep the best copy and move $sizeLabel of identical extra copies '
        'to Recovery after your approval.';
  }
}
