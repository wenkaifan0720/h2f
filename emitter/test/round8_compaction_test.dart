import 'dart:io';

import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

void main() {
  test(
    'Round 8: unifies Row/Column->Flex, ClipRRect/ClipRect, mismatched Cond, StrutStyle hoisting, dead dark pruning, and stateful repeat folding',
    () async {
      final tmp = Directory.systemTemp.createTempSync('h2f_r8_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final html1 = '''<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body { font-family: sans-serif; background: #fff; color: #111; }
  /* 1. Row <-> Column across breakpoint (align-items: flex-start avoids IntrinsicHeight wrapper) */
  .split { display: flex; flex-direction: column; align-items: flex-start; gap: 12px; padding: 16px; }
  @media (min-width: 768px) {
    .split { flex-direction: row; align-items: flex-start; gap: 24px; }
  }
  .pane { padding: 12px; background: #f3f4f6; }

  /* 2. ClipRRect <-> ClipRect across breakpoint */
  .media { width: 200px; height: 100px; overflow: hidden; border-radius: 0; background: #ddd; }
  @media (min-width: 768px) {
    .media { border-radius: 16px; }
  }

  /* 3. Mismatched Cond: sidebar hidden on mobile unless #nav-toggle:checked, always visible >= 768px */
  #nav-toggle { display: none; }
  .nav-btn { display: inline-block; padding: 8px 12px; background: #222; color: #fff; cursor: pointer; }
  .sidebar { display: none; padding: 12px; background: #eef2ff; }
  @media (min-width: 768px) {
    .sidebar { display: block; }
  }
  #nav-toggle:checked ~ .sidebar { display: block; }

  /* 4. StrutStyle (single-span block with explicit line-height > font-size) */
  .lead { font-size: 16px; line-height: 24px; }
  .lead-span { font-size: 12px; line-height: 14px; }

  /* 5. Light-only second shadow + hover (tests dead context.isDark pruning inside if (!context.isDark)) */
  .shadow-card {
    padding: 12px;
    background: #ffffff;
    box-shadow: 0 1px 2px rgba(0, 0, 0, 0.1), 0 4px 12px rgba(0, 0, 0, 0.08);
  }
  .shadow-card:hover {
    box-shadow: 0 2px 4px rgba(0, 0, 0, 0.2), 0 8px 20px rgba(0, 0, 0, 0.15);
  }
  @media (prefers-color-scheme: dark) {
    .shadow-card {
      background: #14161c;
      box-shadow: 0 1px 2px rgba(0, 0, 0, 0.5);
    }
    .shadow-card:hover {
      box-shadow: 0 2px 6px rgba(0, 0, 0, 0.7);
    }
  }

  /* 6. Repeated interactive chart bars with state-driven height percentages */
  input[name="metric"] { display: none; }
  .bars { display: flex; align-items: flex-end; height: 120px; gap: 8px; padding: 8px; }
  .bar-col { flex: 1; height: 100%; display: flex; flex-direction: column; justify-content: flex-end; align-items: center; }
  .bar-fill { width: 20px; background: #2563eb; border-radius: 4px; }
  .bar-fill:hover { background: #1d4ed8; }
  .bar-col.b1 .bar-fill { height: 40%; }
  .bar-col.b2 .bar-fill { height: 60%; }
  .bar-col.b3 .bar-fill { height: 80%; }
  .bar-col.b4 .bar-fill { height: 50%; }
  #m-b:checked ~ .bars .bar-col.b1 .bar-fill { height: 70%; }
  #m-b:checked ~ .bars .bar-col.b2 .bar-fill { height: 30%; }
  #m-b:checked ~ .bars .bar-col.b3 .bar-fill { height: 55%; }
  #m-b:checked ~ .bars .bar-col.b4 .bar-fill { height: 90%; }
</style>
</head>
<body>
  <input id="nav-toggle" type="checkbox">
  <label for="nav-toggle" class="nav-btn">Toggle Drawer</label>
  <aside class="sidebar">Drawer Sidebar</aside>

  <section class="split">
    <div class="pane">Pane Alpha</div>
    <div class="pane">Pane Beta</div>
  </section>

  <div class="media"><div>Media Content</div></div>

  <p class="lead"><span class="lead-span">Strut paragraph one</span></p>
  <p class="lead"><span class="lead-span">Strut paragraph two</span></p>

  <div class="shadow-card">Shadow Card</div>

  <input id="m-a" type="radio" name="metric" checked>
  <input id="m-b" type="radio" name="metric">
  <label for="m-a">Metric A</label>
  <label for="m-b">Metric B</label>
  <div class="bars">
    <div class="bar-col b1"><div class="bar-fill"></div><span>Mon</span></div>
    <div class="bar-col b2"><div class="bar-fill"></div><span>Tue</span></div>
    <div class="bar-col b3"><div class="bar-fill"></div><span>Wed</span></div>
    <div class="bar-col b4"><div class="bar-fill"></div><span>Thu</span></div>
  </div>
</body>
</html>''';

      final html2 = '''<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body { font-family: sans-serif; background: #fff; color: #111; }
  .lead { font-size: 16px; line-height: 24px; }
  .lead-span { font-size: 12px; line-height: 14px; }
</style>
</head>
<body>
  <p class="lead"><span class="lead-span">Shared strut page two</span></p>
</body>
</html>''';

      final siteDir = Directory('${tmp.path}/site')..createSync();
      File('${siteDir.path}/home.html').writeAsStringSync(html1);
      File('${siteDir.path}/other.html').writeAsStringSync(html2);

      final outDir = '${tmp.path}/pkg';
      final res = Process.runSync(
        Platform.resolvedExecutable,
        [
          '--packages=.dart_tool/package_config.json',
          'bin/h2f.dart',
          'convert',
          siteDir.path,
          '--widths',
          '390,768,1280',
          '--name',
          'r8_compaction_pkg',
          '-o',
          outDir,
        ],
        workingDirectory: Directory.current.path,
      );
      expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');

      final homeCode = File('$outDir/lib/src/home.dart').readAsStringSync();
      final homeStyles = File('$outDir/lib/src/home_styles.dart').readAsStringSync();
      final sharedStyles = File('$outDir/lib/src/shared_styles.dart').existsSync()
          ? File('$outDir/lib/src/shared_styles.dart').readAsStringSync()
          : '';

      // 1. Row <-> Column unified into Flex(direction: ...)
      expect(homeCode, contains('Flex('), reason: homeCode);
      expect(homeCode, contains('direction:'), reason: homeCode);
      expect(RegExp(r'Pane Alpha').allMatches(homeCode).length, 1);

      // 2. ClipRRect <-> ClipRect unified into ClipRRect without cloning Media Content
      expect(homeCode, contains('ClipRRect('));
      expect(RegExp(r'Media Content').allMatches(homeCode).length, 1);

      // 3. Mismatched Cond preserves both width breakpoint and toggle state in a SINGLE branch (no duplicated sidebar!)
      expect(RegExp(r'Drawer Sidebar').allMatches(homeCode).length, 1, reason: homeCode);
      expect(homeCode, contains('navToggleChecked'), reason: homeCode);
      expect(homeCode, contains('||'), reason: homeCode);

      // 4. StrutStyle hoisted out of screen into styles / shared_styles
      expect(homeCode, isNot(contains('StrutStyle(')));
      expect('$homeStyles\n$sharedStyles', contains('StrutStyle('));

      // 5. No redundant `context.isDark ?` inside an `if (!context.isDark)` guard
      final darkCondMatch = RegExp(r'if \(!context\.isDark\)([\s\S]{0,400})').firstMatch(homeCode);
      if (darkCondMatch != null) {
        expect(darkCondMatch.group(1), isNot(contains('context.isDark ?')));
      }

      // 6. Repeated stateful chart bars extracted and folded into a collection-for loop
      expect(homeCode, contains('for (final '), reason: homeCode);

      // Write a live Flutter widget test verifying mismatched Cond + responsive Flex + bar toggle!
      File('$outDir/test/r8_live_test.dart').writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:r8_compaction_pkg/r8_compaction_pkg.dart';

void main() {
  testWidgets('mismatched Cond sidebar toggles on mobile and mounts automatically on desktop', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1.0;

    // 1) Start at mobile 390px: sidebar hidden initially.
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: Home()));
    await tester.pumpAndSettle();
    expect(find.text('Drawer Sidebar'), findsNothing);
    expect(find.text('Pane Alpha'), findsOneWidget);

    // 2) Tap Toggle Drawer on mobile: mismatched Cond mounts Drawer Sidebar!
    await tester.tap(find.text('Toggle Drawer'));
    await tester.pumpAndSettle();
    expect(find.text('Drawer Sidebar'), findsOneWidget);

    // 3) Untoggle on mobile -> hidden again.
    await tester.tap(find.text('Toggle Drawer'));
    await tester.pumpAndSettle();
    expect(find.text('Drawer Sidebar'), findsNothing);

    // 4) Resize live to desktop 1280px -> sidebar mounts even while unchecked!
    tester.view.physicalSize = const Size(1280, 900);
    await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: Home()));
    await tester.pumpAndSettle();
    expect(find.text('Drawer Sidebar'), findsOneWidget);

    // 5) Tap Metric B radio label -> bars stay mounted without error.
    await tester.tap(find.text('Metric B'));
    await tester.pumpAndSettle();
    expect(find.text('Mon'), findsOneWidget);
    expect(find.text('Thu'), findsOneWidget);
  });
}
''');

      final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: outDir);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');

      final analyze = Process.runSync(
        _flutter,
        ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
        workingDirectory: outDir,
      );
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');

      final testRun = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: outDir);
      expect(testRun.exitCode, 0, reason: '${testRun.stdout}\n${testRun.stderr}');
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
