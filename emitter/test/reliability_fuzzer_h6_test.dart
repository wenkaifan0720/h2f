/// Property-based fuzzer harness 6: what is lifted out of a widget stays where it
/// was, and what is written compiles.
///
/// - **H6-A**: cards of one component with children of their own, repeated
///   `<details>` with progress bars, hovers in hovers and toggles, from JSX to a
///   live tap and hover of each.
/// - **H6-B**: `argDefaults` against the constructors it speaks of, and a matrix of
///   declarations that only one width or state has.
/// - **H6-C**: projects of several screens with their components and styles in
///   files of their own, under names that are words of Dart.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:h2f/src/defaults.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:test/test.dart';

import 'fuzz_search_support.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';
String get _repoRoot => Directory.current.parent.path;

T _pick<T>(Random rng, List<T> items) => items[rng.nextInt(items.length)];

/// Reads [files], by page id, with one run of the reader. With [inline], their
/// pictures are in the page itself, as data URLs, and not files beside it.
Future<List<Page>> _read(
  Map<String, String> files, {
  required String root,
  required String temp,
  List<int> widths = const [390, 768, 1100],
  bool inline = false,
}) async {
  final list = File('$temp/pages.tsv')
    ..writeAsStringSync([for (final e in files.entries) '${e.key}\t${e.value}\t$root'].join('\n'));
  final run = await Process.run('bun', [
    'src/cli.ts',
    ...['--pages', list.path, '-o', '$temp/ir'],
    ...['--viewport', '390x844', '--widths', widths.join(','), '--pics', '$temp/ir/pics'],
  ], workingDirectory: '$_repoRoot/reader');
  expect(run.exitCode, 0, reason: 'the reader failed:\n${run.stdout}\n${run.stderr}');
  if (inline) {
    for (final id in files.keys) {
      final page = File('$temp/ir/$id/page.json');
      page.writeAsStringSync(page.readAsStringSync().replaceAll(RegExp('picture:h2f-[0-9a-f]+'), _image));
    }
  }
  return [for (final id in files.keys) Page.read('$temp/ir/$id/page.json')];
}

Future<void> _run(List<String> args, String dir, {bool retryOnline = false}) async {
  var run = await Process.run(_flutter, args, workingDirectory: dir);
  if (run.exitCode != 0 && retryOnline) {
    run = await Process.run(_flutter, [
      for (final a in args)
        if (a != '--offline') a,
    ], workingDirectory: dir);
  }
  expect(run.exitCode, 0, reason: 'flutter ${args.join(' ')} failed:\n${run.stdout}\n${run.stderr}');
}

/// Analyzes the package [name] in [dir], and runs [test] in an app that uses it:
/// a package's own tests have no assets under `packages/<its name>`.
/// The app has [needs] at hand too, which the package may not use.
Future<void> _live(String dir, String name, String test, {Map<String, String> needs = const {}}) async {
  final app = '${dir}_app';
  File('$app/test/live_test.dart')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(test);
  File('$app/pubspec.yaml').writeAsStringSync('''
name: h6_app
publish_to: none
environment:
  sdk: ^3.10.0
dependencies:
  flutter:
    sdk: flutter
  $name:
    path: $dir
${[for (final e in needs.entries) '  ${e.key}: ${e.value}\n'].join()}dev_dependencies:
  flutter_test:
    sdk: flutter
''');
  await _run(['pub', 'get', '--offline'], dir, retryOnline: true);
  await _run(['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings', 'lib'], dir);
  await _run(['pub', 'get', '--offline'], app, retryOnline: true);
  await _run(['test', '--no-pub', 'test/live_test.dart'], app);
}

String _dartOf(String dir) => [
  for (final f in Directory('$dir/lib').listSync(recursive: true).whereType<File>())
    if (f.path.endsWith('.dart')) f.readAsStringSync(),
].join('\n');

