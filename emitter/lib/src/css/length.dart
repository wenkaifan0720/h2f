/// Declared lengths: px, a share (`%`) and `calc()` of the two.
library;

import 'dart:math' as math;

/// A length as pixels plus a share of a reference length (`calc(50% - 20px)`
/// is a share of 0.5 and -20 px), or a keyword.
class Len {
  const Len(this.px, [this.share, this.vw = 0, this.vh = 0]) : keyword = null, dart = null, _exprNonNeg = false;
  const Len.keyword(this.keyword) : px = 0, share = null, vw = 0, vh = 0, dart = null, _exprNonNeg = false;

  /// A length that reads the viewport through `min()`, `max()` or
  /// `clamp()`: [px] at the viewport the page is lowered at, [dart] the
  /// same where the widget is built. When [share] is non-null, [dart] is the
  /// fixed/viewport offset added to [share] of the containing block.
  const Len.expr(this.px, this.dart, [this.share, bool nonNeg = false])
      : vw = 0,
        vh = 0,
        keyword = null,
        _exprNonNeg = nonNeg;

  /// Dart for the length at the viewport the widget is built in, where it is
  /// more than px and shares of the viewport.
  final String? dart;

  /// Whether [dart] is statically provable `>= 0` for all non-negative viewports.
  final bool _exprNonNeg;

  final double px;
  final double? share;

  /// Shares of the viewport's width and height (`vw`, `vh`: 1vw is 0.01).
  final double vw, vh;

  /// A length that is known without the box it is in: px and viewport units.
  bool get isFixed => keyword == null && share == null;

  /// Whether it reads the viewport.
  bool get viewport => vw != 0 || vh != 0 || dart != null;

  /// Whether this fixed/viewport length is provably `>= 0` at every viewport.
  bool get isNonNeg => dart != null ? _exprNonNeg : (px >= 0 && vw >= 0 && vh >= 0);

  /// `auto`, `min-content`, `max-content`, `fit-content`, `none`, ...
  final String? keyword;

  bool get isAuto => keyword == 'auto';
  bool get isPx => keyword == null && share == null && vw == 0 && vh == 0 && dart == null;
  bool get isZero => isPx && px == 0;

  @override
  String toString() => keyword ?? (share == null ? '${px}px' : 'calc(${share! * 100}% + ${px}px)');
}

final _num = RegExp(
  r'^(-?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?)(px|%|vw|vh|vmin|vmax|svh|lvh|dvh|svw|lvw|dvw|svmin|lvmin|dvmin|svmax|lvmax|dvmax)?$',
  caseSensitive: false,
);

const _uaEnvZero = {
  'safe-area-inset-top',
  'safe-area-inset-right',
  'safe-area-inset-bottom',
  'safe-area-inset-left',
  'safe-area-max-inset-top',
  'safe-area-max-inset-right',
  'safe-area-max-inset-bottom',
  'safe-area-max-inset-left',
};

/// Expand CSS `env(<ident> [, <fallback>])` (css-env-1 §2): UA-defined safe-area
/// insets resolve to `0px`; unknown env variables resolve to their `<fallback>`
/// (or `0px` when omitted).
String _expandEnv(String input) {
  if (!input.contains('env(')) return input;
  var s = input;
  for (var pass = 0; pass < 8; pass++) {
    final idx = s.indexOf('env(');
    if (idx < 0) break;
    var depth = 0;
    var end = -1;
    var comma = -1;
    for (var i = idx + 3; i < s.length; i++) {
      final ch = s[i];
      if (ch == '(') {
        depth++;
      } else if (ch == ')') {
        depth--;
        if (depth == 0) {
          end = i;
          break;
        }
      } else if (ch == ',' && depth == 1 && comma < 0) {
        comma = i;
      }
    }
    if (end < 0) break;
    final name = (comma >= 0 ? s.substring(idx + 4, comma) : s.substring(idx + 4, end)).trim();
    final fallback = comma >= 0 ? s.substring(comma + 1, end).trim() : '0px';
    final inner = _uaEnvZero.contains(name) ? '0px' : (fallback.isEmpty ? '0px' : fallback);
    final replacement = idx == 0 && end == s.length - 1 ? inner : '($inner)';
    s = '${s.substring(0, idx)}$replacement${s.substring(end + 1)}';
  }
  return s;
}

