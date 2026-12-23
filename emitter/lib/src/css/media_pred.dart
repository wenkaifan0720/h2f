/// Pure CSS viewport and color-scheme media predicate AST, parser, and
/// Dart lowering helpers.
library;

import 'dart:math' as math;

/// Whether [key] is a pure viewport/color-scheme media predicate key
/// (e.g. `media:o=landscape&h>=760` or `scheme:dark media:h<=680`) with no
/// interactive element owner states.
bool isPureMediaStateKey(String key) {
  final parts = key.split(' ');
  var hasMedia = false;
  for (final p in parts) {
    if (p.startsWith('media:')) {
      hasMedia = true;
    } else if (p != 'scheme:dark') {
      return false;
    }
  }
  return hasMedia;
}

/// Lowers a single `media:<pred>` token into a Dart boolean expression using
/// `MediaQuery.sizeOf(context)` (hoisted automatically by [readSizeOnce]).
String? mediaPredToDart(String mediaPart) {
  final ast = MediaPred.parsePart(mediaPart);
  return ast?.toDart();
}

/// Lowers a pure media state key (`media:...`, `media:A media:B`, or
/// `scheme:dark media:...`) into a simplified Dart boolean expression.
String? pureMediaStateKeyToDart(String key) {
  final parts = key.split(' ');
  var hasDark = false;
  final preds = <MediaPred>[];
  for (final p in parts) {
    if (p == 'scheme:dark') {
      hasDark = true;
    } else if (p.startsWith('media:')) {
      final ast = MediaPred.parsePart(p);
      if (ast == null) return null;
      if (ast is MediaAnd) {
        preds.addAll(ast.items);
      } else {
        preds.add(ast);
      }
    } else {
      return null;
    }
  }
  if (preds.isEmpty) return null;
  // Drop redundant conjuncts already implied by remaining conjuncts
  // (e.g. `o=portrait & h<=920 & h<=680` -> `o=portrait & h<=680`).
  final kept = List<MediaPred>.of(preds);
  for (var i = kept.length - 1; i >= 0; i--) {
    if (kept.length <= 1) break;
    final others = [
      for (var j = 0; j < kept.length; j++)
        if (j != i) kept[j],
    ];
    final rest = others.length == 1 ? others.single : MediaAnd(others);
    if (MediaPred.implies(rest, kept[i])) kept.removeAt(i);
  }
  final mediaExpr = (kept.length == 1 ? kept.single : MediaAnd(kept)).toDart();
  if (!hasDark) return mediaExpr;
  return 'context.isDark && ${mediaExpr.contains(' || ') ? '($mediaExpr)' : mediaExpr}';
}

/// Whether state key [a] logically implies pure media/scheme state key [b]
/// across all viewport widths and heights.
bool mediaStateKeyImplies(String a, String b) {
  if (a == b) return true;
  final partsA = a.split(' ');
  final partsB = b.split(' ');
  final darkA = partsA.contains('scheme:dark');
  final darkB = partsB.contains('scheme:dark');
  if (darkB && !darkA) return false;
  final predsB = <MediaPred>[
    for (final p in partsB)
      if (p.startsWith('media:'))
        if (MediaPred.parsePart(p) case final ast?) ast,
  ];
  if (predsB.isEmpty) return darkB ? darkA : true;
  final predsA = <MediaPred>[
    for (final p in partsA)
      if (p.startsWith('media:'))
        if (MediaPred.parsePart(p) case final ast?) ast,
  ];
  if (predsA.isEmpty) return false;
  final combinedA = predsA.length == 1 ? predsA.single : MediaAnd(predsA);
  final combinedB = predsB.length == 1 ? predsB.single : MediaAnd(predsB);
  return MediaPred.implies(combinedA, combinedB);
}

/// Parsed representation of a canonical `media:<pred>` viewport predicate.
sealed class MediaPred {
  const MediaPred();

  bool eval(double w, double h);
  String toDart({bool parentIsOr = false, bool parentIsNot = false});
  void collectThresholds(Set<double> heights, Set<double> ratios);

  static MediaPred? parsePart(String part) {
    if (!part.startsWith('media:')) return null;
    final src = part.substring(6).trim();
    if (src.isEmpty) return null;
    final p = _MediaPredParser(src);
    final res = p.parseOr();
    return res != null && p.atEnd ? res : null;
  }

