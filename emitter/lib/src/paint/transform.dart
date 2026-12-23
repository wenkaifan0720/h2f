part of '../emitter.dart';

/// CSS transform and transform-origin lowering and expression evaluation.
extension _Transforms on Emitter {
  /// The transform the individual transform properties and `transform` make
  /// together, in the order CSS applies them: `translate`, `rotate`,
  /// `scale`, then `transform` (css-transforms-2 6). Null where none is
  /// set. A print sheet's focus rings are `translate: calc(-3px) calc(-3px)`
  /// boxes, and stood 3px off with only `transform` read.
  String? _transformValue(String? Function(String) get) {
    final parts = <String>[];
    final t = get('translate');
    if (t != null && t != 'none') {
      final a = splitSpaces(t);
      if (a.length > 2 && parseLen(a[2])?.px != 0) stats.gap('translate in z');
      parts.add('translate(${a[0]}, ${a.length > 1 ? a[1] : '0px'})');
    }
    final r = get('rotate');
    if (r != null && r != 'none') {
      final a = splitSpaces(r);
      if (a.length == 1) {
        parts.add('rotate(${a[0]})');
      } else if (a.length == 2 && a[0] == 'z') {
        parts.add('rotate(${a[1]})');
      } else {
        stats.gap('rotate about an axis');
      }
    }
    final s = get('scale');
    if (s != null && s != 'none') {
      final a = splitSpaces(s);
      if (a.length > 2 && a[2] != '1') stats.gap('scale in z');
      parts.add('scale(${a[0]}, ${a.length > 1 ? a[1] : a[0]})');
    }
    final tr = get('transform');
    if (tr != null && tr != 'none') parts.add(tr);
    return parts.isEmpty ? null : parts.join(' ');
  }