final _mathFnRx = RegExp(r'^(calc|min|max|clamp)\(');
final _staticLenCache = <String, Len?>{};
final _vpLenCache = <String, Len?>{};
double _vpCacheW = -1, _vpCacheH = -1;
const _lenCacheMax = 16000;

/// [v] as a [Len], or null where it is not one this reads (vw, an unknown
/// function). em/rem never arrive: the resolver writes them as px.
Len? parseLen(String? v) {
  if (v == null || v.isEmpty) return null;
  if (v == '0px' || v == '0') return const Len(0);
  if (v == 'auto') return const Len.keyword('auto');
  if (v == 'none') return const Len.keyword('none');
  if (v == 'normal') return const Len.keyword('normal');
  if (v == '100%') return const Len(0, 1);

  final vpDep = v.contains('(') || v.contains('vmin') || v.contains('vmax') || v.contains('VMIN') || v.contains('VMAX');
  if (!vpDep) {
    if (_staticLenCache.containsKey(v)) return _staticLenCache[v];
    final res = _parseLenUncached(v);
    if (_staticLenCache.length >= _lenCacheMax) _staticLenCache.clear();
    _staticLenCache[v] = res;
    return res;
  }
  if (_vpCacheW != mathViewportWidth || _vpCacheH != mathViewportHeight) {
    _vpLenCache.clear();
    _vpCacheW = mathViewportWidth;
    _vpCacheH = mathViewportHeight;
  }
  if (_vpLenCache.containsKey(v)) return _vpLenCache[v];
  final res = _parseLenUncached(v);
  if (_vpLenCache.length >= _lenCacheMax) _vpLenCache.clear();
  _vpLenCache[v] = res;
  return res;
}

/// Parses a `border-*-radius` length component, clamping CSS Values 4 infinite
/// lengths (such as Tailwind v4's `rounded-full` -> `calc(infinity * 1px)`) to
/// the emitter's pill sentinel (`9999px`) for `+infinity` and `0px` for
/// `-infinity` (CSS Backgrounds 3 corner radii are non-negative).
Len? parseRadiusLen(String? v) {
  final direct = parseLen(v);
  if (direct != null || v == null || !v.toLowerCase().contains('infinity')) return direct;
  return _parseLenUncached(v, infinitePx: 9999.0);
}

Len? _parseLenUncached(String v, {double? infinitePx}) {
  final s = _expandEnv(v.trim().toLowerCase());
  if (s.isEmpty) return null;
  if (s == 'auto' ||
      s == 'none' ||
      s == 'min-content' ||
      s == 'max-content' ||
      s == 'fit-content' ||
      s == 'content' ||
      s == 'stretch' ||
      s == '-webkit-fill-available' ||
      s == 'normal') {
    return Len.keyword(s == '-webkit-fill-available' ? 'stretch' : s);
  }
  final m = _num.firstMatch(s);
  if (m != null) {
    final n = double.parse(m[1]!);
    if (m[2] == '%') return Len(0, n / 100);
    if (m[2] != null && m[2]!.endsWith('vw')) return Len(0, null, n / 100);
    if (m[2] != null && m[2]!.endsWith('vh')) return Len(0, null, 0, n / 100);
    if (m[2] != null && m[2]!.endsWith('vmin')) {
      final v = n * math.min(mathViewportWidth, mathViewportHeight) / 100;
      return Len.expr(
        v,
        '(math.min<double>(MediaQuery.sizeOf(context).width, MediaQuery.sizeOf(context).height) * ${_M._n(n / 100)})',
        null,
        n >= 0,
      );
    }
    if (m[2] != null && m[2]!.endsWith('vmax')) {
      final v = n * math.max(mathViewportWidth, mathViewportHeight) / 100;
      return Len.expr(
        v,
        '(math.max<double>(MediaQuery.sizeOf(context).width, MediaQuery.sizeOf(context).height) * ${_M._n(n / 100)})',
        null,
        n >= 0,
      );
    }
    if (m[2] == null && n != 0) return null;
    return Len(n);
  }
  if (s.startsWith('calc(') && s.endsWith(')')) {
    if (_calc(s.substring(5, s.length - 1)) case final l?) return l;
  }
  if (s.startsWith('round(') && s.endsWith(')')) return _round(s.substring(6, s.length - 1));
  if (_mathFnRx.hasMatch(s)) {
    final p = _MathParser(s);
    final e = p.factor();
    if (e != null && p.done && !e.number) {
      final v = e.at(mathViewportWidth, mathViewportHeight);
      if (v.isNaN) return null;
      if (v.isInfinite) return infinitePx == null ? null : Len(v > 0 ? infinitePx : 0);
      return e.viewport ? Len.expr(v, e.dart(), null, e.nonNeg) : Len(v);
    }
    // Linear percentage calc() with * / and nested parens, e.g. calc(0.465 * (100% - 28px)).
    if (s.contains('%')) {
      final lp = _MathParser(s, percentages: true);
      final le = lp.factor();
      if (le != null && lp.done && !le.number) {
        if (_tryLinearLen(le, infinitePx: infinitePx) case final lin?) return lin;
      }
    }
  }
  return null;
}

