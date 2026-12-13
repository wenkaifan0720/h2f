/// A CSS colour to `0xAARRGGBB`.
///
/// Copied from the v5 engine (`w2f_engine/lib/src/style/color.dart`), not
/// imported; [cssColor] in `named.dart` adds the declared forms it does not
/// read (named colours, `hsl()`).
///
/// A computed colour is one of a few shapes: Chrome writes `rgb()` or
/// `rgba()` for anything in sRGB, `color(srgb r g b)` for a colour that
/// came from a wide-gamut function (which is what `color-mix()` and
/// `oklch()` serialise to), and leaves `currentcolor` alone in the few
/// properties that keep it.
library;

import 'dart:math' as math;

import 'length.dart' show parseLen, splitSpaces;

final _fromRx = RegExp(r'^\s*from\s+');
final _colorSepRx = RegExp(r'[,\s]+');
final _colorCache = <String, int?>{};
const _colorCacheMax = 8000;

/// The colour, or null where the value is not one this knows -- which is a
/// refusal, not a black box: the caller says so.
int? parseCssColor(String? v, {int currentColor = 0xFF000000}) {
  if (v == null || v.isEmpty) return null;
  final mayUseCurrent = v.contains('current') || v.contains('CURRENT') || v.contains('Current');
  if (!mayUseCurrent && _colorCache.containsKey(v)) return _colorCache[v];
  final res = _parseCssColorUncached(v, currentColor: currentColor);
  if (!mayUseCurrent) {
    if (_colorCache.length >= _colorCacheMax) _colorCache.clear();
    _colorCache[v] = res;
  }
  return res;
}

int? _parseCssColorUncached(String v, {int currentColor = 0xFF000000}) {
  final s = v.trim().toLowerCase();
  if (s.isEmpty || s == 'none') return null;
  if (s == 'transparent') return 0x00000000;
  if (s == 'currentcolor') return currentColor;
  if (s.startsWith('#')) {
    final h = s.substring(1);
    int c(int i, int n) => int.parse(h.substring(i, i + n), radix: 16) * (n == 1 ? 17 : 1);
    switch (h.length) {
      case 3:
        return 0xFF000000 | (c(0, 1) << 16) | (c(1, 1) << 8) | c(2, 1);
      case 4:
        return (c(3, 1) << 24) | (c(0, 1) << 16) | (c(1, 1) << 8) | c(2, 1);
      case 6:
        return 0xFF000000 | int.parse(h, radix: 16);
      case 8:
        final n = int.parse(h, radix: 16);
        return ((n & 0xFF) << 24) | (n >> 8);
    }
    return null;
  }
  final open = s.indexOf('(');
  if (open < 0 || !s.endsWith(')')) return null;
  final fn = s.substring(0, open);
  if (fn == 'color-mix') return colorMix(s.substring(open + 1, s.length - 1), currentColor: currentColor);
  // `rgb(1, 2, 3)`, `rgb(1 2 3 / 0.5)`, `color(srgb 0.1 0.2 0.3 / 0.5)`,
  // or CSS Color 5 relative color syntax `rgb(from <origin> r g b / 0.5)`.
  var body = s.substring(open + 1, s.length - 1);
  if (_fromRx.hasMatch(body)) {
    return relativeColor(fn, body, currentColor: currentColor);
  }
  double? alpha;
  final slash = body.indexOf('/');
  if (slash >= 0) {
    // A missing alpha, `none`, is zero where the colour is drawn
    // (css-color-4 4.4), as a missing channel is ([_axis], [_angle],
    // [_channel]).
    final a = body.substring(slash + 1).trim();
    alpha = a == 'none' ? 0 : _number(a);
    body = body.substring(0, slash);
  }
  final parts = body.split(_colorSepRx).where((p) => p.isNotEmpty).toList();
  switch (fn) {
    case 'rgb':
    case 'rgba':
      if (parts.length < 3) return null;
      final r = _channel(parts[0], 255), g = _channel(parts[1], 255), b = _channel(parts[2], 255);
      if (r == null || g == null || b == null) return null;
      final a = alpha ?? (parts.length > 3 ? _number(parts[3]) : null) ?? 1.0;
      return _argb(a, r, g, b);
    case 'color':
      if (parts.length < 4) return null;
      final a = alpha ?? (parts.length > 4 ? _number(parts[4]) : null) ?? 1.0;
      if (parts[0] == 'srgb') {
        final r = _channel(parts[1], 1), g = _channel(parts[2], 1), b = _channel(parts[3], 1);
        if (r == null || g == null || b == null) return null;
        return _argb(a, r, g, b);
      }
      return _predefined(a, parts[0], parts.sublist(1, 4));
    case 'oklab':
    case 'oklch':
      if (parts.length < 3) return null;
      // L is 0..1 (a percentage of 1); the axes and the chroma are a
      // percentage of 0.4 (css-color-4 9).
      final l = _axis(parts[0], 1);
      if (l == null) return null;
      double? x, y;
      if (fn == 'oklch') {
        // Polar: a chroma and a HUE, which is an angle and not an axis.
        final c = _axis(parts[1], 0.4), h = _angle(parts[2]);
        if (c == null || h == null) return null;
        x = c * math.cos(h);
        y = c * math.sin(h);
      } else {
        x = _axis(parts[1], 0.4);
        y = _axis(parts[2], 0.4);
      }
      if (x == null || y == null) return null;
      final a = alpha ?? (parts.length > 3 ? _number(parts[3]) : null) ?? 1.0;
      return _oklab(a, l, x, y);
    case 'lab':
    case 'lch':
      if (parts.length < 3) return null;
      // CIE Lab: L is 0..100 (a percentage of 100), the axes a percentage
      // of 125, lch's chroma one of 150 (css-color-4 9).
      final l = _axis(parts[0], 100);
      if (l == null) return null;
      double? x, y;
      if (fn == 'lch') {
        final c = _axis(parts[1], 150), h = _angle(parts[2]);
        if (c == null || h == null) return null;
        x = c * math.cos(h);
        y = c * math.sin(h);
      } else {
        x = _axis(parts[1], 125);
        y = _axis(parts[2], 125);
      }
      if (x == null || y == null) return null;
      final a = alpha ?? (parts.length > 3 ? _number(parts[3]) : null) ?? 1.0;
      return _lab(a, l, x, y);
  }
  return null;
}

