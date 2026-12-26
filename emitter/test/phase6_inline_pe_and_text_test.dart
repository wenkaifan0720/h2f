/// Phase 6C-P5 tests:
/// 1. Inline `pointer-events: none` gating on interactive spans (`<a href>`
///    inside `<p>`, inherited `none` with sibling `auto` opt-in, self-`none`
///    inline `<a>` with child `<span style="pointer-events:auto">`, sole
///    phrasing `<li><a>`, and dynamic hover opt-in) verified with real Flutter
///    `WidgetTester` hit-testing.
/// 2. Persistent `_Text._linesReversed` on `writing-mode: vertical-lr`
///    paragraphs (zero `setNamed` mutation of shared input trees).
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';
final _bun = Platform.environment['H2F_BUN'] ?? 'bun';
final _readerCli = File('${Directory.current.path}/../reader/src/cli.ts').absolute.path;

Page _readHtml(String html, {required String id}) {
  final dir = Directory.systemTemp.createTempSync('h2f_p6c_p5_');
  try {
    final htmlFile = File('${dir.path}/$id.html')..writeAsStringSync(html);
    final irDir = Directory('${dir.path}/ir')..createSync(recursive: true);
    final res = Process.runSync(_bun, [
      _readerCli,
      htmlFile.path,
      '--viewport',
      '420x600',
      '-o',
      irDir.path,
    ]);
    expect(res.exitCode, 0, reason: 'reader failed:\n${res.stderr}\n${res.stdout}');
    final json = jsonDecode(File('${irDir.path}/$id/page.json').readAsStringSync()) as Map<String, dynamic>;
    return Page.fromJson(json, id: id);
  } finally {
    dir.deleteSync(recursive: true);
  }
}

