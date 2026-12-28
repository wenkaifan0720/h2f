/// End-to-end JSX handlers, including the generated Flutter package.
@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:h2f/src/emitter.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:test/test.dart';

import 'wave26c_support.dart' show bunBin, flutterBin;

const _pages = {
  'Together': '''
import { useState } from "react";
export default function Together({ onOpen }: any) {
  const [a, setA] = useState(false);
  const [b, setB] = useState(false);
  return <main>
    <button onClick={() => { setA(true); setB(true); onOpen("sheet", 3); }}>Both</button>
    {a && <p>First</p>}{b && <p>Second</p>}
  </main>;
}''',
  'Replace': '''
import { useState } from "react";
export default function Replace() {
  const [val, setVal] = useState("a");
  return <main>
    <button onClick={() => { setVal("b"); setVal("c"); }}>Choose</button>
    <p>{val}</p>
  </main>;
}''',
  'Twice': '''
import { useState } from "react";
export default function Twice() {
  const [open, setOpen] = useState(false);
  return <main>
    <button onClick={() => { setOpen(v => !v); setOpen(v => !v); }}>Twice</button>
    <p>{open ? "Open" : "Closed"}</p>
  </main>;
}''',
  'Mixed': '''
import { useState } from "react";
export default function Mixed({ onFlip }: any) {
  const [open, setOpen] = useState(true);
  const [val, setVal] = useState("a");
  return <main>
    <button onClick={() => { setOpen(true); setOpen(v => !v); }}>Reset</button>
    <button onClick={() => { setOpen(!open); setOpen(!open); }}>Snapshot</button>
    <button onClick={() => { setOpen(v => !v); setOpen(v => !v); onFlip(); }}>Cancel</button>
    <button onClick={() => { setVal("b"); setOpen(false); setVal("c"); setVal("b"); }}>Back</button>
    <p>{open ? "Open" : "Closed"}</p>
    <p>{val}</p>
  </main>;
}''',
  'Checks': '''
import { useState } from "react";
export default function Checks({ onChange }: any) {
  const [open, setOpen] = useState(false);
  const [extra, setExtra] = useState(false);
  return <main>
    <input type="checkbox" checked={open} onChange={(e) => { setExtra(true); setOpen(v => !v); onChange(e.target.checked, 5); }} />
    <p>{open ? "Open" : "Closed"}</p>
    {extra && <p>Extra</p>}
  </main>;
}''',
  'Guards': '''
export default function Guards({ onBuy, onSave }: any) {
  const allowed = false;
  return <main>
    <button onClick={() => allowed && onBuy(7)}>Blocked</button>
    <button onClick={() => { if (!allowed) { return; } onSave(8); }}>Early</button>
    <button onClick={() => !allowed && onBuy(9)}>Buy</button>
    <button onClick={() => onSave && onSave(10)}>Save</button>
  </main>;
}''',
};

Future<Page> _read(Directory dir, String name, String source) async {
  final site = Directory('${dir.path}/site')..createSync();
  final input = File('${site.path}/$name.tsx')..writeAsStringSync(source);
  final ir = '${dir.path}/ir';
  final read = await Process.run(bunBin, [
    'src/cli.ts',
    input.path,
    '-o',
    ir,
    '--site-root',
    site.path,
  ], workingDirectory: '${Directory.current.parent.path}/reader');
  expect(read.exitCode, 0, reason: '${read.stdout}\n${read.stderr}');
  return Page.fromJson(jsonDecode(File('$ir/$name/page.json').readAsStringSync()) as Map<String, dynamic>, id: name);
}

void main() {
  late Directory dir;
  late String out;
  String code(String name) => File('$out/lib/src/$name.dart').readAsStringSync();

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('h2f_state_guards_');
    out = '${dir.path}/app';
    final pages = [for (final entry in _pages.entries) await _read(dir, entry.key, entry.value)];
    final result = writePackage(
      pages,
      out,
      name: 'audit_app',
      options: const Options(verifyIr: true, splitStyles: true),
    );
    expect(result.emitted.diagnostics, isEmpty);
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  for (final name in ['together', 'replace', 'twice', 'checks']) {
    test('$name uses exactly one tap for all writes', () {
      final dart = code(name);
      expect('TapAction('.allMatches(dart), hasLength(1), reason: dart);
      expect(dart, isNot(contains('StateToggle(')));
      expect(dart, isNot(contains('CssStates.activate')));
    });
  }

  test('a transaction invokes its typed callback once, even if its writes cancel', () {
    expect("?.call('sheet', 3)".allMatches(code('together')), hasLength(1), reason: code('together'));
    expect('onFlip?.call()'.allMatches(code('mixed')), hasLength(1), reason: code('mixed'));
  });

  test('local fields commit together before the callback', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'root': {
        'id': 'root',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [],
      },
    }, id: 'local');
    final writes = [
      for (final owner in ['a', 'b'])
        Call('CssStates.activate', pos: [const Lit('context'), Lit.string('$owner:checked')], ctorConst: false),
      const Lit('after()', k: false),
    ];
    final body = Call(
      'TapAction',
      named: {
        'onTap': Fn('', Call(callbackSequence, pos: writes, ctorConst: false)),
        'child': Call(
          'SizedBox',
          named: {
            for (final (axis, owner) in [('width', 'a'), ('height', 'b')])
              axis: Call(
                'context.stateOf',
                pos: [
                  Lit.string(owner),
                  const Lit('1.0'),
                  MapX(['$owner:checked'], const [Lit('2.0')]),
                ],
                ctorConst: false,
              ),
          },
        ),
      },
      ctorConst: false,
    );
    final graph = PostStateGraphForTest(page, Call('_Pair'), defs: [IrDef('_Pair', body)])..lowerCssStates();
    final action = graph.definition('_Pair').body as Call;
    final steps = ((action.named['onTap'] as Fn).body as Call).pos;
    expect(steps, hasLength(2));
    final commit = steps.first as Call;
    expect(commit.name, 'setState');
    expect(' = !'.allMatches(commit.render()), hasLength(2));
    expect(steps.last.render(), 'after()');
  });

  test('only reachable guarded payloads reach the screen', () {
    final dart = code('guards');
    expect(dart, isNot(contains('?.call(7)')));
    expect(dart, isNot(contains('?.call(8)')));
    expect(dart, contains('?.call(9)'));
    expect(dart, contains('?.call(10)'));
  });

  test('Flutter taps the generated transactions and guards', () async {
    for (final name in _pages.keys) {
      printOnFailure(code(name.toLowerCase()));
    }
    File('$out/test/handlers_test.dart').writeAsStringSync(_widgetTests);
    for (final args in [
      ['pub', 'get', '--offline'],
      ['test', '--no-pub', '-r', 'expanded', 'test/handlers_test.dart'],
    ]) {
      final result = await Process.run(flutterBin, args, workingDirectory: out);
      expect(result.exitCode, 0, reason: '$args\n${result.stdout}\n${result.stderr}');
    }
  });
}