/// CIE Lab (D50) to sRGB (css-color-4 10.1, 10.2 and its sample code):
/// to XYZ under D50, Bradford-adapted to D65, to linear sRGB, then gamma.
int _lab(double alpha, double lightness, double a, double b) {
  const k = 24389 / 27, e = 216 / 24389;
  final f1 = (lightness + 16) / 116, f0 = a / 500 + f1, f2 = f1 - b / 200;
  final x = (f0 * f0 * f0 > e ? f0 * f0 * f0 : (116 * f0 - 16) / k) * 0.3457 / 0.3585;
  final y = lightness > k * e ? f1 * f1 * f1 : lightness / k;
  final z = (f2 * f2 * f2 > e ? f2 * f2 * f2 : (116 * f2 - 16) / k) * (1 - 0.3457 - 0.3585) / 0.3585;
  final x65 = 0.955473421488075 * x - 0.02309845494876471 * y + 0.06325924320057072 * z;
  final y65 = -0.0283697093338637 * x + 1.0099953980813041 * y + 0.021041441191917323 * z;
  final z65 = 0.012314014864481998 * x - 0.020507649298898964 * y + 1.330365926242124 * z;
  return _argb(
    alpha,
    _gamma(3.2409699419045226 * x65 - 1.537383177570094 * y65 - 0.4986107602930034 * z65),
    _gamma(-0.9692436362808796 * x65 + 1.8759675015077202 * y65 + 0.04155505740717559 * z65),
    _gamma(0.05563007969699366 * x65 - 0.20397695888897652 * y65 + 1.0569715142428786 * z65),
  );
}

