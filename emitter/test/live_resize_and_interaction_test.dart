/// Live multi-width resize (`390 <-> 768 <-> 1440`), dark-mode toggle, and
/// state-preservation widget test on a real generated Flutter package.
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';
final _bun = Platform.environment['H2F_BUN'] ?? 'bun';

void main() {
  test('live viewport resize (390 <-> 768 <-> 1440) and dark-mode toggle preserve interactive state with 0 errors', () {
    final emitterRoot = Directory.current.path;
    final readerCli = File('$emitterRoot/../reader/src/cli.ts').absolute.path;
    final cssBoxLocal = File('$emitterRoot/../css_box').absolute.path;

    final dir = Directory.systemTemp.createTempSync('h2f_live_resize_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final htmlFile = File('${dir.path}/responsive_app.html')
      ..writeAsStringSync(r'''
<!doctype html>
<html>
<head>
<style>
  :root { --bg: #ffffff; --ink: #111827; --card: #f3f4f6; --accent: #2563eb; }
  @media (prefers-color-scheme: dark) {
    :root { --bg: #0f172a; --ink: #f8fafc; --card: #1e293b; --accent: #38bdf8; }
  }
  * { box-sizing: border-box; }
  body { margin: 0; font: 15px/1.4 sans-serif; background: var(--bg); color: var(--ink); }
  .sr { position: absolute; opacity: 0; width: 1px; height: 1px; }
  .shell { display: flex; flex-direction: column; min-height: 100vh; }
  .sidebar { display: none; width: 200px; padding: 16px; background: var(--card); flex-shrink: 0; }
  .main { flex: 1; padding: 16px; min-width: 0; }
  .grid { display: grid; grid-template-columns: 1fr; gap: 12px; margin-top: 12px; }
  .card { padding: 14px; border-radius: 10px; background: var(--card); }
  .tabs { display: flex; gap: 8px; }
  .tab { padding: 8px 12px; border-radius: 6px; background: var(--card); cursor: pointer; }
  #t1:checked ~ .tabs label[for="t1"],
  #t2:checked ~ .tabs label[for="t2"] { background: var(--accent); color: #ffffff; }
  .panel { display: none; margin-top: 10px; padding: 12px; background: var(--card); border-radius: 8px; }
  #t1:checked ~ .panels .p1,
  #t2:checked ~ .panels .p2 { display: block; }
  .pill { display: inline-block; padding: 6px 10px; border-radius: 999px; background: #cbd5e1; cursor: pointer; margin-top: 10px; }
  #chk:checked + .pill { background: #16a34a; color: #ffffff; }
  @media (min-width: 768px) {
    .grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  }
  @media (min-width: 1024px) {
    .shell { flex-direction: row; }
    .sidebar { display: block; }
    .grid { grid-template-columns: repeat(3, minmax(0, 1fr)); }
  }
</style>
</head>
<body>
  <div class="shell">
    <aside class="sidebar">Desktop Nav</aside>
    <main class="main">
      <input class="sr" type="radio" name="view" id="t1" checked>
      <input class="sr" type="radio" name="view" id="t2">
      <div class="tabs">
        <label class="tab" for="t1">Overview</label>
        <label class="tab" for="t2">Metrics</label>
      </div>
      <div class="panels">
        <div class="panel p1">Overview Panel</div>
        <div class="panel p2">Metrics Panel</div>
      </div>
      <input class="sr" type="checkbox" id="chk">
      <label class="pill" for="chk">Live Alerts</label>
      <div class="grid">
        <div class="card">Card One</div>
        <div class="card">Card Two</div>
        <div class="card">Card Three</div>
      </div>
    </main>
  </div>
</body>
</html>
''');

    final readDir = Directory('${dir.path}/read')..createSync();
    final readRes = Process.runSync(_bun, [
      readerCli,
      htmlFile.path,
      '-o',
      readDir.path,
      '--viewport',
      '1024x900',
      '--widths',
      '390,768,1440',
    ]);
    expect(readRes.exitCode, 0, reason: 'reader failed:\n${readRes.stderr}');

    final page = Page.read('${readDir.path}/responsive_app/page.json');
    final pkgDir = Directory('${dir.path}/pkg')..createSync();
    writePackage(
      [page],
      pkgDir.path,
      name: 'live_resize_pkg',
      cssBoxPath: Directory(cssBoxLocal).existsSync() ? cssBoxLocal : null,
      options: const Options(plain: true, states: true, splitStyles: true, foldRepeats: true),
    );

    File('${pkgDir.path}/test/live_resize_test.dart').writeAsStringSync(r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_resize_pkg/live_resize_pkg.dart';

Finder findBgColor(Color c) => find.byWidgetPredicate((w) {
  if (w is ColoredBox && w.color == c) return true;
  if (w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == c) return true;
  return false;
});

void main() {
  testWidgets('live resize 390 -> 768 -> 1440 -> 390 and dark toggle preserve state with 0 errors', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final size = ValueNotifier(const Size(390, 844));
    final brightness = ValueNotifier(Brightness.light);
    addTearDown(() {
      size.dispose();
      brightness.dispose();
    });

    await tester.pumpWidget(
      ValueListenableBuilder<Size>(
        valueListenable: size,
        builder: (context, sz, _) => ValueListenableBuilder<Brightness>(
          valueListenable: brightness,
          builder: (context, br, _) => Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: MediaQueryData(size: sz, platformBrightness: br),
              child: const ResponsiveApp(),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    // 1. Mobile (390px): sidebar hidden, Overview shown, 1-column grid.
    expect(find.text('Desktop Nav'), findsNothing);
    expect(find.text('Overview Panel'), findsOneWidget);
    expect(find.text('Metrics Panel'), findsNothing);
    final c1m = tester.getTopLeft(find.text('Card One'));
    final c2m = tester.getTopLeft(find.text('Card Two'));
    expect(c2m.dy, greaterThan(c1m.dy), reason: '390px should stack cards vertically');

    // 2. Interact at 390px: switch tab to Metrics & enable Live Alerts checkbox.
    await tester.tap(find.text('Metrics'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Metrics Panel'), findsOneWidget);
    expect(find.text('Overview Panel'), findsNothing);

    await tester.tap(find.text('Live Alerts'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(findBgColor(const Color(0xFF16A34A)), findsAtLeastNWidgets(1));

    // 3. Live-resize to tablet (768px): 2-column grid, sidebar still hidden, state preserved!
    tester.view.physicalSize = const Size(768, 900);
    size.value = const Size(768, 900);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Desktop Nav'), findsNothing);
    expect(find.text('Metrics Panel'), findsOneWidget);
    expect(findBgColor(const Color(0xFF16A34A)), findsAtLeastNWidgets(1));
    final c1t = tester.getTopLeft(find.text('Card One'));
    final c2t = tester.getTopLeft(find.text('Card Two'));
    final c3t = tester.getTopLeft(find.text('Card Three'));
    expect((c2t.dy - c1t.dy).abs(), lessThan(4), reason: '768px Card One & Two on row 1');
    expect(c2t.dx, greaterThan(c1t.dx));
    expect(c3t.dy, greaterThan(c1t.dy), reason: '768px Card Three on row 2');

    // 4. Live-resize to desktop (1440px): sidebar visible, 3-column grid, state preserved!
    tester.view.physicalSize = const Size(1440, 900);
    size.value = const Size(1440, 900);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Desktop Nav'), findsOneWidget);
    expect(find.text('Metrics Panel'), findsOneWidget);
    final c1d = tester.getTopLeft(find.text('Card One'));
    final c3d = tester.getTopLeft(find.text('Card Three'));
    expect((c3d.dy - c1d.dy).abs(), lessThan(4), reason: '1440px all 3 cards on row 1');
    expect(c3d.dx, greaterThan(c1d.dx));

    // 5. Toggle dark mode live at 1440px: dark bg appears, state preserved!
    brightness.value = Brightness.dark;
    await tester.pump(const Duration(milliseconds: 50));
    expect(findBgColor(const Color(0xFF0F172A)), findsAtLeastNWidgets(1));
    expect(find.text('Metrics Panel'), findsOneWidget);

    // 6. Resize back down to 390px light: zero errors!
    brightness.value = Brightness.light;
    tester.view.physicalSize = const Size(390, 844);
    size.value = const Size(390, 844);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Desktop Nav'), findsNothing);
    expect(find.text('Metrics Panel'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
''');

    final pubGet = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: pkgDir.path);
    expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stderr}');
    final analyze = Process.runSync(_flutter, ['analyze', '--fatal-infos', '--fatal-warnings'], workingDirectory: pkgDir.path);
    expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');
    final ft = Process.runSync(_flutter, ['test', 'test/live_resize_test.dart'], workingDirectory: pkgDir.path);
    expect(ft.exitCode, 0, reason: 'flutter test failed:\n${ft.stdout}\n${ft.stderr}');
  });
}