/// Fold a linear CSS math expression (`+`, `-`, `*`, `/` with scalar factors,
/// plus `%`-free `min()`/`max()`/`clamp()` viewport subexpressions) containing
/// `%`, `px`, `vw`, `vh` into an exact [Len]. Returns null for non-linear `%`
/// comparisons (`min(80%, 300px)`).
Len? _tryLinearLen(_M e, {double? infinitePx}) {
  String fixedDart(({double px, double vw, double vh, String? dart}) t) {
    if (t.dart != null) return t.dart!;
    final parts = <String>[
      if (t.vw != 0) t.vw == 1 ? 'MediaQuery.sizeOf(context).width' : 'MediaQuery.sizeOf(context).width * ${_M._n(t.vw)}',
      if (t.vh != 0) t.vh == 1 ? 'MediaQuery.sizeOf(context).height' : 'MediaQuery.sizeOf(context).height * ${_M._n(t.vh)}',
      if (t.px != 0 || (t.vw == 0 && t.vh == 0)) _M._n(t.px),
    ];
    return parts.join(' + ').replaceAll('+ -', '- ');
  }

  ({double px, double share, double vw, double vh, String? dart, bool hasShare, bool isNum, double numVal})? eval(_M m) {
    if (m.op == null) {
      if (m.unit == '') {
        return (px: 0, share: 0, vw: 0, vh: 0, dart: null, hasShare: false, isNum: true, numVal: m.value);
      }
      if (m.unit == '%') {
        return (px: 0, share: m.value / 100, vw: 0, vh: 0, dart: null, hasShare: true, isNum: false, numVal: 0);
      }
      if (m.unit == 'vw') {
        return (px: 0, share: 0, vw: m.value / 100, vh: 0, dart: null, hasShare: false, isNum: false, numVal: 0);
      }
      if (m.unit == 'vh') {
        return (px: 0, share: 0, vw: 0, vh: m.value / 100, dart: null, hasShare: false, isNum: false, numVal: 0);
      }
      if (m.unit == 'vmin' || m.unit == 'vmax') {
        return (
          px: m.at(mathViewportWidth, mathViewportHeight),
          share: 0,
          vw: 0,
          vh: 0,
          dart: m.dart(),
          hasShare: false,
          isNum: false,
          numVal: 0,
        );
      }
      return (px: m.value, share: 0, vw: 0, vh: 0, dart: null, hasShare: false, isNum: false, numVal: 0);
    }
    if (m.op == 'min' || m.op == 'max' || m.op == 'clamp') {
      if (m.hasPercent || m.number) return null;
      return (
        px: m.at(mathViewportWidth, mathViewportHeight),
        share: 0,
        vw: 0,
        vh: 0,
        dart: m.viewport ? m.dart() : null,
        hasShare: false,
        isNum: false,
        numVal: 0,
      );
    }
    final a = eval(m.args[0]);
    final b = eval(m.args[1]);
    if (a == null || b == null) return null;
    if (m.op == '+' || m.op == '-') {
      final sgn = m.op == '-' ? -1.0 : 1.0;
      if (a.isNum && b.isNum) {
        return (px: 0, share: 0, vw: 0, vh: 0, dart: null, hasShare: false, isNum: true, numVal: a.numVal + sgn * b.numVal);
      }
      if (a.isNum != b.isNum) return null;
      String? dart;
      if (a.dart != null || b.dart != null) {
        final aHasFixed = a.dart != null || a.px != 0 || a.vw != 0 || a.vh != 0;
        final bHasFixed = b.dart != null || b.px != 0 || b.vw != 0 || b.vh != 0;
        if (!aHasFixed && bHasFixed) {
          final bd = fixedDart((px: b.px, vw: b.vw, vh: b.vh, dart: b.dart));
          dart = sgn < 0 ? '-($bd)' : bd;
        } else if (aHasFixed && !bHasFixed) {
          dart = fixedDart((px: a.px, vw: a.vw, vh: a.vh, dart: a.dart));
        } else if (aHasFixed && bHasFixed) {
          final ad = fixedDart((px: a.px, vw: a.vw, vh: a.vh, dart: a.dart));
          final bd = fixedDart((px: b.px, vw: b.vw, vh: b.vh, dart: b.dart));
          dart = '($ad ${sgn < 0 ? '-' : '+'} $bd)';
        }
      }
      return (
        px: a.px + sgn * b.px,
        share: a.share + sgn * b.share,
        vw: dart != null ? 0 : a.vw + sgn * b.vw,
        vh: dart != null ? 0 : a.vh + sgn * b.vh,
        dart: dart,
        hasShare: a.hasShare || b.hasShare,
        isNum: false,
        numVal: 0,
      );
    }
    if (m.op == '*') {
      if (a.isNum && b.isNum) {
        return (px: 0, share: 0, vw: 0, vh: 0, dart: null, hasShare: false, isNum: true, numVal: a.numVal * b.numVal);
      }
      final numSide = a.isNum ? a.numVal : (b.isNum ? b.numVal : null);
      final lenSide = a.isNum ? b : (b.isNum ? a : null);
      if (numSide == null || lenSide == null) return null;
      return (
        px: lenSide.px * numSide,
        share: lenSide.share * numSide,
        vw: lenSide.vw * numSide,
        vh: lenSide.vh * numSide,
        dart: lenSide.dart == null ? null : '(${_M._n(numSide)} * ${lenSide.dart})',
        hasShare: lenSide.hasShare,
        isNum: false,
        numVal: 0,
      );
    }
    if (m.op == '/') {
      if (!b.isNum || b.numVal == 0) return null;
      if (a.isNum) {
        return (px: 0, share: 0, vw: 0, vh: 0, dart: null, hasShare: false, isNum: true, numVal: a.numVal / b.numVal);
      }
      return (
        px: a.px / b.numVal,
        share: a.share / b.numVal,
        vw: a.vw / b.numVal,
        vh: a.vh / b.numVal,
        dart: a.dart == null ? null : '(${a.dart} / ${_M._n(b.numVal)})',
        hasShare: a.hasShare,
        isNum: false,
        numVal: 0,
      );
    }
    return null;
  }

  final r = eval(e);
  if (r == null || r.isNum) return null;
  if (r.px.isNaN || r.share.isNaN || r.vw.isNaN || r.vh.isNaN) return null;
  if (r.px.isInfinite) return infinitePx == null ? null : Len(r.px > 0 ? infinitePx : 0);
  if (!r.share.isFinite || !r.vw.isFinite || !r.vh.isFinite) return null;
  if (r.dart != null) return Len.expr(r.px, r.dart, r.hasShare ? r.share : null);
  return Len(r.px, r.hasShare ? r.share : null, r.vw, r.vh);
}