/// `color(<space> r g b)` in another predefined space (css-color-4 10.3-
/// 10.8): each coordinate a number out of 1 or a percentage, decoded to the
/// space's linear RGB ([_wide]), or XYZ, to linear sRGB and gamma-encoded,
/// clipped to sRGB. `color(display-p3 0 1 0)` was read as nothing, and its
/// box drew no background (WPT css-color display-p3-*, a98rgb-*,
/// prophoto-rgb-*, rec2020-*, xyz-*).
int? _predefined(double alpha, String space, List<String> coords) {
  double? unit(String t) {
    if (t == 'none') return 0;
    final pc = t.endsWith('%');
    final n = _number(pc ? t.substring(0, t.length - 1) : t);
    return n == null ? null : (pc ? n / 100 : n);
  }

  final c = [for (final t in coords) unit(t)];
  if (c.any((v) => v == null)) return null;
  final (x, y, z) = (c[0]!, c[1]!, c[2]!);
  const xyz65ToSrgb = [
    3.2409699419045226, -1.537383177570094, -0.4986107602930034, //
    -0.9692436362808796, 1.8759675015077202, 0.04155505740717559,
    0.05563007969699366, -0.20397695888897652, 1.0569715142428786,
  ];
  const d50ToD65 = [
    0.955473421488075, -0.02309845494876471, 0.06325924320057072, //
    -0.0283697093338637, 1.0099953980813041, 0.021041441191917323,
    0.012314014864481998, -0.020507649298898964, 1.330365926242124,
  ];
  final List<double> lin;
  if (_wide[space] case final w?) {
    lin = _times(w.from, w.decode(x), w.decode(y), w.decode(z));
  } else if (space == 'srgb-linear') {
    lin = [x, y, z];
  } else if (space == 'display-p3-linear') {
    lin = _times(_wide['display-p3']!.from, x, y, z);
  } else if (space == 'xyz' || space == 'xyz-d65') {
    lin = _times(xyz65ToSrgb, x, y, z);
  } else if (space == 'xyz-d50') {
    final d65 = _times(d50ToD65, x, y, z);
    lin = _times(xyz65ToSrgb, d65[0], d65[1], d65[2]);
  } else {
    return null;
  }
  return _argb(alpha, _gamma(lin[0]), _gamma(lin[1]), _gamma(lin[2]));
}

/// A linear sRGB channel as a byte.
int _gamma(double v) => (_srgbEncode(v) * 255).round().clamp(0, 255);

/// The spaces a gradient's colours are blended in here (css-color-4
/// 12.1), as Blink hands them to Skia (`Gradient::ResolveSkInterpolation`):
/// a straight blend does not see a linear space's primaries, so `xyz`,
/// `xyz-d50` and `xyz-d65` are all sRGB-linear to it. A WIDE-GAMUT RGB
/// SPACE is blended in its own encoded coordinates ([_wide]) and brought
/// back to sRGB, clamped: Chrome's `in display-p3` red to blue is
/// rgb(129, 10, 145) halfway, not sRGB's rgb(128, 0, 128).
const blendSpaces = {
  'srgb', 'srgb-linear', 'xyz', 'xyz-d50', 'xyz-d65', 'lab', 'lch', 'oklab', 'oklch', 'hsl', 'hwb', //
  'display-p3', 'a98-rgb', 'rec2020', 'prophoto-rgb',
};

/// Linear sRGB to each wide-gamut space's linear RGB and back (css-color-4
/// 10.4-10.7: through XYZ D65, and for ProPhoto's D50 white through
/// Bradford), with the transfer function that encodes it.
final Map<
  String,
  ({List<double> to, List<double> from, double Function(double) encode, double Function(double) decode})
>
_wide = {
  'display-p3': (
    to: const [0.8224619687, 0.1775380313, 0, 0.0331941989, 0.9668058011, 0, 0.0170826307, 0.0723974407, 0.9105199286],
    from: const [
      1.2249401763,
      -0.2249401763,
      0,
      -0.0420569547,
      1.0420569547,
      0,
      -0.0196375546,
      -0.0786360456,
      1.0982736001,
    ],
    encode: _srgbEncode,
    decode: _linear,
  ),
  'a98-rgb': (
    to: const [0.7151256069, 0.2848743931, 0, 0, 1, 0, 0, 0.0411619485, 0.9588380515],
    from: const [1.3983557440, -0.3983557440, 0, 0, 1, 0, 0, -0.0429289893, 1.0429289893],
    encode: (v) => _signed(v, (x) => math.pow(x, 256 / 563).toDouble()),
    decode: (v) => _signed(v, (x) => math.pow(x, 563 / 256).toDouble()),
  ),
  'rec2020': (
    to: const [
      0.6274038959,
      0.3292830384,
      0.0433130657,
      0.0690972894,
      0.9195403951,
      0.0113623156,
      0.0163914389,
      0.0880133079,
      0.8955952532,
    ],
    from: const [
      1.6604910021,
      -0.5876411388,
      -0.0728498633,
      -0.1245504745,
      1.1328998971,
      -0.0083494226,
      -0.0181507634,
      -0.1005788980,
      1.1187296614,
    ],
    encode: (v) =>
        _signed(v, (x) => x < 0.018053968510807 ? 4.5 * x : 1.09929682680944 * math.pow(x, 0.45) - 0.09929682680944),
    decode: (v) => _signed(
      v,
      (x) => x < 4.5 * 0.018053968510807
          ? x / 4.5
          : math.pow((x + 0.09929682680944) / 1.09929682680944, 1 / 0.45).toDouble(),
    ),
  ),
  'prophoto-rgb': (
    to: const [
      0.5292769693,
      0.3301544387,
      0.1405685716,
      0.0983658835,
      0.8734707957,
      0.0281633798,
      0.0168753204,
      0.1176593675,
      0.8654652467,
    ],
    from: const [
      2.0343808678,
      -0.7276355740,
      -0.3067452295,
      -0.2288257695,
      1.2317424096,
      -0.0029167176,
      -0.0085587880,
      -0.1532666389,
      1.1618255117,
    ],
    encode: (v) => _signed(v, (x) => x < 1 / 512 ? 16 * x : math.pow(x, 1 / 1.8).toDouble()),
    decode: (v) => _signed(v, (x) => x < 16 / 512 ? x / 16 : math.pow(x, 1.8).toDouble()),
  ),
};

