/// Font values: variation settings, feature settings and weights.
///
/// Copied from the v5 engine (`w2f_engine/lib/src/style/parse.dart`), not
/// imported. They read declared values as they read computed ones.
library;

/// `font-variant` and `font-feature-settings` as the OpenType features a run
/// is shaped with (css-fonts-4 6.4-6.12), `tag:value` pairs joined by commas.
/// The low-level property is applied last, so it wins (css-fonts-4 7.2).
/// `none` turns off the ligatures `normal` has on; a keyword not known here
/// is kept as `!keyword`, so nothing is drawn without it silently.
///
/// A digit's advance is a layout fact: clerk's prices are strips of one
/// span a digit at `tabular-nums`, and proportional digits were 20px short.
///
/// A [spaced] run -- `letter-spacing` other than zero -- is shaped WITHOUT
/// its optional ligatures and contextual alternates (css-text-3 8.2: "user
/// agents should not apply optional ligatures"). Measured in Chrome over
/// Post-Grotesk, Open Sans, Noto Sans, Inter and five macOS faces: a
/// spaced run is exactly the unligated run plus a spacing a character,
/// `font-variant-ligatures: common-ligatures` does not bring them back,
/// and `font-feature-settings: "liga" 1` does (the low-level property is
/// applied last, css-fonts-4 7.2). Skia keeps the `fi` and applies one
/// letter-spacing fewer for each, so abcnews's "confirmed: Chicago health
/// officials" (Post-Grotesk 700 14px, -0.42px) measured 207.80 in a 207px
/// column where Chrome sets it 206.97 on one line, and the headline took
/// a third line. Measured with the ligatures off, the same font is 206.96.
/// The axes a computed `font-variation-settings` names, in order, the last of
/// a tag winning (css-fonts-4 7.2: `normal | [<string> <number>]#`, a tag of
/// four characters; Chrome serialises each `"wdth" 75`). Empty for `normal`.
/// figma sets its one variable file mono with `"MONO" 1` and narrow with
/// `"wdth" 98`; read as weight and size alone, every figmaMono run was the
/// proportional sans.
///
/// [stretch] is the computed `font-stretch`, which sets the `wdth` axis as
/// `font-weight` sets `wght`, a percentage on the axis's own scale, and which
/// the settings override (css-fonts-4 7.2). Chrome serialises a keyword as
/// its percentage (`expanded` is `125%`). 100% is left out: it is the face as
/// it stands where the face's default width is 100%, and [faceVariations]
/// sets it on a face whose default is another.
/// NOT READ: the `font-stretch` range of the page's `@font-face`, which Chrome
/// clamps this to. A face declared with no range draws at 100% whatever the
/// text says; the census over the sets found none stated on such a face.
List<(String, double)> parseFontVariations(String v, {String stretch = ''}) {
  final out = <String, double>{};
  final width = RegExp(r'^(\d+\.?\d*|\.\d+)%$').firstMatch(stretch.trim());
  if (width != null && double.parse(width[1]!) != 100) out['wdth'] = double.parse(width[1]!);
  if (v.trim() == 'normal' || v.trim().isEmpty) return [for (final e in out.entries) (e.key, e.value)];
  for (final m in RegExp(r'''["']([\x20-\x7e]{4})["']\s+(-?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?)''').allMatches(v)) {
    out.remove(m[1]);
    out[m[1]!] = double.parse(m[2]!);
  }
  return [for (final e in out.entries) (e.key, e.value)];
}

/// The axes [variations] names that [axes] (a face's, tag to min, default
/// and max) has, each clamped to its range: an axis the face has none of is
/// nothing (css-fonts-4 7.2).
///
/// AND `wdth` AT 100% WHERE NOTHING NAMES IT, ON A FACE WHOSE DEFAULT WIDTH IS
/// ANOTHER. `font-stretch: normal` is 100% (css-fonts-4 2.3), and Chrome sets
/// a variable face's `wdth` to the computed `font-stretch` as it sets `wght`
/// to the weight, wherever the face's own default instance stands (css-fonts-4
/// 7.2); [parseFontVariations] leaves 100% out. bun's code face, Martian Mono,
/// is `wdth` 75 to 112.5 with its default at 112.5 (`font-stretch: 75% 112.5%`
/// on its `@font-face`): drawn as it stands, every glyph of a run at `normal`
/// was 0.75em where Chrome's is 0.7em, each line of code 7% longer
/// (`fixtures/font-stretch-axis-default` p1-p3). NEGATIVE: a face whose
/// default is 100%, as it stands, no axis written; a width the run states,
/// by `font-stretch` or by the settings, which wins (n1-n3).
Map<String, double> faceVariations(List<(String, double)> variations, Map<String, (double, double, double)> axes) {
  final out = {
    for (final (tag, v) in variations)
      if (axes[tag] case final r?) tag: v.clamp(r.$1, r.$3).toDouble(),
  };
  if (axes['wdth'] case final r? when !out.containsKey('wdth')) {
    final normal = 100.0.clamp(r.$1, r.$3).toDouble();
    if (normal != r.$2) out['wdth'] = normal;
  }
  return out;
}