  /// `transform` round the box, about its centre (css-transforms-1 6, the
  /// initial `transform-origin`). The first function written is the
  /// outermost, as CSS multiplies them left to right.
  X _transform(Node n, X box) {
    final moving = _transformKeys.any((p) => _changes(n, p));
    var v = _transformValue((p) => n[p]);
    // A transform a state or an animation brings is there, as its identity,
    // where it is not: the two are one widget whose values run between them.
    if ((v == null || v == 'none') && moving) v = _neutral(n);
    if (v == null || v == 'none') return box;
    final (alignment, origin) = _transformOrigin(n['transform-origin']);
    // The functions at the top level, each with its arguments, a calc()
    // among them kept whole (splitting only at top-level balanced parens).
    final fns = _splitTransformFns(v);
    _dropIdentity(n, fns);
    var out = box;
    for (final (name, args) in fns.reversed) {
      double angle(String a) => _evalCssAngle(a);
      double scale(String a) => _evalCssScale(a);
      String arg(int i, String fallback) => args.length > i ? args[i] : fallback;

      switch (name) {
        case 'translate' || 'translateX' || 'translateY':
          final x = name == 'translateY' ? null : parseLen(arg(0, '0'));
          final y = name == 'translateX' ? null : parseLen(name == 'translateY' ? arg(0, '0') : arg(1, '0'));
          final fx = x?.share ?? 0, fy = y?.share ?? 0;
          final hasX = x != null && x.keyword == null && (x.px != 0 || x.viewport);
          final hasY = y != null && y.keyword == null && (y.px != 0 || y.viewport);
          if (fx != 0 || fy != 0 || (moving && (x?.share != null || y?.share != null))) {
            out = Call(
              'FractionalTranslation',
              named: {
                'translation': Call('Offset', pos: [nx(fx), nx(fy)]),
                'child': out,
              },
            );
          }
          if (hasX || hasY || moving) {
            out = Call(
              'Transform.translate',
              named: {
                'offset': Call('Offset', pos: [hasX ? _lenX(x) : nx(0), hasY ? _lenX(y) : nx(0)]),
                'child': out,
              },
              ctorConst: false,
            );
          }
        case 'rotate' || 'rotateZ':
          out = Call(
            'Transform.rotate',
            named: {'angle': nx(angle(arg(0, '0'))), 'alignment': alignment, 'origin': origin, 'child': out},
            ctorConst: false,
          );
        case 'scale' || 'scaleX' || 'scaleY':
          final sx = name == 'scaleY' ? 1.0 : scale(arg(0, '1'));
          final sy = name == 'scaleX' ? 1.0 : (name == 'scaleY' ? scale(arg(0, '1')) : scale(arg(1, arg(0, '1'))));
          out = Call(
            'Transform.scale',
            named: {'scaleX': nx(sx), 'scaleY': nx(sy), 'alignment': alignment, 'origin': origin, 'child': out},
            ctorConst: false,
          );
        case 'skew' || 'skewX' || 'skewY':
          final ax = name == 'skewY' ? 0.0 : angle(arg(0, '0'));
          final ay = name == 'skewX' ? 0.0 : (name == 'skewY' ? angle(arg(0, '0')) : angle(arg(1, '0')));
          final mat = name == 'skewX'
              ? Call('Matrix4.skewX', pos: [nx(ax)], ctorConst: false)
              : name == 'skewY'
              ? Call('Matrix4.skewY', pos: [nx(ay)], ctorConst: false)
              : Call('Matrix4.skew', pos: [nx(ax), nx(ay)], ctorConst: false);
          out = Call(
            'Transform',
            named: {'transform': mat, 'alignment': alignment, 'origin': origin, 'child': out},
            ctorConst: false,
          );
        case 'matrix':
          final vals = args.length == 6 ? [for (final s in args) double.tryParse(s.trim())] : null;
          if (vals != null && vals.every((v) => v != null)) {
            final [m0, m1, m2, m3, m4, m5] = [for (final v in vals) v!];
            final pureRot =
                (m0 - m3).abs() < 1e-4 &&
                (m1 + m2).abs() < 1e-4 &&
                (m0 * m0 + m1 * m1 - 1.0).abs() < 1e-3 &&
                m4.abs() < 1e-4 &&
                m5.abs() < 1e-4;
            if (pureRot) {
              final rad = math.atan2(m1, m0);
              if (rad.abs() >= 1e-5 || moving) {
                out = Call(
                  'Transform.rotate',
                  named: {
                    'angle': nx(double.parse(rad.toStringAsFixed(5))),
                    'alignment': alignment,
                    'origin': origin,
                    'child': out,
                  },
                  ctorConst: false,
                );
              }
            } else {
              out = Call(
                'Transform',
                named: {
                  'transform': Call(
                    'Matrix4',
                    pos: [
                      nx(m0),
                      nx(m1),
                      nx(0),
                      nx(0),
                      nx(m2),
                      nx(m3),
                      nx(0),
                      nx(0),
                      nx(0),
                      nx(0),
                      nx(1),
                      nx(0),
                      nx(m4),
                      nx(m5),
                      nx(0),
                      nx(1),
                    ],
                    ctorConst: false,
                  ),
                  'alignment': alignment,
                  'origin': origin,
                  'child': out,
                },
                ctorConst: false,
              );
            }
          } else {
            stats.gap('transform: $name');
          }
        default:
          stats.gap('transform: $name');
      }
    }
    return out;
  }

