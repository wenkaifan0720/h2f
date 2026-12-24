/// Wave 19A — Property-Based Overflow & Unbounded-Constraint Fuzzer Harnesses
/// H6-D, H6-E, and H6-F.
///
/// End-to-end deterministic PRNG-seeded harnesses:
///   HTML -> bun reader/src/cli.ts -> writePackage(verifyIr: true) ->
///   flutter analyze --fatal-infos --fatal-warnings -> live flutter test
///   asserting 0 FlutterError and 0 RenderFlex/RenderTable/unbounded crashes
///   across [320, 360, 390, 820]px widths, 568px/900px heights, and
///   1.0x / 1.3x / 1.5x TextScaler.linear (both bundled fonts and Ahem).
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

String _writeSyntheticFont(
  String dir,
  String fileName, {
  int advance = 540,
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
  final chars = [for (var c = 0x20; c <= 0x7E; c++) c];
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

Future<Map<String, Page>> _readPagesBatch(
  List<({String id, String filePath})> jobs, {
  required String tempRoot,
  String viewport = '390x844',
  List<int>? widths,
}) async {
  final listFile = File('$tempRoot/pages.tsv')
    ..writeAsStringSync([for (final j in jobs) '${j.id}\t${j.filePath}'].join('\n'));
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
  expect(res.exitCode, 0, reason: 'bun reader cli batch failed:\n${res.stdout}\n${res.stderr}');

  final out = <String, Page>{};
  for (final j in jobs) {
    final pageFile = File('${irDir.path}/${j.id}/page.json');
    expect(pageFile.existsSync(), isTrue, reason: 'missing reader output for ${j.id}');
    final parsed = jsonDecode(pageFile.readAsStringSync()) as Map<String, dynamic>;
    out[j.id] = Page.fromJson(parsed, id: j.id);
  }
  return out;
}

Future<void> _runLiveOverflowHarness({
  required String harnessName,
  required String pkgName,
  required List<Page> pages,
  required List<(double, double, double)> configs,
  required Directory tmp,
}) async {
  final pkgDir = Directory('${tmp.path}/$pkgName')..createSync(recursive: true);
  final converted = writePackage(
    pages,
    pkgDir.path,
    name: pkgName,
    options: const Options(plain: true, verifyIr: true),
  );

  final screenEntries = [
    for (final em in converted.emitted.emitters) "    '${em.page.id}': () => const ${em.screenClass}(),",
  ].join('\n');
  final configEntries = [
    for (final (w, h, s) in configs) '    ($w, $h, $s),',
  ].join('\n');

  final testFile = File('${pkgDir.path}/test/overflow_stress_test.dart')
    ..createSync(recursive: true)
    ..writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$pkgName/$pkgName.dart';

void main() {
  final screens = <String, Widget Function()>{
$screenEntries
  };

  const configs = <(double, double, double)>[
$configEntries
  ];

  testWidgets('$harnessName renders with 0 errors and 0 overflows across all viewports and text scales', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var renders = 0;
    final failures = <String>[];

    for (final entry in screens.entries) {
      for (final (width, height, scale) in configs) {
        tester.view.physicalSize = Size(width, height);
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
              key: ValueKey('\${entry.key}@\${width.toInt()}x\${height.toInt()}@\$scale'),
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
            failures.add('\${entry.key} @ \${width.toInt()}x\${height.toInt()} \${scale}x threw: \$caught');
          }
          for (final err in errors) {
            failures.add('\${entry.key} @ \${width.toInt()}x\${height.toInt()} \${scale}x FlutterError: \$err');
          }
          renders++;
        } finally {
          FlutterError.onError = prevOnError;
        }
      }
    }

    expect(renders, screens.length * configs.length);
    expect(failures, isEmpty, reason: '$harnessName failures (\${failures.length}):\\n\${failures.join('\\n')}');
  });
}
''');

  var pub = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir.path);
  if (pub.exitCode != 0) {
    pub = await Process.run(_flutter, ['pub', 'get'], workingDirectory: pkgDir.path);
  }
  expect(pub.exitCode, 0, reason: '$harnessName flutter pub get failed:\n${pub.stdout}\n${pub.stderr}');

  final analyze = await Process.run(
    _flutter,
    ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
    workingDirectory: pkgDir.path,
  );
  expect(analyze.exitCode, 0, reason: '$harnessName flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');

  final run = await Process.run(_flutter, ['test', '--no-pub', testFile.path], workingDirectory: pkgDir.path);
  expect(run.exitCode, 0, reason: '$harnessName flutter test failed:\n${run.stdout}\n${run.stderr}');
}

/// Generates H6-D horizontal row overflow stress pages covering MSJSX Bug 4
/// and O-1..O-5 / O-10 across bundled and unbundled (Ahem) fonts.
String _genH6DHtml(int idx, Random rng, String? bundledFontFile) {
  final useBundled = bundledFontFile != null && idx.isEven;
  final fontFace = useBundled
      ? '@font-face { font-family: "FuzzSans"; src: url("$bundledFontFile"); font-weight: 100 900; }'
      : '';
  final fontFam = useBundled ? '"FuzzSans", sans-serif' : 'sans-serif';
  final gap = _pick(rng, const [6, 8, 12, 16]);
  final fixedW = _pick(rng, const [180, 220, 260, 310]);
  final padH = _pick(rng, const [8, 12, 16]);
  final fs = _pick(rng, const [13, 14, 16, 18]);
  final labels = const [
    'EXPRESS CHECKOUT',
    'Verified Seller Badge',
    'Add to Bag · \$149.00',
    'Instant Settlement',
    '24/7 Concierge Support',
    'FREE SHIPPING TODAY',
  ];
  final a = labels[idx % labels.length];
  final b = labels[(idx + 2) % labels.length];
  final c = labels[(idx + 4) % labels.length];

  return '''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<style>
