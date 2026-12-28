/// The final audit's findings on callbacks, the screen contract, folded grid
/// rows and range inputs. Expected sizes and values are Chrome's.
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/ir/authored_component.dart' show CallbackSignatures, commonType, nullArgType;
import 'package:test/test.dart';

const _item = '''
export function Item({ row, onMove }: { row: any; onMove?: (id: string, parent: string) => void }) {
  return <li><button onClick={() => onMove?.(row.id, row.parent)}>{"move " + row.id}</button></li>;
}
''';

const _home = '''
import { useState } from "react";
import { Item } from "./Item";
const rows = [
  { id: "a", parent: null, count: 1, ok: null },
  { id: "b", parent: "p", count: null, ok: true },
  { id: "c", parent: "q", count: 3, ok: false },
];
const books = ["Dune", "Emma"], games = ["Go", "Chess"];
export default function Home({ onPick, onSwap, onClear, onSet, onSave, onMove, onRaw, onBook, onTag, onOnly, onOdd, onClose, onPlain, onGone, onOff, onDate }: any) {
  const [open, setOpen] = useState(false);  const id = "x1", idB = "x2", idAlt = "x3";
  return (
    <main style={{ padding: 16 }}>
      <button onClick={() => onPick(id, idB, id)}>pick</button>
      <button onClick={() => onSwap(id, idAlt, id, id)}>swap</button>
      <button onClick={() => onClear(null, "all")}>clear none</button>
      <button onClick={() => onClear("active", "all")}>clear active</button>
      <input type="checkbox" value="vip" onChange={(e) => onSet(e.target.value, e.target.checked)} />
      <button onClick={() => onSave(id, id)}>save</button>
      <button onClick={() => onSave(id, "flag")}>save flag</button>
      <button onClick={() => onOnly(null)}>only</button>
      <button onClick={() => onOdd(1)}>odd one</button>
      <button onClick={() => onOdd("two")}>odd two</button>
      <button onClick={() => onOdd(null)}>odd none</button>
      <button onClick={onPlain}>plain one</button>
      <button onClick={onPlain}>plain two</button>
      <button style={{ display: "none" }} onClick={() => onGone("x")}>gone</button>
      <button style={{ display: "none" }} onClick={() => onSave(id, "hidden")}>hidden save</button>
      <div style={{ display: "none" }}><button onClick={onPlain}>hidden plain</button></div>
      <button disabled onClick={() => onOff("x")}>off</button>
      <button disabled onClick={() => onSave(id, "off")}>off save</button>
      <button disabled onClick={onPlain}>off plain</button>
      <input type="date" onChange={(e) => onDate(e.target.value)} />
      <button onClick={() => setOpen(true)}>open</button>
      {open && <section><button onClick={() => onClose("panel")}>close</button></section>}
      <ul>{rows.map((r) => <Item key={r.id} row={r} onMove={(id, parent) => onMove(id, parent, id)} />)}</ul>
      <ul>{rows.map((r) => <li key={r.id}><button onClick={() => onRaw(r.parent, r.count, r.ok)}>{"raw " + r.id}</button></li>)}</ul>
      <ul>{books.map((b, i) => <li key={i}><button onClick={() => onBook(i)}>{b}</button></li>)}</ul>
      <ul>{games.map((g, i) => <li key={i}><button key="play" onClick={() => onBook(i)}>{g}</button></li>)}</ul>
      {["red", "blue", "tan"].map((t) => <label key={t} style={{ display: "block" }}><input type="checkbox" value={t} onChange={(e) => onTag(e.target.value, e.target.checked)} />{t}</label>)}
    </main>
  );
}
''';

const _more = '''
import { Item } from "./Item";
const old = [{ id: "z", parent: null }, { id: "y", parent: "m" }];
export default function More({ onRestore }: any) {
  return <main style={{ padding: 16 }}><h1>More</h1><ul>{old.map((r) => <Item key={r.id} row={r} onMove={onRestore} />)}</ul></main>;
}
''';

/// Presses that change two states and call back.
const _consent = '''
import { useState } from "react";
export default function Consent({ onBoth, onTerms }: any) {
  const [open, setOpen] = useState(false), [more, setMore] = useState(false);
  const id = "x1";
  return (
    <main style={{ padding: 16 }}>
      <button onClick={() => { setOpen(true); setMore(true); onBoth(id, null, id); }}>both</button>
      <button onClick={() => onBoth(id, "why", id)}>both why</button>
      <input type="checkbox" value="terms" onChange={(e) => { setOpen(true); setMore(true); onTerms(e.target.value, e.target.checked); }} />
      {open && <p>open</p>}
      {more && <p>more</p>}
    </main>
  );
}
''';