  static bool implies(MediaPred a, MediaPred b) {
    final hs = <double>{100, 600, 844, 1024, 1600};
    final rs = <double>{1};
    a.collectThresholds(hs, rs);
    b.collectThresholds(hs, rs);
    final sortedH = hs.where((x) => x > 0).toList()..sort();
    final hBounds = <double>[0, ...sortedH, (sortedH.isEmpty ? 1000 : sortedH.last) + 1000];
    final hSamples = <double>{};
    for (var i = 0; i < hBounds.length; i++) {
      final cur = hBounds[i];
      if (cur > 0) hSamples.add(cur);
      if (i + 1 < hBounds.length) {
        final mid = (cur + hBounds[i + 1]) / 2;
        if (mid > 0) hSamples.add(mid);
      }
    }
    final sortedR = rs.where((x) => x > 0).toList()..sort();
    final maxW = math.max(
      4000.0,
      (sortedH.isEmpty ? 1000.0 : sortedH.last) * (sortedR.isEmpty ? 1.0 : sortedR.last) + 1000.0,
    );
    for (final h in hSamples) {
      final wCrits = <double>{1, maxW};
      for (final r in sortedR) {
        final w = h * r;
        if (w >= 1 && w <= maxW) wCrits.add(w);
      }
      final sortedW = wCrits.toList()..sort();
      final wSamples = <double>{};
      for (var i = 0; i < sortedW.length; i++) {
        wSamples.add(sortedW[i]);
        if (i + 1 < sortedW.length && sortedW[i + 1] - sortedW[i] > 1e-6) {
          wSamples.add((sortedW[i] + sortedW[i + 1]) / 2);
        }
      }
      for (final w in wSamples) {
        if (a.eval(w, h) && !b.eval(w, h)) return false;
      }
    }
    return true;
  }
}

final class MediaOrient extends MediaPred {
  const MediaOrient(this.portrait);
  final bool portrait;
  @override
  bool eval(double w, double h) => portrait ? h >= w : w > h;
  @override
  String toDart({bool parentIsOr = false, bool parentIsNot = false}) {
    final expr = portrait
        ? 'MediaQuery.sizeOf(context).height >= MediaQuery.sizeOf(context).width'
        : 'MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height';
    return parentIsNot ? '($expr)' : expr;
  }

  @override
  void collectThresholds(Set<double> heights, Set<double> ratios) => ratios.add(1);
}

final class MediaHeight extends MediaPred {
  const MediaHeight(this.op, this.val, this.raw);
  final String op;
  final double val;
  final String raw;
  @override
  bool eval(double w, double h) => switch (op) {
    '<' => h < val,
    '<=' => h <= val,
    '>' => h > val,
    '>=' => h >= val,
    _ => (h - val).abs() < 1e-6,
  };
  @override
  String toDart({bool parentIsOr = false, bool parentIsNot = false}) {
    final expr = 'MediaQuery.sizeOf(context).height $op $raw';
    return parentIsNot ? '($expr)' : expr;
  }

  @override
  void collectThresholds(Set<double> heights, Set<double> ratios) => heights.add(val);
}

final class MediaRatio extends MediaPred {
  const MediaRatio(this.op, this.num, this.den, this.rawNum, this.rawDen);
  final String op;
  final double num;
  final double den;
  final String rawNum;
  final String? rawDen;
  @override
  bool eval(double w, double h) {
    if (h <= 0) return false;
    final ar = w / h;
    final target = num / den;
    return switch (op) {
      '<' => ar < target - 1e-9,
      '<=' => ar <= target + 1e-6,
      '>' => ar > target + 1e-9,
      '>=' => ar >= target - 1e-6,
      _ => (ar - target).abs() < 1e-6,
    };
  }

  @override
  String toDart({bool parentIsOr = false, bool parentIsNot = false}) {
    final rhs = rawDen == null ? rawNum : '$rawNum / $rawDen';
    final cmp = op == '=='
        ? '(MediaQuery.sizeOf(context).width / MediaQuery.sizeOf(context).height - $rhs).abs() < 1e-6'
        : 'MediaQuery.sizeOf(context).width / MediaQuery.sizeOf(context).height $op $rhs';
    final expr = 'MediaQuery.sizeOf(context).height > 0 && $cmp';
    return (parentIsOr || parentIsNot) ? '($expr)' : expr;
  }

