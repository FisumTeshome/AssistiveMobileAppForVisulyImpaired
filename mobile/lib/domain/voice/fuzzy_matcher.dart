import 'dart:math' as math;

import '../../data/models/map_graph.dart';

enum FuzzyMatchStatus { matched, ambiguous, noMatch }

class PoiMatchCandidate {
  const PoiMatchCandidate({
    required this.poi,
    required this.score,
    required this.matchedTerm,
  });

  final Poi poi;
  final double score;
  final String matchedTerm;
}

class FuzzyMatchResult {
  const FuzzyMatchResult({
    required this.status,
    required this.candidates,
    required this.normalizedQuery,
  });

  final FuzzyMatchStatus status;
  final List<PoiMatchCandidate> candidates;
  final String normalizedQuery;

  Poi? get bestMatch => candidates.isEmpty ? null : candidates.first.poi;
}

/// Pure-Dart spoken destination matcher using:
/// 1. Filler-phrase stripping & text normalization
/// 2. Normalized Levenshtein similarity (full string + token-level)
/// 3. Phonetic matching (Soundex + phonetic consonant skeleton)
/// 4. Disambiguation detection when multiple POIs score closely
class DestinationFuzzyMatcher {
  const DestinationFuzzyMatcher({
    this.minAcceptScore = 0.56,
    this.ambiguityMargin = 0.12,
  });

  final double minAcceptScore;
  final double ambiguityMargin;

  static const Set<String> _fillerTokens = {
    'go',
    'to',
    'take',
    'me',
    'navigate',
    'walk',
    'guide',
    'directions',
    'the',
    'a',
    'an',
    'please',
    'i',
    'want',
    'need',
    'nearest',
    'closest',
    'find',
  };

  FuzzyMatchResult match(String spokenText, List<Poi> pois) {
    final normQuery = normalizeQuery(spokenText);
    if (normQuery.isEmpty || pois.isEmpty) {
      return FuzzyMatchResult(
        status: FuzzyMatchStatus.noMatch,
        candidates: const [],
        normalizedQuery: normQuery,
      );
    }

    final scored = <PoiMatchCandidate>[];
    for (final poi in pois) {
      var bestScore = 0.0;
      var bestTerm = poi.name;

      final terms = <String>[poi.name, ...poi.aliases];
      for (final term in terms) {
        final normTerm = normalizeLabel(term);
        if (normTerm.isEmpty) continue;
        final score = _scorePair(normQuery, normTerm);
        if (score > bestScore) {
          bestScore = score;
          bestTerm = term;
        }
      }

      if (bestScore >= minAcceptScore) {
        scored.add(PoiMatchCandidate(
          poi: poi,
          score: double.parse(bestScore.toStringAsFixed(4)),
          matchedTerm: bestTerm,
        ));
      }
    }

    scored.sort((a, b) => b.score.compareTo(a.score));

    if (scored.isEmpty) {
      return FuzzyMatchResult(
        status: FuzzyMatchStatus.noMatch,
        candidates: const [],
        normalizedQuery: normQuery,
      );
    }

    // Exact full-name match wins unambiguously unless another POI also matches identically.
    if (scored.length == 1) {
      return FuzzyMatchResult(
        status: FuzzyMatchStatus.matched,
        candidates: scored,
        normalizedQuery: normQuery,
      );
    }

    final top = scored[0];
    final second = scored[1];
    final topNormName = normalizeLabel(top.poi.name);
    final exactPrimaryMatch = topNormName == normQuery;

    if (!exactPrimaryMatch && (top.score - second.score) <= ambiguityMargin) {
      return FuzzyMatchResult(
        status: FuzzyMatchStatus.ambiguous,
        candidates: scored.take(3).toList(),
        normalizedQuery: normQuery,
      );
    }

    // Also treat generic single-word queries that appear inside multiple POI names as ambiguous
    // (e.g., "library" -> Main Library & Law Library, "science" -> Science Building & Social Science Building).
    final queryTokens = normQuery.split(' ').where((t) => t.isNotEmpty).toList();
    if (queryTokens.length == 1 && !exactPrimaryMatch) {
      final token = queryTokens.first;
      final containing = scored
          .where((c) => normalizeLabel(c.poi.name).split(' ').contains(token))
          .toList();
      if (containing.length >= 2) {
        return FuzzyMatchResult(
          status: FuzzyMatchStatus.ambiguous,
          candidates: containing.take(3).toList(),
          normalizedQuery: normQuery,
        );
      }
    }

    return FuzzyMatchResult(
      status: FuzzyMatchStatus.matched,
      candidates: scored.take(3).toList(),
      normalizedQuery: normQuery,
    );
  }

  /// Resolves a disambiguation response like "the first one", "B", or the POI name.
  Poi? resolveDisambiguation(String spokenText, List<Poi> options) {
    if (options.isEmpty) return null;
    final norm = normalizeLabel(spokenText);
    if (norm.isEmpty) return null;

    if (norm == 'first' ||
        norm == 'one' ||
        norm == '1' ||
        norm == 'a' ||
        norm.contains('first one') ||
        norm.contains('option a')) {
      return options[0];
    }
    if (options.length >= 2 &&
        (norm == 'second' ||
            norm == 'two' ||
            norm == '2' ||
            norm == 'b' ||
            norm.contains('second one') ||
            norm.contains('option b'))) {
      return options[1];
    }
    if (options.length >= 3 &&
        (norm == 'third' || norm == 'three' || norm == '3' || norm == 'c')) {
      return options[2];
    }

    final subMatch = match(spokenText, options);
    return subMatch.bestMatch;
  }