double _signed(double v, double Function(double) f) => v < 0 ? -f(-v) : f(v);

double _srgbEncode(double v) => v <= 0.0031308 ? 12.92 * v : 1.055 * math.pow(v, 1 / 2.4) - 0.055;

List<double> _times(List<double> m, double a, double b, double c) => [
  m[0] * a + m[1] * b + m[2] * c,
  m[3] * a + m[4] * b + m[5] * c,
  m[6] * a + m[7] * b + m[8] * c,
];

/// Whether [space] has a hue, which Skia holds FIRST (`SkGradientBaseShader`).
bool blendIsPolar(String space) => const {'lch', 'oklch', 'hsl', 'hwb'}.contains(space);

/// [c]'s three coordinates in [space] as Skia's gradient holds them -- a
/// polar space's hue first, in degrees -- whether that hue is POWERLESS
/// (a grey's: no saturation, or a chroma under Skia's own floor), and its
/// alpha.
({List<double> v, bool powerless, double alpha}) blendCoords(String space, int c) {
  final alpha = (c >>> 24) / 255;
  final r = (c >> 16 & 0xFF) / 255, g = (c >> 8 & 0xFF) / 255, b = (c & 0xFF) / 255;
  switch (space) {
    case 'srgb':
      return (v: [r, g, b], powerless: false, alpha: alpha);
    case 'hsl' || 'hwb':
      final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b));
      final light = (mn + mx) / 2, d = mx - mn;
      var hue = 0.0, sat = 0.0;
      if (d != 0) {
        sat = light == 0 || light == 1 ? 0 : (mx - light) / math.min(light, 1 - light);
        hue =
            60 *
            (mx == r
                ? (g - b) / d + (g < b ? 6 : 0)
                : mx == g
                ? (b - r) / d + 2
                : (r - g) / d + 4);
      }
      final v = space == 'hsl' ? [hue, sat * 100, light * 100] : [hue, mn * 100, (1 - mx) * 100];
      return (v: v, powerless: sat == 0, alpha: alpha);
  }
  final lr = _linear(r), lg = _linear(g), lb = _linear(b);
  if (_wide[space] case final w?) {
    return (v: [for (final x in _times(w.to, lr, lg, lb)) w.encode(x)], powerless: false, alpha: alpha);
  }
  switch (space) {
    case 'oklab' || 'oklch':
      final l = math.pow(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb, 1 / 3).toDouble();
      final m = math.pow(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb, 1 / 3).toDouble();
      final s = math.pow(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb, 1 / 3).toDouble();
      final L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
      final A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
      final B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
      return space == 'oklab' ? (v: [L, A, B], powerless: false, alpha: alpha) : _hcl(L, A, B, 1e-6, alpha);
    case 'lab' || 'lch':
      // TO XYZ D50 AS SKIA'S sRGB PROFILE HAS IT (skcms), then CIE Lab.
      double f(double t) => t > 216 / 24389 ? math.pow(t, 1 / 3).toDouble() : (24389 / 27 * t + 16) / 116;
      final x = (0.436065674 * lr + 0.385147095 * lg + 0.143066406 * lb) / (0.3457 / 0.3585);
      final y = 0.222488403 * lr + 0.716873169 * lg + 0.060607910 * lb;
      final z = (0.013916016 * lr + 0.097076416 * lg + 0.714096069 * lb) / ((1 - 0.3457 - 0.3585) / 0.3585);
      final L = 116 * f(y) - 16, A = 500 * (f(x) - f(y)), B = 200 * (f(y) - f(z));
      return space == 'lab' ? (v: [L, A, B], powerless: false, alpha: alpha) : _hcl(L, A, B, 1e-2, alpha);
  }
  return (v: [lr, lg, lb], powerless: false, alpha: alpha);
}

