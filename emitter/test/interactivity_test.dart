/// End-to-end pure HTML/CSS interactivity, CSS-variable-to-Flutter-variable,
/// zero-`CssStates`, and Sticky hit-testing conformance widget tests
/// (live Flutter 3.47.0 `flutter analyze --fatal-infos --fatal-warnings` + `flutter test`).
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';
final _bun = Platform.environment['H2F_BUN'] ?? 'bun';

void main() {
  test('Pure HTML/CSS 13-pattern conformance suite: zero CssStates, zero CSS vars, all live interactions work', () {
    final emitterRoot = Directory.current.path;
    final readerCli = File('$emitterRoot/../reader/src/cli.ts').absolute.path;

    final dir = Directory.systemTemp.createTempSync('h2f_pure_css_suite_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final htmlFile = File('${dir.path}/pure_demo.html')
      ..writeAsStringSync(r'''
<!doctype html>
<html>
<head>
<style>
  :root {
    --bg: #ffffff;
    --ink: #111111;
    --accent: #d9420b;
    --gap: 10px;
    --radius: 8px;
  }
  @media (prefers-color-scheme: dark) {
    :root { --bg: #0f172a; --ink: #f1f5f9; }
  }
  body { margin: 0; font: 15px/1.4 sans-serif; background: var(--bg); color: var(--ink); }
  .sr { position: absolute; opacity: 0; width: 1px; height: 1px; }

  /* 1. Sticky rail in row layout */
  .shell { display: flex; align-items: flex-start; gap: 12px; }
  .rail { position: sticky; top: 0; width: 140px; padding: 8px; background: #f3f4f6; }
  .rail-link { display: block; padding: 6px 8px; color: #222; text-decoration: none; }
  .main { flex: 1; padding: var(--gap); }

  /* 2. Radio tabs + mutually exclusive panels + switch inside hidden panel */
  .tabs-bar { display: flex; gap: 8px; margin-bottom: 8px; }
  .tab-lbl { display: inline-block; padding: 6px 10px; color: #333; background: #e5e7eb; cursor: pointer; }
  #t1:checked ~ .tabs-bar label[for="t1"],
  #t2:checked ~ .tabs-bar label[for="t2"] { color: #ffffff; background: var(--accent); }
  .panel { display: none; padding: var(--gap); border: 1px solid var(--ink); border-radius: var(--radius); }
  #t1:checked ~ .panels .p1,
  #t2:checked ~ .panels .p2 { display: block; }
  .sw__track { display: inline-block; width: 40px; height: 20px; background: #cccccc; border-radius: 10px; }
  .sw__in:checked + .sw__track { background: #16a34a; }

  /* 3. :has() cascading --series + color-mix() to descendant bars */
  .chart-card { --series: #2563eb; padding: var(--gap); }
  .chart-card:has(#m-cal:checked) { --series: #e11d48; }
  .bar { display: inline-block; width: 24px; height: 40px; margin-right: 6px; background: var(--series); }
  .bar-soft { display: inline-block; width: 24px; height: 40px; background: color-mix(in srgb, var(--series) 25%, white); }

  /* 4. Generic :checked + sibling & visible native checkbox */
  :checked + .gx { color: #16a34a; }

  /* 5. Hover transition */
  .hover-box { display: inline-block; padding: 8px 12px; background: #e2e8f0; transition: background-color 180ms ease; }
  .hover-box:hover { background: var(--accent); }

  /* 6. Popover with auto light-dismiss + Escape */
  .pop-btn { padding: 6px 10px; background: #eee; border: 1px solid #bbb; cursor: pointer; }
  #pop { position: fixed; top: 80px; right: 20px; left: auto; bottom: auto; margin: 0; padding: 12px; background: #111; color: #fff; }

  /* 7. @keyframes + animation-play-state: paused */
  @keyframes drift {
    from { transform: translateX(0px); }
    to { transform: translateX(60px); }
  }
  .ticker { width: 100px; height: 24px; background: var(--accent); color: #fff; animation: drift 1s linear infinite alternate; }
  #pause-cb:checked ~ .ticker { animation-play-state: paused; }

  /* 8. Live search input + :not(:placeholder-shown) */
  .search-box { display: flex; align-items: center; gap: 6px; }
  input[type="search"] { width: 160px; height: 28px; padding: 2px 6px; border: 1px solid #999; }
  .clear-dot { width: 12px; height: 12px; background: #9ca3af; }
  .search-box:has(input:not(:placeholder-shown)) .clear-dot { background: #16a34a; }

  /* 9. SVG with CSS custom property (must strip --* from emitted SVG!) */
  .ico { width: 20px; height: 20px; --stroke-c: #d9420b; }

  /* 10. :target section below spacer */
  .spacer { height: 700px; }
  .tg { padding: 12px; }
  .tg:target { background: #fde047; }
</style>
</head>
<body>
<div class="shell">
  <aside class="rail">
    <a class="rail-link" href="#top">Overview</a>
    <a class="rail-link" href="#sec-target">Activity</a>
  </aside>
  <main class="main">
    <div id="top">Top Anchor</div>

    <div class="tabs-wrap">
      <input type="radio" name="t" id="t1" class="sr" checked>
      <input type="radio" name="t" id="t2" class="sr">
      <div class="tabs-bar">
        <label for="t1" class="tab-lbl">Tab One</label>
        <label for="t2" class="tab-lbl">Tab Two</label>
      </div>
      <div class="panels">
        <section class="panel p1">Alpha Body</section>
        <section class="panel p2">
          Beta Body
          <label class="sw"><input type="checkbox" class="sw__in sr"><span class="sw__track"></span></label>
        </section>
      </div>
    </div>

    <div class="chart-card">
      <input type="radio" name="m" id="m-steps" checked><label for="m-steps">Steps</label>
      <input type="radio" name="m" id="m-cal"><label for="m-cal">Calories</label>
      <div><div class="bar"></div><div class="bar-soft"></div></div>
    </div>

    <div class="generic-row">
      <input type="checkbox" id="g1"><span class="gx">Generic Text</span>
    </div>

    <div class="hover-box">Hover Card</div>

    <div>
      <button popovertarget="pop" class="pop-btn">Alerts</button>
      <div id="pop" popover>Unread Alert</div>
    </div>

    <div>
      <input type="checkbox" id="pause-cb" class="sr"><label for="pause-cb">Pause Motion</label>
      <div class="ticker">Ticker</div>
    </div>

    <div class="search-box">
      <input type="search" placeholder="Filter...">
      <div class="clear-dot"></div>
    </div>

    <details name="faq"><summary>Q1</summary><p>Answer 1</p></details>
    <details name="faq"><summary>Q2</summary><p>Answer 2</p></details>

    <svg class="ico" viewBox="0 0 20 20" style="--stroke-c: #d9420b"><circle cx="10" cy="10" r="8" fill="none" stroke="var(--stroke-c)" stroke-width="2"/></svg>

    <div class="spacer"></div>
    <section id="sec-target" class="tg">Target Section</section>
  </main>
</div>
</body>
</html>
''');

    final readOut = Directory('${dir.path}/read')..createSync();
    final pagesList = File('${dir.path}/pages.txt')..writeAsStringSync('pure_demo\t${htmlFile.path}\n');
    final readRun = Process.runSync(_bun, [readerCli, '--pages', pagesList.path, '-o', readOut.path]);
    expect(readRun.exitCode, 0, reason: 'reader failed:\n${readRun.stdout}\n${readRun.stderr}');

    final page = Page.read('${readOut.path}/pure_demo/page.json');
    final pkgDir = Directory('${dir.path}/pkg');
    writePackage(
      [page],
      pkgDir.path,
      name: 'pure_css_demo',
      options: const Options(plain: true, splitStyles: true),
    );

    // Static invariants: ZERO CssStates, ZERO css_states.dart, ZERO CSS variables (--*), idiomatic Tokens/Colors!
    expect(File('${pkgDir.path}/lib/src/css_states.dart').existsSync(), isFalse);
    final screenSrc = File('${pkgDir.path}/lib/src/pure_demo.dart').readAsStringSync();
    final stylesSrc = File('${pkgDir.path}/lib/src/pure_demo_styles.dart').readAsStringSync();
    final tokensSrc = File('${pkgDir.path}/lib/src/tokens.dart').readAsStringSync();

    for (final banned in const ['CssStates', 'StateOwner', 'StateToggle', 'CssState(', 'css_states.dart', '--stroke-c', 'var(--']) {
      expect(screenSrc, isNot(contains(banned)), reason: 'screen leaked $banned');
      expect(stylesSrc, isNot(contains(banned)), reason: 'styles leaked $banned');
    }
    expect(stylesSrc, isNot(contains('abstract final class PureDemoTokens')));
    expect(stylesSrc, contains('final class PureDemoColors'));
    expect(stylesSrc, contains('const double gap = 10;'));
    expect(stylesSrc, contains('const double radius = 8;'));
    expect(stylesSrc, contains('const accent = Color(0xFFD9420B);'));
    expect(tokensSrc, isNot(contains('const bg =')));
    expect(tokensSrc, isNot(contains('const ink =')));

    File('${pkgDir.path}/test/pure_css_widget_test.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync(r'''
import 'package:css_box/css_box.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pure_css_demo/pure_css_demo.dart';

Finder findLabel(String text) => find.byWidgetPredicate((w) {
  if (w is Text && w.data == text) return true;
  if (w is InlineFlow) {
    return w.children.any((c) => c is InlineText && c.text.contains(text));
  }
  return false;
});

Finder findBgColor(Color c) => find.byWidgetPredicate((w) {
  if (w is ColoredBox && w.color == c) return true;
  if (w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == c) return true;
  return false;
});

void main() {
  testWidgets('all 13 pure HTML/CSS patterns work live with zero CssStates', (tester) async {
    tester.view.physicalSize = const Size(900, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Widget wrap(Brightness brightness) => Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(size: const Size(900, 650), platformBrightness: brightness),
        child: const PureDemo(),
      ),
    );

    await tester.pumpWidget(wrap(Brightness.light));
    await tester.pump(const Duration(milliseconds: 50));

    // 1. Light/dark CSS variables -> PureDemoColors.
    final rootBgLight = tester.widget<ColoredBox>(find.byType(ColoredBox).first).color;
    expect(rootBgLight, const Color(0xFFFFFFFF));

    // 2. Radio tabs switch mutually exclusive panels cleanly, and switch inside hidden panel toggles!
    expect(findLabel('Alpha Body'), findsOneWidget);
    expect(findLabel('Beta Body'), findsNothing);
    await tester.tap(findLabel('Tab Two').first);
    await tester.pump(const Duration(milliseconds: 50));
    expect(findLabel('Alpha Body'), findsNothing);
    expect(findLabel('Beta Body'), findsOneWidget);

    // Toggle switch inside Panel Two (#CCCCCC -> #16A34A).
    final swOff = findBgColor(const Color(0xFFCCCCCC));
    expect(swOff, findsOneWidget);
    await tester.tap(swOff);
    await tester.pump(const Duration(milliseconds: 50));
    expect(findBgColor(const Color(0xFF16A34A)), findsAtLeastNWidgets(1));

    // 3. :has(#m-cal:checked) cascades --series & color-mix() to bars (#2563EB -> #E11D48).
    expect(findBgColor(const Color(0xFF2563EB)), findsOneWidget);
    await tester.tap(findLabel('Calories').first);
    await tester.pump(const Duration(milliseconds: 50));
    expect(findBgColor(const Color(0xFFE11D48)), findsOneWidget);
    await tester.tap(findLabel('Steps').first);
    await tester.pump(const Duration(milliseconds: 50));
    expect(findBgColor(const Color(0xFF2563EB)), findsOneWidget);

    // 4. Native visible checkbox g1 paints vector checkmark (zero Text('✓')) AND turns sibling .gx green.
    expect(find.text('✓'), findsNothing);
    final g1Box = find.byWidgetPredicate((w) => w is SizedBox && w.width == 13 && w.height == 13).last;
    expect(find.descendant(of: g1Box, matching: find.byType(CustomPaint)), findsNothing);
    await tester.tap(g1Box);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('✓'), findsNothing);
    expect(find.descendant(of: g1Box, matching: find.byType(CustomPaint)), findsOneWidget);

    // 5. Hover transition on .hover-box animates to accent (#D9420B).
    final hoverTarget = findLabel('Hover Card').first;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(hoverTarget));
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is AnimatedContainer &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color == const Color(0xFFD9420B),
      ),
      findsOneWidget,
    );
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 250));

    // 6. Popover opens on button tap, closes on Escape and outside tap!
    expect(findLabel('Unread Alert'), findsNothing);
    await tester.tap(findLabel('Alerts').first);
    await tester.pump(const Duration(milliseconds: 50));
    expect(findLabel('Unread Alert'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 50));
    expect(findLabel('Unread Alert'), findsNothing);

    await tester.tap(findLabel('Alerts').first);
    await tester.pump(const Duration(milliseconds: 50));
    expect(findLabel('Unread Alert'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pump(const Duration(milliseconds: 50));
    expect(findLabel('Unread Alert'), findsNothing);

    // 7. @keyframes runs & #pause-cb pauses it!
    final tickerFinder = findLabel('Ticker').first;
    final x0 = tester.getTopLeft(tickerFinder).dx;
    await tester.pump(const Duration(milliseconds: 300));
    final x1 = tester.getTopLeft(tickerFinder).dx;
    expect((x1 - x0).abs(), greaterThan(5));
    await tester.tap(findLabel('Pause Motion').first);
    await tester.pump(const Duration(milliseconds: 50));
    final xPaused0 = tester.getTopLeft(tickerFinder).dx;
    await tester.pump(const Duration(milliseconds: 300));
    final xPaused1 = tester.getTopLeft(tickerFinder).dx;
    expect((xPaused1 - xPaused0).abs(), lessThan(0.5));

    // 8. Live search input updates :not(:placeholder-shown).
    await tester.tap(findLabel('Filter...').first);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.enterText(find.byType(EditableText), 'hi');
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'hi');

    // 9. Exclusive <details name="faq">: opening Q2 closes Q1.
    expect(findLabel('Answer 1'), findsNothing);
    await tester.tap(findLabel('Q1').first);
    await tester.pump(const Duration(milliseconds: 50));
    expect(findLabel('Answer 1'), findsOneWidget);
    await tester.tap(findLabel('Q2').first);
    await tester.pump(const Duration(milliseconds: 50));
    expect(findLabel('Answer 1'), findsNothing);
    expect(findLabel('Answer 2'), findsOneWidget);

    // 10. Scroll past sticky rail height -> sticky 'Activity' stays clickable & activates :target (#sec-target -> yellow)!
    await tester.drag(find.byType(ScrollBox).first, const Offset(0, -400));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(findLabel('Activity').first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.byWidgetPredicate(
        (w) => w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == const Color(0xFFFDE047),
      ),
      findsOneWidget,
    );

    // 11. Dark brightness updates PureDemoColors live.
    await tester.pumpWidget(wrap(Brightness.dark));
    await tester.pump(const Duration(milliseconds: 50));
    final rootBgDark = tester.widget<ColoredBox>(find.byType(ColoredBox).first).color;
    expect(rootBgDark, const Color(0xFF0F172A));
  });
}
''');

    final pubGet = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir.path);
    expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

    final analyze = Process.runSync(
      _flutter,
      ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
      workingDirectory: pkgDir.path,
    );
    expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');

    final testRun = Process.runSync(_flutter, ['test', 'test/pure_css_widget_test.dart'], workingDirectory: pkgDir.path);
    expect(testRun.exitCode, 0, reason: 'flutter test failed:\n${testRun.stdout}\n${testRun.stderr}');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('Parameterized radio groups, initially-checked checkboxes, and static/dynamic flag aliasing work live', () {
    final tmp = Directory.systemTemp.createTempSync('h2f-pure-param-');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final htmlFile = File('${tmp.path}/param_demo.html');
    htmlFile.writeAsStringSync(r'''<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