  /// Takes out of [fns] each function that is the identity in every style
  /// the element takes (bands, states, keyframes), where they all write the
  /// same functions; joins `scaleX(a) scaleY(b)` into `scale(a, b)`.
  /// Tailwind writes all six of its functions on every transformed element.
  void _dropIdentity(Node n, List<(String, List<String>)> fns) {
    List<String> names(String? v) => v == null ? const [] : [for (final f in _splitTransformFns(v)) f.$1];
    final mine = [for (final f in fns) f.$1];
    final o = (n.id == null ? null : _origin[n.id]) ?? n;
    final cache = _transformsOf[o] ??= {};
    final all = cache[mine.join(' ')] ??= () {
      final all = <List<(String, List<String>)>>[];
      for (final s in _everyStyle(n)) {
        final v = _transformValue((p) => s[p]);
        if (v == null || v.trim() == 'none') continue;
        if (names(v).join(' ') != mine.join(' ')) return null;
        all.add(_splitTransformFns(v));
      }
      return all;
    }();
    if (all == null) return;
    final kept = [
      for (final f in all) [...f],
    ];
    bool identity(String name, List<String> args) {
      double num(String a) => double.tryParse(a.replaceAll(RegExp(r'[a-z%]+$'), '')) ?? double.nan;
      return switch (name) {
        'scale' || 'scaleX' || 'scaleY' => args.every((a) => _evalCssScale(a) == 1),
        'rotate' || 'rotateZ' => args.every((a) => _evalCssAngle(a) == 0),
        'translate' || 'translateX' || 'translateY' || 'skew' || 'skewX' || 'skewY' => args.every((a) => num(a) == 0),
        'matrix' => args.map(num).join(',') == '1.0,0.0,0.0,1.0,0.0,0.0',
        _ => false,
      };
    }

    for (var i = fns.length - 1; i >= 0; i--) {
      if (kept.every((f) => identity(f[i].$1, f[i].$2)) && identity(fns[i].$1, fns[i].$2)) {
        fns.removeAt(i);
        for (final f in kept) {
          f.removeAt(i);
        }
      }
    }
    for (var i = 0; i + 1 < fns.length; i++) {
      if (fns[i].$1 == 'scaleX' && fns[i + 1].$1 == 'scaleY') {
        fns[i] = ('scale', [fns[i].$2.first, fns[i + 1].$2.first]);
        fns.removeAt(i + 1);
      }
    }
  }

  /// Every style [n] takes: its own, over each range, under each state key
  /// and at each keyframe. What one of them needs drawn, the others draw as
  /// its identity, so the bands and states change values in place.
  List<Map<String, String>> _everyStyle(Node n) {
    final o = (n.id == null ? null : _origin[n.id]) ?? n;
    return [n.style, ...(_everyOf[o] ??= _stylesOf(o))];
  }

  List<Map<String, String>> _stylesOf(Node o) {
    Map<String, String> over(Map<String, String> a, Map<String, String>? b) =>
        b == null ? a : ({...a, ...b}..removeWhere((_, v) => v == 'unset'));
    return [
      o.style,
      for (final r in o.ranges) over(o.style, r.style),
      if (options.states) ...[
        for (final d in o.states.values) over(o.style, d.style),
        for (final r in o.ranges)
          for (final MapEntry(:key, :value) in r.states.entries)
            over(over(over(o.style, r.style), o.states[key]?.style), value.style),
        for (final f in _keyframesOf(o)) over(o.style, f.style),
      ],
    ];
  }

  /// The point `transform-origin` turns and scales about (css-transforms-1
  /// 7): the share of the box it names as the transform's alignment, a
  /// length as an origin from there. Nulls for the centre, the initial
  /// value (CSS Transforms 1 §8: transform-origin defaults to `50% 50%`).
  (X?, X?) _transformOrigin(String? value) {
    if (value == null) return (null, null);
    final words = splitSpaces(value.trim());
    if (words.isEmpty) return (null, null);
    String share(String w) => switch (w) {
      'left' || 'top' => '0%',
      'center' => '50%',
      'right' || 'bottom' => '100%',
      _ => w,
    };
    var x = words[0], y = words.length > 1 ? words[1] : 'center';
    if (words.length == 1 && (x == 'top' || x == 'bottom')) (x, y) = ('center', x);
    if (x == 'top' || x == 'bottom' || y == 'left' || y == 'right') (x, y) = (y, x);
    if (words.length > 2 && (parseLen(words[2])?.px ?? 0) != 0) stats.gap('transform-origin in z');
    final lx = parseLen(share(x)), ly = parseLen(share(y));
    if (lx == null || ly == null) {
      stats.gap('transform-origin: $value');
      return (null, null);
    }
    final fx = lx.share ?? 0, fy = ly.share ?? 0;
    final alignment = fx == 0.5 && fy == 0.5 ? null : _alignment(2 * fx - 1, 2 * fy - 1);
    final origin = lx.px == 0 && ly.px == 0 ? null : Call('Offset', pos: [nx(lx.px), nx(ly.px)]);
    // A length alone is from the box's top left corner.
    if (origin != null && alignment == null && lx.share == null && ly.share == null) {
      return (const Lit('Alignment.topLeft'), origin);
    }
    if (origin != null && (lx.share == null || ly.share == null)) {
      return (_alignment(lx.share == null ? -1 : 2 * fx - 1, ly.share == null ? -1 : 2 * fy - 1), origin);
    }
    return (alignment, origin);
  }
}