/// The viewport the page is being lowered at: what a `min()`, `max()` or
/// `clamp()` of viewport units is there. The emitter sets it for each band.
double mathViewportWidth = 0, mathViewportHeight = 0;

/// A CSS math expression (css-values-4 10): `calc()`, `min()`, `max()`
/// and `clamp()` of px, vw, vh and numbers, with + - * and /.
class _M {
  _M.num(this.value, this.unit) : op = null, args = const [];
  _M.op(String this.op, this.args) : value = 0, unit = '';
  final double value;

  /// '' for a number, else px, vw or vh.
  final String unit;

  /// + - * / min max clamp; null for a value.
  final String? op;
  final List<_M> args;

  bool get viewport =>
      op == null ? (unit == 'vw' || unit == 'vh' || unit == 'vmin' || unit == 'vmax') : args.any((a) => a.viewport);

  bool get hasPercent => op == null ? unit == '%' : args.any((a) => a.hasPercent);

  /// Whether it is a number, not a length.
  bool get number => switch (op) {
    null => unit == '',
    '*' => args[0].number && args[1].number,
    _ => args[0].number,
  };

  /// Whether this expression is provably `>= 0` for all non-negative viewports.
  bool get nonNeg => switch (op) {
    null => unit != '%' && value >= 0,
    '+' => args[0].nonNeg && args[1].nonNeg,
    '*' => args[0].nonNeg && args[1].nonNeg,
    '/' => args[0].nonNeg && args[1].op == null && args[1].value > 0,
    'min' => args.every((a) => a.nonNeg),
    'max' => args.any((a) => a.nonNeg),
    'clamp' => args.length == 3 && args[0].nonNeg,
    _ => false,
  };

