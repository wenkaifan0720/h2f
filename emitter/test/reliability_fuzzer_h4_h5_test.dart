/// Expansion E3: Property-Based Fuzzer Harnesses 4 & 5.
///
/// Extends `reliability_fuzzer_test.dart` with two deterministic PRNG-seeded
/// end-to-end fuzz harnesses:
/// 4. 1.0x / 1.3x / 1.5x Overflow, Bold Variable-Font, CJK/RTL & Custom-Breakpoint Fuzzer
///    (18 randomized HTML/CSS pages -> reader -> writePackage(verifyIr: true) ->
///    flutter analyze --fatal-infos --fatal-warnings -> live flutter test across
///    8 viewport widths at 1.0x + [390, 820] at 1.3x & 1.5x TextScaler.linear).
/// 5. Multi-Screen Pure UI-JSX Protocol v2 AST Fuzzer
///    (8 randomized multi-screen .tsx projects with Outer>Inner wrapper chains,
///    mandatory/optional data-h2f-slot props, .filter().slice().map() pipelines,
///    varying scalar/bool/price props, featured && badges, component-scoped
///    onSelect/onDismiss callbacks -> reader -> writePackage across modular/flat/
///    splitComponents on & off -> flutter analyze -> live flutter test pumping
///    every screen & tapping interactive callback buttons).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

String get _repoRoot => Directory.current.parent.path;

T _pick<T>(Random rng, List<T> items) => items[rng.nextInt(items.length)];

/// Builds a minimal TrueType font with glyph advances for [ranges] and an
/// optional `wght` variation axis `(min, default, max)` so the reader and
/// emitter exercise real variable-font weight clamping and bold width estimates.
String _writeSyntheticFont(
  String dir,
  String fileName,
  List<(int, int)> ranges, {
  int advance = 500,
  (int, int, int)? wght,
}) {
  final file = File('$dir/$fileName');
  if (file.existsSync()) return file.path;

  final head = ByteData(54)
    ..setUint32(0, 0x00010000)
    ..setUint16(18, 1000);
  final hhea = ByteData(36)
    ..setUint32(0, 0x00010000)
    ..setInt16(4, 800)
    ..setInt16(6, -200)
    ..setUint16(34, 2);
  final hmtx = ByteData(8)
    ..setUint16(0, advance)
    ..setUint16(4, advance);
  final chars = [
    for (final (from, to) in ranges)
      for (var c = from; c <= to; c++) c,
  ];
  final cmap = ByteData(12 + 16 + 12 * chars.length)
    ..setUint16(2, 1)
    ..setUint16(4, 3)
    ..setUint16(6, 10)
    ..setUint32(8, 12)
    ..setUint16(12, 12)
    ..setUint32(16, 16 + 12 * chars.length)
    ..setUint32(24, chars.length);
  for (final (i, c) in chars.indexed) {
    cmap
      ..setUint32(28 + 12 * i, c)
      ..setUint32(32 + 12 * i, c)
      ..setUint32(36 + 12 * i, 1);
  }
  final tables = <String, ByteData>{'cmap': cmap, 'head': head, 'hhea': hhea, 'hmtx': hmtx};
  if (wght case (final least, final own, final most)) {
    tables['fvar'] = ByteData(36)
      ..setUint32(0, 0x00010000)
      ..setUint16(4, 16)
      ..setUint16(8, 1)
      ..setUint16(10, 20)
      ..setUint32(16, 0x77676874)
      ..setInt32(20, least << 16)
      ..setInt32(24, own << 16)
      ..setInt32(28, most << 16);
  }

  final out = BytesBuilder();
  final directory = ByteData(12 + 16 * tables.length)
    ..setUint32(0, 0x00010000)
    ..setUint16(4, tables.length);
  var offset = directory.lengthInBytes;
  for (final (i, entry) in tables.entries.indexed) {
    for (var k = 0; k < 4; k++) {
      directory.setUint8(12 + 16 * i + k, entry.key.codeUnitAt(k));
    }
    directory
      ..setUint32(20 + 16 * i, offset)
      ..setUint32(24 + 16 * i, entry.value.lengthInBytes);
    offset += entry.value.lengthInBytes;
  }
  out.add(directory.buffer.asUint8List());
  for (final table in tables.values) {
    out.add(table.buffer.asUint8List());
  }
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(out.takeBytes());
  return file.path;
}

/// Runs `bun src/cli.ts --pages <manifest>` once for a batch of HTML or JSX
/// pages and decodes each resulting `page.json` into an IR [Page].
Future<Map<String, Page>> _readPagesBatch(
  List<({String id, String filePath, String? siteRoot})> jobs, {
  required String tempRoot,
  String viewport = '390x844',
  List<int>? widths,
}) async {
  final listFile = File('$tempRoot/pages.tsv')
    ..writeAsStringSync(
      [
        for (final j in jobs)
          if (j.siteRoot != null) '${j.id}\t${j.filePath}\t${j.siteRoot}' else '${j.id}\t${j.filePath}',
      ].join('\n'),
    );
  final irDir = Directory('$tempRoot/ir')..createSync(recursive: true);
  final args = <String>[
    'src/cli.ts',
    '--pages',
    listFile.path,
    '-o',
    irDir.path,
    '--viewport',
    viewport,
    if (widths != null && widths.isNotEmpty) ...['--widths', widths.join(',')],
  ];
  final res = await Process.run('bun', args, workingDirectory: '$_repoRoot/reader');
  expect(
    res.exitCode,
    0,
    reason: 'bun reader cli batch failed (${res.exitCode}):\nstdout:\n${res.stdout}\nstderr:\n${res.stderr}',
  );

  final out = <String, Page>{};
  for (final j in jobs) {
    final pageFile = File('${irDir.path}/${j.id}/page.json');
    expect(pageFile.existsSync(), isTrue, reason: 'missing reader output for ${j.id}');
    final parsed = jsonDecode(pageFile.readAsStringSync()) as Map<String, dynamic>;
    out[j.id] = Page.fromJson(parsed, id: j.id);
  }
  return out;
}

Future<void> _pubGet(String workingDirectory) async {
  var pub = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: workingDirectory);
  if (pub.exitCode != 0) {
    pub = await Process.run(_flutter, ['pub', 'get'], workingDirectory: workingDirectory);
  }
  expect(pub.exitCode, 0, reason: 'flutter pub get failed:\n${pub.stdout}\n${pub.stderr}');
}

Future<void> _analyzeClean(String workingDirectory, [List<String> targets = const []]) async {
  final analyze = await Process.run(_flutter, [
    'analyze',
    '--no-pub',
    '--fatal-infos',
    '--fatal-warnings',
    ...targets,
  ], workingDirectory: workingDirectory);
  expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');
}

