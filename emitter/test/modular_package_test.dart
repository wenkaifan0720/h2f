import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

void main() {
  test(
    'Round 9: --layout modular emits theme/components/screens/runtime, avoids state.dart part collision, writes h2f_manifest.json, and passes flutter analyze & test on both package and example/',
    () {
      final tmp = Directory.systemTemp.createTempSync('h2f_r9_modular_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final siteDir = Directory('${tmp.path}/site')..createSync();
      File('${siteDir.path}/shared.css').writeAsStringSync('''
:root {
  --brand: #2563eb;
  --surface: #ffffff;
  --ink: #0f172a;
}
@media (prefers-color-scheme: dark) {
  :root {
    --surface: #0b1120;
    --ink: #f8fafc;
  }
}
* { box-sizing: border-box; margin: 0; padding: 0; }
body { font-family: sans-serif; background: var(--surface); color: var(--ink); padding: 16px; }
.nav { display: flex; gap: 12px; margin-bottom: 16px; }
.nav a { color: var(--brand); text-decoration: none; padding: 6px 10px; border-radius: 8px; }
.nav a:hover { background: #dbeafe; }
.grid { display: grid; grid-template-columns: 1fr; gap: 12px; }
@media (min-width: 768px) {
  .grid { grid-template-columns: repeat(2, 1fr); }
}
.card { padding: 14px; border-radius: 12px; border: 1px solid #cbd5e1; background: var(--surface); }
.card:hover { border-color: var(--brand); }
.badge { display: inline-block; padding: 4px 8px; border-radius: 999px; background: var(--brand); color: #fff; font-size: 12px; }
#panel-toggle { display: none; }
.panel-box { display: none; padding: 12px; margin-top: 8px; border: 1px solid var(--brand); border-radius: 8px; }
#panel-toggle:checked ~ .panel-box { display: block; }
''');

      File('${siteDir.path}/home.html').writeAsStringSync('''<!doctype html>
<html>
<head>
  <meta charset="utf-8">
  <title>Home Screen</title>
  <link rel="stylesheet" href="shared.css">
</head>
<body>
  <nav class="nav">
    <a href="home.html">Home</a>
    <a href="state.html">State Page</a>
  </nav>
  <section class="grid">
    <article class="card"><span class="badge">Alpha</span><h2>Card One</h2><p>First home card.</p></article>
    <article class="card"><span class="badge">Beta</span><h2>Card Two</h2><p>Second home card.</p></article>
    <article class="card"><span class="badge">Gamma</span><h2>Card Three</h2><p>Third home card.</p></article>
  </section>
</body>
</html>''');

      // Screen deliberately named `state.html` with interactive toggle + cards
      // to verify dynamic part-name reservation never collides with `state.dart`.
      File('${siteDir.path}/state.html').writeAsStringSync('''<!doctype html>
<html>
<head>
  <meta charset="utf-8">
  <title>State Screen</title>
  <link rel="stylesheet" href="shared.css">
</head>
<body>
  <nav class="nav">
    <a href="home.html">Home</a>
    <a href="state.html">State Page</a>
  </nav>
  <input id="panel-toggle" type="checkbox">
  <label for="panel-toggle" class="badge">Toggle Details</label>
  <div class="panel-box">Revealed stateful details</div>
  <section class="grid">
    <article class="card"><span class="badge">One</span><h2>State Card A</h2><p>State card description A.</p></article>
    <article class="card"><span class="badge">Two</span><h2>State Card B</h2><p>State card description B.</p></article>
    <article class="card"><span class="badge">Three</span><h2>State Card C</h2><p>State card description C.</p></article>
  </section>
  <section class="state-metrics">
    <div class="metric-tile"><strong>99.9%</strong><span>Uptime</span></div>
    <div class="metric-tile"><strong>12ms</strong><span>Latency</span></div>
  </section>
  <section class="state-notes">
    <div class="note-row"><em>Note A</em><p>First state-only note.</p></div>
    <div class="note-row"><em>Note B</em><p>Second state-only note.</p></div>
  </section>
</body>
</html>''');

      // 1) Reject invalid --layout value with exit 64.
      final badLayout = Process.runSync(
        Platform.resolvedExecutable,
        [
          '--packages=.dart_tool/package_config.json',
          'bin/h2f.dart',
          'convert',
          siteDir.path,
          '--layout',
          'bogus',
          '-o',
          '${tmp.path}/bad',
        ],
        workingDirectory: Directory.current.path,
      );
      expect(badLayout.exitCode, 64);
      expect(badLayout.stderr.toString(), contains('--layout'));

      // 2) Convert with --layout modular --split-sections.
      final outDir = '${tmp.path}/modular_pkg';
      final res = Process.runSync(
        Platform.resolvedExecutable,
        [
          '--packages=.dart_tool/package_config.json',
          'bin/h2f.dart',
          'convert',
          siteDir.path,
          '--layout',
          'modular',
          '--split-sections',
          '--widths',
          '390,768,1280',
          '--name',
          'modular_demo_pkg',
          '-o',
          outDir,
        ],
        workingDirectory: Directory.current.path,
      );
      expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');

      // 3) Verify clean modular directory structure.
      expect(File('$outDir/lib/modular_demo_pkg.dart').existsSync(), isTrue);
      expect(File('$outDir/lib/src/theme/tokens.dart').existsSync(), isTrue);
      expect(File('$outDir/lib/src/theme/shared_styles.dart').existsSync(), isTrue);
      expect(File('$outDir/lib/src/components/components.dart').existsSync(), isTrue);
      expect(File('$outDir/lib/src/runtime/html_request.dart').existsSync(), isFalse);
      expect(File('$outDir/lib/modular_demo_pkg.dart').readAsStringSync(), contains("package:css_box/runtime.dart"));
      expect(File('$outDir/lib/src/screens/state/state.dart').existsSync(), isTrue);
      // Verify `state/state.dart` is a library (not overwritten by a `part of 'state.dart'` collision!).
      final stateEntry = File('$outDir/lib/src/screens/state/state.dart').readAsStringSync();
      expect(stateEntry, contains('extends StatefulWidget'));
      expect(stateEntry, contains("part '"));
      expect(stateEntry, isNot(contains("part 'state.dart';")));
      expect(stateEntry, isNot(startsWith("part of 'state.dart'")));

      // 4) Verify h2f_manifest.json lists all generated files accurately.
      final manifestFile = File('$outDir/h2f_manifest.json');
      expect(manifestFile.existsSync(), isTrue);
      final manifest = jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
      expect(manifest['schemaVersion'], 1);
      expect(manifest['package'], 'modular_demo_pkg');
      expect(manifest['layout'], 'modular');
      expect(manifest['tokens'], 'lib/src/theme/tokens.dart');
      expect(manifest['sharedStyles'], 'lib/src/theme/shared_styles.dart');
      expect(manifest['components'], 'lib/src/components/components.dart');
      expect(File('$outDir/${manifest['library']}').existsSync(), isTrue);
      final screens = (manifest['screens'] as List).cast<Map<String, dynamic>>();
      expect(screens.length, 2);
      for (final s in screens) {
        expect(File('$outDir/${s['entry']}').existsSync(), isTrue);
        if (s['styles'] != null) {
          expect(File('$outDir/${s['styles']}').existsSync(), isTrue);
        }
        for (final p in (s['parts'] as List).cast<String>()) {
          expect(File('$outDir/$p').existsSync(), isTrue);
        }
      }

      // 5) Re-converting into the same output directory succeeds (manifest recognized as h2f marker).
      final rerun = Process.runSync(
        Platform.resolvedExecutable,
        [
          '--packages=.dart_tool/package_config.json',
          'bin/h2f.dart',
          'convert',
          siteDir.path,
          '--layout',
          'modular',
          '--split-sections',
          '--widths',
          '390,768,1280',
          '--name',
          'modular_demo_pkg',
          '-o',
          outDir,
        ],
        workingDirectory: Directory.current.path,
      );
      expect(rerun.exitCode, 0, reason: '${rerun.stdout}\n${rerun.stderr}');

      // 6) Verify flutter pub get + analyze --fatal-infos --fatal-warnings + flutter test on package.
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

      // 7) Verify example/ preview app ALSO passes flutter pub get + flutter analyze --fatal-infos --fatal-warnings!
      final exDir = '$outDir/example';
      final exPub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: exDir);
      expect(exPub.exitCode, 0, reason: '${exPub.stdout}\n${exPub.stderr}');

      final exAnalyze = Process.runSync(
        _flutter,
        ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
        workingDirectory: exDir,
      );
      expect(exAnalyze.exitCode, 0, reason: '${exAnalyze.stdout}\n${exAnalyze.stderr}');
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