({List<double> v, bool powerless, double alpha}) _hcl(double l, double a, double b, double floor, double alpha) {
  final hue = math.atan2(b, a) * 180 / math.pi, chroma = math.sqrt(a * a + b * b);
  return (v: [hue >= 0 ? hue : hue + 360, chroma, l], powerless: chroma <= floor, alpha: alpha);
}

/// The colour at [v] in [space] ([blendCoords]), with [alpha], as
/// `0xAARRGGBB`: out of sRGB's gamut, each channel clamped.
int blendArgb(String space, double alpha, List<double> v) {
  int byte(double x) => (x * 255).round().clamp(0, 255);
  if (_wide[space] case final w?) {
    final rgb = _times(w.from, w.decode(v[0]), w.decode(v[1]), w.decode(v[2]));
    return _argb(alpha, _gamma(rgb[0]), _gamma(rgb[1]), _gamma(rgb[2]));
  }
  switch (space) {
    case 'srgb':
      return _argb(alpha, byte(v[0]), byte(v[1]), byte(v[2]));
    case 'hsl' || 'hwb':
      final h = v[0] % 360;
      double hsl(double s, double l, int n) {
        final k = (n + h / 30) % 12, a = s * math.min(l, 1 - l);
        return l - a * math.max(-1, math.min(math.min(k - 3, 9 - k), 1));
      }
      if (space == 'hsl') {
        final s = v[1] / 100, l = v[2] / 100;
        return _argb(alpha, byte(hsl(s, l, 0)), byte(hsl(s, l, 8)), byte(hsl(s, l, 4)));
      }
      final w = v[1] / 100, bk = v[2] / 100;
      if (w + bk >= 1) {
        final grey = byte(w / (w + bk));
        return _argb(alpha, grey, grey, grey);
      }
      double ch(int n) => hsl(1, 0.5, n) * (1 - w - bk) + w;
      return _argb(alpha, byte(ch(0)), byte(ch(8)), byte(ch(4)));
    case 'oklab':
      return _oklab(alpha, v[0], v[1], v[2]);
    case 'oklch':
      final h = v[0] * math.pi / 180;
      return _oklab(alpha, v[2], v[1] * math.cos(h), v[1] * math.sin(h));
    case 'lab' || 'lch':
      final polar = space == 'lch', h = v[0] * math.pi / 180;
      final L = polar ? v[2] : v[0], A = polar ? v[1] * math.cos(h) : v[1], B = polar ? v[1] * math.sin(h) : v[2];
      const k = 24389 / 27, e = 216 / 24389;
      final fy = (L + 16) / 116, fx = A / 500 + fy, fz = fy - B / 200;
      final x = (fx * fx * fx > e ? fx * fx * fx : (116 * fx - 16) / k) * 0.3457 / 0.3585;
      final y = L > k * e ? fy * fy * fy : L / k;
      final z = (fz * fz * fz > e ? fz * fz * fz : (116 * fz - 16) / k) * (1 - 0.3457 - 0.3585) / 0.3585;
      // The inverse of skcms's sRGB-to-XYZ-D50 matrix.
      return _argb(
        alpha,
        _gamma(3.134112151 * x - 1.61739246 * y - 0.490633404 * z),
        _gamma(-0.978787294 * x + 1.916279585 * y + 0.033454714 * z),
        _gamma(0.071983042 * x - 0.228985849 * y + 1.405385133 * z),
      );
  }
  return _argb(alpha, _gamma(v[0]), _gamma(v[1]), _gamma(v[2]));
}

/// An sRGB channel, 0 to 1, made linear.
double _linear(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

/// Oklab to sRGB (css-color-4 10.3, and the matrices Ottosson published
/// with the space): to linear LMS, cubed, to linear sRGB, then gamma.
int _oklab(double alpha, double lightness, double a, double b) {
  final l = math.pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3).toDouble();
  final m = math.pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3).toDouble();
  final s = math.pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3).toDouble();
  return _argb(
    alpha,
    _gamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
    _gamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
    _gamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
  );
}