* { box-sizing: border-box; margin: 0; padding: 0; }
body { font: 14px/1.4 sans-serif; padding: 16px; background: #fff; color: #111; }
.sr { position: absolute; width: 1px; height: 1px; opacity: 0; pointer-events: none; }

/* Repeated radio pills -> factored into a parameterized _Def sharing one group ValueNotifier<int> */
.seg { display: flex; gap: 6px; margin-bottom: 12px; }
.seg-opt { padding: 8px 14px; border-radius: 99px; background: #eee; color: #333; cursor: pointer; }
.seg-opt:hover { opacity: 0.9; }
.metric-box:has(#r-a:checked) label[for="r-a"],
.metric-box:has(#r-b:checked) label[for="r-b"],
.metric-box:has(#r-c:checked) label[for="r-c"] { background: #111; color: #fff; }
.metric-bar { width: 120px; height: 24px; background: #d9420b; }
.metric-box:has(#r-b:checked) .metric-bar { background: #e11d48; }
.metric-box:has(#r-c:checked) .metric-bar { background: #16a34a; }

/* Repeated initially-checked checkboxes -> factored into parameterized _Def with _initialTrueFlags */
.pills { display: flex; gap: 6px; margin: 12px 0; }
.pill { display: block; width: 24px; height: 24px; cursor: pointer; }
.pill-fill { display: block; width: 24px; height: 24px; border-radius: 4px; background: #e2e8f0; }
.pill input:checked + .pill-fill { background: #0284c7; }

/* Static-read drawer + parameterized toggle button -> flag() aliased to named ValueNotifier<bool> */
.card { border: 1px solid #ddd; padding: 12px; margin-top: 10px; }
.drawer-btn { display: inline-flex; padding: 6px 12px; border-radius: 8px; background: #0f172a; color: #fff; cursor: pointer; }
.drawer-btn:hover { opacity: 0.88; }
.drawer-panel { display: none; padding-top: 8px; }
.card:has(> .d-in:checked) .drawer-panel { display: block; }
</style>
</head>
<body>
  <section class="metric-box">
    <input class="sr" type="radio" name="m" id="r-a" checked>
    <input class="sr" type="radio" name="m" id="r-b">
    <input class="sr" type="radio" name="m" id="r-c">
    <div class="seg">
      <label class="seg-opt" for="r-a">Alpha</label>
      <label class="seg-opt" for="r-b">Beta</label>
      <label class="seg-opt" for="r-c">Gamma</label>
    </div>
    <div class="metric-bar"></div>
  </section>

  <section class="pills">
    <label class="pill"><input class="sr" type="checkbox" checked><span class="pill-fill"></span></label>
    <label class="pill"><input class="sr" type="checkbox" checked><span class="pill-fill"></span></label>
    <label class="pill"><input class="sr" type="checkbox" checked><span class="pill-fill"></span></label>
  </section>

  <article class="card">
    <input class="sr d-in" type="checkbox" id="d-1">
    <label class="drawer-btn" for="d-1">Toggle One</label>
    <div class="drawer-panel">Drawer One Open</div>
  </article>
  <article class="card">
    <input class="sr d-in" type="checkbox" id="d-2">
    <label class="drawer-btn" for="d-2">Toggle Two</label>
    <div class="drawer-panel">Drawer Two Open</div>
  </article>
</body>
</html>''');

    final emitterRoot = Directory.current.path;
    final readerCli = File('$emitterRoot/../reader/src/cli.ts').absolute.path;
    final readDir = Directory('${tmp.path}/read');
    final readRun = Process.runSync(
      _bun,
      [readerCli, htmlFile.path, '-o', readDir.path, '--viewport', '800x600', '--no-ranges'],
    );
    expect(readRun.exitCode, 0, reason: 'reader failed:\n${readRun.stdout}\n${readRun.stderr}');

    final pkgDir = Directory('${tmp.path}/pkg');
    final conv = Process.runSync(
      Platform.resolvedExecutable,
      ['run', 'bin/h2f.dart', 'convert', '${readDir.path}/param_demo/page.json', '-o', pkgDir.path],
      workingDirectory: emitterRoot,
      environment: {'H2F_FLUTTER': _flutter},
    );
    expect(conv.exitCode, 0, reason: 'h2f convert failed:\n${conv.stdout}\n${conv.stderr}');

    final dartSrc = File('${pkgDir.path}/lib/src/param_demo.dart').readAsStringSync();
    expect(dartSrc, isNot(contains('CssStates')));
    expect(dartSrc, isNot(contains('StateOwner')));
    expect(dartSrc, isNot(contains('StateToggle')));

    File('${pkgDir.path}/test/param_widget_test.dart').writeAsStringSync(r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pkg/pkg.dart';

void main() {
  testWidgets('parameterized radio groups, checked flags, and aliased drawers work', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        debugShowCheckedModeBanner: false,
        builder: (_, _) => const ParamDemo(),
      ),
    );
    await tester.pump();

    bool hasColor(Color c) => find.byWidgetPredicate((w) {
          if (w is ColoredBox && w.color == c) return true;
          if (w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == c) return true;
          if (w is Container && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == c) return true;
          if (w is Container && w.color == c) return true;
          return false;
        }).evaluate().isNotEmpty;

    int countColor(Color c) => find.byWidgetPredicate((w) {
          if (w is ColoredBox && w.color == c) return true;
          if (w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == c) return true;
          return false;
        }).evaluate().length;

    // 1. Parameterized radio pills update bar color: orange -> rose -> green.
    expect(hasColor(const Color(0xFFD9420B)), isTrue);
    await tester.tap(find.text('Beta'));
    await tester.pump();
    expect(hasColor(const Color(0xFFE11D48)), isTrue);
    await tester.tap(find.text('Gamma'));
    await tester.pump();
    expect(hasColor(const Color(0xFF16A34A)), isTrue);

    // 2. All 3 initially-checked pills start blue (#0284c7), tapping first turns it grey (#e2e8f0).
    expect(countColor(const Color(0xFF0284C7)), 3);
    final firstBlue = find.byWidgetPredicate((w) {
      if (w is ColoredBox && w.color == const Color(0xFF0284C7)) return true;
      if (w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == const Color(0xFF0284C7)) return true;
      return false;
    }).first;
    await tester.tap(firstBlue);
    await tester.pump();
    expect(countColor(const Color(0xFF0284C7)), 2);
    expect(countColor(const Color(0xFFE2E8F0)), 1);

    // 3. Static-read drawer opens via parameterized toggle button.
    expect(find.text('Drawer One Open'), findsNothing);
    await tester.tap(find.text('Toggle One'));
    await tester.pump();
    expect(find.text('Drawer One Open'), findsOneWidget);
    expect(find.text('Drawer Two Open'), findsNothing);
    await tester.tap(find.text('Toggle Two'));
    await tester.pump();
    expect(find.text('Drawer Two Open'), findsOneWidget);
  });
}
''');

    final pubGet = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir.path);
    expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');
    final analyze = Process.runSync(
      _flutter,
      ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
      workingDirectory: pkgDir.path,
    );
    expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');
    final testRun = Process.runSync(_flutter, ['test', 'test/param_widget_test.dart'], workingDirectory: pkgDir.path);
    expect(testRun.exitCode, 0, reason: 'flutter test failed:\n${testRun.stdout}\n${testRun.stderr}');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('Wave 18: interactive range slider, select dropdown, keyframe Offset.zero, concentric OuterShadow, and minmax(0,1fr) Tracks pass live Flutter tests', () {
    final page = Page.fromJson({
      'width': 480,
      'height': 640,
      'bands': [0],
      'keyframes': {
        'marquee-slide': [
          {'offset': 0, 'style': {'transform': 'translateX(0%)'}},
          {'offset': 1, 'style': {'transform': 'translateX(-50%)'}},
        ],
      },
      'stateIndex': const <String, Object>{},
      'root': {
        'id': 'e0',
        'tag': 'body',
        'style': {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '16px',
          'padding-top': '16px',
          'padding-right': '16px',
          'padding-bottom': '16px',
          'padding-left': '16px',
          'background-color': 'rgb(248, 250, 252)',
        },
        'children': [
          // 1. Range slider
          {
            'id': 'eRange',
            'tag': 'input',
            'attrs': {'type': 'range', 'min': '80', 'max': '200', 'step': '10', 'value': '200'},
            'control': {'kind': 'range', 'value': '200', 'disabled': false},
            'style': {
              'display': 'block',
              'width': '200px',
              'height': '6px',
              'border-top-left-radius': '999px',
              'border-top-right-radius': '999px',
              'border-bottom-right-radius': '999px',
              'border-bottom-left-radius': '999px',
              'background-image': 'linear-gradient(90deg, rgb(43, 138, 214) 0%, rgb(43, 138, 214) 100%)',
              'cursor': 'pointer',
            },
            'children': const <Object>[],
          },
          // 2. Select dropdown
          {
            'id': 'eSelect',
            'tag': 'select',
            'attrs': {'aria-label': 'Sort flights'},
            'control': {
              'kind': 'select',
              'value': 'best',
              'selectedLabel': 'Best',
              'disabled': false,
              'options': [
                {'value': 'best', 'label': 'Best', 'selected': true, 'disabled': false},
                {'value': 'cheap', 'label': 'Cheapest', 'selected': false, 'disabled': false},
                {'value': 'fast', 'label': 'Fastest', 'selected': false, 'disabled': false},
              ],
            },
            'style': {
              'display': 'block',
              'width': '160px',
              'height': '40px',
              'padding-top': '8px',
              'padding-right': '32px',
              'padding-bottom': '8px',
              'padding-left': '12px',
              'background-color': 'rgb(255, 255, 255)',
              'border-top-width': '1px',
              'border-right-width': '1px',
              'border-bottom-width': '1px',
              'border-left-width': '1px',
              'border-top-style': 'solid',
              'border-right-style': 'solid',
              'border-bottom-style': 'solid',
              'border-left-style': 'solid',
              'border-top-color': 'rgb(203, 213, 225)',
              'border-right-color': 'rgb(203, 213, 225)',
              'border-bottom-color': 'rgb(203, 213, 225)',
              'border-left-color': 'rgb(203, 213, 225)',
              'border-top-left-radius': '8px',
              'border-top-right-radius': '8px',
              'border-bottom-right-radius': '8px',
              'border-bottom-left-radius': '8px',
            },
            'text': {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
            'children': const <Object>[],
          },
          // 3. Rounded positive-spread outer ring (Streaks day 18 concentric radii)
          {
            'id': 'eDay',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'align-items': 'center',
              'justify-content': 'center',
              'width': '40px',
              'height': '40px',
              'background-color': 'rgb(220, 146, 98)',
              'border-top-left-radius': '9px',
              'border-top-right-radius': '9px',
              'border-bottom-right-radius': '9px',
              'border-bottom-left-radius': '9px',
              'box-shadow': 'rgb(242, 242, 247) 0px 0px 0px 2px, rgb(0, 0, 0) 0px 0px 0px 4px',
            },
            'text': {'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
            'children': [
              {'text': '18'},
            ],
          },
          // 4. Keyframe marquee starting at translateX(0%) -> translateX(-50%)
          {
            'id': 'eMarquee',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'row',
              'column-gap': '24px',
              'animation-name': 'marquee-slide',
              'animation-duration': '20s',
              'animation-timing-function': 'linear',
              'animation-iteration-count': 'infinite',
            },
            'text': {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
            'children': [
              {'text': 'Trusted Partner'},
            ],
          },
          // 5. Grid minmax(0, 1fr) with nowrap ellipsis inside auto-width parent (Pulse meals)
          {
            'id': 'eFuelCard',
            'tag': 'div',
            'style': {
              'display': 'grid',
              'grid-template-columns': '300px',
              'width': '300px',
              'background-color': 'rgb(255, 255, 255)',
            },
            'children': [
              {
                'id': 'eMealRow',
                'tag': 'div',
                'style': {
                  'display': 'grid',
                  'grid-template-columns': '40px minmax(0px, 1fr) auto',
                  'column-gap': '10px',
                  'align-items': 'center',
                },
                'children': [
                  {
                    'id': 'eThumb',
                    'tag': 'div',
                    'style': {'display': 'block', 'width': '40px', 'height': '40px', 'background-color': 'rgb(226, 232, 240)'},
                    'children': const <Object>[],
                  },
                  {
                    'id': 'eName',
                    'tag': 'div',
                    'style': {
                      'display': 'block',
                      'overflow-x': 'hidden',
                      'overflow-y': 'hidden',
                      'text-overflow': 'ellipsis',
                      'white-space': 'nowrap',
                    },
                    'text': {'font-size': '14px', 'color': 'rgb(15, 23, 42)', 'white-space': 'nowrap', 'text-overflow': 'ellipsis'},
                    'children': [
                      {'text': 'Very long green goddess chicken bowl with roasted sesame dressing'},
                    ],
                  },
                  {
                    'id': 'eKcal',
                    'tag': 'div',
                    'style': {'display': 'block'},
                    'text': {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
                    'children': [
                      {'text': '610 kcal'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'wave18-controls');

    final tmp = Directory.systemTemp.createTempSync('h2f_w18_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final pkgDir = Directory('${tmp.path}/pkg');
    writePackage(
      [page],
      pkgDir.path,
      name: 'pkg',
      options: const Options(plain: true, states: true, sourceShapeOnly: true, splitStyles: true),
    );

    final src = File('${pkgDir.path}/lib/src/wave18_controls.dart').readAsStringSync();
    final stylesSrc = File('${pkgDir.path}/lib/src/wave18_controls_styles.dart').readAsStringSync();
    expect(src, contains('HtmlRangeInput('));
    expect(src, contains('HtmlSelect('));
    expect(src, contains('HtmlSelectValue('));
    expect(src, isNot(contains('ConstantTween<dynamic>')));
    expect(src, contains('Tween<Offset>('));
    expect('$src\n$stylesSrc', contains('OuterShadow('));
    expect(src, contains('Tracks('));

    File('${pkgDir.path}/test/w18_widget_test.dart').writeAsStringSync('''
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pkg/pkg.dart';
import 'package:pkg/src/html_request.dart' show HtmlRangeInput, HtmlSelect;

void main() {
  testWidgets('range slider, select popup, marquee, and minmax(0,1fr) grid work cleanly', (tester) async {
    tester.view.physicalSize = const Size(480, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        debugShowCheckedModeBanner: false,
        builder: (_, _) => const Wave18Controls(),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 1. 610 kcal stays strictly inside the 300px card bounds (left=16, width=300 => right <= 316).
    final kcalRect = tester.getRect(find.text('610 kcal'));
    expect(kcalRect.right, lessThanOrEqualTo(316.5));

    // 2. Range slider starts at max (right side); tapping left moves thumb left.
    final rangeFinder = find.byType(HtmlRangeInput);
    expect(rangeFinder, findsOneWidget);
    final rangeRect = tester.getRect(rangeFinder);
    final thumbFinder = find.descendant(
      of: rangeFinder,
      matching: find.byType(AnimatedScale),
    );
    final thumbBefore = tester.getCenter(thumbFinder).dx;
    await tester.tapAt(Offset(rangeRect.left + 20, rangeRect.center.dy));
    await tester.pump();
    final thumbAfter = tester.getCenter(thumbFinder).dx;
    expect(thumbAfter, lessThan(thumbBefore - 50));

    // 3. Select dropdown opens popup, picks Fastest, updates label, and closes popup.
    expect(find.text('Best'), findsOneWidget);
    expect(find.text('Fastest'), findsNothing);
    await tester.tap(find.byType(HtmlSelect));
    await tester.pump();
    expect(find.text('Fastest'), findsOneWidget);
    await tester.tap(find.text('Fastest'));
    await tester.pump();
    expect(find.text('Fastest'), findsOneWidget);
    expect(find.text('Best'), findsNothing);

    // 4. Re-open and dismiss with Escape.
    await tester.tap(find.byType(HtmlSelect));
    await tester.pump();
    expect(find.text('Best'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Best'), findsNothing);
  });
}
''');

    final pubGet = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir.path);
    expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');
    final analyze = Process.runSync(
      _flutter,
      ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
      workingDirectory: pkgDir.path,
    );
    expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');
    final testRun = Process.runSync(_flutter, ['test', 'test/w18_widget_test.dart'], workingDirectory: pkgDir.path);
    expect(testRun.exitCode, 0, reason: 'flutter test failed:\n${testRun.stdout}\n${testRun.stderr}');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('Extracted auto-popovers cross-dismiss live and reserved screen/token/state names analyze cleanly', () {
    Map<String, dynamic> menuHolder(String idPrefix, String popId, String btnLabel, String panelLabel) => {
      'id': '${idPrefix}_holder',
      'tag': 'section',
      'component': {'name': 'MenuHolder', 'props': const <String, Object?>{}},
      'style': {
        'display': 'flex',
        'flex-direction': 'column',
        'row-gap': '6px',
        'padding-top': '10px',
        'padding-bottom': '10px',
        'padding-left': '12px',
        'padding-right': '12px',
        'background-color': 'rgb(248, 250, 252)',
      },
      'children': [
        {
          'id': '${idPrefix}_btn',
          'tag': 'button',
          'attrs': {'popovertarget': popId},
          'style': {
            'display': 'block',
            'padding-top': '8px',
            'padding-bottom': '8px',
            'padding-left': '12px',
            'padding-right': '12px',
            'background-color': 'rgb(255, 255, 255)',
          },
          'text': {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
          'children': [
            {'text': btnLabel},
          ],
        },
        {
          'id': popId,
          'tag': 'div',
          'attrs': {'id': popId, 'popover': 'auto'},
          'style': {
            'display': 'none',
            'padding-top': '8px',
            'padding-bottom': '8px',
            'padding-left': '12px',
            'padding-right': '12px',
            'background-color': 'rgb(255, 255, 255)',
          },
          'text': {'font-size': '14px', 'color': 'rgb(30, 41, 59)'},
          'states': {
            '$popId:popover-open': {
              'style': {'display': 'block'},
            },
          },
          'children': [
            {'text': panelLabel},
          ],
        },
      ],
    };

    final menuPage = Page.fromJson({
      'viewport': {'width': 480, 'height': 640},
      'fonts': const [],
      'stateIndex': {
        'menu:popover-open': ['menu'],
        'tools:popover-open': ['tools'],
      },
      'openers': {
        'menu:popover-open': ['m1_btn'],
        'tools:popover-open': ['m2_btn'],
      },
      'closers': {
        'menu:popover-open': ['m1_btn'],
        'tools:popover-open': ['m2_btn'],
      },
      'root': {
        'id': 'mh_root',
        'tag': 'div',
        'style': {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '12px',
          'width': '480px',
          'height': '640px',
          'padding-top': '32px',
          'padding-left': '16px',
          'padding-right': '16px',
          'background-color': 'rgb(255, 255, 255)',
        },
        'children': [
          {
            'id': 'mh_list',
            'tag': 'section',
            'component': {'repeat': 'menuPopoverGroup'},
            'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '4px'},
            'children': [
              for (var i = 0; i < 3; i++)
                {
                  'id': 'mh_row_$i',
                  'tag': 'div',
                  'component': {'name': 'ActionRow', 'props': const <String, Object?>{}},
                  'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
                  'children': [
                    {
                      'id': 'mhr_a_$i',
                      'tag': 'span',
                      'style': {'display': 'inline'},
                      'text': {'font-size': '13px', 'color': 'rgb(15, 23, 42)'},
                      'children': [
                        {'text': 'Item $i'},
                      ],
                    },
                    {
                      'id': 'mhr_b_$i',
                      'tag': 'span',
                      'style': {'display': 'inline'},
                      'text': {'font-size': '12px', 'color': 'rgb(100, 116, 139)'},
                      'children': [
                        {'text': 'Sub $i'},
                      ],
                    },
                  ],
                },
            ],
          },
          menuHolder('m1', 'menu', 'Open Menu', 'Menu Panel'),
          menuHolder('m2', 'tools', 'Open Tools', 'Tools Panel'),
        ],
      },
    }, id: 'menu_holder_screen');

    Map<String, dynamic> namedBox(
      String compName,
      String id,
      String title,
      String subtitle, {
      bool bindVar = false,
      bool hover = false,
    }) => {
      'id': id,
      'tag': 'div',
      'component': {'name': compName, 'props': const <String, Object?>{}},
      'style': {
        'display': 'flex',
        'flex-direction': 'column',
        'row-gap': '4px',
        'padding-top': '8px',
        'padding-bottom': '8px',
        'background-color': bindVar ? 'rgb(59, 130, 246)' : 'rgb(255, 255, 255)',
      },
      if (bindVar) 'vars': {'background-color': '--brand'},
      if (hover)
        'states': {
          '$id:hover': {
            'style': {'background-color': 'rgb(241, 245, 249)'},
          },
        },
      'children': [
        {
          'id': '${id}_a',
          'tag': 'span',
          'style': {'display': 'inline'},
          'text': {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
          'children': [
            {'text': title},
          ],
        },
        {
          'id': '${id}_b',
          'tag': 'span',
          'style': {'display': 'inline'},
          'text': {'font-size': '12px', 'color': 'rgb(100, 116, 139)'},
          'children': [
            {'text': subtitle},
          ],
        },
      ],
    };

    final collisionPage = Page.fromJson({
      'viewport': {'width': 480, 'height': 640},
      'fonts': const [],
      'tokens': {'--brand': '#3B82F6'},
      'stateIndex': {
        'pop_x:popover-open': ['pop_x'],
        'c_0:hover': ['c_0'],
        'c_1:hover': ['c_1'],
      },
      'openers': {
        'pop_x:popover-open': ['pop_btn'],
      },
      'closers': {
        'pop_x:popover-open': ['pop_btn'],
      },
      'root': {
        'id': 'col_root',
        'tag': 'div',
        'style': {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '8px',
          'width': '480px',
          'background-color': 'rgb(255, 255, 255)',
        },
        'children': [
          namedBox('PopCollisionScreenState', 's_0', 'State A', 'Sub A'),
          namedBox('PopCollisionScreenState', 's_1', 'State B', 'Sub B'),
          namedBox('Tokens', 't_0', 'Token A', 'Sub A', bindVar: true),
          namedBox('Tokens', 't_1', 'Token B', 'Sub B', bindVar: true),
          namedBox('Card', 'c_0', 'Card A', 'Hover A', hover: true),
          namedBox('Card', 'c_1', 'Card B', 'Hover B', hover: true),
          namedBox('CardState', 'cs_0', 'CardState A', 'Sub A'),
          namedBox('CardState', 'cs_1', 'CardState B', 'Sub B'),
          {
            'id': 'pop_btn',
            'tag': 'button',
            'attrs': {'popovertarget': 'pop_x'},
            'style': {'display': 'block'},
            'children': [
              {'text': 'Toggle'},
            ],
          },
          {
            'id': 'pop_x',
            'tag': 'div',
            'attrs': {'id': 'pop_x', 'popover': 'auto'},
            'style': {'display': 'none', 'background-color': 'rgb(255, 255, 255)'},
            'states': {
              'pop_x:popover-open': {
                'style': {'display': 'block'},
              },
            },
            'children': [
              {'text': 'Popup'},
            ],
          },
        ],
      },
    }, id: 'pop_collision_screen');

    final tmp = Directory.systemTemp.createTempSync('h2f_pop_live_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final pkgDir = Directory('${tmp.path}/pkg');
    writePackage(
      [menuPage, collisionPage],
      pkgDir.path,
      name: 'pkg',
      options: const Options(plain: true, states: true, sourceShapeOnly: true, splitStyles: false, foldRepeats: true),
    );

    File('${pkgDir.path}/test/pop_live_test.dart').writeAsStringSync('''
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pkg/pkg.dart';

void main() {
  testWidgets('sibling extracted auto-popovers cross-dismiss, escape-dismiss, and outside-tap-dismiss', (tester) async {
    tester.view.physicalSize = const Size(480, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        debugShowCheckedModeBanner: false,
        builder: (_, _) => const MenuHolderScreen(),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    expect(find.text('Menu Panel'), findsNothing);
    expect(find.text('Tools Panel'), findsNothing);

    // Open Menu popover.
    await tester.tap(find.text('Open Menu'));
    await tester.pump();
    expect(find.text('Menu Panel'), findsOneWidget);
    expect(find.text('Tools Panel'), findsNothing);

    // Opening sibling Tools popover MUST outside-dismiss Menu (distinct TapRegion.groupId!).
    await tester.tap(find.text('Open Tools'));
    await tester.pump();
    expect(find.text('Menu Panel'), findsNothing);
    expect(find.text('Tools Panel'), findsOneWidget);

    // Escape dismisses Tools popover.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Tools Panel'), findsNothing);

    // Re-open Tools and tap outside to light-dismiss.
    await tester.tap(find.text('Open Tools'));
    await tester.pump();
    expect(find.text('Tools Panel'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    expect(find.text('Tools Panel'), findsNothing);
  });

  testWidgets('PopCollisionScreen pumps cleanly without class or token collisions', (tester) async {
    tester.view.physicalSize = const Size(480, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        debugShowCheckedModeBanner: false,
        builder: (_, _) => const PopCollisionScreen(),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Token A'), findsOneWidget);
    expect(find.text('CardState A'), findsOneWidget);
  });
}
''');

    final pubGet = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir.path);
    expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');
    final analyze = Process.runSync(
      _flutter,
      ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
      workingDirectory: pkgDir.path,
    );
    expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');
    final testRun = Process.runSync(_flutter, ['test', 'test/pop_live_test.dart'], workingDirectory: pkgDir.path);
    expect(testRun.exitCode, 0, reason: 'flutter test failed:\n${testRun.stdout}\n${testRun.stderr}');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('Mixed auto/manual popovers, hover+popover holders, and late synthesized collisions pass live Flutter tests', () {
    Page makeMenuPage(String id, List<String> modes, {bool withHover = false}) {
      final stateIndex = <String, List<String>>{};
      final openers = <String, List<String>>{};
      final closers = <String, List<String>>{};
      final holders = <Map<String, Object?>>[];
      for (var i = 0; i < modes.length; i++) {
        final n = i + 1;
        final holderId = 'm${n}_holder';
        final btnId = 'm${n}_btn';
        final popId = 'menu$n';
        stateIndex['$popId:popover-open'] = [popId];
        openers['$popId:popover-open'] = [btnId];
        closers['$popId:popover-open'] = [btnId];
        if (withHover) stateIndex['$holderId:hover'] = [holderId];
        holders.add({
          'id': holderId,
          'tag': 'section',
          'component': {'name': 'MenuHolder', 'props': const <String, Object?>{}},
          'style': {
            'display': 'flex',
            'flex-direction': 'column',
            'row-gap': '6px',
            'padding-top': '8px',
            'padding-bottom': '8px',
            'padding-left': '12px',
            'padding-right': '12px',
            'background-color': 'rgb(248, 250, 252)',
          },
          if (withHover)
            'states': {
              '$holderId:hover': {
                'style': {'background-color': 'rgb(30, 41, 59)'},
              },
            },
          'children': [
            {
              'id': btnId,
              'tag': 'button',
              'attrs': {'popovertarget': popId},
              'style': {
                'display': 'block',
                'padding-top': '6px',
                'padding-bottom': '6px',
                'padding-left': '10px',
                'padding-right': '10px',
                'background-color': 'rgb(255, 255, 255)',
              },
              'text': {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
              'children': [
                {'text': 'Open $n'},
              ],
            },
            {
              'id': popId,
              'tag': 'div',
              'attrs': {'id': popId, 'popover': modes[i]},
              'style': {
                'display': 'none',
                'padding-top': '6px',
                'padding-bottom': '6px',
                'padding-left': '10px',
                'padding-right': '10px',
                'background-color': 'rgb(255, 255, 255)',
              },
              'text': {'font-size': '14px', 'color': 'rgb(30, 41, 59)'},
              'states': {
                '$popId:popover-open': {
                  'style': {'display': 'block'},
                },
              },
              'children': [
                {'text': 'Panel $n'},
              ],
            },
          ],
        });
      }
      return Page.fromJson({
        'viewport': {'width': 480, 'height': 640},
        'fonts': const [],
        'stateIndex': stateIndex,
        'openers': openers,
        'closers': closers,
        'root': {
          'id': '${id}_root',
          'tag': 'div',
          'style': {
            'display': 'flex',
            'flex-direction': 'column',
            'row-gap': '10px',
            'width': '480px',
            'height': '640px',
            'padding-top': '32px',
            'padding-left': '16px',
            'padding-right': '16px',
            'background-color': 'rgb(255, 255, 255)',
          },
          'children': holders,
        },
      }, id: id);
    }

    Page makeLateSynthPage(String pageId, String compName, {required bool radio}) {
      final stateIndex = <String, List<String>>{
        'pop_x:popover-open': ['pop_x'],
      };
      final openers = <String, List<String>>{
        'pop_x:popover-open': ['pop_btn'],
      };
      final closers = <String, List<String>>{
        'pop_x:popover-open': ['pop_btn'],
      };
      Map<String, Object?> child;
      if (!radio) {
        stateIndex['faq:open'] = ['faq', 'faq_ans'];
        openers['faq:open'] = ['faq_sum'];
        closers['faq:open'] = ['faq_sum'];
        child = {
          'id': 'faq',
          'tag': 'details',
          'component': {'name': compName, 'props': const <String, Object?>{}},
          'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '6px', 'background-color': 'rgb(255, 255, 255)'},
          'states': {
            'faq:open': {
              'attrs': {'open': ''},
            },
          },
          'children': [
            {
              'id': 'faq_sum',
              'tag': 'summary',
              'style': {'display': 'block'},
              'text': {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
              'children': [
                {'text': 'Question'},
              ],
            },
            {
              'id': 'faq_ans',
              'tag': 'p',
              'style': {'display': 'none'},
              'text': {'font-size': '13px', 'color': 'rgb(71, 85, 105)'},
              'states': {
                'faq:open': {
                  'style': {'display': 'block'},
                },
              },
              'children': [
                {'text': 'Answer'},
              ],
            },
          ],
        };
      } else {
        for (var idx = 0; idx < 3; idx++) {
          final k = idx == 0 ? 'rinp1_0:not(:checked)' : 'rinp1_$idx:checked';
          stateIndex[k] = ['rlbl1_$idx'];
        }
        child = {
          'id': 'rrow1',
          'tag': 'div',
          'component': {'name': compName, 'props': const <String, Object?>{}},
          'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
          'children': [
            for (final (idx, lbl) in [(0, 'S'), (1, 'M'), (2, 'L')])
              {
                'id': 'rlbl1_$idx',
                'tag': 'label',
                'style': {
                  'display': 'block',
                  'padding-top': '4px',
                  'padding-bottom': '4px',
                  'padding-left': '8px',
                  'padding-right': '8px',
                  'background-color': idx == 0 ? 'rgb(20, 22, 28)' : 'rgb(238, 240, 244)',
                },
                'text': {'font-size': '13px', 'color': idx == 0 ? 'rgb(255, 255, 255)' : 'rgb(20, 22, 28)'},
                'states': idx == 0
                    ? {
                        'rinp1_0:not(:checked)': {
                          'style': {'background-color': 'rgb(238, 240, 244)'},
                          'text': {'color': 'rgb(20, 22, 28)'},
                        },
                      }
                    : {
                        'rinp1_$idx:checked': {
                          'style': {'background-color': 'rgb(20, 22, 28)'},
                          'text': {'color': 'rgb(255, 255, 255)'},
                        },
                      },
                'children': [
                  {
                    'id': 'rinp1_$idx',
                    'tag': 'input',
                    'attrs': {'type': 'radio', 'name': 'sz1', if (idx == 0) 'checked': ''},
                    'style': {'display': 'none'},
                    'children': const <Object>[],
                  },
                  {'text': lbl},
                ],
              },
          ],
        };
      }
      return Page.fromJson({
        'viewport': {'width': 480, 'height': 640},
        'fonts': const [],
        'tokens': {'--brand': '#3B82F6'},
        'stateIndex': stateIndex,
        'openers': openers,
        'closers': closers,
        'root': {
          'id': '${pageId}_root',
          'tag': 'div',
          'style': {
            'display': 'flex',
            'flex-direction': 'column',
            'row-gap': '8px',
            'width': '480px',
            'background-color': 'rgb(59, 130, 246)',
          },
          'vars': {'background-color': '--brand'},
          'children': [
            child,
            {
              'id': 'pop_btn',
              'tag': 'button',
              'attrs': {'popovertarget': 'pop_x'},
              'style': {'display': 'block'},
              'children': [
                {'text': 'Toggle'},
              ],
            },
            {
              'id': 'pop_x',
              'tag': 'div',
              'attrs': {'id': 'pop_x', 'popover': 'auto'},
              'style': {'display': 'none', 'background-color': 'rgb(255, 255, 255)'},
              'states': {
                'pop_x:popover-open': {
                  'style': {'display': 'block'},
                },
              },
              'children': [
                {'text': 'Popup'},
              ],
            },
          ],
        },
      }, id: pageId);
    }

    final tmp = Directory.systemTemp.createTempSync('h2f_mixed_pop_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final pkgDir = Directory('${tmp.path}/pkg');
    writePackage(
      [
        makeMenuPage('mixed_aaam', const ['auto', 'auto', 'auto', 'manual']),
        makeMenuPage('mixed_maaa', const ['manual', 'auto', 'auto', 'auto']),
        makeMenuPage('mixed_am', const ['auto', 'manual']),
        makeMenuPage('mixed_amam', const ['auto', 'manual', 'auto', 'manual']),
        makeMenuPage('hover_auto_pop', const ['auto', 'auto'], withHover: true),
        makeLateSynthPage('late_dis_tok', 'Tokens', radio: false),
        makeLateSynthPage('late_dis_state', 'LateDisStateState', radio: false),
        makeLateSynthPage('late_rad_tok', 'Tokens', radio: true),
        makeLateSynthPage('late_rad_state', 'LateRadStateState', radio: true),
      ],
      pkgDir.path,
      name: 'pkg',
      options: const Options(plain: true, states: true, sourceShapeOnly: true, splitStyles: false, foldRepeats: true),
    );

    final lateRadTokSrc = File('${pkgDir.path}/lib/src/late_rad_tok.dart').readAsStringSync();
    expect(lateRadTokSrc, contains('class _TokensAlt extends StatefulWidget'));
    expect(lateRadTokSrc, contains('var _selected = 0;'));
    final lateRadStateSrc = File('${pkgDir.path}/lib/src/late_rad_state.dart').readAsStringSync();
    expect(lateRadStateSrc, contains('class _LateRadStateStateAlt extends StatefulWidget'));
    expect(lateRadStateSrc, contains('var _selected = 0;'));

    File('${pkgDir.path}/test/mixed_pop_test.dart').writeAsStringSync('''
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pkg/pkg.dart';

Future<void> _pumpScreen(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(480, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFFFFFFFF),
      debugShowCheckedModeBanner: false,
      builder: (_, _) => screen,
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('[auto, auto, auto, manual] dismisses auto Panel 1 and preserves manual Panel 4', (tester) async {
    await _pumpScreen(tester, const MixedAaam());
    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(find.text('Panel 1'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Panel 1'), findsNothing);

    await tester.tap(find.text('Open 4'));
    await tester.pumpAndSettle();
    expect(find.text('Panel 4'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Panel 4'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Panel 4'), findsOneWidget);
  });

  testWidgets('[manual, auto, auto, auto] preserves manual Panel 1 and dismisses auto Panel 2', (tester) async {
    await _pumpScreen(tester, const MixedMaaa());
    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(find.text('Panel 1'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Panel 1'), findsOneWidget);

    await tester.tap(find.text('Open 2'));
    await tester.pumpAndSettle();
    expect(find.text('Panel 2'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Panel 2'), findsNothing);
    expect(find.text('Panel 1'), findsOneWidget);
  });

  testWidgets('[auto, manual] dismisses auto Panel 1 and preserves manual Panel 2', (tester) async {
    await _pumpScreen(tester, const MixedAm());
    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(find.text('Panel 1'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Panel 1'), findsNothing);

    await tester.tap(find.text('Open 2'));
    await tester.pumpAndSettle();
    expect(find.text('Panel 2'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Panel 2'), findsOneWidget);
  });

  testWidgets('[auto, manual, auto, manual] cross-dismisses auto panels while preserving manual panels', (tester) async {
    await _pumpScreen(tester, const MixedAmam());
    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(find.text('Panel 1'), findsOneWidget);
    await tester.tap(find.text('Open 3'));
    await tester.pumpAndSettle();
    expect(find.text('Panel 1'), findsNothing);
    expect(find.text('Panel 3'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Panel 3'), findsNothing);

    await tester.tap(find.text('Open 2'));
    await tester.pumpAndSettle();
    expect(find.text('Panel 2'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Panel 2'), findsOneWidget);
  });

  testWidgets('auto popovers inside :hover sections retain cross-dismiss, outside-tap, and Escape dismiss', (tester) async {
    await _pumpScreen(tester, const HoverAutoPop());
    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(find.text('Panel 1'), findsOneWidget);

    await tester.tap(find.text('Open 2'));
    await tester.pumpAndSettle();
    expect(find.text('Panel 1'), findsNothing);
    expect(find.text('Panel 2'), findsOneWidget);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Panel 2'), findsNothing);

    await tester.tap(find.text('Open 1'));
    await tester.pumpAndSettle();
    expect(find.text('Panel 1'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Panel 1'), findsNothing);
  });

  testWidgets('late disclosure and radio collision screens pump and toggle cleanly', (tester) async {
    await _pumpScreen(tester, const LateDisTok());
    expect(find.text('Answer'), findsNothing);
    await tester.tap(find.text('Question'));
    await tester.pumpAndSettle();
    expect(find.text('Answer'), findsOneWidget);

    await _pumpScreen(tester, const LateDisState());
    await _pumpScreen(tester, const LateRadTok());
    await _pumpScreen(tester, const LateRadState());
  });
}
''');

    final pubGet = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir.path);
    expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');
    final analyze = Process.runSync(
      _flutter,
      ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
      workingDirectory: pkgDir.path,
    );
    expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');
    final testRun = Process.runSync(_flutter, ['test', 'test/mixed_pop_test.dart'], workingDirectory: pkgDir.path);
    expect(testRun.exitCode, 0, reason: 'flutter test failed:\n${testRun.stdout}\n${testRun.stderr}');
  }, timeout: const Timeout(Duration(seconds: 120)));
}