/// A grid of one `0fr` row: its own style, its content, and how tall Chrome
/// makes it with lines of 20px.
const _grids = <String, (String style, String content, num height)>{
  'one item': ('', _a, 0),
  'three items': ('', '$_a$_b$_c', 40),
  'loose text and an item': ('', 'Loose$_a', 40),
  'loose text': ('', 'Loose', 20),
  'padding': ('', '<div style={{ overflow: "hidden", padding: "8px 0" }}>A</div>', 16),
  'overflow: clip': ('', '<div style={{ overflow: "clip" }}>A</div>', 20),
  'a border': ('', '<div style={{ overflow: "hidden", border: "1px solid" }}>A</div>', 2),
  'a margin': ('', '<div style={{ overflow: "hidden", margin: "5px 0" }}>A</div>', 10),
  'a height': ('', '<div style={{ overflow: "hidden", height: 30 }}>A</div>', 30),
  'a share of the height': ('', '<div style={{ overflow: "hidden", height: "100%" }}>A</div>', 0),
  'no least height, clipped by the grid': ('overflow: "hidden"', '<div style={{ minHeight: 0 }}>A</div>', 0),
  'two columns, two items': ('gridTemplateColumns: "1fr 1fr"', '$_a$_b', 0),
  'two columns, three items': ('gridTemplateColumns: "repeat(2, 1fr)"', '$_a$_b$_c', 20),
  'a gap': ('rowGap: 10', '$_a$_b', 30),
  'items by column': ('gridAutoFlow: "column"', '$_a$_b$_c', 0),
  'two items of one column': (
    'gridAutoFlow: "column"',
    '<div style={{ overflow: "hidden", gridColumn: "1" }}>A</div><div style={{ overflow: "hidden", gridColumn: "1" }}>B</div>',
    20,
  ),
  'items on one another': (
    '',
    '<div style={{ overflow: "hidden", gridArea: "1 / 1" }}>A</div><div style={{ overflow: "hidden", gridArea: "1 / 1" }}>B</div>',
    0,
  ),
  'an item in the second row': ('', '<div style={{ overflow: "hidden", gridRow: "2" }}>A</div>', 20),
};
const _a = '<div style={{ overflow: "hidden" }}>A</div>';
const _b = '<div style={{ overflow: "hidden" }}>B</div>';
const _c = '<div style={{ overflow: "hidden" }}>C</div>';

/// The attributes of a range input, and the arguments that say what Chrome
/// makes of them. Those left out are the defaults, 0 to 100 by 1.
const _ranges = {
  'min="NaN"': 'initialValue: 50',
  'max="1e999"': 'initialValue: 50',
  'min="Infinity" max="-Infinity"': 'initialValue: 50',
  'min="-1e999" max="50"': 'max: 50, initialValue: 25',
  'min="5px" max="+20" defaultValue="3"': 'initialValue: 3',
  'min="5" max="5"': 'min: 5, max: 5, initialValue: 5',
  'min="10" max="2"': 'min: 10, max: 10, initialValue: 10',
  'min="200"': 'min: 200, max: 200, initialValue: 200',
  'defaultValue="NaN"': 'initialValue: 50',
  'defaultValue="250"': 'initialValue: 100',
  'step="any" defaultValue="33.3"': 'initialValue: 33.3, step: 0',
  'step="ANY" max="5"': 'max: 5, initialValue: 2.5, step: 0',
  'step="0" defaultValue="4"': 'initialValue: 4',
  'step="-2" defaultValue="4"': 'initialValue: 4',
  'step="NaN" defaultValue="4"': 'initialValue: 4',
  // The steps count from the value itself where no min is written.
  'step="3" defaultValue="4"': 'initialValue: 4, step: 3',
  'min="0" step="3" defaultValue="4"': 'initialValue: 3, step: 3',
  'min="0" step="6" defaultValue="3"': 'initialValue: 6, step: 6',
  'min="1" max="10" step="3" defaultValue="5"': 'min: 1, max: 10, initialValue: 4, step: 3',
  'min="0" max="100" step="30" defaultValue="100"': 'initialValue: 90, step: 30',
  'min="0" max="5"': 'max: 5, initialValue: 3',
  'min="-10" max="-5"': 'min: -10, max: -5, initialValue: -7',
  'min="0" max="1" step="0.1" defaultValue="0.25"': 'max: 1, initialValue: 0.3, step: 0.1',
  'min="0" max="1" step="0.00001" defaultValue="0.123456"': 'max: 1, initialValue: 0.12346, step: 0.00001',
  'min="-1e300" max="1e300"': 'min: -1e+300, max: 1e+300, initialValue: 0',
  // As far apart as a double can tell.
  'min="-1e308" max="1e308"': 'min: -8.988465674311579e+307, max: 8.988465674311579e+307, initialValue: 0',
};