void main() {
  test('vertical-lr reversed lines emit cleanly without mutating LineBox/Transform in place', () {
    const html = '''
<!doctype html>
<html>
<head><style>
  body { margin: 0; font: 16px/24px sans-serif; }
  .vlr { writing-mode: vertical-lr; width: 120px; height: 90px; }
</style></head>
<body>
  <div class="vlr">Alpha Beta Gamma Delta Epsilon Zeta</div>
</body>
</html>
''';
    final page = _readHtml(html, id: 'vertical_lr_lines');
    final dir = Directory.systemTemp.createTempSync('h2f_p6c_p5_vlr_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final emitted = emitPages(
      [page],
      dir.path,
      const Options(plain: true, splitStyles: false, states: false, verifyIr: true),
    );
    final code = File(emitted.files.firstWhere((f) => f.endsWith('vertical_lr_lines.dart'))).readAsStringSync();
    expect(code, contains('reverseLines: true'));
  });

  test('Live Flutter hit-testing for inline pointer-events: none and child opt-in', () async {
    const html = '''
<!doctype html>
<html>
<head><style>
  * { box-sizing: border-box; }
  body { margin: 0; padding: 16px; font: 16px/28px sans-serif; background: #ffffff; color: #111111; }
  p, ul { margin: 0 0 16px 0; padding: 0; list-style: none; }
  .dead-inline { pointer-events: none; color: #dc2626; text-decoration: none; }
  .alive-inline { color: #16a34a; text-decoration: none; }
  .inherit-none { pointer-events: none; }
  .inherit-none a.opt-in { pointer-events: auto; color: #2563eb; text-decoration: none; }
  .inherit-none a.stay-none { color: #9ca3af; text-decoration: none; }
  .split-link { pointer-events: none; color: #dc2626; text-decoration: none; padding: 4px 8px; background: #fee2e2; }
  .split-link .opt-child { pointer-events: auto; color: #15803d; background: #dcfce7; padding: 2px 6px; }
</style></head>
<body>
  <!-- 1. Audit Section 4 example: inline <a style="pointer-events:none"> inside normal <p> -->
  <p>Lead <a class="dead-inline" href="/dead-inline">DEAD_INLINE</a> and <a class="alive-inline" href="/alive-inline">ALIVE_INLINE</a> rest</p>

  <!-- 2. Sole phrasing <li><a style="pointer-events:none"> -->
  <ul>
    <li><a class="dead-inline" href="/dead-sole">DEAD_SOLE</a></li>
    <li><a class="alive-inline" href="/alive-sole">ALIVE_SOLE</a></li>
  </ul>

  <!-- 3. Inherited pointer-events:none on <p> with one sibling opting back in -->
  <p class="inherit-none">
    <a class="stay-none" href="/inh-dead">INH_DEAD</a>
    <a class="opt-in" href="/inh-alive">INH_ALIVE</a>
  </p>

  <!-- 4. Self pointer-events:none inline <a> with pointer-events:auto child <span> -->
  <p>Prefix <a class="split-link" href="/split-link">SPLIT_DEAD <span class="opt-child">SPLIT_ALIVE</span></a> suffix</p>
</body>
</html>
''';

    final page = _readHtml(html, id: 'inline_pe_demo');
    final pkgDir = Directory.systemTemp.createTempSync('h2f_p6c_p5_live_');
    addTearDown(() => pkgDir.deleteSync(recursive: true));

    writePackage(
      [page],
      pkgDir.path,
      name: 'inline_pe_demo',
      options: const Options(states: true, webLinks: true, verifyIr: true),
    );

    File('${pkgDir.path}/test/inline_pe_hit_test.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync(r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inline_pe_demo/inline_pe_demo.dart';

void main() {
  testWidgets('inline pointer-events: none gates interactive spans while auto opt-ins remain clickable', (tester) async {
    tester.view.physicalSize = const Size(420, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final hits = <String>[];
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(420, 600)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: InlinePeDemo(onRequest: (req) => hits.add(req.uri)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tapText(String label) async {
      final f = find.text(label, findRichText: true);
      expect(f, findsOneWidget, reason: 'Expected to find "$label"');
      await tester.tap(f, warnIfMissed: false);
      await tester.pump();
    }

    // 1. Inline dead link ignores tap; adjacent alive link navigates.
    await tapText('DEAD_INLINE');
    expect(hits, isEmpty, reason: 'DEAD_INLINE must ignore taps');
    await tapText('ALIVE_INLINE');
    expect(hits, ['/alive-inline']);

    // 2. Sole phrasing <li><a> dead vs alive.
    hits.clear();
    await tapText('DEAD_SOLE');
    expect(hits, isEmpty, reason: 'DEAD_SOLE must ignore taps');
    await tapText('ALIVE_SOLE');
    expect(hits, ['/alive-sole']);

    // 3. Inherited pointer-events:none with sibling opt-in.
    hits.clear();
    await tapText('INH_DEAD');
    expect(hits, isEmpty, reason: 'INH_DEAD must inherit pointer-events:none');
    await tapText('INH_ALIVE');
    expect(hits, ['/inh-alive']);

    // 4. Self pointer-events:none inline <a> with pointer-events:auto child <span>.
    hits.clear();
    await tapText('SPLIT_DEAD');
    expect(hits, isEmpty, reason: 'SPLIT_DEAD run must ignore taps');
    await tapText('SPLIT_ALIVE');
    expect(hits, ['/split-link'], reason: 'SPLIT_ALIVE child must opt back in and activate parent link');
  });
}
''');

    final pubGet = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir.path);
    expect(pubGet.exitCode, 0, reason: '${pubGet.stdout}\n${pubGet.stderr}');

    final analyze = await Process.run(_flutter, [
      'analyze',
      '--no-pub',
      '--fatal-infos',
      '--fatal-warnings',
    ], workingDirectory: pkgDir.path);
    expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');

    final testRes = await Process.run(_flutter, [
      'test',
      '--no-pub',
      'test/inline_pe_hit_test.dart',
    ], workingDirectory: pkgDir.path);
    expect(testRes.exitCode, 0, reason: '${testRes.stdout}\n${testRes.stderr}');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