$fontFace
* { box-sizing: border-box; }
body { margin: 0; font-family: $fontFam; font-size: ${fs}px; line-height: ${(fs * 1.4).round()}px; color: #111827; background: #f8fafc; }
.stack { display: flex; flex-direction: column; gap: 10px; padding: ${padH}px; width: 100%; }
.card { background: #fff; border: 1px solid #e2e8f0; border-radius: 10px; padding: 10px; }
.row { display: flex; flex-direction: row; align-items: center; gap: ${gap}px; }
.sb { display: flex; flex-direction: row; align-items: center; justify-content: space-between; gap: ${gap}px; }
.badge { flex-shrink: 0; white-space: nowrap; padding: 4px 10px; border-radius: 999px; background: #e0e7ff; font-weight: 700; }
.trunc { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.clamped { width: 400px; max-width: 100%; padding: 8px; background: #fef3c7; }
.hscroll { overflow-x: auto; width: 100%; }
.maxw-in-scroll { max-width: 220px; background: #dcfce7; padding: 6px; }
.fit-pill { width: fit-content; padding: 4px 10px; background: #f1f5f9; border-radius: 8px; }
.half { width: 50%; min-width: 0; flex-shrink: 1; padding: 6px; }
.pct45 { width: 45%; min-width: 0; flex-shrink: 0; padding: 4px; background: #ede9fe; }
</style>
</head>
<body>
<main class="stack">
  <!-- 1. Exhausted outer flex slot containing nested growing+rigid row (MSJSX Bug 4 / O-3) -->
  <section class="card row">
    <div style="width:${fixedW}px;height:32px;flex-shrink:0;background:#dbeafe"></div>
    <div class="row" style="min-width:0;flex:1 1 auto">
      <div class="trunc" style="flex:1 1 0">$a</div>
      <span class="badge">$b</span>
    </div>
  </section>

  <!-- 2. Clamped w-[400px] max-w-full container (O-5) -->
  <section class="clamped sb">
    <span class="badge">$a</span>
    <div style="flex:1 1 0;min-width:0">$b</div>
    <span class="badge">$c</span>
  </section>

  <!-- 3. max-width: 220px row nested inside overflow-x: auto (O-4) -->
  <section class="hscroll">
    <div class="maxw-in-scroll sb">
      <span class="trunc" style="flex:1 1 auto">$a</span>
      <span class="badge">$b</span>
    </div>
  </section>

  <!-- 4. Compound rigid sibling (<span><svg/> Label</span>) beside truncated label (O-2 / O-3) -->
  <section class="card sb">
    <span class="trunc" style="padding:0 16px">$a $b</span>
    <span style="flex-shrink:0;white-space:nowrap;display:inline-flex;align-items:center;gap:4px">
      <svg width="14" height="14" viewBox="0 0 14 14"><circle cx="7" cy="7" r="6" fill="#f59e0b"/></svg>
      <span>4.98 · $c</span>
    </span>
  </section>

  <!-- 5. Multi-shrink row without known ancestor room inside table-cell (O-1 / O-3) -->
  <table style="width:100%;border-collapse:collapse">
    <tr>
      <td style="padding:6px;border:1px solid #cbd5e1">
        <div class="sb">
          <span>$a</span>
          <span>$b</span>
          <span>$c</span>
        </div>
      </td>
      <td style="padding:6px;border:1px solid #cbd5e1;white-space:nowrap">$c</td>
    </tr>
  </table>

  <!-- 6. squeezedShares (50% + 50%) containing wide fixed inner box (O-3) -->
  <section class="card row" style="gap:0">
    <div class="half"><div style="width:210px;height:18px;background:#bbf7d0"></div></div>
    <div class="half"><div style="width:210px;height:18px;background:#fecaca"></div></div>
  </section>

  <!-- 7. gappedFits (45% + 45% + 20px gap) tested at 320px floor (O-5) -->
  <section class="card row" style="gap:20px">
    <div class="pct45">$a</div>
    <div class="pct45">$b</div>
  </section>

  <!-- 8. width: fit-content multi-word badges inside flex row (O-10) -->
  <section class="card row">
    <div class="fit-pill">$a</div>
    <div class="fit-pill">$b</div>
    <div class="fit-pill">$c</div>
  </section>
</main>
</body>
</html>
''';
}

/// Generates H6-E vertical 1.3x / 1.5x fixed-height Row / Column / Grid overflow
/// stress pages covering O-6 and O-7.
String _genH6EHtml(int idx, Random rng, String? bundledFontFile) {
  final useBundled = bundledFontFile != null && idx.isEven;
  final fontFace = useBundled
      ? '@font-face { font-family: "FuzzSans"; src: url("$bundledFontFile"); font-weight: 100 900; }'
      : '';
  final fontFam = useBundled ? '"FuzzSans", sans-serif' : 'sans-serif';
  final btnH = _pick(rng, const [32, 36, 40, 44]);
  final rowH = _pick(rng, const [44, 48, 56]);
  final cardH = _pick(rng, const [110, 130, 150]);
  final fs = _pick(rng, const [14, 16, 18]);

  return '''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<style>
$fontFace
* { box-sizing: border-box; }
body { margin: 0; font-family: $fontFam; font-size: ${fs}px; line-height: ${(fs * 1.4).round()}px; color: #0f172a; background: #f8fafc; }
.shell { display: flex; flex-direction: column; min-height: 100vh; gap: 10px; padding: 10px; }
.navbar { display: flex; flex-direction: row; align-items: center; justify-content: space-between; height: ${rowH}px; padding: 0 12px; background: #fff; border: 1px solid #e2e8f0; border-radius: 10px; }
.btn { display: flex; align-items: center; justify-content: center; height: ${btnH}px; padding: 0 14px; background: #2563eb; color: #fff; border-radius: 8px; font-weight: 700; text-transform: uppercase; }
.aligned-col { display: flex; flex-direction: column; gap: 2px; }
.fixed-grid { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 8px; height: ${rowH}px; background: #fff; border: 1px solid #e2e8f0; padding: 6px; align-items: center; }
.fixed-card { display: flex; flex-direction: column; height: ${cardH}px; padding: 10px; gap: 6px; background: #fff; border: 1px solid #e2e8f0; border-radius: 10px; }
.pct-shell { height: ${cardH}px; }
.pct-col { display: flex; flex-direction: column; height: 100%; gap: 6px; padding: 8px; background: #fff; border: 1px solid #e2e8f0; }
.scroll-col { display: flex; flex-direction: column; height: 140px; gap: 6px; padding: 8px; background: #fff; border: 1px solid #e2e8f0; }
.scroll-body { overflow-y: auto; min-height: 0; flex-shrink: 1; }
.vh-shell { display: flex; flex-direction: column; height: 100vh; max-height: 480px; gap: 8px; padding: 10px; background: #eef2ff; }
</style>
</head>
<body>
<div class="shell">
  <!-- 1. Fixed-height navbar with nested horizontal flex row + non-stretched stacked column (O-6) -->
  <header class="navbar">
    <div style="display:flex;align-items:center;gap:6px">
      <svg width="18" height="18" viewBox="0 0 18 18"><rect width="18" height="18" rx="4" fill="#2563eb"/></svg>
      <span>Workspace Title $idx</span>
    </div>
    <div class="aligned-col">
      <strong style="font-size:13px;line-height:18px">ACCOUNT STATUS</strong>
      <span style="font-size:12px;line-height:16px">Active Enterprise Tier</span>
    </div>
  </header>

  <!-- 2. Fixed-height button with bare text run (O-6) -->
  <div class="btn">CONFIRM ORDER #$idx</div>

  <!-- 3. Fixed-height 3-column CSS Grid with wrapping labels (O-6) -->
  <section class="fixed-grid">
    <div>Quarterly Revenue Summary</div>
    <div>Active Subscribers Count</div>
    <div>Net Retention Rate</div>
  </section>

  <!-- 4. Fixed-height column with bold uppercase wrapping text + growing spacer (O-7) -->
  <section class="fixed-card">
    <div style="font-weight:700;text-transform:uppercase">MONTHLY SETTLEMENT RECONCILIATION REPORT #$idx</div>
    <div style="flex:1 1 0;min-height:0"></div>
    <div style="font-weight:600">Updated 2 minutes ago by Operations</div>
  </section>

  <!-- 5. height: 100% column inside fixed-height parent with growing item (O-7 tightH) -->
  <section class="pct-shell">
    <div class="pct-col">
      <div style="font-weight:700">PRIMARY PORTFOLIO ALLOCATION SUMMARY</div>
      <div style="flex:1 1 0;min-height:0">Details</div>
      <div>FOOTER SUMMARY METRICS BAR</div>
    </div>
  </section>

  <!-- 6. shortens flex column (rigid headers/footers + scrollable body) (O-7) -->
  <section class="scroll-col">
    <div style="font-weight:700;text-transform:uppercase">RECENT ACTIVITY STREAM HEADER FOR WORKSPACE #$idx</div>
    <div class="scroll-body">
      <p style="margin:0">Row 1 item details</p>
      <p style="margin:0">Row 2 item details</p>
      <p style="margin:0">Row 3 item details</p>
      <p style="margin:0">Row 4 item details</p>
    </div>
    <div style="font-weight:700">SHOWING ALL TRANSACTIONS IN CURRENT CYCLE</div>
  </section>

  <!-- 7. height: 100vh shell tested at 568px mobile height (O-7) -->
  <section class="vh-shell">
    <div style="font-weight:700;font-size:18px;line-height:24px">APP SHELL HEADER NAVIGATION BAR $idx</div>
    <div style="font-size:15px;line-height:22px">Secondary toolbar summary text that wraps cleanly at 1.5x scale on compact phones</div>
    <div style="flex:1 1 0;min-height:0;overflow-y:auto">Main scroll content</div>
    <div style="font-weight:700;font-size:15px;line-height:22px">STICKY BOTTOM ACTION BAR SUMMARY</div>
  </section>
</div>
</body>
</html>
''';
}

/// Generates H6-F Table + Grid + Dual-Axis Scroll unbounded-constraint stress
/// pages covering O-8, O-9, and O-10.
String _genH6FHtml(int idx, Random rng, String? bundledFontFile) {
  final useBundled = bundledFontFile != null && idx.isEven;
  final fontFace = useBundled
      ? '@font-face { font-family: "FuzzSans"; src: url("$bundledFontFile"); font-weight: 100 900; }'
      : '';
  final fontFam = useBundled ? '"FuzzSans", sans-serif' : 'sans-serif';
  final tblLayout = idx.isEven ? 'fixed' : 'auto';
  final colW = _pick(rng, const [90, 120, 150, 180]);
  final gridCols = _pick(rng, const [2, 3, 4]);
  final overSpan = gridCols + 2;

  return '''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<style>
$fontFace
* { box-sizing: border-box; }
body { margin: 0; font-family: $fontFam; font-size: 14px; line-height: 20px; color: #111827; background: #f8fafc; }
.page { display: flex; flex-direction: column; gap: 12px; padding: 10px; width: 100%; }
.box { background: #fff; border: 1px solid #cbd5e1; border-radius: 8px; padding: 8px; }
table { border-collapse: collapse; }
td, th { border: 1px solid #cbd5e1; padding: 6px 8px; text-align: left; }
</style>
</head>
<body>
<main class="page">
  <!-- 1. Table with fixed px column wider than narrow content at 1.5x, non-scrolling parent (O-8) -->
  <section class="box">
    <table style="width:100%;table-layout:$tblLayout">
      <thead>
        <tr>
          <th style="width:${colW}px">Instrument Identifier #$idx</th>
          <th style="width:${colW}px">Settlement Amount</th>
          <th>Counterparty Region</th>
          <th>Status</th>
        </tr>
      </thead>
      <tbody>
        <tr>
          <td style="width:${colW}px">INST-2026-00$idx</td>
          <td style="width:${colW}px">\$1,240,890.00</td>
          <td>APAC Clearing</td>
          <td>Confirmed</td>
        </tr>
      </tbody>
    </table>
  </section>

  <!-- 2. Wide Table inside overflow-x: auto horizontal scroller (O-9 / O-10 unbounded Table hazard) -->
  <section class="box" style="overflow-x:auto;overflow-y:visible;width:100%">
    <table style="width:100%;min-width:640px;table-layout:fixed">
      <tr>
        <th style="width:160px">Column Alpha</th>
        <th style="width:160px">Column Beta</th>
        <th style="width:160px">Column Gamma</th>
        <th style="width:160px">Column Delta</th>
      </tr>
      <tr>
        <td>Value A$idx</td>
        <td>Value B$idx</td>
        <td>Value C$idx</td>
        <td>Value D$idx</td>
      </tr>
    </table>
  </section>

  <!-- 3. Dual-axis overflow: auto with both wide AND tall children (O-9) -->
  <section class="box" style="overflow:auto;width:100%;height:140px">
    <div style="display:flex;flex-direction:column;gap:8px;width:620px">
      <div style="display:flex;gap:12px">
        <div style="width:200px;height:60px;background:#dbeafe;flex-shrink:0">Wide Block 1</div>
        <div style="width:200px;height:60px;background:#dcfce7;flex-shrink:0">Wide Block 2</div>
        <div style="width:200px;height:60px;background:#fef3c7;flex-shrink:0">Wide Block 3</div>
      </div>
      <div style="width:600px;height:140px;background:#f3e8ff">Tall Bottom Panel $idx</div>
    </div>
  </section>

  <!-- 4. Horizontal overflow-x: auto containing FractionallySizedBox / Column(stretch) / Wrap (O-9 / O-10) -->
  <section class="box" style="overflow-x:auto;overflow-y:visible;width:100%">
    <div style="display:flex;flex-direction:row;gap:10px">
      <div style="width:50%;min-width:140px;flex-shrink:0;background:#fee2e2;padding:6px">Fractional Child</div>
      <div style="display:flex;flex-direction:column;align-items:stretch;flex-shrink:0;background:#e0f2fe;padding:6px">
        <span>Stretched Col Line 1</span>
        <span>Stretched Col Line 2</span>
      </div>
      <div style="display:flex;flex-wrap:wrap;gap:6px;flex-shrink:0;background:#f0fdf4;padding:6px">
        <div style="display:flex;gap:4px"><span style="flex:1 1 0">Wrapped</span><span>Chip</span></div>
      </div>
    </div>
  </section>

  <!-- 5. CSS Grid with over-spanning cell (span > cols) and wide fixed tracks + gaps (O-9 negative EdgeInsets/width guard) -->
  <section class="box" style="display:grid;grid-template-columns:repeat($gridCols, 1fr);column-gap:16px;row-gap:8px">
    <div style="grid-column:span $overSpan;background:#ede9fe;padding:6px">Over-spanning banner cell #$idx</div>
    <div style="background:#f1f5f9;padding:6px">Cell 1</div>
    <div style="background:#f1f5f9;padding:6px">Cell 2</div>
  </section>

  <section class="box" style="display:grid;grid-template-columns:180px 180px 1fr;column-gap:16px">
    <div style="background:#fef9c3;padding:6px">Fixed 180</div>
    <div style="background:#fef9c3;padding:6px">Fixed 180</div>
    <div style="background:#dcfce7;padding:6px">Remaining 1fr</div>
  </section>
</main>
</body>
</html>
''';
}

void main() {
  group('Harness 6D: 1.0x/1.3x/1.5x Horizontal Row Overflow Stress (320/360/390/820px + Ahem)', () {
    test('8 randomized H6-D pages render with 0 errors and 0 overflows', () async {
      final rng = Random(0x19A006D);
      final tmp = Directory.systemTemp.createTempSync('h2f_fuzz_h6d_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final htmlDir = Directory('${tmp.path}/html')..createSync(recursive: true);
      final fontPath = _writeSyntheticFont('${tmp.path}/fonts', 'FuzzSans.ttf', advance: 540, wght: (100, 400, 900));
      final jobs = <({String id, String filePath})>[];
      for (var i = 0; i < 8; i++) {
        final f = File('${htmlDir.path}/h6d_$i.html')..writeAsStringSync(_genH6DHtml(i, rng, fontPath));
        jobs.add((id: 'h6d_$i', filePath: f.path));
      }

      final pageMap = await _readPagesBatch(jobs, tempRoot: tmp.path, widths: const [390, 820]);
      final pages = [for (final j in jobs) pageMap[j.id]!];

      await _runLiveOverflowHarness(
        harnessName: 'H6-D',
        pkgName: 'fuzz_h6d',
        pages: pages,
        configs: const [
          (320, 844, 1.0),
          (360, 844, 1.0),
          (390, 844, 1.0),
          (820, 900, 1.0),
          (320, 844, 1.3),
          (390, 844, 1.3),
          (320, 844, 1.5),
          (390, 844, 1.5),
          (820, 900, 1.5),
        ],
        tmp: tmp,
      );
    }, timeout: const Timeout(Duration(minutes: 4)));
  });

  group('Harness 6E: 1.3x/1.5x Fixed-Height Row/Column/Grid Vertical Overflow Stress', () {
    test('8 randomized H6-E pages render with 0 errors and 0 vertical overflows', () async {
      final rng = Random(0x19A006E);
      final tmp = Directory.systemTemp.createTempSync('h2f_fuzz_h6e_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final htmlDir = Directory('${tmp.path}/html')..createSync(recursive: true);
      final fontPath = _writeSyntheticFont('${tmp.path}/fonts', 'FuzzSans.ttf', advance: 540, wght: (100, 400, 900));
      final jobs = <({String id, String filePath})>[];
      for (var i = 0; i < 8; i++) {
        final f = File('${htmlDir.path}/h6e_$i.html')..writeAsStringSync(_genH6EHtml(i, rng, fontPath));
        jobs.add((id: 'h6e_$i', filePath: f.path));
      }

      final pageMap = await _readPagesBatch(jobs, tempRoot: tmp.path, widths: const [390, 820]);
      final pages = [for (final j in jobs) pageMap[j.id]!];

      await _runLiveOverflowHarness(
        harnessName: 'H6-E',
        pkgName: 'fuzz_h6e',
        pages: pages,
        configs: const [
          (320, 568, 1.0),
          (390, 844, 1.0),
          (820, 900, 1.0),
          (320, 568, 1.3),
          (390, 844, 1.3),
          (320, 568, 1.5),
          (390, 844, 1.5),
          (820, 900, 1.5),
        ],
        tmp: tmp,
      );
    }, timeout: const Timeout(Duration(minutes: 4)));
  });

  group('Harness 6F: Table + Grid + Dual-Axis Scroll Unbounded-Constraint Stress', () {
    test('8 randomized H6-F pages render with 0 errors and 0 unbounded-constraint crashes', () async {
      final rng = Random(0x19A006F);
      final tmp = Directory.systemTemp.createTempSync('h2f_fuzz_h6f_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final htmlDir = Directory('${tmp.path}/html')..createSync(recursive: true);
      final fontPath = _writeSyntheticFont('${tmp.path}/fonts', 'FuzzSans.ttf', advance: 540, wght: (100, 400, 900));
      final jobs = <({String id, String filePath})>[];
      for (var i = 0; i < 8; i++) {
        final f = File('${htmlDir.path}/h6f_$i.html')..writeAsStringSync(_genH6FHtml(i, rng, fontPath));
        jobs.add((id: 'h6f_$i', filePath: f.path));
      }

      final pageMap = await _readPagesBatch(jobs, tempRoot: tmp.path, widths: const [390, 820]);
      final pages = [for (final j in jobs) pageMap[j.id]!];

      await _runLiveOverflowHarness(
        harnessName: 'H6-F',
        pkgName: 'fuzz_h6f',
        pages: pages,
        configs: const [
          (320, 844, 1.0),
          (360, 844, 1.0),
          (390, 844, 1.0),
          (820, 900, 1.0),
          (320, 844, 1.3),
          (390, 844, 1.3),
          (320, 844, 1.5),
          (390, 844, 1.5),
          (820, 900, 1.5),
        ],
        tmp: tmp,
      );
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}
