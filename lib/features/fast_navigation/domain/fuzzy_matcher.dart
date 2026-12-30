/// Pure-Dart fast name, path, and typo-tolerant fuzzy matcher (`SRC-02`, `SRC-03`).
abstract final class FuzzyMatcher {
  /// Scores how well [query] matches [candidate] (plus optional [path] and
  /// [keywords]). Returns `0` if there is no reasonable match.
  ///
  /// Higher scores indicate stronger matches:
  /// - Exact match: 120
  /// - Prefix match: 90
  /// - Word-prefix / token match: 75
  /// - Substring match: 60
  /// - Path / keyword match: 35–45
  /// - Ordered subsequence (incomplete name, e.g. `smrt clnp`): 25–34
  /// - Bounded edit-distance typo match (e.g. `screnshot`): 15–24
  static int score({
    required String query,
    required String candidate,
    String? path,
    List<String> keywords = const <String>[],
  }) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return 1;
    }
    final c = candidate.trim().toLowerCase();
    if (c.isEmpty) {
      return 0;
    }

    if (c == q) {
      return 120;
    }
    if (c.startsWith(q)) {
      return 90;
    }

    final candidateTokens = _tokenize(c);
    final queryTokens = _tokenize(q);

    // Multi-word or single-word prefix match on candidate tokens.
    if (queryTokens.isNotEmpty &&
        queryTokens.every(
          (qt) => candidateTokens.any((ct) => ct.startsWith(qt)),
        )) {
      return 75;
    }

    if (c.contains(q)) {
      return 60;
    }

    if (path != null && path.isNotEmpty) {
      final p = path.toLowerCase();
      if (p.contains(q)) {
        return 45;
      }
      if (queryTokens.length > 1 &&
          queryTokens.every(p.contains)) {
        return 40;
      }
    }

    for (final keyword in keywords) {
      final k = keyword.toLowerCase();
      if (k == q) {
        return 50;
      }
      if (k.startsWith(q)) {
        return 42;
      }
      if (k.contains(q)) {
        return 35;
      }
    }

    // Ordered character subsequence match for incomplete names (e.g. `vdo` -> `video`).
    if (q.length >= 3 && _isSubsequence(q, c)) {
      return 28;
    }

    // Bounded Damerau-Levenshtein typo tolerance on tokens or full name.
    if (q.length >= 3) {
      final maxDist = q.length <= 5 ? 1 : 2;
      var bestDist = maxDist + 1;

      if ((c.length - q.length).abs() <= maxDist) {
        final d = _damerauLevenshtein(q, c, maxDist);
        if (d < bestDist) {
          bestDist = d;
        }
      }

      for (final ct in candidateTokens) {
        if ((ct.length - q.length).abs() <= maxDist) {
          final d = _damerauLevenshtein(q, ct, maxDist);
          if (d < bestDist) {
            bestDist = d;
          }
        }
      }

      // Also check multi-token typo tolerance (all query tokens fuzzy-match some candidate token).
      if (bestDist > maxDist && queryTokens.length > 1) {
        var allFuzzy = true;
        var sumDist = 0;
        for (final qt in queryTokens) {
          if (qt.length < 3) {
            if (!candidateTokens.any((ct) => ct.startsWith(qt))) {
              allFuzzy = false;
              break;
            }
            continue;
          }
          final tMax = qt.length <= 5 ? 1 : 2;
          var tBest = tMax + 1;
          for (final ct in candidateTokens) {
            if (ct.startsWith(qt)) {
              tBest = 0;
              break;
            }
            if ((ct.length - qt.length).abs() <= tMax) {
              final d = _damerauLevenshtein(qt, ct, tMax);
              if (d < tBest) {
                tBest = d;
              }
            }
          }
          if (tBest > tMax) {
            allFuzzy = false;
            break;
          }
          sumDist += tBest;
        }
        if (allFuzzy) {
          return (24 - sumDist * 3).clamp(12, 24);
        }
      }

      if (bestDist <= maxDist) {
        return 24 - bestDist * 4;
      }
    }

    return 0;
  }

  static List<String> _tokenize(String input) {
    return input
        .split(RegExp(r'[\s_\-./\\]+'))
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
  }

  static bool _isSubsequence(String needle, String haystack) {
    var ni = 0;
    for (var hi = 0; hi < haystack.length && ni < needle.length; hi++) {
      if (haystack.codeUnitAt(hi) == needle.codeUnitAt(ni)) {
        ni++;
      }
    }
    return ni == needle.length;
  }

  /// Optimal String Alignment / Damerau-Levenshtein distance with early cutoff.
  static int _damerauLevenshtein(String a, String b, int maxDist) {
    final lenA = a.length;
    final lenB = b.length;
    if ((lenA - lenB).abs() > maxDist) {
      return maxDist + 1;
    }
    if (lenA == 0) {
      return lenB;
    }
    if (lenB == 0) {
      return lenA;
    }

    final d = List<List<int>>.generate(
      lenA + 1,
      (_) => List<int>.filled(lenB + 1, 0),
    );
    for (var i = 0; i <= lenA; i++) {
      d[i][0] = i;
    }
    for (var j = 0; j <= lenB; j++) {
      d[0][j] = j;
    }

    for (var i = 1; i <= lenA; i++) {
      var rowMin = maxDist + 1;
      for (var j = 1; j <= lenB; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var val = d[i - 1][j] + 1;
        final ins = d[i][j - 1] + 1;
        if (ins < val) {
          val = ins;
        }
        final sub = d[i - 1][j - 1] + cost;
        if (sub < val) {
          val = sub;
        }
        if (i > 1 &&
            j > 1 &&
            a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
            a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
          final trans = d[i - 2][j - 2] + 1;
          if (trans < val) {
            val = trans;
          }
        }
        d[i][j] = val;
        if (val < rowMin) {
          rowMin = val;
        }
      }
      if (rowMin > maxDist) {
        return maxDist + 1;
      }
    }

    return d[lenA][lenB];
  }
}