String parseFontFeatures(String variant, String settings, {bool spaced = false}) {
  const on = {
    'common-ligatures': ['liga', 'clig'], 'discretionary-ligatures': ['dlig'],
    'historical-ligatures': ['hlig'], 'contextual': ['calt'],
    'small-caps': ['smcp'], 'all-small-caps': ['smcp', 'c2sc'], 'petite-caps': ['pcap'],
    'all-petite-caps': ['pcap', 'c2pc'], 'unicase': ['unic'], 'titling-caps': ['titl'],
    'lining-nums': ['lnum'], 'oldstyle-nums': ['onum'], 'proportional-nums': ['pnum'],
    'tabular-nums': ['tnum'], 'diagonal-fractions': ['frac'], 'stacked-fractions': ['afrc'],
    'ordinal': ['ordn'], 'slashed-zero': ['zero'],
    'full-width': ['fwid'], 'proportional-width': ['pwid'], 'ruby': ['ruby'],
    // `font-variant-east-asian`'s glyph forms (css-fonts-4 6.10): ys7's
    // headings are `jis04`, the JIS X 0213:2004 shapes of their kanji.
    'jis78': ['jp78'], 'jis83': ['jp83'], 'jis90': ['jp90'], 'jis04': ['jp04'],
    'simplified': ['smpl'], 'traditional': ['trad'],
  };
  const off = {
    'none': ['liga', 'clig', 'calt'],
    'no-common-ligatures': ['liga', 'clig'],
    'no-discretionary-ligatures': ['dlig'],
    'no-historical-ligatures': ['hlig'],
    'no-contextual': ['calt'],
  };
  final out = <String, String>{};
  // `styleset(disambiguation, nice)` is ONE value of `font-variant`: split
  // outside the brackets, and kept as `!styleset(disambiguation nice)` --
  // no comma, which separates the features below -- for the lowering to
  // look the names up in the page's `@font-feature-values`.
  final tokens = <String>[];
  var depth = 0, start = 0;
  final v = variant.trim();
  for (var i = 0; i <= v.length; i++) {
    final ch = i == v.length ? ' ' : v[i];
    if (ch == '(') depth++;
    if (ch == ')') depth--;
    if (depth == 0 && (ch == ' ' || ch == '\t' || ch == '\n')) {
      final t = v.substring(start, i).trim();
      if (t.isNotEmpty) tokens.add(t.contains('(') ? t.replaceAll(RegExp(r'\s*,\s*|\s+'), ' ') : t);
      start = i + 1;
    }
  }
  for (final t in tokens) {
    if (t.isEmpty || t == 'normal') continue;
    final (fs, v) = on[t] != null
        ? (on[t]!, '1')
        : off[t] != null
        ? (off[t]!, '0')
        : (['!$t'], '');
    for (final f in fs) {
      out[f] = v;
    }
  }
  if (spaced) {
    for (final f in const ['liga', 'clig', 'calt', 'dlig', 'hlig']) {
      if (f == 'dlig' || f == 'hlig') {
        // Off in a face unless asked for; asked for, letter-spacing wins.
        if (out[f] == '1') out[f] = '0';
      } else {
        out[f] = '0';
      }
    }
  }
  final low = settings.trim();
  if (low.isNotEmpty && low != 'normal') {
    for (final part in low.split(',')) {
      final m = RegExp(r'^\s*(["\x27])([\x20-\x7e]{4})\1\s*(on|off|\d+)?\s*$').firstMatch(part);
      if (m == null) {
        out['!${part.trim()}'] = '';
        continue;
      }
      final v = m.group(3);
      out[m.group(2)!] = v == null || v == 'on' ? '1' : (v == 'off' ? '0' : v);
    }
  }
  return out.entries.map((e) => e.key.startsWith('!') ? e.key : '${e.key}:${e.value}').join(',');
}

int parseFontWeight(String v) {
  final s = v.trim();
  return switch (s) {
    'normal' => 400,
    'bold' => 700,
    'bolder' => 700,
    'lighter' => 300,
    _ => int.tryParse(s) ?? (double.tryParse(s)?.round() ?? 400),
  };
}