String _htmlEsc(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/// Generates one deterministic randomized HTML page for Harness 4 exercising
/// bold variable fonts, positive letter-spacing, CJK/RTL text, unbreakable
/// badges/pills, 2-4 child space-between flex rows, custom @media breakpoints,
/// tight fixed tables (3-6 cols), 7-col CSS grids, fieldset+legend, long-option
/// select, and absolute+spacer+relative z-10 overlays.
String _generateHarness4Html(int idx, Random rng, Map<String, String> fontFiles) {
  const weights = [600, 700, 800, 900];
  const letterSpacings = ['0.5px', '0.8px', '1.2px', '1.6px', '2.0px'];
  const cjkLines = ['香港・上海クリアリング稼働中', '即時外貨両替レート確定', '東京・香港クロスボーダー決済'];
  const arabicTitles = ['العربية — بوابة التسوية الفورية', 'تحويل فوري العربية AED د.إ', 'مؤشر السيولة العربية'];
  const badges = ['PUBLISHED', 'BLOCKS', 'SYNC', 'LIVE', 'SETTLED'];
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const accents = ['#1d4ed8', '#0f766e', '#7c3aed', '#b45309', '#be123c', '#0369a1'];
  const surfaces = ['#f8fafc', '#f1f5f9', '#eff6ff', '#f0fdf4', '#fefce8', '#faf5ff'];

  final weightA = weights[idx % weights.length];
  final weightB = _pick(rng, weights);
  final lsA = letterSpacings[idx % letterSpacings.length];
  final lsB = _pick(rng, letterSpacings);
  final accent = accents[idx % accents.length];
  final surface = surfaces[(idx + 2) % surfaces.length];
  final cjkPrimary = cjkLines[idx % cjkLines.length];
  final cjkSecondary = cjkLines[(idx + 1) % cjkLines.length];
  final rtlTitle = arabicTitles[idx % arabicTitles.length];
  final badgePrimary = badges[idx % badges.length];
  final badgeSecondary = badges[(idx + 1) % badges.length];
  final rtlPageSection = idx % 2 == 0;
  final colCount = 3 + (idx % 4); // 3, 4, 5, 6 columns
  final hideOneColMobile = idx % 3 != 0;
  final wrapTable = idx % 3 == 0;
  final toolbarChildren = 2 + (idx % 3); // 2, 3, 4 children
  final rowChildren = 2 + ((idx + 1) % 3); // 2, 3, 4 children
  final spacerH = 44 + (idx % 4) * 10;

  // Choose variable font face (exercises 100..900, light-base 300..900, and capped 300..700).
  final fontKey = const ['VaryFull', 'VaryLight', 'VaryCap700'][idx % 3];
  final fontFileName = fontFiles[fontKey]!;

  // Custom @media breakpoints: 360px, 480px, 600px, 768px, 1024px.
  final flipAt480 = idx % 2 == 0;
  final flipAt600 = idx % 3 == 0;
  final css =
      '''
@font-face {
  font-family: "$fontKey";
  src: url("$fontFileName");
  font-weight: 100 900;
  font-style: normal;
}
* { box-sizing: border-box; }
body {
  margin: 0;
  font-family: "$fontKey", Arial, sans-serif;
  font-size: 14px;
  line-height: 20px;
  color: #0f172a;
  background: $surface;
}
p, h1, h2, h3 { margin: 0; }
.shell {
  display: flex;
  flex-direction: column;
  gap: 12px;
  padding: 10px 10px;
  width: 100%;
}
.hero {
  position: relative;
  width: 100%;
  border-radius: 12px;
  overflow: hidden;
  border: 1px solid #cbd5e1;
}
.hero-bg {
  position: absolute;
  inset: 0;
  background: linear-gradient(135deg, $accent, #0f172a);
}
.hero-spacer {
  height: ${spacerH}px;
}
.hero-fg {
  position: relative;
  z-index: 10;
  background: rgba(255, 255, 255, 0.94);
  margin: 0 10px 10px 10px;
  padding: 10px 12px;
  border-radius: 10px;
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.sb-row {
  display: flex;
  flex-direction: ${flipAt480 ? 'column' : 'row'};
  justify-content: space-between;
  align-items: ${flipAt480 ? 'stretch' : 'center'};
  gap: 8px;
  width: 100%;
}
.sb-fixed {
  display: flex;
  flex-direction: row;
  justify-content: space-between;
  align-items: center;
  gap: 8px;
  width: 100%;
}
.icon-label {
  display: flex;
  flex-direction: row;
  align-items: center;
  gap: 6px;
  min-width: 0;
  flex: 1 1 0%;
}
.ellipsis {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-weight: $weightA;
  letter-spacing: $lsA;
}
.badge {
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  padding: 3px 8px;
  border-radius: 999px;
  background: $accent;
  color: #ffffff;
  font-size: 11px;
  line-height: 15px;
  font-weight: $weightB;
  letter-spacing: $lsB;
  white-space: nowrap;
}
.chip-bar {
  display: flex;
  flex-direction: row;
  justify-content: space-between;
  align-items: center;
  gap: 8px;
  width: 100%;
}
.chips {
  display: flex;
  flex-direction: row;
  flex-wrap: wrap;
  gap: 6px;
  min-width: 0;
  flex: 1 1 auto;
}
.chip {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 4px 8px;
  border-radius: 6px;
  border: 1px solid #cbd5e1;
  background: #ffffff;
  color: #0f172a;
  font-size: 12px;
  line-height: 16px;
  font-weight: $weightA;
  letter-spacing: $lsA;
}
.resp-grid {
  display: grid;
  grid-template-columns: 1fr;
  gap: 8px;
  width: 100%;
}
.week-grid {
  display: grid;
  grid-template-columns: repeat(7, minmax(0, 1fr));
  gap: 3px;
  width: 100%;
  background: #ffffff;
  padding: 8px;
  border-radius: 8px;
  border: 1px solid #e2e8f0;
}
.week-cell {
  text-align: center;
  padding: 4px 2px;
  border-radius: 4px;
  background: #f1f5f9;
  font-size: 11px;
  line-height: 15px;
  font-weight: $weightB;
  letter-spacing: $lsA;
}
.tbl-wrap {
  width: 100%;
  ${wrapTable ? 'overflow-x: auto;' : ''}
  background: #ffffff;
  border-radius: 8px;
  border: 1px solid #e2e8f0;
  padding: 6px;
}
table.fixed-tbl {
  table-layout: fixed;
  width: 100%;
  border-collapse: collapse;
}
table.fixed-tbl th, table.fixed-tbl td {
  padding: 5px 4px;
  border-bottom: 1px solid #e2e8f0;
  font-size: 12px;
  line-height: 16px;
  text-align: left;
  vertical-align: top;
}
table.fixed-tbl th {
  font-weight: $weightA;
  letter-spacing: $lsB;
  background: #f8fafc;
}
.hide-sm { display: none; }
.hide-col-mobile { display: ${hideOneColMobile ? 'none' : 'table-cell'}; }
.only-narrow { display: block; }
.rtl-card {
  direction: rtl;
  background: #ffffff;
  border: 1px solid #cbd5e1;
  border-radius: 8px;
  padding: 10px 12px;
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.fs-box {
  margin: 0;
  padding: 10px 12px;
  border: 1px solid #94a3b8;
  border-radius: 8px;
  background: #ffffff;
  width: 100%;
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fs-box legend {
  padding: 0 6px;
  font-size: 12px;
  line-height: 16px;
  font-weight: $weightA;
  letter-spacing: $lsA;
  color: $accent;
}
.fs-select {
  width: 100%;
  max-width: 100%;
  padding: 6px 8px;
  border: 1px solid #cbd5e1;
  border-radius: 6px;
  font-size: 13px;
  line-height: 18px;
  background: #f8fafc;
  color: #0f172a;
}
@media (min-width: 360px) {
  .shell { padding: 12px 12px; }
  .hero-fg { padding: 12px 14px; }
}
@media (min-width: 480px) {
  .shell { padding: 14px 16px; }
  .sb-row { flex-direction: row; align-items: center; }
  .resp-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}
@media (min-width: 600px) {
  .shell { padding: 16px 20px; }
  .hide-sm { display: inline-flex; }
  .only-narrow { display: none; }
  .sb-row { flex-direction: ${flipAt600 ? 'row-reverse' : 'row'}; }
}
@media (min-width: 768px) {
  .shell { padding: 18px 3vw; }
  .resp-grid { grid-template-columns: repeat(3, minmax(0, 1fr)); }
  .hide-col-mobile { display: table-cell; }
}
@media (min-width: 1024px) {
  .shell { padding: 20px 28px; }
  .resp-grid { grid-template-columns: repeat(4, minmax(0, 1fr)); }
}
''';

  final colHeaders = <String>['BLOCKS', 'PUBLISHED', 'ROUTE', 'RATE', 'DESK', 'STATE'].take(colCount).toList();

  final tableRows = StringBuffer();
  for (var r = 0; r < 2; r++) {
    tableRows.write('<tr>');
    for (var c = 0; c < colCount; c++) {
      final cls = (c == 1 && hideOneColMobile) ? ' class="hide-col-mobile"' : '';
      final cellVal = switch (c) {
        0 => r == 0 ? badgePrimary : '${42 + idx + r}',
        1 => r == 0 ? cjkPrimary : cjkSecondary,
        2 => r == 0 ? 'AED د.إ ${120 + idx}' : 'USD ${880 + idx * 5}',
        3 => '${(idx + 1) * 12}.${r}5%',
        4 => weekdays[(idx + r) % weekdays.length],
        _ => badgeSecondary,
      };
      tableRows.write('<td$cls>${_htmlEsc(cellVal)}</td>');
    }
    tableRows.write('</tr>');
  }

  final tableHeaderHtml = [
    for (var c = 0; c < colCount; c++)
      '<th${c == 1 && hideOneColMobile ? ' class="hide-col-mobile"' : ''}>${_htmlEsc(colHeaders[c])}</th>',
  ].join();

  final toolbarItems = StringBuffer()
    ..write(
      '<div class="icon-label">'
      '<svg width="16" height="16" viewBox="0 0 24 24" style="flex-shrink:0"><rect x="2" y="2" width="20" height="20" rx="4" fill="$accent"/></svg>'
      '<span class="ellipsis">${_htmlEsc('Desk $idx — $cjkPrimary')}</span>'
      '</div>',
    )
    ..write('<span class="badge">$badgePrimary</span>');
  if (toolbarChildren >= 3) {
    toolbarItems.write('<span class="chip hide-sm">${_htmlEsc(badgeSecondary)}</span>');
  }
  if (toolbarChildren >= 4) {
    toolbarItems.write('<button type="button" class="chip">AED د.إ</button>');
  }

  final extraRowItems = StringBuffer()
    ..write(
      '<div style="min-width:0;flex:1 1 auto"><p style="font-weight:$weightA;letter-spacing:$lsA">${_htmlEsc(cjkSecondary)}</p></div>',
    )
    ..write('<span class="badge">$badgeSecondary</span>');
  if (rowChildren >= 3) {
    extraRowItems.write('<span class="chip">${weekdays[idx % 7]}</span>');
  }
  if (rowChildren >= 4) {
    extraRowItems.write('<span class="chip hide-sm">${weekdays[(idx + 3) % 7]}</span>');
  }

  final rtlBlock =
      '''
<section class="rtl-card" dir="rtl">
  <div class="sb-fixed">
    <div style="min-width:0;flex:1 1 auto">
      <h2 style="font-size:15px;line-height:21px;font-weight:$weightA;letter-spacing:$lsA">${_htmlEsc(rtlTitle)}</h2>
      <p style="font-size:12px;line-height:17px;color:#475569">${_htmlEsc('العربية · $cjkPrimary · AED د.إ')}</p>
    </div>
    <span class="badge">AED د.إ</span>
  </div>
</section>
''';

  final body =
      '''
<main class="shell">
  <section class="hero">
    <div class="hero-bg"></div>
    <div class="hero-spacer" aria-hidden="true"></div>
    <div class="hero-fg">
      <div class="sb-fixed">
        ${toolbarItems.toString()}
      </div>
      <div class="sb-row">
        <div style="min-width:0;flex:1 1 auto">
          <h1 style="font-size:16px;line-height:22px;font-weight:$weightB;letter-spacing:$lsB">${_htmlEsc('Fuzz Page $idx — $cjkPrimary')}</h1>
          <p class="only-narrow" style="font-size:12px;color:#475569">${_htmlEsc(cjkSecondary)}</p>
        </div>
        <span class="badge">$badgeSecondary</span>
      </div>
    </div>
  </section>

  <section class="sb-fixed" style="background:#ffffff;padding:10px;border-radius:8px;border:1px solid #e2e8f0">
    ${extraRowItems.toString()}
  </section>

  <section class="chip-bar" style="background:#ffffff;padding:10px;border-radius:8px;border:1px solid #e2e8f0">
    <div class="chips">
      <button type="button" class="chip">$badgePrimary</button>
      <button type="button" class="chip">$badgeSecondary</button>
      <span class="chip">${_htmlEsc(cjkSecondary)}</span>
      <span class="chip">AED د.إ</span>
    </div>
    <span class="badge">${weekdays[(idx + 2) % 7]}</span>
  </section>

  ${rtlPageSection ? rtlBlock : ''}

  <section class="resp-grid">
    <div style="background:#ffffff;padding:10px;border-radius:8px;border:1px solid #e2e8f0">
      <p style="font-weight:$weightA;letter-spacing:$lsA">${_htmlEsc(cjkPrimary)}</p>
      <p style="font-size:12px;color:#475569">$badgePrimary</p>
    </div>
    <div style="background:#ffffff;padding:10px;border-radius:8px;border:1px solid #e2e8f0">
      <p style="font-weight:$weightB;letter-spacing:$lsB">BLOCKS #${100 + idx}</p>
      <p style="font-size:12px;color:#475569">AED د.إ</p>
    </div>
    <div style="background:#ffffff;padding:10px;border-radius:8px;border:1px solid #e2e8f0">
      <p style="font-weight:$weightA;letter-spacing:$lsA">${_htmlEsc(cjkSecondary)}</p>
      <p style="font-size:12px;color:#475569">العربية</p>
    </div>
    <div style="background:#ffffff;padding:10px;border-radius:8px;border:1px solid #e2e8f0">
      <p style="font-weight:$weightB;letter-spacing:$lsA">PUBLISHED</p>
      <p style="font-size:12px;color:#475569">T+0</p>
    </div>
  </section>

  <section class="week-grid">
    ${[for (final d in weekdays) '<div class="week-cell">$d</div>'].join()}
    ${[for (var d = 0; d < 7; d++) '<div class="week-cell" style="background:#e2e8f0">${(idx + d * 3) % 99}</div>'].join()}
  </section>

  <section class="tbl-wrap">
    <table class="fixed-tbl">
      <thead><tr>$tableHeaderHtml</tr></thead>
      <tbody>${tableRows.toString()}</tbody>
    </table>
  </section>

  <fieldset class="fs-box">
    <legend>${_htmlEsc(idx.isEven ? 'SETTLEMENT CHANNEL — $badgePrimary' : cjkPrimary)}</legend>
    <div class="sb-fixed">
      <span style="min-width:0;flex:1 1 auto;font-weight:$weightA;letter-spacing:$lsA">${_htmlEsc(rtlPageSection ? cjkSecondary : rtlTitle)}</span>
      <span class="badge">$badgePrimary</span>
    </div>
    <select class="fs-select" aria-label="Channel $idx">
      <option selected>${_htmlEsc('Hong Kong & Shanghai Institutional Multi-Currency Clearing Channel ($badgePrimary #$idx)')}</option>
      <option>${_htmlEsc('$cjkSecondary — 自動執行・即時決済レール')}</option>
      <option>${_htmlEsc('العربية — تسوية فورية عبر الشبكة الإقليمية AED د.إ')}</option>
    </select>
  </fieldset>

  ${rtlPageSection ? '' : rtlBlock}
</main>
''';

  return '<!doctype html><html lang="en"><head><meta charset="utf-8"><style>$css</style></head><body>$body</body></html>';
}

/// Metadata tracked for each generated Harness 5 screen so the combined Flutter
/// widget test can instantiate every screen with live callbacks and tap its
/// interactive targets.
class _H5ScreenSpec {
  _H5ScreenSpec({
    required this.projectIndex,
    required this.packageName,
    required this.screenId,
    required this.className,
    required this.selectCallback,
    required this.dismissCallback,
    required this.selectTapText,
    required this.dismissTapText,
  });

  final int projectIndex;
  final String packageName;
  final String screenId;
  final String className;
  final String? selectCallback;
  final String? dismissCallback;
  final String? selectTapText;
  final String? dismissTapText;
}

/// Generates one deterministic randomized multi-screen Pure UI-JSX project in
/// [projDir] with 2-3 `.tsx` screens importing 2-3 shared components from
/// `./components/`.
List<({String id, String filePath, String siteRoot, _H5ScreenSpec spec})> _generateHarness5Project(
  int p,
  Random rng,
  String projDir,
  String pkgName,
) {
  Directory('$projDir/components').createSync(recursive: true);

  final wrapperInner = p.isEven ? 'GlassCard' : 'Surface';
  final pricingComp = const ['PricingCard', 'PlanCard', 'TierCard', 'QuotaCard'][p % 4];
  final featureComp = const ['FeatureCard', 'PanelCard', 'ModuleCard', 'SlotCard'][p % 4];
  final badgeComp = p.isEven ? 'Badge' : 'StatusPill';
  final footerComp = p.isEven ? 'ActionBar' : 'FooterStrip';
  final bgHex = _pick(rng, const ['#0B0C14', '#0F172A', '#111827', '#090D16']);
  final cardBgHex = _pick(rng, const ['#141624', '#1E293B', '#18181B', '#172033']);
  final featBgHex = _pick(rng, const ['#1E1B4B', '#172554', '#312E81', '#1E293B']);
  final accentHex = _pick(rng, const ['#60a5fa', '#34d399', '#f472b6', '#fbbf24', '#a78bfa']);

  // 1. Inner wrapper primitive (`GlassCard` or `Surface`).
  File('$projDir/components/$wrapperInner.tsx').writeAsStringSync('''
export function $wrapperInner({
  children,
  highlighted = false,
  onClick,
}: {
  children?: any;
  highlighted?: boolean;
  onClick?: () => void;
}) {
  return (
    <div
      className={
        highlighted
          ? "flex flex-col gap-2 rounded-2xl bg-[$featBgHex] p-4 border-2 border-indigo-400"
          : "flex flex-col gap-2 rounded-2xl bg-[$cardBgHex] p-4 border border-white/10"
      }
      onClick={onClick}
    >
      {children}
    </div>
  );
}
''');

  // 2. Outer domain component (`Outer>Inner` wrapper chain + featured && badge +
  //    varying scalar/bool/price/count props + component-scoped onSelect).
  File('$projDir/components/$pricingComp.tsx').writeAsStringSync('''
import { $wrapperInner } from "./$wrapperInner";

export function $pricingComp({
  title,
  price,
  count,
  featured = false,
  onSelect,
}: {
  title: string;
  price: string;
  count: number;
  featured?: boolean;
  onSelect?: () => void;
}) {
  return (
    <$wrapperInner highlighted={featured} onClick={onSelect}>
      {featured && <span className="text-xs font-bold text-indigo-300">MOST POPULAR</span>}
      <div className="flex items-center justify-between gap-2">
        <span className="text-base font-bold text-white">{title}</span>
        <span className="text-xs font-semibold text-zinc-300">{count} seats</span>
      </div>
      <div className="flex items-center justify-between gap-2">
        <span className="text-xl font-bold text-emerald-400">{price}</span>
        <span className="rounded-lg bg-indigo-600 px-3 py-1 text-xs font-semibold text-white">Choose</span>
      </div>
    </$wrapperInner>
  );
}
''');

  // 3. Slot helper components (`Badge`/`StatusPill` and `ActionBar`/`FooterStrip`).
  File('$projDir/components/$badgeComp.tsx').writeAsStringSync('''
export function $badgeComp({ label, color }: { label: string; color: string }) {
  return (
    <div className="inline-flex items-center gap-1.5 rounded-full bg-white/10 px-2.5 py-1">
      <div className="h-2 w-2 rounded-full" style={{ backgroundColor: color }} />
      <span className="text-xs font-bold text-white">{label}</span>
    </div>
  );
}
''');

  File('$projDir/components/$footerComp.tsx').writeAsStringSync('''
export function $footerComp({
  cta,
  note,
}: {
  cta: string;
  note: string;
}) {
  return (
    <div className="flex items-center justify-between gap-2 pt-2 border-t border-white/10">
      <span className="text-xs text-zinc-400">{note}</span>
      <span className="rounded-md bg-emerald-600 px-2.5 py-1 text-xs font-semibold text-white">{cta}</span>
    </div>
  );
}
''');

  // 4. Shared slot-bearing component with mandatory `icon` & `children`,
  //    optional `footer?`, and component-scoped `onDismiss` callback!
  File('$projDir/components/$featureComp.tsx').writeAsStringSync('''
export function $featureComp({
  title,
  icon,
  footer,
  onDismiss,
  children,
}: {
  title: string;
  icon: any;
  footer?: any;
  onDismiss?: () => void;
  children: any;
}) {
  return (
    <div className="flex flex-col gap-2 rounded-2xl bg-[$cardBgHex] p-4 border border-white/10">
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          {icon}
          <span className="text-sm font-semibold text-white">{title}</span>
        </div>
        <div
          className="rounded-md bg-white/10 px-2.5 py-1 text-xs font-semibold text-zinc-200"
          onClick={onDismiss}
        >
          <span>Dismiss</span>
        </div>
      </div>
      {children}
      {footer}
    </div>
  );
}
''');

  final screenCount = p.isEven ? 3 : 2;
  final jobs = <({String id, String filePath, String siteRoot, _H5ScreenSpec spec})>[];

  for (var s = 0; s < screenCount; s++) {
    final screenName = 'Proj${p}Screen$s';
    final screenId = 'p${p}_screen_$s';
    final sliceCount = 2 + ((p + s) % 2); // 2 or 3 rendered cards from filtered list
    final minPrice = s == 0 ? 0 : 10;
    final firstTitle = 'Plan P${p}S$s Alpha';
    final secondTitle = 'Plan P${p}S$s Pro';
    final thirdTitle = 'Plan P${p}S$s Scale';
    final selectCb = 'onSelectP${p}S$s';
    final dismissCb = 'onDismissP${p}S$s';
    // Mix wired and omitted `onSelect` on screen 2 (`idx === 0 ? onSelect : undefined`)
    // so every project exercises both wired and nullable/omitted VoidCallback? props.
    final mixedNullSelect = s == 2 && p % 4 == 0;
    final selectArg = mixedNullSelect ? 'onSelect={idx === 0 ? $selectCb : undefined}' : 'onSelect={$selectCb}';

    final screenFile = File('$projDir/$screenName.tsx')
      ..writeAsStringSync('''
import { $pricingComp } from "./components/$pricingComp";
import { $featureComp } from "./components/$featureComp";
import { $badgeComp } from "./components/$badgeComp";
import { $footerComp } from "./components/$footerComp";

const PLANS = [
  { id: "a", title: "$firstTitle", price: "\$${19 + p * 5 + s * 3}/mo", count: ${12 + p * 4 + s}, featured: ${s.isEven}, active: true, rank: 20 },
  { id: "b", title: "$secondTitle", price: "\$${29 + p * 10 + s * 5}/mo", count: ${42 + p * 3 + s}, featured: ${s.isOdd}, active: true, rank: 30 },
  { id: "c", title: "$thirdTitle", price: "\$${99 + p * 15}/mo", count: ${120 + p * 10}, featured: false, active: true, rank: 40 },
  { id: "d", title: "Legacy P${p}S$s", price: "\$5/mo", count: 2, featured: false, active: false, rank: 5 },
];

export default function $screenName({
  $selectCb,
  $dismissCb,
}: {
  $selectCb?: () => void;
  $dismissCb?: () => void;
}) {
  return (
    <div className="flex flex-col gap-3 p-4 bg-[$bgHex]">
      <div className="flex flex-col gap-3">
        {PLANS.filter((item) => item.active && item.rank >= $minPrice).slice(0, $sliceCount).map((plan, idx) => (
          <$pricingComp
            key={plan.id}
            title={plan.title}
            price={plan.price}
            count={plan.count}
            featured={plan.featured}
            $selectArg
          />
        ))}
      </div>
      <$featureComp
        title="Slot With Footer P${p}S$s"
        icon={
          <$badgeComp label="LIVE" color="$accentHex" />
        }
        footer={
          <$footerComp cta="Open" note="P${p}S$s footer slot" />
        }
        onDismiss={$dismissCb}
      >
        <span className="text-xs text-zinc-400">Primary slot body for project $p screen $s.</span>
      </$featureComp>
      <$featureComp
        title="Slot Optional Footer P${p}S$s"
        icon={
          <svg width={18} height={18} viewBox="0 0 24 24" fill="none" stroke="$accentHex" strokeWidth={2}>
            <path d="M5 12h14" />
          </svg>
        }
      >
        <div className="flex items-center gap-2">
          <span className="text-xs font-semibold text-emerald-400">Ready</span>
          <span className="text-xs text-zinc-400">No optional footer passed.</span>
        </div>
      </$featureComp>
    </div>
  );
}
''');

    jobs.add((
      id: screenId,
      filePath: screenFile.path,
      siteRoot: projDir,
      spec: _H5ScreenSpec(
        projectIndex: p,
        packageName: pkgName,
        screenId: screenId,
        className: 'P${p}Screen$s',
        selectCallback: selectCb,
        dismissCallback: dismissCb,
        selectTapText: firstTitle,
        dismissTapText: 'Dismiss',
      ),
    ));
  }

  return jobs;
}

void main() {
  group('Harness 4: 1.0x / 1.3x / 1.5x Overflow, Bold Variable-Font, CJK/RTL & Custom-Breakpoint Fuzzer', () {
    test('18 deterministic pages pass verifyIr, flutter analyze, and 0 overflows across 8 widths & 1.0x/1.3x/1.5x TextScaler', () async {
      final rng = Random(0x14A0004);
      final tmp = Directory.systemTemp.createTempSync('h2f_fuzz_h4_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final htmlDir = Directory('${tmp.path}/html')..createSync(recursive: true);
      const ascii = (0x20, 0x7E);
      final fontFiles = <String, String>{
        'VaryFull': _writeSyntheticFont(
          htmlDir.path,
          'VaryFull.ttf',
          [ascii],
          advance: 500,
          wght: (100, 400, 900),
        ).split(Platform.pathSeparator).last,
        'VaryLight': _writeSyntheticFont(
          htmlDir.path,
          'VaryLight.ttf',
          [ascii],
          advance: 480,
          wght: (300, 300, 900),
        ).split(Platform.pathSeparator).last,
        'VaryCap700': _writeSyntheticFont(
          htmlDir.path,
          'VaryCap700.ttf',
          [ascii],
          advance: 520,
          wght: (300, 400, 700),
        ).split(Platform.pathSeparator).last,
      };

      final jobs = <({String id, String filePath, String? siteRoot})>[];
      for (var i = 0; i < 18; i++) {
        final id = 'fuzz_h4_p$i';
        final htmlFile = File('${htmlDir.path}/$id.html')..writeAsStringSync(_generateHarness4Html(i, rng, fontFiles));
        jobs.add((id: id, filePath: htmlFile.path, siteRoot: htmlDir.path));
      }

      final pageMap = await _readPagesBatch(
        jobs,
        tempRoot: tmp.path,
        viewport: '390x844',
        widths: const [320, 360, 390, 480, 600, 768, 820, 1024, 1280],
      );
      final pages = [for (final j in jobs) pageMap[j.id]!];
      expect(pages, hasLength(18));

      final pkgDir = Directory('${tmp.path}/fuzz_h4_pkg')..createSync(recursive: true);
      final converted = writePackage(
        pages,
        pkgDir.path,
        name: 'fuzz_h4_pkg',
        options: const Options(
          plain: true,
          states: true,
          fillFrame: true,
          sourceShapeOnly: true,
          splitStyles: true,
          webLinks: true,
          foldRepeats: true,
          verifyIr: true,
        ),
      );

      final allDart = [
        for (final f in converted.emitted.files)
          if (f.endsWith('.dart')) File(f).readAsStringSync(),
      ].join('\n');
      expect(allDart, contains("FontVariation('wght',"), reason: 'Harness 4 must exercise variable-font wght axis');
      expect(allDart, contains('TextDirection.rtl'), reason: 'Harness 4 must exercise Arabic RTL directionality');
      expect(allDart, contains('HtmlSelect('), reason: 'Harness 4 must exercise <select> controls');
      expect(allDart, contains('Positioned('), reason: 'Harness 4 must exercise fieldset legend & z-10 overlays');
      expect(allDart, anyOf(contains('Table('), contains('TableBox(')), reason: 'Harness 4 must exercise fixed tables');
      expect(allDart, contains("'Mon'"), reason: 'Harness 4 must exercise 7-column weekday CSS grids');
      expect(allDart, contains("'Sun'"), reason: 'Harness 4 must exercise 7-column weekday CSS grids');
      expect(allDart, contains('width >= 360'), reason: 'Harness 4 must exercise 360px custom breakpoint');
      expect(allDart, contains('width >= 480'), reason: 'Harness 4 must exercise 480px custom breakpoint');
      expect(allDart, contains('width >= 600'), reason: 'Harness 4 must exercise 600px custom breakpoint');
      expect(allDart, contains('width >= 768'), reason: 'Harness 4 must exercise 768px custom breakpoint');
      expect(allDart, contains('width >= 1024'), reason: 'Harness 4 must exercise 1024px custom breakpoint');

      // Build one combined flutter_test pumping all 18 screens across
      // 8 widths at 1.0x and [390, 820] at 1.3x & 1.5x TextScaler.linear.
      final screenEntries = [for (final e in converted.emitted.emitters) "    '${e.page.id}': ${e.screenClass}.new,"]
          .join('\n');

      final testFile = File('${pkgDir.path}/test/fuzz_h4_pump_test.dart')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('''
import 'dart:io';

import 'package:flutter/services.dart' show ByteData, FontLoader;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzz_h4_pkg/fuzz_h4_pkg.dart';

void main() {
  // Load Roboto into the synthetic variable-font families so glyph widths match
  // the ~0.5em hmtx advances declared by VaryFull/VaryLight/VaryCap700 instead
  // of flutter_test's 1.0em square Ahem placeholder font.
  setUpAll(() async {
    final envRoot = Platform.environment['FLUTTER_ROOT'];
    final candidates = <File>[
      if (envRoot != null && envRoot.isNotEmpty)
        File('\$envRoot/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf'),
      File('\${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/Roboto-Regular.ttf'),
    ];
    final font = candidates.where((f) => f.existsSync()).firstOrNull;
    if (font == null) return;
    final bytes = font.readAsBytesSync();
    for (final family in const ['VaryFull', 'VaryLight', 'VaryCap700', 'Arial']) {
      for (final name in [family, 'packages/fuzz_h4_pkg/\$family']) {
        final loader = FontLoader(name)..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
        await loader.load();
      }
    }
  });

  final screens = <String, Widget Function()>{
$screenEntries
  };

  const configs = <(double, double)>[
    (320, 1.0),
    (360, 1.0),
    (390, 1.0),
    (480, 1.0),
    (600, 1.0),
    (768, 1.0),
    (820, 1.0),
    (1280, 1.0),
    (390, 1.3),
    (390, 1.5),
    (820, 1.3),
    (820, 1.5),
  ];

  testWidgets('all 18 Harness 4 screens render with 0 errors and 0 overflows across 8 widths and 1.0x/1.3x/1.5x', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var renders = 0;
    final failures = <String>[];

    for (final entry in screens.entries) {
      for (final (width, scale) in configs) {
        final size = Size(width, 900);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        final errors = <String>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          errors.add(details.exceptionAsString().split('\\n').first);
        };
        try {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(
            WidgetsApp(
              key: ValueKey('\${entry.key}@\${width.toInt()}@\$scale'),
              color: const Color(0xFFFFFFFF),
              builder: (context, _) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                child: entry.value(),
              ),
            ),
          );
          await tester.pump();
          final caught = tester.takeException();
          if (caught != null) {
            failures.add('\${entry.key} @ \${width.toInt()}px \${scale}x threw: \$caught');
          }
          for (final err in errors) {
            failures.add('\${entry.key} @ \${width.toInt()}px \${scale}x FlutterError: \$err');
          }
          renders++;
        } finally {
          FlutterError.onError = prevOnError;
        }
      }
    }

    expect(renders, screens.length * configs.length);
    expect(failures, isEmpty, reason: 'Harness 4 layout/overflow failures (\${failures.length}):\\n\${failures.join('\\n')}');
  });
}
''');

      await _pubGet(pkgDir.path);
      await _analyzeClean(pkgDir.path);

      final run = await Process.run(_flutter, ['test', '--no-pub', testFile.path], workingDirectory: pkgDir.path);
      expect(run.exitCode, 0, reason: 'Harness 4 flutter test failed:\n${run.stdout}\n${run.stderr}');
    }, timeout: const Timeout(Duration(minutes: 4)));
  });

  group('Harness 5: Multi-Screen Pure UI-JSX Protocol v2 AST Fuzzer', () {
    test('8 multi-screen Pure UI-JSX projects across modular/flat/splitComponents pass verifyIr, analyze, and live callback taps', () async {
      final rng = Random(0x14A0005);
      final tmp = Directory.systemTemp.createTempSync('h2f_fuzz_h5_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final srcRoot = Directory('${tmp.path}/src')..createSync(recursive: true);
      final wsRoot = Directory('${tmp.path}/ws')..createSync(recursive: true);

      const optionModes = <({String label, Options options})>[
        (
          label: 'modular_split',
          options: Options(splitComponents: true, layout: PackageLayout.modular, splitStyles: true, verifyIr: true),
        ),
        (
          label: 'flat_split',
          options: Options(splitComponents: true, layout: PackageLayout.flat, splitStyles: true, verifyIr: true),
        ),
        (
          label: 'nosplit_nointeractive',
          options: Options(
            splitComponents: false,
            factorInteractiveComponents: false,
            splitStyles: true,
            verifyIr: true,
          ),
        ),
      ];

      // Generate all 8 multi-screen projects (20 .tsx screens total) and read
      // them in a single batched bun reader invocation.
      final allJobs = <({String id, String filePath, String siteRoot, _H5ScreenSpec spec})>[];
      final projectJobs = <int, List<({String id, String filePath, String siteRoot, _H5ScreenSpec spec})>>{};
      for (var p = 0; p < 8; p++) {
        final pkgName = 'fuzz_h5_p$p';
        final pJobs = _generateHarness5Project(p, rng, '${srcRoot.path}/proj_$p', pkgName);
        projectJobs[p] = pJobs;
        allJobs.addAll(pJobs);
      }

      final pageMap = await _readPagesBatch(
        [for (final j in allJobs) (id: j.id, filePath: j.filePath, siteRoot: j.siteRoot)],
        tempRoot: tmp.path,
        viewport: '390x844',
      );

      // Emit each project as its own Flutter package with verifyIr: true and
      // check Protocol v2 structural invariants across all 3 Options modes.
      final workspaceMembers = <String>[];
      final packageDeps = <String>[];
      final resolvedScreens =
          <
            ({
              String pkgName,
              String alias,
              String screenId,
              String className,
              String? selectCallback,
              String? dismissCallback,
              String? selectTapText,
              String? dismissTapText,
            })
          >[];

      for (var p = 0; p < 8; p++) {
        final mode = optionModes[p % optionModes.length];
        final pkgName = 'fuzz_h5_p$p';
        final pkgDir = Directory('${wsRoot.path}/p$p')..createSync(recursive: true);
        final pJobs = projectJobs[p]!;
        final pages = [for (final j in pJobs) pageMap[j.id]!];

        // Confirm Protocol v2 metadata was produced by reader before emitting.
        final hasChain = pages.any((page) => page.elements.any((n) => (n.component?.chain.length ?? 0) >= 2));
        final hasSlot = pages.any((page) => page.elements.any((n) => n.component?.slot != null));
        final hasItemOf = pages.any((page) => page.elements.any((n) => n.component?.itemOf != null));
        expect(hasChain, isTrue, reason: 'Project $p IR missing Outer>Inner component.chain');
        expect(hasSlot, isTrue, reason: 'Project $p IR missing data-h2f-slot metadata');
        expect(hasItemOf, isTrue, reason: 'Project $p IR missing .filter().slice().map() itemOf metadata');

        final converted = writePackage(pages, pkgDir.path, name: pkgName, options: mode.options);

        // Verify Protocol v2 outer>inner precedence, slot/callback lifting,
        // conditional featured badge, and .filter().slice() pruning.
        final allProjDart = [
          for (final f in converted.emitted.files)
            if (f.endsWith('.dart')) File(f).readAsStringSync(),
        ].join('\n');
        final innerName = p.isEven ? 'GlassCard' : 'Surface';
        final outerName = const ['PricingCard', 'PlanCard', 'TierCard', 'QuotaCard'][p % 4];
        expect(
          allProjDart,
          anyOf(contains('class $outerName extends'), contains('class _$outerName extends')),
          reason: 'Project $p must emit outer domain component $outerName',
        );
        expect(
          allProjDart,
          isNot(contains('class $innerName extends')),
          reason: 'Project $p inner wrapper $innerName must not override outer $outerName',
        );
        expect(
          allProjDart,
          isNot(contains('class _$innerName extends')),
          reason: 'Project $p inner wrapper _$innerName must not override outer $outerName',
        );
        expect(allProjDart, contains('final Widget icon;'), reason: 'Project $p must lift mandatory icon slot');
        expect(allProjDart, contains('final Widget child;'), reason: 'Project $p must lift children slot');
        expect(allProjDart, contains('final Widget? footer;'), reason: 'Project $p must lift optional footer slot');
        expect(allProjDart, contains('final VoidCallback? onSelect;'), reason: 'Project $p must lift onSelect');
        expect(allProjDart, contains('final VoidCallback? onDismiss;'), reason: 'Project $p must lift onDismiss');
        expect(allProjDart, contains('if (featured)'), reason: 'Project $p must guard optional featured badge');
        expect(allProjDart, isNot(contains('Legacy P$p')), reason: 'Project $p .filter() must prune inactive items');

        // Verify splitComponents / PackageLayout output layout contracts.
        if (mode.options.splitComponents) {
          final compDir = Directory('${pkgDir.path}/lib/src/components');
          expect(compDir.existsSync(), isTrue, reason: 'Project $p (${mode.label}) missing lib/src/components/');
          expect(
            File('${pkgDir.path}/lib/src/components/components.dart').existsSync(),
            isTrue,
            reason: 'Project $p (${mode.label}) missing components barrel',
          );
          final compDartFiles = compDir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('/components.dart'))
              .toList();
          expect(compDartFiles, isNotEmpty, reason: 'Project $p (${mode.label}) emitted no split component files');
          if (mode.options.layout == PackageLayout.flat) {
            expect(
              File('${pkgDir.path}/lib/src/components.dart').readAsStringSync(),
              contains("export 'components/components.dart';"),
              reason: 'Project $p (flat_split) missing flat components.dart re-export',
            );
          } else {
            expect(
              Directory('${pkgDir.path}/lib/src/screens').existsSync(),
              isTrue,
              reason: 'Project $p (modular_split) missing lib/src/screens/',
            );
          }
        } else {
          expect(
            File('${pkgDir.path}/lib/src/components.dart').existsSync(),
            isTrue,
            reason: 'Project $p (${mode.label}) missing single-file components.dart',
          );
          expect(
            Directory('${pkgDir.path}/lib/src/components').existsSync(),
            isFalse,
            reason: 'Project $p (${mode.label}) must not emit split components dir when splitComponents is false',
          );
        }

        // Map each emitted screen class + verified constructor callback names.
        final emitterById = {for (final e in converted.emitted.emitters) e.page.id: e};
        for (final j in pJobs) {
          final em = emitterById[j.id]!;
          final screenSrc = File('${pkgDir.path}/lib/src/${em.relativePath}').readAsStringSync();
          final selCb = j.spec.selectCallback != null && screenSrc.contains('this.${j.spec.selectCallback}')
              ? j.spec.selectCallback
              : null;
          final disCb = j.spec.dismissCallback != null && screenSrc.contains('this.${j.spec.dismissCallback}')
              ? j.spec.dismissCallback
              : null;
          if (j.spec.selectCallback != null) {
            expect(selCb, isNotNull, reason: 'Project $p screen ${j.id} dropped callback ${j.spec.selectCallback}');
          }
          expect(disCb, isNotNull, reason: 'Project $p screen ${j.id} dropped callback ${j.spec.dismissCallback}');

          resolvedScreens.add((
            pkgName: pkgName,
            alias: 'p$p',
            screenId: j.id,
            className: em.screenClass,
            selectCallback: selCb,
            dismissCallback: disCb,
            selectTapText: selCb != null ? j.spec.selectTapText : null,
            dismissTapText: disCb != null ? j.spec.dismissTapText : null,
          ));
        }

        // Opt generated package into the shared Dart pub workspace (after
        // structural checks) so all 8 packages resolve, analyze, and test
        // in a single Flutter toolchain pass.
        final pubspecFile = File('${pkgDir.path}/pubspec.yaml');
        pubspecFile.writeAsStringSync('${pubspecFile.readAsStringSync()}\nresolution: workspace\n');
        workspaceMembers.add('p$p');
        packageDeps.add(pkgName);
      }

      // Write workspace root + combined runner package.
      final runnerDir = Directory('${wsRoot.path}/runner')..createSync(recursive: true);
      File('${wsRoot.path}/pubspec.yaml').writeAsStringSync('''
name: fuzz_h5_workspace
publish_to: none
environment:
  sdk: ^3.10.0
workspace:
${[for (final m in workspaceMembers) '  - $m', '  - runner'].join('\n')}
''');
      File('${runnerDir.path}/pubspec.yaml').writeAsStringSync('''
name: fuzz_h5_runner
description: Combined test runner for Harness 5 multi-screen JSX packages.
version: 0.1.0
publish_to: none
resolution: workspace

environment:
  sdk: ^3.10.0
  flutter: ">=3.47.0"

dependencies:
  flutter:
    sdk: flutter
${[for (final dep in packageDeps) '  $dep:'].join('\n')}

dev_dependencies:
  flutter_lints: ^5.0.0
  flutter_test:
    sdk: flutter

flutter:
  uses-material-design: false
''');
      File('${runnerDir.path}/analysis_options.yaml').writeAsStringSync('''
include: package:flutter_lints/flutter.yaml
''');

      final imports = [for (var p = 0; p < 8; p++) "import 'package:fuzz_h5_p$p/fuzz_h5_p$p.dart' as p$p;"].join('\n');

      final cases = StringBuffer();
      for (final s in resolvedScreens) {
        final ctorArgs = <String>[
          if (s.selectCallback != null) '${s.selectCallback}: onSelect',
          if (s.dismissCallback != null) '${s.dismissCallback}: onDismiss',
        ].join(', ');
        final selTap = s.selectTapText == null ? 'null' : jsonEncode(s.selectTapText);
        final disTap = s.dismissTapText == null ? 'null' : jsonEncode(s.dismissTapText);
        cases.writeln(
          '  (\n'
          '    id: ${jsonEncode(s.screenId)},\n'
          '    build: (VoidCallback onSelect, VoidCallback onDismiss) => ${s.alias}.${s.className}($ctorArgs),\n'
          '    selectTap: $selTap,\n'
          '    dismissTap: $disTap,\n'
          '  ),',
        );
      }

      final runnerTest = File('${runnerDir.path}/test/fuzz_h5_live_test.dart')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
$imports

typedef _ScreenBuilder = Widget Function(VoidCallback onSelect, VoidCallback onDismiss);

void main() {
  final cases = <({String id, _ScreenBuilder build, String? selectTap, String? dismissTap})>[
${cases.toString()}  ];

  testWidgets('all 20 Harness 5 JSX screens pump cleanly and fire interactive select/dismiss callbacks', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final failures = <String>[];
    var totalSelectHits = 0;
    var totalDismissHits = 0;

    for (final c in cases) {
      // 1. Verify layout across mobile/tablet widths & 1.3x text scaling with 0 overflows.
      for (final (width, scale) in const [(390.0, 1.0), (820.0, 1.0), (390.0, 1.3)]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1.0;

        final errors = <String>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          errors.add(details.exceptionAsString().split('\\n').first);
        };
        try {
          var selectHits = 0;
          var dismissHits = 0;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(
            WidgetsApp(
              key: ValueKey('\${c.id}@\${width.toInt()}@\$scale'),
              color: const Color(0xFFFFFFFF),
              builder: (context, _) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                child: c.build(() => selectHits++, () => dismissHits++),
              ),
            ),
          );
          await tester.pump();
          final caught = tester.takeException();
          if (caught != null) {
            failures.add('\${c.id} @ \${width.toInt()}px \${scale}x threw: \$caught');
          }
          for (final err in errors) {
            failures.add('\${c.id} @ \${width.toInt()}px \${scale}x FlutterError: \$err');
          }

          // 2. At 390px 1.0x, tap the select & dismiss interactive buttons and assert callbacks fire.
          if (width == 390.0 && scale == 1.0) {
            if (c.selectTap != null) {
              final finder = find.text(c.selectTap!);
              if (finder.evaluate().isEmpty) {
                failures.add('\${c.id}: select target "\${c.selectTap}" not found');
              } else {
                await tester.ensureVisible(finder.first);
                await tester.pump();
                await tester.tap(finder.first);
                await tester.pump();
                if (selectHits == 0) {
                  failures.add('\${c.id}: tapping "\${c.selectTap}" did not fire onSelect callback');
                }
                totalSelectHits += selectHits;
              }
            }
            if (c.dismissTap != null) {
              final finder = find.text(c.dismissTap!);
              if (finder.evaluate().isEmpty) {
                failures.add('\${c.id}: dismiss target "\${c.dismissTap}" not found');
              } else {
                await tester.ensureVisible(finder.first);
                await tester.pump();
                await tester.tap(finder.first);
                await tester.pump();
                if (dismissHits == 0) {
                  failures.add('\${c.id}: tapping "\${c.dismissTap}" did not fire onDismiss callback');
                }
                totalDismissHits += dismissHits;
              }
            }
            final postTapEx = tester.takeException();
            if (postTapEx != null) {
              failures.add('\${c.id} post-tap exception: \$postTapEx');
            }
            for (final err in errors) {
              failures.add('\${c.id} post-tap FlutterError: \$err');
            }
          }
        } finally {
          FlutterError.onError = prevOnError;
        }
      }
    }

    expect(totalSelectHits, greaterThanOrEqualTo(cases.where((c) => c.selectTap != null).length));
    expect(totalDismissHits, greaterThanOrEqualTo(cases.where((c) => c.dismissTap != null).length));
    expect(failures, isEmpty, reason: 'Harness 5 failures (\${failures.length}):\\n\${failures.join('\\n')}');
  });
}
''');

      await _pubGet(runnerDir.path);
      await _analyzeClean(wsRoot.path, [...workspaceMembers, 'runner']);

      final run = await Process.run(_flutter, ['test', '--no-pub', runnerTest.path], workingDirectory: runnerDir.path);
      expect(run.exitCode, 0, reason: 'Harness 5 flutter test failed:\n${run.stdout}\n${run.stderr}');
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}