  @override
  void collectThresholds(Set<double> heights, Set<double> ratios) => ratios.add(num / den);
}

final class MediaNot extends MediaPred {
  const MediaNot(this.inner);
  final MediaPred inner;
  @override
  bool eval(double w, double h) => !inner.eval(w, h);
  @override
  String toDart({bool parentIsOr = false, bool parentIsNot = false}) => '!${inner.toDart(parentIsNot: true)}';
  @override
  void collectThresholds(Set<double> heights, Set<double> ratios) => inner.collectThresholds(heights, ratios);
}

final class MediaAnd extends MediaPred {
  const MediaAnd(this.items);
  final List<MediaPred> items;
  @override
  bool eval(double w, double h) => items.every((it) => it.eval(w, h));
  @override
  String toDart({bool parentIsOr = false, bool parentIsNot = false}) {
    final expr = items.map((it) => it is MediaOr ? '(${it.toDart()})' : it.toDart()).join(' && ');
    return (parentIsOr || parentIsNot) ? '($expr)' : expr;
  }

  @override
  void collectThresholds(Set<double> heights, Set<double> ratios) {
    for (final it in items) {
      it.collectThresholds(heights, ratios);
    }
  }
}

final class MediaOr extends MediaPred {
  const MediaOr(this.items);
  final List<MediaPred> items;
  @override
  bool eval(double w, double h) => items.any((it) => it.eval(w, h));
  @override
  String toDart({bool parentIsOr = false, bool parentIsNot = false}) {
    final expr = items.map((it) => it.toDart(parentIsOr: true)).join(' || ');
    return parentIsNot ? '($expr)' : expr;
  }

  @override
  void collectThresholds(Set<double> heights, Set<double> ratios) {
    for (final it in items) {
      it.collectThresholds(heights, ratios);
    }
  }
}

class _MediaPredParser {
  _MediaPredParser(this.src);
  final String src;
  int pos = 0;
  bool get atEnd => pos >= src.length;

  MediaPred? parseOr() {
    final first = parseAnd();
    if (first == null) return null;
    final items = <MediaPred>[first];
    while (!atEnd && src[pos] == '|') {
      pos++;
      final next = parseAnd();
      if (next == null) return null;
      items.add(next);
    }
    return items.length == 1 ? items.single : MediaOr(items);
  }

  MediaPred? parseAnd() {
    final first = parseUnary();
    if (first == null) return null;
    final items = <MediaPred>[first];
    while (!atEnd && src[pos] == '&') {
      pos++;
      final next = parseUnary();
      if (next == null) return null;
      items.add(next);
    }
    return items.length == 1 ? items.single : MediaAnd(items);
  }

  MediaPred? parseUnary() {
    if (atEnd) return null;
    if (src[pos] == '!') {
      pos++;
      final inner = parseUnary();
      return inner == null ? null : MediaNot(inner);
    }
    if (src[pos] == '(') {
      pos++;
      final inner = parseOr();
      if (inner == null || atEnd || src[pos] != ')') return null;
      pos++;
      return inner;
    }
    final rest = src.substring(pos);
    if (rest.startsWith('o=landscape')) {
      pos += 'o=landscape'.length;
      return const MediaOrient(false);
    }
    if (rest.startsWith('o=portrait')) {
      pos += 'o=portrait'.length;
      return const MediaOrient(true);
    }
    final hm = RegExp(r'^h(>=|<=|==|>|<)(\d+(?:\.\d+)?)').firstMatch(rest);
    if (hm != null) {
      pos += hm[0]!.length;
      final v = double.tryParse(hm[2]!);
      if (v == null) return null;
      return MediaHeight(hm[1]!, v, hm[2]!);
    }
    final arm = RegExp(r'^ar(>=|<=|==|>|<)(\d+(?:\.\d+)?)(?:/(\d+(?:\.\d+)?))?').firstMatch(rest);
    if (arm != null) {
      pos += arm[0]!.length;
      final a = double.tryParse(arm[2]!);
      final b = arm[3] == null ? 1.0 : double.tryParse(arm[3]!);
      if (a == null || b == null || b <= 0) return null;
      return MediaRatio(arm[1]!, a, b, arm[2]!, arm[3]);
    }
    return null;
  }
}