  double at(double w, double h) {
    if (op == null) {
      return switch (unit) {
        'vw' => value * w / 100,
        'vh' => value * h / 100,
        'vmin' => value * math.min(w, h) / 100,
        'vmax' => value * math.max(w, h) / 100,
        _ => value,
      };
    }
    final v = [for (final a in args) a.at(w, h)];
    return switch (op) {
      '+' => v[0] + v[1],
      '-' => v[0] - v[1],
      '*' => v[0] * v[1],
      '/' => v[0] / v[1],
      'min' => v.reduce(math.min),
      'max' => v.reduce(math.max),
      _ => math.max(v[0], math.min(v[1], v[2])),
    };
  }

  /// Dart for it where the widget is built (`context` in scope, dart:math
  /// as `math`).
  String dart([String? percentageBasis]) {
    if (op == null) {
      return switch (unit) {
        'vw' => 'MediaQuery.sizeOf(context).width * ${_n(value / 100)}',
        'vh' => 'MediaQuery.sizeOf(context).height * ${_n(value / 100)}',
        'vmin' => '(math.min<double>(MediaQuery.sizeOf(context).width, MediaQuery.sizeOf(context).height) * ${_n(value / 100)})',
        'vmax' => '(math.max<double>(MediaQuery.sizeOf(context).width, MediaQuery.sizeOf(context).height) * ${_n(value / 100)})',
        '%' => '$percentageBasis * ${_n(value / 100)}',
        _ => _n(value),
      };
    }
    final d = [for (final a in args) a.dart(percentageBasis)];
    return switch (op) {
      'min' => d.reduce((a, b) => 'math.min<double>($a, $b)'),
      'max' => d.reduce((a, b) => 'math.max<double>($a, $b)'),
      'clamp' => (args.length == 3 &&
              args[0].op == null &&
              args[0].unit == 'px' &&
              args[2].op == null &&
              args[2].unit == 'px' &&
              args[0].value <= args[2].value)
          ? '(${d[1]}).clamp(${d[0]}, ${d[2]}).toDouble()'
          : 'math.max<double>(${d[0]}, math.min<double>(${d[1]}, ${d[2]}))',
      _ => '(${d[0]} $op ${d[1]})',
    };
  }

  static String _n(double v) {
    if (v == double.infinity) return 'double.infinity';
    if (v == double.negativeInfinity) return 'double.negativeInfinity';
    final r = (v * 10000).roundToDouble() / 10000;
    return r == r.roundToDouble() ? r.toInt().toString() : r.toString();
  }
}

/// Reads a [_M] from the start of a string.
class _MathParser {
  _MathParser(this.s, {this.percentages = false});
  final String s;
  final bool percentages;
  var i = 0;

  bool get done {
    _ws();
    return i == s.length;
  }

  void _ws() {
    while (i < s.length && s[i] == ' ') {
      i++;
    }
  }

  bool _at(String c) {
    _ws();
    if (i < s.length && s[i] == c) {
      i++;
      return true;
    }
    return false;
  }

  _M? expr() {
    var a = term();
    while (a != null) {
      _ws();
      if (i >= s.length || (s[i] != '+' && s[i] != '-')) return a;
      final op = s[i++];
      final b = term();
      if (b == null || a.number != b.number) return null;
      a = _M.op(op, [a, b]);
    }
    return null;
  }

  _M? term() {
    var a = factor();
    while (a != null) {
      _ws();
      if (i >= s.length || (s[i] != '*' && s[i] != '/')) return a;
      final op = s[i++];
      final b = factor();
      if (b == null || (op == '*' && !a.number && !b.number) || (op == '/' && !b.number)) return null;
      a = _M.op(op, [a, b]);
    }
    return null;
  }

