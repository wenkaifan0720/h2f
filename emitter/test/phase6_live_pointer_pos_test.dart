/// Live Flutter widget tests verifying PR #94's CSS UI 4 §5.2 `pointer-events`
/// hit-testing (click-through, self-`none` + child-`auto` bubbling, hover opt-in,
/// reparented `position: fixed`) and CSS Position 3 §4.2 vertical/horizontal
/// auto-margin centering geometry in a real Flutter render tree.
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';
final _bun = Platform.environment['H2F_BUN'] ?? 'bun';

void main() {
  test('Live Flutter hit-testing (pointer-events) and geometry (Positioned vertical auto-margin)', () {
    final emitterRoot = Directory.current.path;
    final readerCli = File('$emitterRoot/../reader/src/cli.ts').absolute.path;

    final dir = Directory.systemTemp.createTempSync('h2f_p6_live_pe_pos_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final htmlFile = File('${dir.path}/live_demo.html')
      ..writeAsStringSync(r'''
<!doctype html>
<html>
<head>
<style>
  * { box-sizing: border-box; }
  body { margin: 0; font: 14px/1.3 sans-serif; background: #ffffff; color: #111111; }

  /* 1. Click-through overlay */
  .overlay-stage { position: relative; width: 200px; height: 60px; }
  .under-link {
    position: absolute; left: 0; top: 0; width: 200px; height: 60px;
    display: block; background: #dbeafe; color: #1e3a8a; text-decoration: none;
  }
  .none-overlay {
    position: absolute; left: 0; top: 0; width: 200px; height: 60px;
    pointer-events: none; background: rgba(0, 0, 0, 0.1);
  }

  /* 2. Self pointer-events:none block link with pointer-events:auto child */
  .self-none-stage { position: relative; width: 200px; height: 200px; }
  .behind-link {
    position: absolute; left: 0; top: 0; width: 200px; height: 200px;
    display: block; background: #fef3c7; color: #78350f; text-decoration: none;
  }
  .card-link {
    position: absolute; left: 0; top: 0; width: 200px; height: 200px;
    display: block; pointer-events: none; background: #ef4444; color: #ffffff; text-decoration: none;
  }
  .card-hit {
    display: block; width: 60px; height: 60px;
    pointer-events: auto; background: #22c55e; color: #ffffff;
  }

  /* 3. Dynamic hover opt-in on descendant under pointer-events:none parent */
  #control { width: 120px; height: 40px; background: #e2e8f0; }
  .hover-pe-wrap { pointer-events: none; display: flex; flex-direction: row; gap: 8px; }
  .hover-pe-wrap a {
    pointer-events: none; display: block; width: 80px; height: 40px;
    background: #fca5a5; color: #111111; text-decoration: none;
  }
  #control:hover + .hover-pe-wrap .opt-b { pointer-events: auto; background: #86efac; }

  /* 4. Reparented position:fixed descendant under pointer-events:none */
  .fixed-wrap { pointer-events: none; }
  .fixed-dead {
    position: fixed; top: 10px; right: 10px; width: 80px; height: 40px;
    display: block; background: #cbd5e1; color: #111111; text-decoration: none;
  }

  /* 5. CSS Position 3 §4.2 vertical auto-margin centering with percentage height */
  .pos-stage { position: relative; width: 200px; height: 200px; background: #f3f4f6; }
  .pos-vcenter {
    position: absolute; left: 0; top: 0; bottom: 0; margin: auto 0;
    width: 100px; height: 50%; background: #3b82f6; color: #ffffff;
  }
</style>
</head>
<body>
  <div class="overlay-stage">
    <a class="under-link" href="/under">Under</a>
    <div class="none-overlay"></div>
  </div>

  <div class="self-none-stage">
    <a class="behind-link" href="/behind">Behind</a>
    <a class="card-link" href="/card"><span class="card-hit">Hit</span></a>
  </div>

  <div id="control">HoverMe</div>
  <div class="hover-pe-wrap">
    <a class="opt-a" href="/opt-a">DeadA</a>
    <a class="opt-b" href="/opt-b">LiveB</a>
  </div>

  <div class="fixed-wrap">
    <a class="fixed-dead" href="/fixed-dead">FixedDead</a>
  </div>

  <div class="pos-stage">
    <div class="pos-vcenter">VCenter</div>
  </div>
</body>
</html>
''');

    final irDir = Directory('${dir.path}/ir')..createSync(recursive: true);
    final readRes = Process.runSync(_bun, [
      readerCli,
      htmlFile.path,
      '--viewport',
      '600x800',
      '-o',
      irDir.path,
    ]);
    expect(readRes.exitCode, 0, reason: 'reader failed: ${readRes.stderr}');

    final pageJson = jsonDecode(File('${irDir.path}/live_demo/page.json').readAsStringSync()) as Map<String, dynamic>;
    final page = Page.fromJson(pageJson, id: 'live_demo');

    final pkgDir = Directory('${dir.path}/live_pkg')..createSync(recursive: true);
    writePackage(
      [page],
      pkgDir.path,
      name: 'live_pe_pos_demo',
      options: const Options(states: true, webLinks: true, verifyIr: true),
    );

    File('${pkgDir.path}/test/live_pe_pos_widget_test.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync(r'''
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_pe_pos_demo/live_pe_pos_demo.dart';

Finder findBgColor(Color c) => find.byWidgetPredicate((w) {
  if (w is ColoredBox && w.color == c) return true;
  if (w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == c) return true;
  return false;
});

void main() {
  testWidgets('pointer-events hit-testing and vertical auto-margin geometry', (tester) async {
    tester.view.physicalSize = const Size(600, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dispatched = <String>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(600, 800)),
          child: LiveDemo(
            onRequest: (req) => dispatched.add(req.uri),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Click-through overlay: tapping center of overlay hits /under.
    final underRect = tester.getRect(findBgColor(const Color(0xFFDBEAFE)).first);
    await tester.tapAt(underRect.center);
    await tester.pump();
    expect(dispatched, ['/under'], reason: 'pointer-events:none overlay must pass taps to /under');
    dispatched.clear();

    // 2. Self pointer-events:none link with pointer-events:auto child:
    //    - tapping green child dispatches /card
    //    - tapping red area outside green child passes through to /behind
    final greenRect = tester.getRect(findBgColor(const Color(0xFF22C55E)).first);
    final redRect = tester.getRect(findBgColor(const Color(0xFFEF4444)).first);
    await tester.tapAt(greenRect.center);
    await tester.pump();
    expect(dispatched, ['/card'], reason: 'pointer-events:auto descendant must bubble click to /card');
    dispatched.clear();

    final redOnlyPoint = Offset(redRect.right - 20, redRect.bottom - 20);
    expect(greenRect.contains(redOnlyPoint), isFalse);
    await tester.tapAt(redOnlyPoint);
    await tester.pump();
    expect(dispatched, ['/behind'], reason: 'pointer-events:none parent background must pass click through to /behind');
    dispatched.clear();

    // 3. Dynamic hover opt-in (#control:hover + .hover-pe-wrap .opt-b { pointer-events: auto }):
    final deadARect = tester.getRect(find.text('DeadA'));
    final liveBRect = tester.getRect(find.text('LiveB'));
    await tester.tapAt(deadARect.center);
    await tester.tapAt(liveBRect.center);
    await tester.pump();
    expect(dispatched, isEmpty, reason: 'before hover, both /opt-a and /opt-b must ignore taps');

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    final controlRect = tester.getRect(find.text('HoverMe'));
    await mouse.moveTo(controlRect.center);
    await tester.pumpAndSettle();

    // While hovered, LiveB becomes clickable, DeadA stays ignored.
    await tester.tapAt(tester.getRect(find.text('DeadA')).center);
    await tester.pump();
    expect(dispatched, isEmpty, reason: 'DeadA must stay ignored while #control is hovered');

    await tester.tapAt(tester.getRect(find.text('LiveB')).center);
    await tester.pump();
    expect(dispatched, ['/opt-b'], reason: 'LiveB must receive clicks when #control is hovered');
    dispatched.clear();

    // 4. Reparented position:fixed link under pointer-events:none stays ignored.
    final fixedRect = tester.getRect(find.text('FixedDead'));
    await tester.tapAt(fixedRect.center);
    await tester.pump();
    expect(dispatched, isEmpty, reason: 'position:fixed link inheriting pointer-events:none must ignore taps');

    // 5. CSS Position 3 §4.2 vertical auto-margin centering:
    //    200x200 relative stage with height:50% (100px), top:0, bottom:0, margin:auto 0 -> top offset == 50.0px.
    final stageRect = tester.getRect(findBgColor(const Color(0xFFF3F4F6)).first);
    final blueRect = tester.getRect(findBgColor(const Color(0xFF3B82F6)).first);
    expect(stageRect.width, closeTo(200.0, 0.5));
    expect(stageRect.height, closeTo(200.0, 0.5));
    expect(blueRect.width, closeTo(100.0, 0.5));
    expect(blueRect.height, closeTo(100.0, 0.5));
    expect(blueRect.top - stageRect.top, closeTo(50.0, 0.5));
  });
}
''');

    final pubGet = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: pkgDir.path);
    expect(pubGet.exitCode, 0, reason: 'flutter pub get failed: ${pubGet.stdout}\n${pubGet.stderr}');

    final analyze = Process.runSync(
      _flutter,
      ['analyze', '--fatal-infos', '--fatal-warnings'],
      workingDirectory: pkgDir.path,
    );
    expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');

    final liveTest = Process.runSync(
      _flutter,
      ['test', 'test/live_pe_pos_widget_test.dart'],
      workingDirectory: pkgDir.path,
    );
    expect(
      liveTest.exitCode,
      0,
      reason:
          'flutter test failed:\n${liveTest.stdout}\n${liveTest.stderr}\n--- GENERATED ---\n'
          '${File('${pkgDir.path}/lib/src/live_demo.dart').readAsStringSync()}',
    );
  });
}