const _transformKeys = ['translate', 'rotate', 'scale', 'transform'];

final _transformsOf = Expando<Map<String, List<List<(String, List<String>)>>?>>();

/// The top-level functions of a CSS transform list, preserving nested
/// parentheses such as `rotate(calc(0deg + 90deg))`.
List<(String, List<String>)> _splitTransformFns(String v) {
  final fns = <(String, List<String>)>[];
  var i = 0;
  while (i < v.length) {
    while (i < v.length && v.codeUnitAt(i) <= 32) {
      i++;
    }
    final nameStart = i;
    while (i < v.length && v[i] != '(' && v.codeUnitAt(i) > 32) {
      i++;
    }
    if (i >= v.length || v[i] != '(') {
      while (i < v.length && v.codeUnitAt(i) > 32) {
        i++;
      }
      continue;
    }
    final name = v.substring(nameStart, i);
    final bodyStart = ++i;
    var depth = 1;
    while (i < v.length && depth > 0) {
      if (v[i] == '(') depth++;
      if (v[i] == ')') depth--;
      i++;
    }
    if (depth != 0) break;
    final body = v.substring(bodyStart, i - 1);
    fns.add((
      name,
      [
        for (final a in splitCommas(body).expand(splitSpaces))
          if (a.trim().isNotEmpty) a.trim(),
      ],
    ));
  }
  return fns;
}

/// Evaluates a CSS `<angle>` or `calc(...)` angle expression to radians
/// (CSS Values 4 §7.1, §10.1).
double _evalCssAngle(String raw) => _evalCssExpr(raw.trim(), angle: true) ?? 0;

/// Evaluates a CSS scale factor (`<number>`, `<percentage>`, or `calc(...)`).
double _evalCssScale(String raw) => _evalCssExpr(raw.trim(), angle: false) ?? 1;

bool _isWrappedCssCall(String expr, int openParenIndex) {
  if (!expr.endsWith(')')) return false;
  var depth = 0;
  for (var i = openParenIndex; i < expr.length - 1; i++) {
    if (expr[i] == '(') depth++;
    if (expr[i] == ')') depth--;
    if (depth == 0) return false;
  }
  return depth == 1;
}

List<String> _splitTopLevelComma(String s) {
  final out = <String>[];
  var depth = 0, start = 0;
  for (var i = 0; i < s.length; i++) {
    final ch = s[i];
    if (ch == '(') {
      depth++;
    } else if (ch == ')') {
      depth--;
    } else if (ch == ',' && depth == 0) {
      out.add(s.substring(start, i));
      start = i + 1;
    }
  }
  out.add(s.substring(start));
  return out;
}