/// A number, or a percentage of [full] -- an Oklab axis, not a byte.
double? _axis(String tok, double full) {
  final t = tok.trim();
  if (t == 'none') return 0;
  final n = _number(t);
  if (n == null) return null;
  return t.endsWith('%') ? n * full : n;
}

/// An `<angle>` in radians. A bare number is degrees (css-values-4 8.1).
/// A MISSING HUE, `none`, is a hue of zero wherever the colour is drawn
/// (css-color-4 4.4): Chrome keeps `oklch(0.205 0 none)` as the computed
/// value of laravel's greys, which went undrawn here.
double? _angle(String tok) {
  final t = tok.trim();
  if (t == 'none') return 0;
  const units = {'deg': math.pi / 180, 'grad': math.pi / 200, 'rad': 1.0, 'turn': 2 * math.pi};
  for (final u in units.entries) {
    if (t.endsWith(u.key)) {
      final n = double.tryParse(t.substring(0, t.length - u.key.length));
      return n == null ? null : n * u.value;
    }
  }
  final n = double.tryParse(t);
  return n == null ? null : n * math.pi / 180;
}

int _argb(double a, int r, int g, int b) =>
    (((a.clamp(0.0, 1.0) * 255).round() & 0xFF) << 24) | (r << 16) | (g << 8) | b;

/// One channel: a number out of [full], or a percentage of it; a missing
/// one, `none`, is zero where the colour is drawn (css-color-4 4.4).
int? _channel(String tok, num full) {
  final t = tok.trim();
  if (t == 'none') return 0;
  final n = t.endsWith('%') ? _number(t.substring(0, t.length - 1)) : _number(t);
  if (n == null) return null;
  final v = t.endsWith('%') ? n * 255 / 100 : n * 255 / full;
  return v.round().clamp(0, 255);
}

double? _number(String s) {
  final t = s.trim();
  if (t.endsWith('%')) {
    final n = double.tryParse(t.substring(0, t.length - 1));
    return n == null ? null : n / 100;
  }
  return double.tryParse(t);
}

/// `color-mix(in <space> [<hue> hue], <colour> [<p>%], <colour> [<p>%])`
/// (css-color-5 2.1): the two mixed in [space] with their alphas
/// premultiplied, a polar space's hue the [hue] way round. Chrome keeps it
/// as written where it is a gradient's stop. [read] reads the two colours
/// ([parseCssColor] where it is not given).
int? colorMix(String body, {int currentColor = 0xFF000000, int? Function(String)? read}) {
  read ??= (s) => parseCssColor(s, currentColor: currentColor);
  final args = <String>[];
  var depth = 0, from = 0;
  for (var i = 0; i < body.length; i++) {
    final ch = body[i];
    if (ch == '(') depth++;
    if (ch == ')') depth--;
    if (ch == ',' && depth == 0) {
      args.add(body.substring(from, i));
      from = i + 1;
    }
  }
  args.add(body.substring(from));
  if (args.length != 3) return null;
  final how = args[0].trim().split(RegExp(r'\s+'));
  if (how.length < 2 || how[0] != 'in') return null;
  final space = how[1];
  final hue = how.length >= 4 && how[3] == 'hue' ? how[2] : 'shorter';
  (int, double?)? stop(String s) {
    final parts = splitSpaces(s.trim());
    if (parts.length == 1) {
      final color = read!(parts.single);
      return color == null ? null : (color, null);
    }
    if (parts.length != 2) return null;
    // A mix weight is a CSS percentage, including a computed calc(62%).
    // The percentage and color may appear in either order in color-mix().
    for (var i = 0; i < 2; i++) {
      final weight = parseLen(parts[i]);
      if (weight == null || weight.share == null || weight.px != 0 || weight.vw != 0 || weight.vh != 0) continue;
      final color = read!(parts[1 - i]);
      if (color != null) return (color, weight.share);
    }
    return null;
  }

  final a = stop(args[1]), b = stop(args[2]);
  if (a == null || b == null) return null;
  // A missing share is the rest of 100%; shares over 100% are scaled to it,
  // and under it they leave the mix that much transparent.
  var p1 = a.$2 ?? (b.$2 == null ? 0.5 : 1 - b.$2!);
  var p2 = b.$2 ?? 1 - p1;
  final sum = p1 + p2;
  if (sum <= 0) return null;
  p1 /= sum;
  p2 /= sum;
  final x = blendCoords(space, a.$1), y = blendCoords(space, b.$1);
  final alpha = x.alpha * p1 + y.alpha * p2;
  if (alpha == 0) return 0;
  final polar = blendIsPolar(space);
  final v = <double>[];
  for (var i = 0; i < 3; i++) {
    if (polar && i == 0) {
      var h1 = x.powerless ? y.v[0] : x.v[0], h2 = y.powerless ? x.v[0] : y.v[0];
      final d = h2 - h1;
      switch (hue) {
        case 'longer':
          if (d > 0 && d < 180) {
            h1 += 360;
          } else if (d > -180 && d <= 0) {
            h2 += 360;
          }
        case 'increasing':
          if (d < 0) h2 += 360;
        case 'decreasing':
          if (d > 0) h1 += 360;
        default:
          if (d > 180) {
            h1 += 360;
          } else if (d < -180) {
            h2 += 360;
          }
      }
      v.add((h1 * p1 + h2 * p2) % 360);
    } else {
      v.add((x.v[i] * x.alpha * p1 + y.v[i] * y.alpha * p2) / alpha);
    }
  }
  return blendArgb(space, alpha * math.min(sum, 1), v);
}