  static String normalizeLabel(String raw) {
    return raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String normalizeQuery(String raw) {
    final cleaned = normalizeLabel(raw);
    if (cleaned.isEmpty) return '';
    final tokens = cleaned.split(' ').where((t) => t.isNotEmpty).toList();
    final filtered = tokens.where((t) => !_fillerTokens.contains(t)).toList();
    return (filtered.isEmpty ? tokens : filtered).join(' ');
  }

  double _scorePair(String query, String target) {
    if (query == target) return 1.0;

    final fullLev = levenshteinSimilarity(query, target);
    final phoneticFull = _phoneticSimilarity(query, target);

    // Token-wise best match (handles partial phrases like "science" vs "science building")
    final qTokens = query.split(' ').where((t) => t.isNotEmpty).toList();
    final tTokens = target.split(' ').where((t) => t.isNotEmpty).toList();

    var tokenSum = 0.0;
    for (final qt in qTokens) {
      var bestTok = 0.0;
      for (final tt in tTokens) {
        final lev = levenshteinSimilarity(qt, tt);
        final ph = soundex(qt) == soundex(tt) && soundex(qt).isNotEmpty
            ? 0.90
            : _phoneticSimilarity(qt, tt);
        final combined = math.max(lev, ph * 0.95);
        if (combined > bestTok) bestTok = combined;
      }
      tokenSum += bestTok;
    }
    final avgTokenScore = qTokens.isEmpty ? 0.0 : tokenSum / qTokens.length;

    // Coverage penalty so short generic query doesn't outscore exact full match
    final lengthRatio = math.min(qTokens.length, tTokens.length) /
        math.max(qTokens.length, tTokens.length);
    final tokenWeighted = avgTokenScore * (0.78 + 0.22 * lengthRatio);

    final containsBonus =
        (target.contains(query) || query.contains(target)) ? 0.08 : 0.0;

    final rawScore = math.max(
      math.max(fullLev * 0.65 + phoneticFull * 0.35, tokenWeighted),
      phoneticFull * 0.92,
    );
    return (rawScore + containsBonus).clamp(0.0, 0.99);
  }

  static int levenshteinDistance(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    var prev = List<int>.generate(b.length + 1, (i) => i);
    var curr = List<int>.filled(b.length + 1, 0);

    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        curr[j] = math.min(
          math.min(curr[j - 1] + 1, prev[j] + 1),
          prev[j - 1] + cost,
        );
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[b.length];
  }

  static double levenshteinSimilarity(String a, String b) {
    final maxLen = math.max(a.length, b.length);
    if (maxLen == 0) return 1.0;
    return 1.0 - (levenshteinDistance(a, b) / maxLen);
  }

  /// American Soundex encoding for phonetic English resilience.
  static String soundex(String word) {
    final clean = word.toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '');
    if (clean.isEmpty) return '';

    const map = <String, String>{
      'B': '1', 'F': '1', 'P': '1', 'V': '1',
      'C': '2', 'G': '2', 'J': '2', 'K': '2', 'Q': '2', 'S': '2', 'X': '2', 'Z': '2',
      'D': '3', 'T': '3',
      'L': '4',
      'M': '5', 'N': '5',
      'R': '6',
    };

    // Phonetic prefix normalization (PH->F, KN->N, WR->R, C/S/K overlap)
    var normalized = clean;
    if (normalized.startsWith('PH')) {
      normalized = 'F${normalized.substring(2)}';
    } else if (normalized.startsWith('KN') || normalized.startsWith('GN')) {
      normalized = normalized.substring(1);
    } else if (normalized.startsWith('CE') ||
        normalized.startsWith('CI') ||
        normalized.startsWith('CY')) {
      normalized = 'S${normalized.substring(1)}';
    } else if (normalized.startsWith('CA') ||
        normalized.startsWith('CO') ||
        normalized.startsWith('CU')) {
      normalized = 'K${normalized.substring(1)}';
    }

    final buf = StringBuffer(normalized[0]);
    var lastCode = map[normalized[0]] ?? '';
    for (var i = 1; i < normalized.length && buf.length < 4; i++) {
      final code = map[normalized[i]] ?? '';
      if (code.isNotEmpty && code != lastCode) {
        buf.write(code);
      }
      if (normalized[i] != 'H' && normalized[i] != 'W') {
        lastCode = code;
      }
    }
    while (buf.length < 4) {
      buf.write('0');
    }
    return buf.toString();
  }

  /// Simplified Metaphone-style consonant phonetic key for multi-word phrases.
  static String phoneticKey(String text) {
    var s = normalizeLabel(text);
    if (s.isEmpty) return '';
    s = s
        .replaceAll('ph', 'f')
        .replaceAll('ck', 'k')
        .replaceAll('sch', 'sk')
        .replaceAll('sh', 'x')
        .replaceAll('ch', 'x')
        .replaceAll('th', 't')
        .replaceAll('qu', 'k')
        .replaceAll('ce', 'se')
        .replaceAll('ci', 'si')
        .replaceAll('cy', 'sy')
        .replaceAll('c', 'k')
        .replaceAll('z', 's')
        .replaceAll('y', 'i')
        .replaceAll(RegExp(r'[aeiouh]'), '')
        .replaceAllMapped(RegExp(r'(.)\1+'), (m) => m.group(1)!)
        .replaceAll(' ', '');
    return s;
  }

  static double _phoneticSimilarity(String a, String b) {
    final ka = phoneticKey(a);
    final kb = phoneticKey(b);
    if (ka.isEmpty || kb.isEmpty) return 0.0;
    return levenshteinSimilarity(ka, kb);
  }
}