String _gridPage() {
  final out = StringBuffer(
    'export default function Grids() { return <main style={{ fontFamily: "Arial", fontSize: 16, lineHeight: "20px" }}>',
  );
  for (final (i, (style, content, _)) in _grids.values.indexed) {
    out.write('<p style={{ margin: 0 }}>{"above $i"}</p>');
    out.write('<div style={{ display: "grid", gridTemplateRows: "0fr", width: 300, $style }}>$content</div>');
  }
  out.write('<p style={{ margin: 0 }}>{"above ${_grids.length}"}</p></main>; }');
  return '$out';
}

String _rangePage() =>
    'export default function Ranges() { return <main>'
    '${[for (final attributes in _ranges.keys) '<input type="range" $attributes />'].join()}'
    '<progress value="NaN" /><progress value="0.5" max="1e999" /><meter min="NaN" value="0.5" /></main>; }';

Future<Page> _read(Directory site, String name) async {
  final res = await Process.run('bun', [
    'src/cli.ts',
    '${site.path}/$name.tsx',
    '-o',
    '${site.parent.path}/ir',
    '--site-root',
    site.path,
  ], workingDirectory: '${Directory.current.parent.path}/reader');
  if (res.exitCode != 0) throw StateError('reader failed:\n${res.stdout}\n${res.stderr}');
  return Page.fromJson(
    jsonDecode(File('${site.parent.path}/ir/$name/page.json').readAsStringSync()) as Map<String, dynamic>,
    id: name,
  );
}

Future<void> _run(String package, List<String> args) async {
  final res = await Process.run('flutter', args, workingDirectory: package);
  expect(res.exitCode, 0, reason: 'flutter ${args.join(' ')}\n${res.stdout}\n${res.stderr}');
}

