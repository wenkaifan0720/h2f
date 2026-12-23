/// Wave 11 (Round 4 PR #61): End-to-end interactive `<details>`/`<summary>`,
/// `<dialog>` top-layer + `::backdrop` + Escape + re-open, and CSS `fontFamilyFallback`.
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';
final _bun = Platform.environment['H2F_BUN'] ?? 'bun';

String _emitJson(Map<String, dynamic> pageJson, {Options options = const Options(plain: true, keys: false)}) {
  final page = Page.fromJson(pageJson, id: 'w11_font_case');
  final tokens = Tokens();
  final emitter = Emitter(page, tokens, options: options);
  emitter.lower();
  emitter.render();
  tokens.frozen = true;
  return emitter.render();
}

void main() {
  test('Wave 11: live Flutter widget tests for <details>/<summary>, <dialog> modal/backdrop/Escape/re-open, and fontFamilyFallback', () {
    final emitterRoot = Directory.current.path;
    final readerCli = File('$emitterRoot/../reader/src/cli.ts').absolute.path;

    final dir = Directory.systemTemp.createTempSync('h2f_w11_dialog_details_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final htmlFile = File('${dir.path}/w11_demo.html')
      ..writeAsStringSync(r'''
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
  body {
    margin: 0;
    padding: 16px;
    font-family: 'AppleGothic', 'Geist', 'Hiragino Sans', sans-serif;
    font-size: 15px;
    line-height: 1.4;
    background: #ffffff;
    color: #111111;
  }
  .btn {
    display: inline-block;
    padding: 8px 12px;
    margin: 4px 4px 4px 0;
    background: #e5e7eb;
    color: #111111;
    border: 1px solid #cbd5e1;
    border-radius: 6px;
    cursor: pointer;
  }
  #bg-chk { position: absolute; opacity: 0; width: 1px; height: 1px; }
  .bg-pill { display: inline-block; padding: 6px 10px; background: #e2e8f0; color: #111; }
  #bg-chk:checked + .bg-pill { background: #16a34a; color: #ffffff; }
  details { margin: 8px 0; padding: 6px; border: 1px solid #e2e8f0; }
  #modal-dlg {
    width: 280px;
    padding: 16px;
    background: #ffffff;
    border: 1px solid #334155;
    border-radius: 10px;
  }
  #modal-dlg::backdrop {
    background-color: rgba(15, 23, 42, 0.55);
    backdrop-filter: blur(4px);
  }
  #any-dlg {
    width: 240px;
    padding: 14px;
    background: #fef9c3;
    border: 1px solid #ca8a04;
  }
  #any-dlg::backdrop {
    background-color: rgba(0, 0, 0, 0.35);
  }
  #open-dlg {
    position: relative;
    margin: 8px 0;
    padding: 10px;
    background: #eff6ff;
    border: 1px solid #3b82f6;
  }
</style>
</head>
<body>
  <!-- Underlying page control to verify modal scrim blocks taps -->
  <label for="bg-chk">
    <input type="checkbox" id="bg-chk">
    <span class="bg-pill">Bg Toggle</span>
  </label>

  <!-- 1. <details> with direct plain text Run child -->
  <details id="det-run"><summary>Run Question</summary>Plain text answer</details>

  <!-- 2. <details> with no <summary> -> implicit "Details" summary -->
  <details id="det-implicit"><p>Implicit body text</p></details>

  <!-- 3. <details> with <summary> after <p> -> summary renders above body -->
  <details id="det-reorder"><p>Ordered Body</p><summary>Ordered Title</summary></details>

  <!-- 4. Modal <dialog> with command=show-modal, command=close, ::backdrop, Escape -->
  <div>
    <button class="btn" commandfor="modal-dlg" command="show-modal">Open Modal</button>
    <button class="btn" commandfor="any-dlg" command="show-modal">Open Any Modal</button>
    <button class="btn" commandfor="open-dlg" command="show-modal">Reopen Initial</button>
  </div>

  <dialog id="modal-dlg">
    <div>Modal Header</div>
    <button class="btn" commandfor="modal-dlg" command="close">Close Modal</button>
  </dialog>

  <!-- 5. Modal <dialog closedby="any"> -> backdrop click closes -->
  <dialog id="any-dlg" closedby="any">
    <div>Light Dismiss Dialog</div>
  </dialog>

  <!-- 6. Initially open <dialog open> -> close via command=close, re-open via command=show-modal -->
  <dialog id="open-dlg" open>
    <div>Initially Open Dialog</div>
    <button class="btn" commandfor="open-dlg" command="close">Close Initial</button>
  </dialog>
</body>
</html>
''');

    final readOut = Directory('${dir.path}/read')..createSync();
    final pagesList = File('${dir.path}/pages.txt')..writeAsStringSync('w11_demo\t${htmlFile.path}\n');
    final readRun = Process.runSync(_bun, [readerCli, '--pages', pagesList.path, '-o', readOut.path]);
    expect(readRun.exitCode, 0, reason: 'reader failed:\n${readRun.stdout}\n${readRun.stderr}');

    final page = Page.read('${readOut.path}/w11_demo/page.json');
    final pkgDir = Directory('${dir.path}/pkg');
    writePackage(
      [page],
      pkgDir.path,
      name: 'w11_demo_pkg',
      options: const Options(plain: true, splitStyles: true),
    );

    expect(File('${pkgDir.path}/lib/src/css_states.dart').existsSync(), isFalse);
    final screenSrc = File('${pkgDir.path}/lib/src/w11_demo.dart').readAsStringSync();
    final stylesSrc = File('${pkgDir.path}/lib/src/w11_demo_styles.dart').readAsStringSync();
    for (final banned in const ['CssStates', 'StateOwner', 'StateToggle', 'CssState(']) {
      expect(screenSrc, isNot(contains(banned)), reason: 'screen leaked $banned');
      expect(stylesSrc, isNot(contains(banned)), reason: 'styles leaked $banned');
    }
    // Secondary CSS font-family stack preserved in fontFamilyFallback.
    expect('$screenSrc\n$stylesSrc', contains('fontFamilyFallback'));
    expect('$screenSrc\n$stylesSrc', contains('Hiragino Sans'));

    File('${pkgDir.path}/test/w11_widget_test.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync(r'''
import 'package:css_box/css_box.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:w11_demo_pkg/w11_demo_pkg.dart';

Finder findLabel(String text) => find.byWidgetPredicate((w) {
  if (w is Text && ((w.data ?? '').contains(text) || (w.textSpan?.toPlainText() ?? '').contains(text))) {
    return true;
  }
  if (w is InlineFlow) {
    bool scan(List<InlineNode> nodes) {
      for (final n in nodes) {
        if (n is InlineText && n.text.contains(text)) return true;
        if (n is InlineBox && scan(n.children)) return true;
      }
      return false;
    }
    return scan(w.children);
  }
  return false;
});

void main() {
  testWidgets('Wave 11 <details>/<summary>, <dialog> modal/backdrop/Escape/re-open work live', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        builder: (context, _) => const SizedBox(width: 390, height: 844, child: W11Demo()),
      ),
    );
    await tester.pump();

    // 1. Direct text Run inside closed <details> is hidden initially, revealed on tap, hidden again on tap.
    expect(findLabel('Run Question'), findsOneWidget);
    expect(findLabel('Plain text answer'), findsNothing);
    await tester.tap(find.ancestor(of: findLabel('Run Question'), matching: find.byType(GestureDetector)).first);
    await tester.pump();
    expect(findLabel('Plain text answer'), findsOneWidget);
    await tester.tap(find.ancestor(of: findLabel('Run Question'), matching: find.byType(GestureDetector)).first);
    await tester.pump();
    expect(findLabel('Plain text answer'), findsNothing);

    // 2. <details> with no <summary> renders clickable "Details" summary and toggles body.
    expect(findLabel('Details'), findsOneWidget);
    expect(findLabel('Implicit body text'), findsNothing);
    await tester.tap(find.ancestor(of: findLabel('Details'), matching: find.byType(GestureDetector)).first);
    await tester.pump();
    expect(findLabel('Implicit body text'), findsOneWidget);

    // 3. <details><p>Ordered Body</p><summary>Ordered Title</summary></details> puts Title above Body.
    expect(findLabel('Ordered Title'), findsOneWidget);
    expect(findLabel('Ordered Body'), findsNothing);
    await tester.tap(find.ancestor(of: findLabel('Ordered Title'), matching: find.byType(GestureDetector)).first);
    await tester.pump();
    expect(findLabel('Ordered Body'), findsOneWidget);
    final titleY = tester.getTopLeft(findLabel('Ordered Title')).dy;
    final bodyY = tester.getTopLeft(findLabel('Ordered Body')).dy;
    expect(titleY, lessThan(bodyY));

    // 4. Modal <dialog> opened via command="show-modal": renders top-layer + ::backdrop scrim,
    //    blocks taps to underlying Bg Toggle, does not dismiss on scrim click (default closedby),
    //    closes on Escape, re-opens cleanly, and closes via command="close".
    bool bgChecked() => find
        .byWidgetPredicate(
          (w) =>
              w is ColoredBox && w.color == const Color(0xFF16A34A) ||
              (w is DecoratedBox &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).color == const Color(0xFF16A34A)),
        )
        .evaluate()
        .isNotEmpty;

    expect(bgChecked(), isFalse);
    expect(findLabel('Modal Header'), findsNothing);
    final bgToggleCenter = tester.getCenter(findLabel('Bg Toggle'));

    await tester.tap(findLabel('Open Modal'));
    await tester.pump();
    expect(findLabel('Modal Header'), findsOneWidget);
    // ::backdrop renders ColoredBox(rgba(15,23,42,0.55) == 0x8C0F172A) and BackdropFilter.
    expect(
      find.byWidgetPredicate((w) => w is ColoredBox && w.color == const Color(0x8C0F172A)),
      findsOneWidget,
    );
    expect(find.byType(BackdropFilter), findsWidgets);

    // Modal dialog box is centered (not stretched full-viewport).
    final headerCenter = tester.getCenter(findLabel('Modal Header'));
    expect(headerCenter.dy, greaterThan(200));
    expect(headerCenter.dy, lessThan(650));

    // Underlying Bg Toggle is blocked by the opaque modal scrim!
    await tester.tapAt(bgToggleCenter);
    await tester.pump();
    expect(bgChecked(), isFalse);
    // Default modal stays open on backdrop click.
    expect(findLabel('Modal Header'), findsOneWidget);

    // Escape key dismisses modal dialog.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(findLabel('Modal Header'), findsNothing);

    // Re-open via command="show-modal" and close via command="close".
    await tester.tap(findLabel('Open Modal'));
    await tester.pump();
    expect(findLabel('Modal Header'), findsOneWidget);
    await tester.tap(findLabel('Close Modal'));
    await tester.pump();
    expect(findLabel('Modal Header'), findsNothing);

    // Now underlying Bg Toggle receives taps again!
    await tester.tapAt(bgToggleCenter);
    await tester.pump();
    expect(bgChecked(), isTrue);

    // 5. <dialog closedby="any"> dismisses when tapping outside on the backdrop scrim.
    expect(findLabel('Light Dismiss Dialog'), findsNothing);
    await tester.tap(findLabel('Open Any Modal'));
    await tester.pump();
    expect(findLabel('Light Dismiss Dialog'), findsOneWidget);
    // Tap top-left corner (on the backdrop outside the centered dialog).
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    expect(findLabel('Light Dismiss Dialog'), findsNothing);

    // 6. Initially-open <dialog open>: visible at rest, closed by command="close", re-opened by command="show-modal".
    expect(findLabel('Initially Open Dialog'), findsOneWidget);
    await tester.tap(findLabel('Close Initial'));
    await tester.pump();
    expect(findLabel('Initially Open Dialog'), findsNothing);
    await tester.tap(findLabel('Reopen Initial'));
    await tester.pump();
    expect(findLabel('Initially Open Dialog'), findsOneWidget);

    // 7. Runtime TextStyle preserves secondary CSS font-family fallbacks cleanly.
    final rootDefaultStyle = tester.widget<DefaultTextStyle>(find.descendant(of: find.byType(W11Demo), matching: find.byType(DefaultTextStyle)).first).style;
    expect(rootDefaultStyle.fontFamilyFallback, containsAllInOrder(['Geist', 'Hiragino Sans']));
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

    final testRun = Process.runSync(_flutter, ['test', 'test/w11_widget_test.dart'], workingDirectory: pkgDir.path);
    expect(testRun.exitCode, 0, reason: 'flutter test failed:\n${testRun.stdout}\n${testRun.stderr}');
  }, timeout: const Timeout(Duration(seconds: 120)));

  group('CSS fontFamilyFallback preservation', () {
    test('preserves secondary non-generic CSS font families and strips generic keywords', () {
      final code = _emitJson({
        'viewport': {'width': 390, 'height': 844},
        'resources': <String, dynamic>{},
        'fonts': const <Map<String, dynamic>>[],
        'root': {
          'id': 'e0',
          'tag': 'p',
          'style': {'display': 'block'},
          'text': {
            'font-family': "'AppleGothic', 'Geist', 'Hiragino Sans', ui-sans-serif, sans-serif, emoji, math, fangsong",
            'font-size': '16px',
            'color': 'rgb(0, 0, 0)',
          },
          'children': [
            {'text': 'Multilingual text'},
          ],
        },
      });
      expect(code, contains("fontFamily: 'AppleGothic'"));
      expect(code, contains("fontFamilyFallback: ['Geist', 'Hiragino Sans',]"));
      expect(code, isNot(contains("'sans-serif'")));
      expect(code, isNot(contains("'ui-sans-serif'")));
      expect(code, isNot(contains("'emoji'")));
      expect(code, isNot(contains("'math'")));
      expect(code, isNot(contains("'fangsong'")));
    });

    test('package mode qualifies bundled secondary font on system primary and avoids corrupting unbundled fallbacks on bundled primary', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w11_fonts_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final geist = File('${tmp.path}/Geist.ttf')..writeAsBytesSync(List.filled(64, 1));
      final noto = File('${tmp.path}/NotoSans.ttf')..writeAsBytesSync(List.filled(64, 2));

      // Case A: system primary ('AppleGothic') + bundled secondary ('Geist') + system secondary ('Hiragino Sans')
      final codeSysPrimary = _emitJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'resources': <String, dynamic>{},
          'fonts': [
            {'family': 'Geist', 'file': geist.path, 'weight': '400', 'style': 'normal'},
            {'family': 'AppleGothic', 'file': '/System/Library/Fonts/Supplemental/AppleGothic.ttf', 'weight': '400', 'style': 'normal'},
          ],
          'root': {
            'id': 'e0',
            'tag': 'p',
            'style': {'display': 'block'},
            'text': {
              'font-family': "'AppleGothic', 'Geist', 'Hiragino Sans', sans-serif",
              'font-size': '16px',
              'color': 'rgb(0, 0, 0)',
            },
            'children': [
              {'text': 'Mixed stack'},
            ],
          },
        },
        options: const Options(plain: true, keys: false, package: 'my_pkg'),
      );
      expect(codeSysPrimary, contains("fontFamily: 'AppleGothic'"));
      expect(codeSysPrimary, isNot(contains("package: 'my_pkg'")));
      expect(codeSysPrimary, contains("fontFamilyFallback: ['packages/my_pkg/Geist', 'Hiragino Sans',]"));

      // Case B: bundled primary ('Geist') + bundled secondary ('Noto Sans') + unbundled secondary ('Hiragino Sans')
      final codeBundledPrimary = _emitJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'resources': <String, dynamic>{},
          'fonts': [
            {'family': 'Geist', 'file': geist.path, 'weight': '400', 'style': 'normal'},
            {'family': 'Noto Sans', 'file': noto.path, 'weight': '400', 'style': 'normal'},
          ],
          'root': {
            'id': 'e0',
            'tag': 'p',
            'style': {'display': 'block'},
            'text': {
              'font-family': "'Geist', 'Noto Sans', 'Hiragino Sans', sans-serif",
              'font-size': '16px',
              'color': 'rgb(0, 0, 0)',
            },
            'children': [
              {'text': 'Bundled primary'},
            ],
          },
        },
        options: const Options(plain: true, keys: false, package: 'my_pkg'),
      );
      expect(codeBundledPrimary, contains("fontFamily: 'Geist'"));
      expect(codeBundledPrimary, contains("package: 'my_pkg'"));
      expect(codeBundledPrimary, contains("fontFamilyFallback: ['Noto Sans']"));
      // Must NOT include unbundled 'Hiragino Sans' alongside `package: 'my_pkg'` (Flutter would prefix it to packages/my_pkg/Hiragino Sans).
      expect(codeBundledPrimary, isNot(contains('Hiragino Sans')));
    });

    test('preserves emoji fallback alongside secondary CSS font-family stack', () {
      final code = _emitJson({
        'viewport': {'width': 390, 'height': 844},
        'resources': <String, dynamic>{},
        'fonts': const <Map<String, dynamic>>[],
        'root': {
          'id': 'e0',
          'tag': 'p',
          'style': {'display': 'block'},
          'text': {
            'font-family': "'AppleGothic', 'Hiragino Sans', sans-serif",
            'font-size': '16px',
            'color': 'rgb(0, 0, 0)',
          },
          'children': [
            {'text': 'Hello \u{1F600}'},
          ],
        },
      });
      expect(code, contains("fontFamilyFallback: ['Hiragino Sans', 'Apple Color Emoji',]"));
    });
  });
}