  _M? factor() {
    _ws();
    final f = RegExp(r'(calc|min|max|clamp)\(').matchAsPrefix(s, i);
    if (f != null) {
      i = f.end;
      final args = <_M>[];
      do {
        final e = expr();
        if (e == null) return null;
        args.add(e);
      } while (_at(','));
      if (!_at(')')) return null;
      final name = f[1]!;
      if ((name == 'calc' || name == 'clamp') && args.length != (name == 'calc' ? 1 : 3)) return null;
      if (args.any((a) => a.number != args.first.number)) return null;
      return args.length == 1 ? args.single : _M.op(name, args);
    }
    if (_at('(')) {
      final e = expr();
      return e != null && _at(')') ? e : null;
    }
    final c = RegExp(r'([+-]?)(infinity|pi|e)(?![a-z0-9_%\-])').matchAsPrefix(s, i);
    if (c != null) {
      i = c.end;
      final sign = c[1] == '-' ? -1.0 : 1.0;
      final base = switch (c[2]) {
        'infinity' => double.infinity,
        'pi' => math.pi,
        _ => math.e,
      };
      return _M.num(sign * base, '');
    }
    final n = RegExp(
      r'([+-]?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?)(px|[sld]?vw|[sld]?vh|[sld]?vmin|[sld]?vmax|%)?',
    ).matchAsPrefix(s, i);
    if (n == null) return null;
    i = n.end;
    if (i < s.length && RegExp(r'[a-z%]').hasMatch(s[i])) return null;
    final u = n[2] ?? '';
    if (u == '%' && !percentages) return null;
    final norm = u.endsWith('vmin')
        ? 'vmin'
        : u.endsWith('vmax')
            ? 'vmax'
            : u.endsWith('vw')
                ? 'vw'
                : (u.endsWith('vh') ? 'vh' : u);
    return _M.num(double.parse(n[1]!), norm);
  }
}

/// A shape coordinate whose percentages must be resolved against the
/// painted box before comparing lengths in min(), max() or clamp().
String? shapeLengthExpression(String source) {
  final expanded = _expandEnv(source.trim().toLowerCase());
  if (!expanded.contains('%')) return null;
  final parser = _MathParser(expanded, percentages: true);
  final value = parser.factor();
  if (value == null || !parser.done || value.number || value.viewport) return null;
  return value.dart('extent');
}

/// A CSS Values 4 math expression mixing `%` with `px`/`vw`/`vh` inside
/// `min()`, `max()`, `clamp()`, or `calc()` (e.g. `max(100%, 320px)`),
/// emitted as Dart against [basis] (such as `box.maxWidth`).
String? percentLengthExpression(String? source, {required String basis}) {
  if (source == null) return null;
  final expanded = _expandEnv(source.trim().toLowerCase());
  if (!expanded.contains('%') || !RegExp(r'^(calc|min|max|clamp)\(').hasMatch(expanded)) return null;
  final parser = _MathParser(expanded, percentages: true);
  final value = parser.factor();
  if (value == null || !parser.done || value.number) return null;
  return value.dart(basis);
}

/// Decompose a bounded percentage math function (`clamp(lo, pct, hi)`,
/// `min(pct, hi)`, `max(pct, lo)`) into an equivalent linear percentage length
/// plus fixed `min` / `max` bounds (CSS Values 4 §10.2).
({Len preferred, Len? min, Len? max})? parseBoundedPercentLen(String? source) {
  if (source == null) return null;
  final s = _expandEnv(source.trim().toLowerCase());
  if (!s.contains('%')) return null;
  Len? parseArg(String arg) => parseLen(arg) ?? parseLen('calc($arg)');
  if (s.startsWith('clamp(') && s.endsWith(')')) {
    final args = splitCommas(s.substring(6, s.length - 1));
    if (args.length != 3) return null;
    final lo = parseArg(args[0]);
    final mid = parseArg(args[1]);
    final hi = parseArg(args[2]);
    if (lo != null && lo.isFixed && hi != null && hi.isFixed && mid != null && mid.keyword == null && mid.share != null) {
      return (preferred: mid, min: lo, max: hi);
    }
    return null;
  }
  if (s.startsWith('min(') && s.endsWith(')')) {
    final args = splitCommas(s.substring(4, s.length - 1));
    if (args.length != 2) return null;
    final a = parseArg(args[0]);
    final b = parseArg(args[1]);
    if (a == null || b == null || a.keyword != null || b.keyword != null) return null;
    if (a.share != null && b.isFixed) return (preferred: a, min: null, max: b);
    if (b.share != null && a.isFixed) return (preferred: b, min: null, max: a);
    return null;
  }
  if (s.startsWith('max(') && s.endsWith(')')) {
    final args = splitCommas(s.substring(4, s.length - 1));
    if (args.length != 2) return null;
    final a = parseArg(args[0]);
    final b = parseArg(args[1]);
    if (a == null || b == null || a.keyword != null || b.keyword != null) return null;
    if (a.share != null && b.isFixed) return (preferred: a, min: b, max: null);
    if (b.share != null && a.isFixed) return (preferred: b, min: a, max: null);
    return null;
  }
  return null;
}