double? _evalCssExpr(String s, {required bool angle}) {
  final expr = s.trim();
  if (expr.isEmpty) return null;
  if (expr.startsWith('calc(') && _isWrappedCssCall(expr, 4)) {
    return _evalCssExpr(expr.substring(5, expr.length - 1), angle: angle);
  }
  if (expr.startsWith('min(') && _isWrappedCssCall(expr, 3)) {
    final vals = [
      for (final a in _splitTopLevelComma(expr.substring(4, expr.length - 1))) _evalCssExpr(a, angle: angle),
    ];
    if (vals.isEmpty || vals.any((v) => v == null)) return null;
    return vals.cast<double>().reduce(math.min);
  }
  if (expr.startsWith('max(') && _isWrappedCssCall(expr, 3)) {
    final vals = [
      for (final a in _splitTopLevelComma(expr.substring(4, expr.length - 1))) _evalCssExpr(a, angle: angle),
    ];
    if (vals.isEmpty || vals.any((v) => v == null)) return null;
    return vals.cast<double>().reduce(math.max);
  }
  if (expr.startsWith('clamp(') && _isWrappedCssCall(expr, 5)) {
    final args = _splitTopLevelComma(expr.substring(6, expr.length - 1));
    if (args.length != 3) return null;
    final lo = _evalCssExpr(args[0], angle: angle);
    final mid = _evalCssExpr(args[1], angle: angle);
    final hi = _evalCssExpr(args[2], angle: angle);
    if (lo == null || mid == null || hi == null) return null;
    return math.max(lo, math.min(mid, hi));
  }
  if (expr.startsWith('(') && _isWrappedCssCall(expr, 0)) {
    return _evalCssExpr(expr.substring(1, expr.length - 1), angle: angle);
  }
  if (expr.startsWith('-') && expr.length > 1 && expr[1] == '(' && _isWrappedCssCall(expr, 1)) {
    final inner = _evalCssExpr(expr.substring(2, expr.length - 1), angle: angle);
    return inner == null ? null : -inner;
  }
  // Split on top-level ` + ` or ` - ` (right-to-left for left-associativity).
  var depth = 0;
  for (var i = expr.length - 1; i >= 1; i--) {
    final ch = expr[i];
    if (ch == ')') depth++;
    if (ch == '(') depth--;
    if (depth == 0 &&
        (ch == '+' || ch == '-') &&
        i > 0 &&
        expr[i - 1] == ' ' &&
        i + 1 < expr.length &&
        expr[i + 1] == ' ') {
      final l = _evalCssExpr(expr.substring(0, i), angle: angle);
      final r = _evalCssExpr(expr.substring(i + 1), angle: angle);
      if (l == null || r == null) return null;
      return ch == '+' ? l + r : l - r;
    }
  }
  // Split on top-level `*` or `/`.
  depth = 0;
  for (var i = expr.length - 1; i >= 1; i--) {
    final ch = expr[i];
    if (ch == ')') depth++;
    if (ch == '(') depth--;
    if (depth == 0 && (ch == '*' || ch == '/')) {
      final l = _evalCssExpr(expr.substring(0, i), angle: angle);
      final r = _evalCssExpr(expr.substring(i + 1), angle: false);
      if (l != null && r != null) return ch == '*' ? l * r : (r == 0 ? 0 : l / r);
      final ln = _evalCssExpr(expr.substring(0, i), angle: false);
      final ra = _evalCssExpr(expr.substring(i + 1), angle: angle);
      if (ln != null && ra != null && ch == '*') return ln * ra;
      return null;
    }
  }
  if (angle) {
    if (expr.endsWith('grad')) {
      final d = double.tryParse(expr.substring(0, expr.length - 4));
      return d == null ? null : d * math.pi / 200;
    }
    if (expr.endsWith('rad')) {
      return double.tryParse(expr.substring(0, expr.length - 3));
    }
    if (expr.endsWith('turn')) {
      final d = double.tryParse(expr.substring(0, expr.length - 4));
      return d == null ? null : d * 2 * math.pi;
    }
    if (expr.endsWith('deg')) {
      final d = double.tryParse(expr.substring(0, expr.length - 3));
      return d == null ? null : d * math.pi / 180;
    }
    final d = double.tryParse(expr);
    return d == null ? null : (d == 0 ? 0.0 : d * math.pi / 180);
  }
  if (expr.endsWith('%')) {
    final d = double.tryParse(expr.substring(0, expr.length - 1));
    return d == null ? null : d / 100;
  }
  return double.tryParse(expr);
}

/// [_everyStyle]'s styles of an element as the page.json has it, worked
/// out once for all the bands and variants.
final _everyOf = Expando<List<Map<String, String>>>();