void main() {
  late Directory tmp;
  late List<Page> pages;
  setUpAll(() async {
    tmp = Directory.systemTemp.createTempSync('h2f_audit_callbacks_');
    final site = Directory('${tmp.path}/site')..createSync();
    final files = {
      'Item': _item,
      'Home': _home,
      'More': _more,
      'Consent': _consent,
      'Grids': _gridPage(),
      'Ranges': _rangePage(),
    };
    files.forEach((name, source) => File('${site.path}/$name.tsx').writeAsStringSync(source));
    pages = [
      for (final name in ['Home', 'More', 'Consent', 'Grids', 'Ranges']) await _read(site, name),
    ];
  });
  tearDownAll(() => tmp.deleteSync(recursive: true));

  const options = Options(splitStyles: true, foldRepeats: true, factorInteractiveComponents: true);

  group('a screen', () {
    late String code;
    late ScreenContract contract;
    setUpAll(() {
      final result = writePackage([pages.first], '${tmp.path}/home', name: 'home', options: options);
      code = File('${tmp.path}/home/lib/src/home.dart').readAsStringSync();
      contract = result.emitted.manifest.contracts.single;
    });

    ActionSchema action(String name) => contract.actions.singleWhere((a) => a.name == name);

    test('passes every argument in its place, whatever two of them are called', () {
      expect(code, contains('final void Function(String id, String idB, String idAlt)? onPick;'));
      expect(code, contains("onPick?.call('x1', 'x2', 'x1')"));
      expect(code, contains('final void Function(String id, String idAlt, String idB, String idC)? onSwap;'));
      expect(code, contains("onSwap?.call('x1', 'x3', 'x1', 'x1')"));
    });

    test('passes null in its place, to a parameter that is nullable for it', () {
      expect(code, contains('final void Function(String? value, String valueAlt)? onClear;'));
      expect(code, contains("onClear?.call(null, 'all')"));
      expect(code, contains("onClear?.call('active', 'all')"));
      expect(code, isNot(contains('onClear2')));
      expect(code, contains('final ValueChanged<Object?>? onOnly;'));
      expect(code, contains('onOnly?.call(null)'));
      expect(action('onClear').triggers.map((t) => (t.toJson()['args'] as List).first), [
        {'type': 'null'},
        {'type': 'string', 'value': 'active'},
      ]);
    });

    test('keeps apart what takes different types', () {
      expect(code, contains('final ValueChanged<num?>? onOdd;'));
      expect(code, contains('final ValueChanged<String>? onOdd2;'));
      expect(code, contains("onOdd2?.call('two')"));
      expect(code, contains('onOdd?.call(null)'));
    });

    test('tells the value of a check box from whether it is checked', () {
      expect(code, contains('final void Function(String value, bool checked)? onSet;'));
      expect(code, contains("onSet?.call('vip', value)"));
    });

    test('has one callback for calls that differ in what their arguments are called', () {
      expect(code, contains('final void Function(String id, String idAlt)? onSave;'));
      expect(code, isNot(contains('onSave2')));
      expect(action('onSave').triggers, hasLength(2));
    });

    test('types a value that is null in some rows of a list as nullable', () {
      expect(code, contains('final String? rowParent;'));
      expect(code, contains('final String? parent;'));
      expect(code, contains('final num? count;'));
      expect(code, contains('final bool? ok;'));
      expect(code, contains('final void Function(String? parent, num? count, bool? ok)? onRaw;'));
      expect(code, contains('final void Function(String rowId, String? rowParent, String rowIdAlt)? onMove;'));
    });

    test('says which list the row of a trigger is in', () {
      final json = [for (final t in action('onBook').triggers) t.toJson()];
      expect(
        [for (final t in json) (t['list'], t['item'])],
        [('books', 0), ('books', 1), ('games', 0), ('games', 1)],
        reason: 'a key inside of an item is not the key of the item',
      );
      expect(action('onMove').triggers.map((t) => (t.list, t.item)), [('rows', 'a'), ('rows', 'b'), ('rows', 'c')]);
      expect(contract.repeatTables.map((t) => t.name), containsAll(['rows', 'books', 'games']));
      expect(action('onPick').triggers.single.toJson(), isNot(contains('list')));
    });

    test('has no action for a control that is not there', () {
      final names = contract.actions.map((a) => a.name).toSet();
      expect(names.intersection({'onGone', 'onOff', 'onDate'}), isEmpty);
      expect(action('onPlain').triggers, hasLength(2));
      expect(names, contains('onClose'), reason: 'a state shows it');
      for (final a in contract.actions) {
        expect(code, contains('final ${a.dartType} ${a.name};'));
      }
    });
  });

  test('a call says more of a callback than null does', () {
    final signatures = CallbackSignatures([
      ('onA', [(nullArgType, 'value'), ('String', 'to')]),
      ('onA', [('num', 'id'), ('String', 'value')]),
      ('onA', [('num?', 'id'), (nullArgType, 'value')]),
      ('onA', [('bool', 'on'), ('String', 'value')]),
      ('onB', [(nullArgType, 'value')]),
    ]);
    expect(signatures.of('onA', [(nullArgType, 'value'), ('String', 'to')]), [('num?', 'id'), ('String?', 'value')]);
    expect(signatures.of('onA', [('bool', 'other'), ('String', 'value')]), [('bool', 'on'), ('String', 'value')]);
    expect(signatures.of('onB', [(nullArgType, 'value')]), [(nullArgType, 'value')]);
    expect(commonType('String', 'num'), isNull);
    expect(commonType('String?', 'String'), 'String?');
  });

  group('a package', () {
    late String package;
    late List<ScreenContract> contracts;
    String source(String name) => File('$package/lib/src/$name.dart').readAsStringSync();
    setUpAll(() {
      package = '${tmp.path}/audit';
      contracts = writePackage(pages, package, name: 'audit', options: options).emitted.manifest.contracts;
    });

    test('a shared component passes on what each use of it calls back with', () {
      final item = source('components');
      expect(item, contains('final void Function(String rowId, String? rowParent)? onMove;'));
      expect(item, contains('final String? rowParent;'));
      expect(item, contains('onMove?.call(rowId, rowParent)'));
      expect(source('home'), contains('(rowId, rowParent) => widget.onMove?.call(rowId, rowParent, rowId)'));
      expect(source('more'), contains('final void Function(String rowId, String? rowParent)? onRestore;'));
    });

    test('a press that changes several states calls back as any other', () {
      final consent = source('consent');
      expect(consent, contains('final void Function(String id, String? value, String idAlt)? onBoth;'));
      expect(consent, contains("onBoth?.call('x1', null, 'x1')"));
      expect(consent, contains("onBoth?.call('x1', 'why', 'x1')"));
      expect(consent, contains('final void Function(String value, bool checked)? onTerms;'));
      final actions = {
        for (final a in contracts.singleWhere((c) => c.id == 'Consent').actions) a.name: a.triggers.length,
      };
      expect(actions, {'onBoth': 2, 'onTerms': 1});
    });

    test('a range input slides over what the browser has', () {
      final inputs = [
        for (final m in RegExp(r'HtmlRangeInput\((.*?)\bthumbSize', dotAll: true).allMatches(source('ranges')))
          m[1]!.replaceAll(RegExp(r'\s+'), ' ').trim().replaceFirst(RegExp(r',$'), ''),
      ];
      for (final MapEntry(key: attributes, value: arguments) in _ranges.entries) {
        expect(inputs, contains(arguments), reason: attributes);
      }
      expect(source('ranges'), isNot(matches(RegExp(r'infinity|NaN'))));
    });

    test('is clean, lays the rows out as Chrome does, and calls back', () async {
      File('$package/test/audit_test.dart').writeAsStringSync('''
import 'package:audit/audit.dart';
import 'package:css_box/runtime.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget home) => WidgetsApp(color: const Color(0xFFFFFFFF), builder: (context, _) => home);

void main() {
  testWidgets('rows', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    await tester.pumpWidget(_app(const Grids()));
    double top(int i) => tester.getTopLeft(find.text('above \$i')).dy;
    expect(
      [for (var i = 0; i < ${_grids.length}; i++) top(i + 1) - top(i) - 20],
      ${[for (final g in _grids.values) g.$3]},
    );
  });

  testWidgets('ranges', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    await tester.pumpWidget(_app(const Ranges()));
    final inputs = find.byType(HtmlRangeInput);
    for (var i = 0; i < inputs.evaluate().length; i++) {
      await tester.tap(inputs.at(i));
      await tester.pump();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('callbacks', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    final log = <Object?>[];
    await tester.pumpWidget(
      _app(
        Home(
          onPick: (a, b, c) => log.add((a, b, c)),
          onSwap: (a, b, c, d) => log.add((a, b, c, d)),
          onClear: (a, b) => log.add((a, b)),
          onSet: (a, b) => log.add((a, b)),
          onSave: (a, b) => log.add((a, b)),
          onMove: (a, b, c) => log.add((a, b, c)),
          onRaw: (a, b, c) => log.add((a, b, c)),
          onTag: (a, b) => log.add((a, b)),
          onOnly: log.add,
        ),
      ),
    );
    Future<Object?> tapped(Finder finder) async {
      log.clear();
      await tester.tap(finder);
      await tester.pumpAndSettle();
      return log.single;
    }

    expect(await tapped(find.text('pick')), ('x1', 'x2', 'x1'));
    expect(await tapped(find.text('swap')), ('x1', 'x3', 'x1', 'x1'));
    expect(await tapped(find.text('clear none')), (null, 'all'));
    expect(await tapped(find.text('clear active')), ('active', 'all'));
    expect(await tapped(find.byType(HtmlCheckbox).first), ('vip', true));
    expect(await tapped(find.byType(HtmlCheckbox).first), ('vip', false));
    expect(await tapped(find.text('save')), ('x1', 'x1'));
    expect(await tapped(find.text('save flag')), ('x1', 'flag'));
    expect(await tapped(find.text('only')), null);
    expect(await tapped(find.text('move a')), ('a', null, 'a'));
    expect(await tapped(find.text('move b')), ('b', 'p', 'b'));
    expect(await tapped(find.text('raw a')), (null, 1, null));
    expect(await tapped(find.text('raw b')), ('p', null, true));
    expect(await tapped(find.byType(HtmlCheckbox).at(2)), ('blue', true));

    await tester.pumpWidget(
      _app(Consent(onBoth: (a, b, c) => log.add((a, b, c)), onTerms: (a, b) => log.add((a, b)))),
    );
    expect(find.text('more'), findsNothing);
    expect(await tapped(find.text('both')), ('x1', null, 'x1'));
    expect(find.text('open'), findsOneWidget);
    expect(find.text('more'), findsOneWidget);
    expect(await tapped(find.text('both why')), ('x1', 'why', 'x1'));
    expect(await tapped(find.byType(HtmlCheckbox)), ('terms', true));
    expect(await tapped(find.byType(HtmlCheckbox)), ('terms', false));
  });
}
''');
      await _run(package, ['pub', 'get']);
      await _run(package, ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings']);
      await _run(package, ['test', '--no-pub', 'test/audit_test.dart']);
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}