Directory _temp(String name) {
  final dir = Directory.systemTemp.createTempSync('h2f_fuzz_${name}_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

/// What every live test pumps a screen with.
const _pump = '''
Future<void> show(WidgetTester tester, Widget screen, double width, {double scale = 1}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 2400);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFFFFFFFF),
      builder: (context, _) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: screen,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
  expect(tester.takeException(), isNull, reason: '\$screen at \$width');
}
''';

// ------------------------------------------------------------------------ H6-A

const _tileRest = '#1b2a3c', _tileHover = '#2f6fed';

/// Screen [i] of H6-A: its .tsx, and the names of what is on it.
({String code, List<String> cards, List<String> panels, List<String> tiles, List<String> notes}) _statefulScreen(
  int i,
  Random rng,
) {
  final cards = [for (var c = 0; c < 2 + i % 2; c++) 'S${i}C$c'];
  final panels = [for (var p = 0; p < 2 + i % 3; p++) 'S${i}P$p'];
  final tiles = [for (var t = 0; t < 2 + (i + 1) % 2; t++) 'S${i}T$t'];
  final notes = [for (var n = 0; n < 2 + i % 2; n++) 'S${i}N$n'];
  final split = i.isEven ? 'split' : 'split split-late';
  String body(String card, int at) => switch ((at + i) % 3) {
    0 => '<p className="copy">Body of $card</p>',
    1 =>
      '<div className="row"><span className="copy">Body of $card</span><span className="pill">$card pill</span></div>',
    _ => '<ul className="list"><li>Body of $card</li><li>$card second line</li></ul>',
  };
  final code =
      '''
import "./styles.css";
import { SurfaceCard } from "./components/SurfaceCard";
import { Disclosure } from "./components/Disclosure";
import { Tile } from "./components/Tile";
import { HoverCard } from "./components/HoverCard";

const PANELS = [
${[for (final p in panels) '  { id: "$p", title: "$p title", pct: ${5 + rng.nextInt(19) * 5}, done: ${rng.nextBool()} },'].join('\n')}
];
const TILES = [
${[for (final (t, name) in tiles.indexed) '  { id: "$name", name: "$name name", hot: ${t == 0} },'].join('\n')}
];

export default function Screen$i({ onOpen$i }: { onOpen$i?: () => void }) {
  return (
    <main className="page">
      <section className="$split">
${[for (final (at, c) in cards.indexed) '        <SurfaceCard>\n          <h2 className="head">$c heading</h2>\n          ${body(c, at)}\n        </SurfaceCard>'].join('\n')}
      </section>
      <section className="stack">
        {PANELS.map((p) => (
          <Disclosure key={p.id} title={p.title} pct={p.pct} done={p.done}>
            <p className="copy">Inside {p.id}</p>
          </Disclosure>
        ))}
      </section>
      <section className="tiles">
        {TILES.map((t) => (
          <Tile key={t.id} name={t.name} hot={t.hot} />
        ))}
      </section>
      <section className="stack">
${[for (final (at, n) in notes.indexed) '        <HoverCard>${(at + i).isEven ? '<p className="note">Note $n</p>' : '<div className="row"><span className="note">Note $n</span><span className="pill">$n</span></div>'}</HoverCard>'].join('\n')}
      </section>
      <button type="button" className="open" onClick={onOpen$i}>Open $i</button>
    </main>
  );
}
''';
  return (code: code, cards: cards, panels: panels, tiles: tiles, notes: notes);
}

const _statefulCss =
    '''
* { box-sizing: border-box; }
body { margin: 0; font: 14px/20px Arial, sans-serif; color: #e8edf5; background: #0b1220; }
h2, p, ul { margin: 0; }
.page { display: flex; flex-direction: column; gap: 16px; padding: 16px; }
.split { display: grid; grid-template-columns: minmax(0, 1fr); gap: 12px; }
@media (min-width: 768px) { .split { grid-template-columns: minmax(0, 1.2fr) minmax(0, .8fr); } }
@media (min-width: 1100px) { .split-late { grid-template-columns: repeat(3, minmax(0, 1fr)); } }
.surface { display: flex; flex-direction: column; min-width: 0; padding: 18px 20px; border-radius: 14px;
  background: #141d2e; border: 1px solid #26334a; }
.head { font-size: 16px; line-height: 22px; font-weight: 700; }
.copy { color: #aebbd0; }
.row { display: flex; justify-content: space-between; gap: 8px; }
.pill { padding: 2px 8px; border-radius: 999px; background: #26334a; }
.list { padding-left: 18px; }
.stack { display: flex; flex-direction: column; gap: 8px; }
.disc { border: 1px solid #26334a; border-radius: 10px; padding: 10px 12px; }
.disc summary { display: flex; justify-content: space-between; cursor: pointer; list-style: none; }
.disc summary:hover { color: #7fb0ff; }
.track { height: 6px; border-radius: 3px; background: #26334a; overflow: hidden; margin: 8px 0; }
.fill { height: 100%; background: #3ddc97; }
.fill.done { background: #ffb020; }
.tiles { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 12px; }
.tile { display: flex; flex-direction: column; gap: 8px; padding: 14px; border-radius: 12px; background: $_tileRest; }
.tile:hover { background: $_tileHover; }
.tile:hover .tile-name { color: #ffffff; }
.tile-name { color: #aebbd0; }
.tile-cta { align-self: flex-start; padding: 4px 10px; border-radius: 8px; background: #26334a; }
.tile-cta:hover { background: #ff5c7a; }
.hover-card { padding: 12px; border-radius: 10px; background: #10202f; }
.hover-card:hover { background: #8a2be2; }
.note { color: #aebbd0; }
.hover-card:hover .note { color: #ffd700; }
.open { align-self: flex-start; border: 0; padding: 10px 16px; border-radius: 10px; background: #3ddc97; color: #06231a; }
.open:hover { background: #63f0b3; }
''';

const _statefulComponents = {
  'SurfaceCard': '''
export function SurfaceCard({ children }: { children?: any }) {
  return <div className="surface">{children}</div>;
}
''',
  'Disclosure': r'''
export function Disclosure({ title, pct, done, children }: { title: string; pct: number; done: boolean; children?: any }) {
  return (
    <details className="disc">
      <summary><span>{title}</span><span>{pct}%</span></summary>
      <div className="track"><div className={done ? "fill done" : "fill"} style={{ width: `${pct}%` }} /></div>
      {children}
    </details>
  );
}
''',
  'HoverCard': '''
export function HoverCard({ children }: { children?: any }) {
  return <div className="hover-card">{children}</div>;
}
''',
  'Tile': '''
export function Tile({ name, hot = false }: { name: string; hot?: boolean }) {
  return (
    <div className="tile">
      {hot && <span className="pill">Hot</span>}
      <span className="tile-name">{name}</span>
      <span className="tile-cta">Buy</span>
    </div>
  );
}
''',
};

// ------------------------------------------------------------------------ H6-B

/// Declarations of which a cell has one only at one width, or only hovered.
const _oneSided = <String, List<String>>{
  'border': [
    'border-left: 3px solid #d33',
    'border-top: 2px dashed #36c',
    'border-inline-start: 4px solid #393',
    'border: 1px solid #888',
    'border-bottom: 5px double #555',
  ],
  'radius': [
    'border-top-left-radius: 12px',
    'border-bottom-right-radius: 20px',
    'border-start-end-radius: 9px',
    'border-radius: 8px 0 0 8px',
    'border-radius: 50%',
  ],
  'space': [
    'margin-left: 14px',
    'margin-inline-start: 10px',
    'margin: 0 auto; width: 60%',
    'padding-right: 12px',
    'padding-inline-end: 18px',
  ],
  'align': [
    'text-align: right',
    'text-align: center',
    'display: flex; justify-content: center; align-items: flex-end; height: 60px',
    'display: grid; place-items: center; height: 60px',
    'display: inline-block; vertical-align: middle',
  ],
  'shadow': [
    'box-shadow: 0 4px 12px rgba(0,0,0,.4)',
    'box-shadow: inset 0 0 0 2px #d33',
    'box-shadow: 0 1px 2px #000, 0 8px 24px 4px rgba(0,0,200,.2)',
    'text-shadow: 1px 1px 2px #888',
    'filter: drop-shadow(0 2px 3px #333)',
  ],
  'paint': [
    'opacity: .5',
    'overflow: hidden; max-height: 40px',
    'background: linear-gradient(90deg, #fee, #eef)',
    'transform: rotate(3deg)',
    'transform: scale(.9) translateX(4px)',
  ],
};

const _image =
    'data:image/png;base64,'
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

/// A page of [cells] cells: each has a declaration its base alone has, one that
/// only a wider screen has, and one that only the pointer over it gives.
String _matrixPage(int page, int cells, Random rng) {
  final css = StringBuffer(), html = StringBuffer();
  for (var c = 0; c < cells; c++) {
    final groups = _oneSided.keys.toList()..shuffle(rng);
    String one(int g) => _pick(rng, _oneSided[groups[g]]!);
    css
      ..writeln('.c$c { background-color: #f4f6f9; ${one(0)}; }')
      ..writeln('@media (min-width: 768px) { .c$c { ${one(1)}; } }')
      ..writeln('@media (min-width: 1100px) { .c$c { ${one(2)}; } }');
    if (c.isEven) css.writeln('.c$c { transition: all .2s; } .c$c:hover { ${one(3)}; }');
    html.writeln(switch (c % 4) {
      0 => '<div class="c$c">Cell $c <b>bold</b></div>',
      1 => '<div class="c$c"><img class="pic p${c % 3}" src="$_image" alt=""><p>Cell $c</p></div>',
      2 =>
        '<table class="c$c t${c % 3}"><tr><th>Cell $c</th><td>1</td></tr>'
            '<tr><td colspan="2">wide</td></tr></table>',
      _ => '<p class="c$c">Cell $c text with an <a href="#x">inline link</a> in it</p>',
    });
  }
  return '''
<!doctype html><html><head><style>
* { box-sizing: border-box; }
body { margin: 0; padding: 12px; font: 14px/20px Arial, sans-serif; color: #123; background: #fff; }
p { margin: 0; } div, table, p { margin-bottom: 6px; }
.pic { width: 40px; height: 30px; object-fit: cover; }
@media (min-width: 768px) { .p0 { object-fit: contain; object-position: left top; } .p1 { width: 80px; border-radius: 6px; } }
table { border-collapse: collapse; } td, th { padding: 2px 6px; }
@media (min-width: 768px) { .t2 td { vertical-align: top; border-bottom: 1px solid #ccc; } .t0 { table-layout: fixed; width: 100%; } }
$css
</style></head><body>
<h1>Matrix $page</h1>
$html
</body></html>
''';
}

/// The named parameters that constructors of [roots] declare, by constructor:
/// (its default, whether it takes null). A field's or a superclass's parameter
/// has the type and the default it has there.
Map<String, Map<String, ({String? value, bool nullable, bool required})>> _constructorsOf(List<String> roots) {
  final classes = <String, ClassDeclaration>{};
  for (final root in roots) {
    final own = <String, ClassDeclaration>{};
    for (final f in Directory(root).listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final unit = parseString(content: f.readAsStringSync(), throwIfDiagnostics: false).unit;
      for (final c in unit.declarations.whereType<ClassDeclaration>()) {
        own[c.namePart.typeName.lexeme] = c;
      }
    }
    // The first root that has a class is the one it is read of.
    for (final e in own.entries) {
      classes.putIfAbsent(e.key, () => e.value);
    }
  }
  Iterable<ClassMember> members(ClassDeclaration c) => switch (c.body) {
    final BlockClassBody b => b.members,
    _ => const [],
  };
  String? superOf(ClassDeclaration c) => c.extendsClause?.superclass.name.lexeme;
  String? fieldType(String? cls, String field) {
    for (var c = classes[cls]; c != null; c = classes[superOf(c)]) {
      for (final m in members(c).whereType<FieldDeclaration>()) {
        if (m.fields.variables.any((v) => v.name.lexeme == field)) return m.fields.type?.toSource();
      }
    }
    return null;
  }

  ({String? value, String? type, bool required})? read(String cls, String ctor, String name) {
    final c = classes[cls];
    final m = c == null
        ? null
        : members(c).whereType<ConstructorDeclaration>().where((m) => (m.name?.lexeme ?? '') == ctor).firstOrNull;
    final p = m?.parameters.parameters.where((p) => p.isNamed && p.name?.lexeme == name).firstOrNull;
    if (p == null) return null;
    final code = p.toSource();
    final value = RegExp(r' = (.*)$', dotAll: true).firstMatch(code)?[1];
    if (code.contains('super.')) {
      final up = superOf(c!);
      final via = m!.initializers.whereType<SuperConstructorInvocation>().firstOrNull?.constructorName?.name ?? '';
      final there = up == null ? null : read(up, via, name);
      return (value: value ?? there?.value, type: there?.type, required: p.isRequired);
    }
    final type = code.contains('this.')
        ? fieldType(cls, name)
        : code.split(' = ').first.replaceFirst('required ', '').replaceFirst(RegExp('\\s*\\b$name\\b.*'), '');
    return (value: value, type: type, required: p.isRequired);
  }

  return {
    for (final e in classes.entries)
      for (final m in members(e.value).whereType<ConstructorDeclaration>())
        [e.key, ?m.name?.lexeme].join('.'): {
          for (final p in m.parameters.parameters)
            if (p.isNamed && p.name != null)
              if (read(e.key, m.name?.lexeme ?? '', p.name!.lexeme) case final r?)
                p.name!.lexeme: (value: r.value, nullable: r.type?.endsWith('?') ?? true, required: r.required),
        },
  };
}

// ------------------------------------------------------------------------ H6-C

String _projectCss(Random rng) =>
    '''
* { box-sizing: border-box; }
body { margin: 0; font: 14px/20px Arial, sans-serif; color: #101828; background: #f5f7fa; }
h1, h2, p { margin: 0; }
.page { display: flex; flex-direction: column; gap: 14px; padding: 16px; }
.panel { padding: 14px 16px; border: 1px solid #d0d5dd; border-radius: ${_pick(rng, const [8, 12, 16])}px; background: #fff; }
.panel.blue { background: linear-gradient(90deg, #e0ecff, #f3f8ff); border-color: #84adff; }
.panel.sand { background: #fff7e6; border-color: #fdb022; border-left-width: 4px; }
.panel h2 { font-size: 16px; line-height: 22px; }
.cell { display: flex; gap: 8px; padding: 8px 12px; border: 1px solid #d0d5dd; }
.stat { display: flex; gap: 10px; align-items: center; padding-inline-start: 12px; border-inline-start: 3px solid #528bff; }
.stat.warm { border-inline-start-color: #f79009; border-start-start-radius: 8px; }
.stat img { width: 24px; height: 24px; border-radius: 6px; }
.stat b { font-size: 18px; }
@media (min-width: 768px) { .page { padding: 28px; } .panel { padding: 20px 24px; } }
''';

const _projectComponents = {
  'Cell': r'''
export function Cell({ look, pct, week }: { look: any; pct: string; week: string }) {
  return (
    <div className="cell" style={{ background: look.bg, borderColor: look.edge }}>
      <b style={{ color: look.ink }}>{pct}</b>
      <span style={{ color: look.soft }}>{week}</span>
    </div>
  );
}
''',
  'Panel': r'''
export function Panel({ tone = "", title, note }: { tone?: string; title: string; note: string }) {
  return (
    <section className={`panel ${tone}`}>
      <h2>{title}</h2>
      <p>{note}</p>
    </section>
  );
}
''',
  'Stat': r'''
export function Stat({ warm = false, label, value, src }: { warm?: boolean; label: string; value: string; src: string }) {
  return (
    <div className={warm ? "stat warm" : "stat"}>
      <img src={src} alt="" />
      <span>{label}</span>
      <b>{value}</b>
    </div>
  );
}
''',
};

String _projectScreen(int project, int screen) {
  final at = 'P${project}S$screen';
  const tones = ['', 'blue', 'sand'];
  return '''
import "./styles.css";
import { Panel } from "./components/Panel";
import { Stat } from "./components/Stat";
import { Cell } from "./components/Cell";

const PIC = "$_image";
const LOOKS = [
  { bg: "#f5f7fa", edge: "#d0d5dd", ink: "#123456", soft: "#667085" },
  { bg: "#fff7e6", edge: "#f79009", ink: "#7a2e0e", soft: "#b54708" },
];
const cells = [0, 1, 2, 3, 4, 5].map((i) => ({ look: LOOKS[i % 2], pct: "$at cell " + i, week: "$at week " + i }));

export default function Screen$screen() {
  return (
    <main className="page">
      <h1>$at</h1>
${[for (var i = 0; i < 3; i++) '      <Panel tone="${tones[(i + screen) % 3]}" title="$at panel $i" note="$at note $i" />'].join('\n')}
${[for (var i = 0; i < 4; i++) '      <Stat warm={${(i + screen).isOdd}} label="$at stat $i" value="${i * 7 + screen}%" src={PIC} />'].join('\n')}
      {cells.map((c) => <Cell key={c.week} {...c} />)}
    </main>
  );
}
''';
}

void main() {
  group('H6-A: states and lifted slots', () {
    for (final (label, options) in const [
      ('split', Options(splitComponents: true, splitStyles: true, layout: PackageLayout.modular, verifyIr: true)),
      ('whole', Options(splitStyles: true, verifyIr: true)),
    ]) {
      test('$label: every card has its own body, every panel and tile its own state', () async {
        final seed = resolveFuzzSeed(0x18B6A, harnessTag: 'h6_a_$label');
        final rng = Random(seed);
        final tmp = _temp('h6a');
        final src = Directory('${tmp.path}/src/components')..createSync(recursive: true);
        for (final e in _statefulComponents.entries) {
          File('${src.path}/${e.key}.tsx').writeAsStringSync(e.value);
        }
        File('${src.parent.path}/styles.css').writeAsStringSync(_statefulCss);
        final screens = [for (var i = 0; i < 6; i++) _statefulScreen(i, rng)];
        final pages = await _read(
          {
            for (final (i, s) in screens.indexed)
              'stateful_$i': (File('${src.parent.path}/Screen$i.tsx')..writeAsStringSync(s.code)).path,
          },
          root: src.parent.path,
          temp: tmp.path,
        );
        final out = '${tmp.path}/pkg';
        final emitted = runWithIrShrinkOnFailure(
          harnessName: 'H6-A ($label)',
          seed: seed,
          pageIds: [for (final p in pages) p.id],
          irDir: '${tmp.path}/ir',
          options: options,
          action: () => writePackage(pages, out, name: 'h6_a', options: options),
        ).emitted;
        final code = _dartOf(out);
        expect(code, contains('final Widget child;'), reason: 'no slot was lifted');
        await _live(out, 'h6_a', '''
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h6_a/h6_a.dart';

$_pump
Color? ink(WidgetTester tester, String text) => tester
    .widget<RichText>(find.descendant(of: find.textContaining(text), matching: find.byType(RichText)).first)
    .text
    .style
    ?.color;

/// The boxes painted with [color].
int painted(WidgetTester tester, Color color) => tester.allWidgets.where((w) => switch (w) {
  DecoratedBox(:final BoxDecoration decoration) => decoration.color == color,
  ColoredBox(color: final own) => own == color,
  _ => false,
}).length;

void main() {
  final screens = <({Widget Function(VoidCallback) build, List<String> cards, List<String> panels, List<String> tiles, List<String> notes})>[
${[for (final (i, s) in screens.indexed) '    (build: (tap) => ${emitted.emitters[i].screenClass}(onOpen$i: tap), cards: ${jsonEncode(s.cards)}, panels: ${jsonEncode(s.panels)}, tiles: ${jsonEncode(s.tiles)}, notes: ${jsonEncode(s.notes)}),'].join('\n')}
  ];
  for (final (i, s) in screens.indexed) {
    testWidgets('screen \$i', (tester) async {
      addTearDown(tester.view.reset);
      for (final width in const [390.0, 700.0, 820.0, 1200.0]) {
        var opened = 0;
        await show(tester, s.build(() => opened++), width);
        for (final c in s.cards) {
          expect(find.textContaining('\$c heading'), findsOneWidget, reason: '\$c at \$width');
          expect(find.textContaining('Body of \$c'), findsOneWidget, reason: '\$c at \$width');
        }
        for (final p in s.panels) {
          expect(find.textContaining('Inside \$p'), findsNothing, reason: '\$p at \$width');
          await tester.tap(find.textContaining('\$p title').first);
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.textContaining('Inside'), findsOneWidget, reason: '\$p at \$width');
          expect(find.textContaining('Inside \$p'), findsOneWidget, reason: '\$p at \$width');
          await tester.tap(find.textContaining('\$p title').first);
          await tester.pump(const Duration(milliseconds: 400));
        }
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        const rest = Color(0xFF1B2A3C), over = Color(0xFF2F6FED), cta = Color(0xFFFF5C7A);
        expect(painted(tester, rest), s.tiles.length, reason: 'at \$width');
        for (final t in s.tiles) {
          await mouse.moveTo(tester.getCenter(find.textContaining('\$t name')));
          await tester.pump(const Duration(milliseconds: 400));
          expect(painted(tester, over), 1, reason: '\$t at \$width');
          expect(painted(tester, rest), s.tiles.length - 1, reason: '\$t at \$width');
          expect(painted(tester, cta), 0, reason: '\$t at \$width');
        }
        await mouse.moveTo(tester.getCenter(find.text('Buy').first));
        await tester.pump(const Duration(milliseconds: 400));
        expect(painted(tester, cta), 1, reason: 'at \$width');
        expect(painted(tester, over), 1, reason: 'at \$width');
        // What is in a slot has the state of the card it is put in, and of no other.
        for (final n in s.notes) {
          await mouse.moveTo(tester.getCenter(find.textContaining('Note \$n')));
          await tester.pump(const Duration(milliseconds: 400));
          expect(painted(tester, const Color(0xFF8A2BE2)), 1, reason: '\$n at \$width');
          for (final other in s.notes) {
            expect(ink(tester, 'Note \$other'), Color(other == n ? 0xFFFFD700 : 0xFFAEBBD0), reason: '\$other, over \$n at \$width');
          }
        }
        await mouse.removePointer();
        await tester.tap(find.text('Open \$i'));
        expect(opened, 1, reason: 'at \$width');
        expect(tester.takeException(), isNull);
      }
    });
  }
}
''');
      }, timeout: const Timeout(Duration(minutes: 5)));
    }
  });

  group('H6-B: what an argument left out says', () {
    test(
      'a matrix of one-sided declarations merges into code that compiles, and argDefaults is what is there',
      () async {
        final seed = resolveFuzzSeed(0x18B6B, harnessTag: 'h6_b');
        final rng = Random(seed);
        final tmp = _temp('h6b');
        final src = Directory('${tmp.path}/src')..createSync();
        final pages = await _read(
          {
            for (var i = 0; i < 4; i++)
              'matrix_$i': (File('${src.path}/m$i.html')..writeAsStringSync(_matrixPage(i, 28, rng))).path,
          },
          root: src.path,
          temp: tmp.path,
        );
        final out = '${tmp.path}/pkg';
        const options = Options(splitStyles: true, verifyIr: true);
        final emitted = runWithIrShrinkOnFailure(
          harnessName: 'H6-B',
          seed: seed,
          pageIds: [for (final p in pages) p.id],
          irDir: '${tmp.path}/ir',
          options: options,
          action: () => writePackage(pages, out, name: 'h6_b', options: options),
        ).emitted;
        await _live(
          out,
          'h6_b',
          '''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h6_b/h6_b.dart';

$_pump
void main() {
  final screens = <Widget Function()>[${[for (final e in emitted.emitters) '${e.screenClass}.new'].join(', ')}];
  for (final (i, build) in screens.indexed) {
    testWidgets('matrix \$i', (tester) async {
      addTearDown(tester.view.reset);
      for (final width in const [390.0, 767.0, 768.0, 1099.0, 1100.0]) {
        await show(tester, build(), width);
        expect(find.textContaining('Matrix \$i'), findsOneWidget);
      }
    });
  }
}
''',
          needs: const {'css_box': cssBoxVersion, 'flutter_svg': '^2.0.10+1'},
        );

        // The very packages it was compiled against.
        final config =
            jsonDecode(File('${out}_app/.dart_tool/package_config.json').readAsStringSync()) as Map<String, dynamic>;
        String root(String name) {
          final uri = Uri.parse((config['packages'] as List).firstWhere((p) => p['name'] == name)['rootUri'] as String);
          return uri.hasScheme ? uri.toFilePath() : '${out}_app/.dart_tool/${uri.path}';
        }

        final flutter = root('flutter');
        final declared = _constructorsOf([
          '$flutter/lib/src',
          '${root('css_box')}/lib',
          '${root('flutter_svg')}/lib',
          '$flutter/../../bin/cache/pkg/sky_engine/lib/ui',
        ]);
        // A later SDK may have parameters this table does not speak of.
        final asWritten = File('$flutter/../../version').existsSync()
            ? File('$flutter/../../version').readAsStringSync().trim().startsWith('3.47.')
            : File('$flutter/../../bin/cache/flutter.version.json')
                  .readAsStringSync()
                  .contains('"frameworkVersion": "3.47.');
        String plain(String code) => code
            .replaceAll(RegExp(r'\bconst\s+|\s+|\bui\.'), '')
            .replaceAll(RegExp(r'<[\w,]+>(?=[\[{])|(?<=\d)\.0\b'), '')
            .replaceAll('_kColorDefault', '0xFF000000')
            .replaceAll('kDefaultTrackpadScrollToScaleFactor', 'Offset(0,-0.005)')
            .replaceAll('math.pi*2', '${pi * 2}')
            .replaceAll(',)', ')');
        // A static of the class itself or of an enum: `.none`.
        String member(String code) => plain(code).replaceFirst(RegExp(r'^[A-Z]\w*\.'), '');
        final wrong = <String>[];
        var read = 0;
        for (final MapEntry(key: call, value: defaults) in argDefaults.entries) {
          final params = declared[call];
          if (params == null) continue;
          read++;
          for (final MapEntry(key: name, value: p) in params.entries) {
            final says = defaults[name];
            if (says != null && p.value != null && member(says) != member(p.value!)) {
              wrong.add('$call.$name is ${p.value}, not $says');
            }
            if (asWritten && says == null && !p.required && !p.nullable && p.value != null && name != 'key') {
              wrong.add('$call.$name takes no null, and is ${p.value} where left out');
            }
          }
        }
        expect(read, greaterThan(150));
        expect(wrong, isEmpty);
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );

    test('an argument that is not known to take null is told of', () {
      expect(omittedArg('Container', 'clipBehavior'), 'Clip.none');
      expect(omittedArg('Container', 'color'), 'null');
      expect(omittedArg('AnyWidget', 'key'), 'null');
      expect(omittedArg('_Card', 'onTap'), isNull);
    });
  });

  group('H6-C: files and names', () {
    test('projects of several screens compile under any name, in every layout', () async {
      final seed = resolveFuzzSeed(0x18B6C, harnessTag: 'h6_c');
      final rng = Random(seed);
      final tmp = _temp('h6c');
      const modes = [
        ('class', Options(splitComponents: true, splitStyles: true, layout: PackageLayout.modular, verifyIr: true)),
        ('switch', Options(splitComponents: true, splitStyles: true, layout: PackageLayout.flat, verifyIr: true)),
        // Every box is a SnappedBackground there.
        ('await', Options(splitComponents: true, splitStyles: true, referenceOnly: true, verifyIr: true)),
      ];
      for (final (p, (word, options)) in modes.indexed) {
        final src = Directory('${tmp.path}/src$p/components')..createSync(recursive: true);
        for (final e in _projectComponents.entries) {
          File('${src.path}/${e.key}.tsx').writeAsStringSync(e.value);
        }
        File('${src.parent.path}/styles.css').writeAsStringSync(_projectCss(rng));
        final pages = await _read(
          {
            for (var s = 0; s < 3; s++)
              'p${p}_screen_$s': (File(
                '${src.parent.path}/Screen$s.tsx',
              )..writeAsStringSync(_projectScreen(p, s))).path,
          },
          root: src.parent.path,
          temp: (Directory('${tmp.path}/ir$p')..createSync()).path,
          inline: word == 'switch',
        );
        expect(() => writePackage(pages, '${tmp.path}/no', name: word), throwsArgumentError);
        final out = '${tmp.path}/$word';
        final emitted = runWithIrShrinkOnFailure(
          harnessName: 'H6-C ($word)',
          seed: seed,
          pageIds: [for (final pg in pages) pg.id],
          irDir: '${tmp.path}/ir$p/ir',
          options: options,
          action: () => writePackage(pages, out, options: options),
        ).emitted;
        final name = packageNameOf(out);
        expect(name, '${word}_screens');
        final code = _dartOf(out);
        final shared = [
          for (final f in Directory('$out/lib/src/components').listSync().whereType<File>()) f.readAsStringSync(),
        ].join('\n');
        expect(shared, contains('super.key'));
        expect(code, contains(RegExp(r'^(?:const|final) _\w*Tone\w* = \(', multiLine: true)), reason: '$word: no tone');
        expect(code, contains(word == 'switch' ? 'base64Decode(' : 'AssetImage('), reason: word);
        if (options.referenceOnly) expect(code, contains('SnappedBackground('));
        await _live(
          out,
          name,
          '''
import 'package:css_box/css_box.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$name/$name.dart';

$_pump
Finder shown(String text) => find.byWidgetPredicate(
  (w) => switch (w) {
    Text() => (w.data ?? w.textSpan!.toPlainText()).contains(text),
    InlineFlow() => w.children.any((c) => c is InlineText && c.text.contains(text)),
    _ => false,
  },
);

void main() {
  final screens = <Widget Function()>[${[for (final e in emitted.emitters) '${e.screenClass}.new'].join(', ')}];
  for (final (s, build) in screens.indexed) {
    testWidgets('screen \$s', (tester) async {
      addTearDown(tester.view.reset);
      for (final width in const [390.0, 820.0]) {
        await show(tester, build(), width);
        for (var i = 0; i < 3; i++) {
          expect(shown('P${p}S\$s panel \$i'), findsOneWidget);
          expect(shown('P${p}S\$s note \$i'), findsOneWidget);
        }
        for (var i = 0; i < 4; i++) {
          expect(shown('P${p}S\$s stat \$i'), findsOneWidget);
          expect(shown('\${i * 7 + s}%'), findsWidgets);
        }
        for (var i = 0; i < 6; i++) {
          expect(shown('P${p}S\$s cell \$i'), findsOneWidget);
          expect(shown('P${p}S\$s week \$i'), findsOneWidget);
        }
      }
    });
  }
}
''',
          needs: const {'css_box': cssBoxVersion},
        );
      }
    }, timeout: const Timeout(Duration(minutes: 8)));
  });

  group('what the verifier finds', () {
    List<String> libraries(Map<String, String> sources) => [
      for (final v in verifyLibraries(sources)) '${v.invariant} ${v.message}',
    ];
    List<String> lowered(X tree, [List<IrDef> defs = const []]) => [
      for (final v in verifyIrInvariants(tree: tree, defs: defs, sources: const {})) '${v.invariant} ${v.message}',
    ];
    String widget(String name, {String params = '', String fields = '', String body = 'const SizedBox()'}) =>
        'class $name extends StatelessWidget {\n  const $name($params);\n$fields'
        '  @override\n  Widget build(BuildContext context) => $body;\n}\n';

    test('I5: a parameter whose node was copied or removed', () {
      final slot = Call('Text', pos: [const Lit("'first'")]);
      final subst = Map<X, X>.identity()..[slot] = const Param('child');
      IrDef card(X body) => IrDef('_Card', body, params: const [('child', 'Widget')], subst: subst);
      final tree = Call(
        '_Card',
        named: {
          'child': Call('Text', pos: [const Lit("'second'")]),
        },
      );
      expect(
        lowered(tree, [
          card(Call('Padding', named: {'child': slot})),
        ]),
        isEmpty,
      );
      final copy = Call('Text', pos: [const Lit("'first'")]);
      expect(
        lowered(tree, [
          card(Call('Padding', named: {'child': copy})),
        ]),
        ['I5 child stands for a node that its body has a copy of'],
      );
      // Removing the subtree must also retire its substitution.
      expect(lowered(tree, [card(Call('SizedBox'))]), ['I5 child stands for a node missing from its body']);
    });

    test('I5: a use gives what is taken', () {
      List<String> of(String use, {String body = 'Text(title)'}) => libraries({
        'a.dart':
            '${widget('Page', body: use)}'
            '${widget('_Card', params: '{required this.title, this.onTap}', fields: '  final String title;\n  final VoidCallback? onTap;\n', body: body)}',
      });
      expect(of("_Card(title: 'a')"), isEmpty);
      expect(of("const _Card(title: 'a', onTap: null)"), isEmpty);
      expect(of('_Card()'), ['I5 uses _Card without title, which it requires']);
      expect(of("_Card(title: 'a', hovered: true)"), ['I5 gives _Card hovered, which it does not take']);
      expect(of("_Card(title: 'a')", body: "const Text('a')"), ['I5 requires title and never reads it']);
      expect(
        libraries({
          'page.dart': "import 'card.dart';\n${widget('Page', body: 'const Card()')}",
          'card.dart': widget(
            'Card',
            params: '{super.key, required this.title}',
            fields: '  final String title;\n',
            body: 'Text(title)',
          ),
        }),
        ['I5 uses Card without title, which it requires'],
      );
    });

    test('I6: null and Decoration', () {
      X box(X clip) => Call('Container', named: {'clipBehavior': clip, 'child': const Lit('null')});
      expect(lowered(box(const Lit('Clip.hardEdge'))), isEmpty);
      expect(lowered(box(const Lit('null'))), ['I6 Container is given null for clipBehavior, which takes none']);
      expect(lowered(box(Sel('on', const Param('on'), const Lit('Clip.none'), const Lit('null')))), hasLength(1));
      List<String> of(String type) => libraries({
        'a.dart':
            "import 'a_styles.dart' as styles;\n${widget('Page', body: '_Card(surface: styles.surface(context))')}"
            '${widget('_Card', params: '{required this.surface}', fields: '  final BoxDecoration surface;\n', body: 'DecoratedBox(decoration: surface)')}',
        'a_styles.dart': '$type surface(BuildContext context) => const BoxDecoration();',
      });
      expect(of('BoxDecoration'), isEmpty);
      expect(of('Decoration'), ['I6 gives _Card a Decoration for surface, a BoxDecoration']);
    });

    test('I8 and I9: one of each, and styles that read no screen', () {
      expect(
        libraries({
          'a.dart':
              '${widget('_Card', fields: '  final bool on = true;\n  final bool on = false;\n')}'
              '${widget('_Card')}',
        }),
        ['I8 declares on twice', 'I8 declares _Card twice'],
      );
      List<String> styles(String value) => libraries({'a_styles.dart': 'Color ink() => $value;'});
      expect(styles('const Color(0xFF000000)'), isEmpty);
      expect(styles('widget.ink'), contains('I9 reads widget, which only a screen has'));
      expect(
        styles('_selectedAlt ? const Color(0xFF000000) : const Color(0xFFFFFFFF)'),
        contains('I9 reads _selectedAlt, which only a screen has'),
      );
    });
  });
}