const _widgetTests = r'''
import 'package:css_box/css_box.dart';
import 'package:css_box/runtime.dart' show HtmlCheckbox;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:audit_app/audit_app.dart';

void main() {
  Future<void> show(WidgetTester tester, Widget screen) => tester.pumpWidget(
    WidgetsApp(color: const Color(0xffffffff), builder: (context, _) => screen),
  );

  // JSX conditional text is lowered into runs in a CSS inline flow.
  Finder run(String text) {
    bool containsRun(InlineNode node) => switch (node) {
      InlineText t => t.text == text,
      InlineBox b => b.children.any(containsRun),
      _ => false,
    };
    return find.byWidgetPredicate((w) => w is InlineFlow && w.children.any(containsRun));
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('both cells change and the callback runs once per tap', (tester) async {
    final log = <Object>[];
    await show(tester, Together(onOpen: (name, count) => log.add((name, count))));
    expect(find.text('First', findRichText: true), findsNothing);
    expect(find.text('Second', findRichText: true), findsNothing);
    await tap(tester, 'Both');
    expect(find.text('First', findRichText: true), findsOneWidget);
    expect(find.text('Second', findRichText: true), findsOneWidget);
    expect(log, [('sheet', 3)]);
    await tap(tester, 'Both');
    expect(log, [('sheet', 3), ('sheet', 3)]);
  });

  testWidgets('last replacement wins', (tester) async {
    await show(tester, const Replace());
    expect(run('a'), findsOneWidget);
    await tap(tester, 'Choose');
    expect(run('c'), findsOneWidget);
    expect(run('b'), findsNothing);
  });

  testWidgets('functional toggles cancel', (tester) async {
    await show(tester, const Twice());
    expect(run('Closed'), findsOneWidget);
    await tap(tester, 'Twice');
    expect(run('Closed'), findsOneWidget);
    expect(run('Open'), findsNothing);
  });

  testWidgets('pending updates and snapshot reads stay distinct', (tester) async {
    var calls = 0;
    await show(tester, Mixed(onFlip: () => calls++));
    expect(run('Open'), findsOneWidget);
    await tap(tester, 'Reset');
    expect(run('Closed'), findsOneWidget);
    await tap(tester, 'Reset');
    expect(run('Closed'), findsOneWidget);
    await tap(tester, 'Snapshot');
    expect(run('Open'), findsOneWidget);
    await tap(tester, 'Cancel');
    expect(run('Open'), findsOneWidget);
    expect(calls, 1);
    await tap(tester, 'Back');
    expect(run('Closed'), findsOneWidget);
    expect(run('b'), findsOneWidget);
    expect(run('c'), findsNothing);
  });

  testWidgets('skipped calls never fire, reachable calls still do', (tester) async {
    final log = <Object>[];
    await show(tester, Guards(onBuy: log.add, onSave: log.add));
    await tap(tester, 'Blocked');
    await tap(tester, 'Early');
    expect(log, isEmpty);
    await tap(tester, 'Buy');
    await tap(tester, 'Save');
    expect(log, [9, 10]);
  });

  testWidgets('a controlled input reports the new checked value once', (tester) async {
    final log = <Object>[];
    await show(tester, Checks(onChange: (checked, number) => log.add((checked, number))));
    await tester.tap(find.byType(HtmlCheckbox));
    await tester.pumpAndSettle();
    expect(run('Open'), findsOneWidget);
    expect(find.text('Extra', findRichText: true), findsOneWidget);
    expect(log, [(true, 5)]);
    await tester.tap(find.byType(HtmlCheckbox));
    await tester.pumpAndSettle();
    expect(run('Closed'), findsOneWidget);
    expect(log, [(true, 5), (false, 5)]);
  });
}
''';