/// `round([strategy,] A, B)` (css-values-4 10.3): A to the nearest
/// multiple of B. A px A rounds here; a share of A rounds only once the
/// block it is of is known, and is kept as the share, at most half a step
/// off.
Len? _round(String body) {
  final args = splitCommas(body).map((a) => a.trim()).toList();
  if (args.isNotEmpty && const {'nearest', 'up', 'down', 'to-zero'}.contains(args.first)) args.removeAt(0);
  if (args.isEmpty || args.length > 2) return null;
  final a = parseLen(args[0]);
  if (a == null || a.keyword != null) return null;
  final step = args.length == 2 ? px(args[1]) : 1.0;
  if (!a.isPx || step == null || step == 0) return a;
  return Len((a.px / step).roundToDouble() * step);
}

/// A sum of px and % terms: `50% - 20px`, `100% + 2px - 4px`.
Len? _calc(String body) {
  var px = 0.0, share = 0.0, vw = 0.0, vh = 0.0;
  var sawShare = false;
  final b = body.replaceAll('(', ' ').replaceAll(')', ' ');
  final term = RegExp(r'([+-]?)\s*(-?(?:\d+\.?\d*|\.\d+))(px|%|[sld]?vw|[sld]?vh)');
  final terms = term.allMatches(b).toList();
  if (terms.isEmpty) return null;
  // Every character outside the terms must be a sign or a space.
  final rest = b.replaceAll(term, '').trim();
  if (rest.isNotEmpty) return null;
  for (final t in terms) {
    final sign = t[1] == '-' ? -1.0 : 1.0;
    final n = double.parse(t[2]!) * sign;
    final unit = t[3]!;
    if (unit == '%') {
      share += n / 100;
      sawShare = true;
    } else if (unit.endsWith('vw')) {
      vw += n / 100;
    } else if (unit.endsWith('vh')) {
      vh += n / 100;
    } else {
      px += n;
    }
  }
  return Len(px, sawShare ? share : null, vw, vh);
}

/// [v] in px, or null.
double? px(String? v) {
  final l = parseLen(v);
  return l != null && (l.isPx || l.dart != null) ? l.px : null;
}

/// A border width keyword or length in px, snapped as a border width
/// (css-values-4 5.1.3): down to a whole device pixel, and a width under one
/// up to one. Chrome draws a 2.5px border 2px wide at 1x.
double borderWidth(String? v) => switch (v?.trim()) {
  null => 3,
  'thin' => 1,
  'medium' => 3,
  'thick' => 5,
  final s => snapBorder(px(s) ?? 0),
};

/// [w] snapped as a border width at 1x.
double snapBorder(double w) => w <= 0 ? 0 : (w < 1 ? 1 : w.floorToDouble());

/// Top-level split on whitespace, keeping brackets together.
List<String> splitSpaces(String v) {
  final out = <String>[];
  var depth = 0;
  final cur = StringBuffer();
  for (final ch in v.split('')) {
    if (ch == '(') depth++;
    if (ch == ')') depth--;
    if (depth == 0 && (ch == ' ' || ch == '\t' || ch == '\n')) {
      if (cur.isNotEmpty) out.add(cur.toString());
      cur.clear();
    } else {
      cur.write(ch);
    }
  }
  if (cur.isNotEmpty) out.add(cur.toString());
  return out;
}

/// Top-level split on commas.
List<String> splitCommas(String v) {
  final out = <String>[];
  var depth = 0, start = 0;
  for (var i = 0; i < v.length; i++) {
    final ch = v[i];
    if (ch == '(') depth++;
    if (ch == ')') depth--;
    if (ch == ',' && depth == 0) {
      out.add(v.substring(start, i).trim());
      start = i + 1;
    }
  }
  out.add(v.substring(start).trim());
  return out.where((s) => s.isNotEmpty).toList();
}