/// CSS Color 5 §4 relative color syntax:
/// `rgb(from <origin> r g b [/ a])`, `hsl(from <origin> h s l [/ a])`,
/// `oklab(from <origin> l a b [/ a])`, `oklch(from <origin> l c h [/ a])`.
int? relativeColor(
  String fn,
  String body, {
  int currentColor = 0xFF000000,
  int? Function(String)? read,
}) {
  read ??= (s) => parseCssColor(s, currentColor: currentColor);
  final trimmed = body.trim();
  if (!trimmed.startsWith('from ')) return null;
  final afterFrom = trimmed.substring(5).trim();

  // Split top-level `/` for optional alpha channel.
  var depth = 0;
  var slashIdx = -1;
  for (var i = 0; i < afterFrom.length; i++) {
    final ch = afterFrom[i];
    if (ch == '(') depth++;
    if (ch == ')') depth--;
    if (ch == '/' && depth == 0) {
      slashIdx = i;
      break;
    }
  }
  final mainPart = (slashIdx >= 0 ? afterFrom.substring(0, slashIdx) : afterFrom).trim();
  final alphaPart = slashIdx >= 0 ? afterFrom.substring(slashIdx + 1).trim() : null;

  final tokens = splitSpaces(mainPart);
  if (tokens.length < 4) return null;
  final originToken = tokens.first;
  final chanTokens = tokens.sublist(1);
  if (chanTokens.length != 3) return null;

  final origin = read(originToken);
  if (origin == null) return null;
  final originAlpha = ((origin >> 24) & 0xFF) / 255.0;

  double? evalScalar(String tok, Map<String, double> env, {double pctScale = 1.0}) {
    final t = tok.trim();
    if (t == 'none') return 0.0;
    if (env.containsKey(t)) return env[t];
    if (t.endsWith('%')) {
      final n = double.tryParse(t.substring(0, t.length - 1));
      return n == null ? null : (n / 100.0) * pctScale;
    }
    if (t.endsWith('deg')) return double.tryParse(t.substring(0, t.length - 3));
    if (t.endsWith('turn')) {
      final n = double.tryParse(t.substring(0, t.length - 4));
      return n == null ? null : n * 360.0;
    }
    if (t.endsWith('rad')) {
      final n = double.tryParse(t.substring(0, t.length - 3));
      return n == null ? null : n * 180.0 / math.pi;
    }
    final direct = double.tryParse(t);
    if (direct != null) return direct;
    if (t.startsWith('calc(') && t.endsWith(')')) {
      return _evalRelCalc(t.substring(5, t.length - 1), env, pctScale: pctScale);
    }
    return null;
  }

  switch (fn) {
    case 'rgb':
    case 'rgba':
      final env = <String, double>{
        'r': ((origin >> 16) & 0xFF).toDouble(),
        'g': ((origin >> 8) & 0xFF).toDouble(),
        'b': (origin & 0xFF).toDouble(),
        'alpha': originAlpha,
      };
      final r = evalScalar(chanTokens[0], env, pctScale: 255.0);
      final g = evalScalar(chanTokens[1], env, pctScale: 255.0);
      final b = evalScalar(chanTokens[2], env, pctScale: 255.0);
      if (r == null || g == null || b == null) return null;
      final a = alphaPart == null ? originAlpha : evalScalar(alphaPart, env, pctScale: 1.0);
      if (a == null) return null;
      return _argb(a, r.round().clamp(0, 255), g.round().clamp(0, 255), b.round().clamp(0, 255));

    case 'hsl':
    case 'hsla':
      final c = blendCoords('hsl', origin);
      final env = <String, double>{
        'h': c.v[0],
        's': c.v[1],
        'l': c.v[2],
        'alpha': originAlpha,
      };
      final h = evalScalar(chanTokens[0], env, pctScale: 360.0);
      final s = evalScalar(chanTokens[1], env, pctScale: 100.0);
      final l = evalScalar(chanTokens[2], env, pctScale: 100.0);
      if (h == null || s == null || l == null) return null;
      final a = alphaPart == null ? originAlpha : evalScalar(alphaPart, env, pctScale: 1.0);
      if (a == null) return null;
      return blendArgb('hsl', a, [h % 360, s.clamp(0.0, 100.0), l.clamp(0.0, 100.0)]);

    case 'oklab':
      final c = blendCoords('oklab', origin);
      final env = <String, double>{
        'l': c.v[0],
        'a': c.v[1],
        'b': c.v[2],
        'alpha': originAlpha,
      };
      final l = evalScalar(chanTokens[0], env, pctScale: 1.0);
      final oa = evalScalar(chanTokens[1], env, pctScale: 0.4);
      final ob = evalScalar(chanTokens[2], env, pctScale: 0.4);
      if (l == null || oa == null || ob == null) return null;
      final a = alphaPart == null ? originAlpha : evalScalar(alphaPart, env, pctScale: 1.0);
      if (a == null) return null;
      return _oklab(a, l, oa, ob);

    case 'oklch':
      final c = blendCoords('oklch', origin);
      // blendCoords('oklch') returns [hDeg, chroma, lightness].
      final env = <String, double>{
        'h': c.v[0],
        'c': c.v[1],
        'l': c.v[2],
        'alpha': originAlpha,
      };
      final l = evalScalar(chanTokens[0], env, pctScale: 1.0);
      final ch = evalScalar(chanTokens[1], env, pctScale: 0.4);
      final h = evalScalar(chanTokens[2], env, pctScale: 360.0);
      if (l == null || ch == null || h == null) return null;
      final a = alphaPart == null ? originAlpha : evalScalar(alphaPart, env, pctScale: 1.0);
      if (a == null) return null;
      final rad = h * math.pi / 180.0;
      return _oklab(a, l, ch * math.cos(rad), ch * math.sin(rad));
  }
  return null;
}

/// Evaluate simple arithmetic `calc()` inside a relative color channel
/// (e.g. `calc(l + 0.1)`, `calc(alpha * 0.5)`).
double? _evalRelCalc(String expr, Map<String, double> env, {double pctScale = 1.0}) {
  final tokens = RegExp(r'[a-z]+|\d+\.?\d*%?|\.\d+%?|[+\-*/()]')
      .allMatches(expr.trim())
      .map((m) => m[0]!)
      .toList();
  var idx = 0;
  late double? Function() parseExpr;
  double? parseFactor() {
    if (idx >= tokens.length) return null;
    final t = tokens[idx++];
    if (t == '(') {
      final v = parseExpr();
      if (v == null || idx >= tokens.length || tokens[idx++] != ')') return null;
      return v;
    }
    if (t == '-') {
      final v = parseFactor();
      return v == null ? null : -v;
    }
    if (env.containsKey(t)) return env[t];
    if (t.endsWith('%')) {
      final n = double.tryParse(t.substring(0, t.length - 1));
      return n == null ? null : (n / 100.0) * pctScale;
    }
    return double.tryParse(t);
  }

  double? parseTerm() {
    var lhs = parseFactor();
    while (lhs != null && idx < tokens.length && (tokens[idx] == '*' || tokens[idx] == '/')) {
      final op = tokens[idx++];
      final rhs = parseFactor();
      if (rhs == null) return null;
      lhs = op == '*' ? lhs * rhs : (rhs == 0 ? null : lhs / rhs);
    }
    return lhs;
  }

  parseExpr = () {
    var lhs = parseTerm();
    while (lhs != null && idx < tokens.length && (tokens[idx] == '+' || tokens[idx] == '-')) {
      final op = tokens[idx++];
      final rhs = parseTerm();
      if (rhs == null) return null;
      lhs = op == '+' ? lhs + rhs : lhs - rhs;
    }
    return lhs;
  };

  final res = parseExpr();
  return idx == tokens.length ? res : null;
}
