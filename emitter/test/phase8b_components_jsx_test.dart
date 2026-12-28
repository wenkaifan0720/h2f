import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

const _kit = '''
import { useState } from "react";
type Item = { id: string; slug: string; title: string };
export function StatCard({ label, value, trend, onPress }: { label: string; value: string; trend?: string; onPress?: () => void }) {
  return (
    <button onClick={onPress} style={{ display: "flex", flexDirection: "column", gap: 4, padding: 16, border: "1px solid #ddd", background: "#fff", width: 150 }}>
      <span style={{ fontSize: 12, color: "#666" }}>{label}</span>
      <span style={{ fontSize: 24, color: "#111" }}>{value}</span>
      {trend && <span style={{ fontSize: 11, color: "#0a0" }}>{trend}</span>}
    </button>
  );
}
export function FilterChip({ label, selected = false, onToggle }: { label: string; selected?: boolean; onToggle?: (label: string) => void }) {
  return (
    <button onClick={() => onToggle?.(label)} style={{ padding: "8px 14px", borderRadius: 99, border: selected ? "1px solid #1d4ed8" : "1px solid #ccc", background: selected ? "#1d4ed8" : "#fff", color: selected ? "#fff" : "#333", fontWeight: selected ? 600 : 400 }}>{label}</button>
  );
}
export function ItemRow({ item, onSelect, onOpen, onArchive }: { item: Item; onSelect?: (id: string) => void; onOpen?: (slug: string) => void; onArchive?: (item: Item) => void }) {
  return (
    <div style={{ display: "flex", gap: 12, padding: 12, borderBottom: "1px solid #eee" }}>
      <button onClick={() => onSelect?.(item.id)} style={{ background: "none", border: "none" }}>{item.title}</button>
      <button aria-label={"Open " + item.title} onClick={() => onOpen?.(item.slug)} style={{ background: "none", border: "none" }}>open</button>
      <button aria-label={"Archive " + item.title} onClick={() => onArchive?.(item)} style={{ background: "none", border: "none" }}>archive</button>
    </div>
  );
}
export function Like({ id, onLike }: { id: string; onLike?: (id: string) => void }) {
  const [liked, setLiked] = useState(false);
  return <button onClick={() => { setLiked((v) => !v); onLike?.(id); }} style={{ padding: 6, border: "none", display: "flex", gap: 4, background: liked ? "#dc2626" : "#e5e7eb" }}><span>Like</span>{liked && <span>(yours)</span>}</button>;
}
export function Tab({ label, selected, onSelect }: { label: string; selected: boolean; onSelect: () => void }) {
  return <button onClick={onSelect} style={{ padding: 8, border: "none", background: selected ? "#111827" : "#e5e7eb", color: selected ? "#fff" : "#111827" }}>{label}</button>;
}
''';

String _home({List<String> ids = const ['a1', 'b2', 'c3']}) =>
    '''
import { useState } from "react";
import { StatCard, FilterChip, ItemRow, Like, Tab } from "./components/Kit";
const items = ${jsonEncode([
      for (final id in ids) {'id': id, 'slug': 'slug-$id', 'title': 'Item $id'},
    ])};
const tabs = [{ id: "all", label: "Everything" }, { id: "saved", label: "Bookmarks" }];
export default function Home({ onPick, onOpen, onArchive, onFilter, onSearch, onLike, onAgree, onSave }: any) {
  const [tab, setTab] = useState("all");
  return (
    <main style={{ padding: 16 }}>
      <form onSubmit={(e) => { e.preventDefault(); onSave(); }}>
        <input type="text" placeholder="Search" onChange={(e) => onSearch(e.target.value)} />
        <label style={{ display: "flex", gap: 6 }}><input type="checkbox" onChange={(e) => onAgree(e.target.checked)} /><span>Agree</span></label>
        <button type="submit">Save</button>
      </form>
      <div style={{ display: "flex", gap: 8 }}>
        <FilterChip label="All" selected onToggle={onFilter} /><FilterChip label="Unread" onToggle={onFilter} /><FilterChip label="Flagged" onToggle={onFilter} />
      </div>
      <div style={{ display: "flex", gap: 8 }}><StatCard label="Revenue" value="12k" trend="+4%" /><StatCard label="Users" value="98" /></div>
      <div style={{ display: "flex", gap: 8 }}>{tabs.map((t) => <Tab key={t.id} label={t.label} selected={tab === t.id} onSelect={() => setTab(t.id)} />)}</div>
      {tab === "saved" && <p>Nothing saved</p>}
      <Like id="post-1" onLike={onLike} />
      <section>{items.map((item) => <ItemRow key={item.id} item={item} onSelect={(id) => onPick(id, "home")} onOpen={onOpen} onArchive={onArchive} />)}</section>
    </main>
  );
}
''';

const _more = '''
import { StatCard, FilterChip, ItemRow } from "./components/Kit";
const old = [{ id: "z9", slug: "slug-z9", title: "Item z9" }];
export default function More({ onRestore }: any) {
  return (
    <main style={{ padding: 16, background: "#fafafa" }}>
      <div style={{ display: "flex", gap: 8 }}><FilterChip label="Old" /><FilterChip label="Older" selected /></div>
      <StatCard label="Archived" value="7" />
      <section>{old.map((item) => <ItemRow key={item.id} item={item} onSelect={onRestore} />)}</section>
    </main>
  );
}
''';

Future<Page> _read(Directory site, String name) async {
  final ir = Directory('${site.parent.path}/ir_$name');
  final res = await Process.run('bun', [
    'src/cli.ts',
    '${site.path}/$name.tsx',
    '-o',
    ir.path,
    '--site-root',
    site.path,
  ], workingDirectory: '${Directory.current.parent.path}/reader');
  if (res.exitCode != 0) throw StateError('reader failed:\n${res.stdout}\n${res.stderr}');
  return Page.fromJson(
    jsonDecode(File('${ir.path}/$name/page.json').readAsStringSync()) as Map<String, dynamic>,
    id: name,
  );
}

Directory _site(Directory tmp, Map<String, String> files) {
  final site = Directory('${tmp.path}/site')..createSync(recursive: true);
  for (final MapEntry(:key, :value) in files.entries) {
    File('${site.path}/$key')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(value);
  }
  return site;
}

/// The declaration of the class [name] in [code], up to the next one.
String _classOf(String code, String name) {
  final start = code.indexOf('class $name extends');
  expect(start, isNonNegative, reason: 'no class $name in\n$code');
  final next = code.indexOf('\nclass ', start + 1);
  return code.substring(start, next < 0 ? code.length : next);
}

void main() {
  late Directory tmp;
  setUpAll(() => tmp = Directory.systemTemp.createTempSync('h2f_phase8b_'));
  tearDownAll(() => tmp.deleteSync(recursive: true));

  group('one screen', () {
    late String code;
    late Map<String, dynamic> manifest;
    late EmittedManifest emitted;

    setUpAll(() async {
      final dir = Directory('${tmp.path}/one')..createSync();
      final page = await _read(_site(dir, {'components/Kit.tsx': _kit, 'Home.tsx': _home()}), 'Home');
      final result = writePackage(
        [page],
        '${dir.path}/pkg',
        name: 'one_screen',
        options: const Options(splitStyles: true, foldRepeats: true),
      );
      emitted = result.emitted.manifest;
      code = File('${dir.path}/pkg/lib/src/home.dart').readAsStringSync();
      manifest = jsonDecode(File('${dir.path}/pkg/h2f_manifest.json').readAsStringSync()) as Map<String, dynamic>;
    });

    test('a callback is typed by its payload and is never dead', () {
      final row = _classOf(code, '_ItemRow');
      expect(row, contains('final String itemId;'));
      expect(row, contains('final String itemSlug;'));
      expect(row, contains('final void Function(String itemId, String value)? onSelect;'));
      expect(row, contains('final ValueChanged<String>? onOpen;'));
      expect(row, contains('final ValueChanged<String>? onArchive;'));
      expect(row, contains("onSelect?.call(itemId, 'home')"));
      expect(row, contains('onOpen?.call(itemSlug)'));
      // The whole item is known by its key.
      expect(row, contains('onArchive?.call(itemId)'));
      expect(code, isNot(contains('() {}')));
    });

    test('each authored component is one widget with the props its author gave it', () {
      final chip = _classOf(code, '_FilterChip');
      expect(chip, contains('final bool selected;'));
      expect(chip, contains('final String label;'));
      expect(chip, isNot(contains('final Color')));
      expect(chip, isNot(contains('final TextStyle')));
      expect(chip, contains('selected ?'));
      expect(RegExp(r'_FilterChip\(').allMatches(code).length, 4, reason: 'three uses and the constructor');
      final card = _classOf(code, '_StatCard');
      expect(card, contains('final String? trend;'));
      expect(card, contains('if (trend != null)'));
      expect(card, contains('final VoidCallback? onPress;'));
      expect(
        RegExp(r'class _(?:StatCard|FilterChip|ItemRow|Tab)\w+ extends').hasMatch(code),
        isFalse,
        reason: 'no second copy',
      );
    });

    test('presses are TapActions a screen reader can name', () {
      expect(code, contains('TapAction('));
      expect(code, contains('button: true'));
      expect(code, isNot(contains('GestureDetector(')));
      expect(code, contains("'Open Item a1'"), reason: 'an aria-label is what the reader says');
    });

    test('fields and forms tell the screen', () {
      expect(code, contains('final ValueChanged<String>? onSearch;'));
      expect(code, contains('final ValueChanged<bool>? onAgree;'));
      expect(code, contains('onSave?.call()'));
      expect(code, contains('onSubmitted: (_) =>'));
    });

    test('bounded state keeps the names of its author', () {
      expect(code, contains('tabIndex'));
      expect(code, contains('_liked = !_liked'));
      expect(_classOf(code, '_Tab'), contains('final String tabId;'));
      expect(code, isNot(contains('h2fState')));
    });

    test('the manifest is a typed contract of the screen, and still a version 1', () {
      expect(emitted.formatVersion, 'h2f.manifest/2');
      expect(emitted.compatibleWith, contains('h2f.manifest/1'));
      expect(manifest['schemaVersion'], 1);
      expect(manifest['contract'], 'h2f.manifest/2');
      for (final key in [
        'icons',
        'pictures',
        'glyphs',
        'fonts',
        'declarations',
        'components',
        'repeatTables',
        'runtimeCapabilities',
        'screens',
        'diagnostics',
      ]) {
        expect(emitted.toJson(), contains(key));
      }

      final contract = emitted.contracts.single;
      expect(contract.id, 'Home');
      expect(
        contract.fields.map((f) => f.path),
        containsAll(['statCard1.label', 'statCard1.trend', 'statCard2.value', 'filterChip1.selected']),
      );
      expect(contract.fields.firstWhere((f) => f.path == 'filterChip1.selected').type, 'boolean');
      expect(contract.fields.where((f) => f.component == 'ItemRow'), isEmpty, reason: 'an item of a list is a row');

      final list = contract.repeatTables.firstWhere((t) => t.name == 'items');
      expect(list.itemKey, 'item.id');
      expect(list.rowIds, ['a1', 'b2', 'c3']);
      expect(list.fieldTypes, {'item.id': 'string', 'item.slug': 'string', 'item.title': 'string'});
      expect(list.rows.first.values['item.title'], 'Item a1');
      expect(list.table, '_items');

      final chip = contract.componentSchemas.firstWhere((c) => c.name == 'FilterChip');
      expect((chip.module, chip.widget, chip.instances), ('components/Kit.tsx', '_FilterChip', 3));
      expect(
        {for (final p in chip.props) p.name: (p.type, p.defaultValue)},
        {'label': ('string', null), 'selected': ('boolean', false)},
      );
      expect(chip.callbacks.single.toJson(), {
        'name': 'onToggle',
        'params': [
          {'name': 'label', 'type': 'string'},
        ],
      });

      final pick = contract.actions.firstWhere((a) => a.name == 'onPick');
      expect(pick.dartType, 'void Function(String itemId, String value)?');
      expect(pick.triggers.map((t) => t.item), ['a1', 'b2', 'c3']);
      expect(pick.triggers.first.toJson(), containsPair('prop', 'onSelect'));
      expect(
        contract.actions.map((a) => a.name),
        containsAll(['onOpen', 'onArchive', 'onFilter', 'onSearch', 'onLike', 'onAgree', 'onSave', 'onPress']),
      );
      for (final action in contract.actions) {
        expect(
          code,
          contains('final ${action.dartType} ${action.name};'),
          reason: 'the contract names what the code has',
        );
      }

      expect(
        contract.states.map((s) => (s.state.owner, s.state.name)),
        containsAll([('Home', 'tab'), ('Like', 'liked')]),
      );
      expect(
        contract.states.firstWhere((s) => s.state.name == 'tab').toJson(),
        containsPair('values', ['all', 'saved']),
      );
      expect(jsonEncode((manifest['screens'] as List).single['contract']), jsonEncode(contract.toJson()));
    });
  });

  test('a list in another order binds every item to the same payload', () async {
    Future<Map<Object, Object?>> bindings(String name, List<String> ids) async {
      final dir = Directory('${tmp.path}/$name')..createSync();
      final page = await _read(_site(dir, {'components/Kit.tsx': _kit, 'Home.tsx': _home(ids: ids)}), 'Home');
      final result = writePackage([page], '${dir.path}/pkg', name: name);
      final open = result.emitted.manifest.contracts.single.actions.firstWhere((a) => a.name == 'onOpen');
      expect(open.triggers.map((t) => t.item), ids);
      return {for (final t in open.triggers) t.item!: t.binding.args.single.value};
    }

    const expected = {'a1': 'slug-a1', 'b2': 'slug-b2', 'c3': 'slug-c3'};
    expect(await bindings('in_order', ['a1', 'b2', 'c3']), expected);
    expect(await bindings('reordered', ['c3', 'a1', 'b2']), expected);
  });

  test('shared components keep their interface, and everything works in the app', () async {
    final dir = Directory('${tmp.path}/two')..createSync();
    final site = _site(dir, {'components/Kit.tsx': _kit, 'Home.tsx': _home(), 'More.tsx': _more});
    final pages = [await _read(site, 'Home'), await _read(site, 'More')];
    final out = '${dir.path}/pkg';
    writePackage(
      pages,
      out,
      name: 'two_screens',
      options: const Options(splitStyles: true, foldRepeats: true, factorInteractiveComponents: true),
    );

    final shared = File('$out/lib/src/components.dart').readAsStringSync();
    final row = _classOf(shared, 'ItemRow');
    expect(row, contains('final ValueChanged<String>? onSelect;'));
    expect(row, contains('final ValueChanged<String>? onOpen;'));
    expect(row, contains('onSelect?.call(itemId)'));
    expect(row, contains('onOpen?.call(itemSlug)'));
    final chipName = shared.contains('class FilterChip extends') ? 'FilterChip' : 'FilterChipWidget';
    final chip = _classOf(shared, chipName);
    expect(chip, contains('final bool selected;'));
    expect(chip, isNot(contains('final Color')));
    expect(chip, contains('onToggle?.call(label)'));
    final home = File('$out/lib/src/home.dart').readAsStringSync();
    expect(
      home,
      contains("onSelect: (itemId) => widget.onPick?.call(itemId, 'home')"),
      reason: 'the caller adds its own argument',
    );
    for (final f in Directory('$out/lib').listSync(recursive: true).whereType<File>()) {
      expect(f.readAsStringSync(), isNot(contains('() {}')), reason: f.path);
    }

    File('$out/test/interactions_test.dart').writeAsStringSync('''
import 'package:css_box/runtime.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:two_screens/two_screens.dart';

void main() {
  testWidgets('callbacks carry their payloads and state is kept', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 1200));
    final log = <Object?>[];
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        builder: (context, _) => Overlay(
          initialEntries: [
            OverlayEntry(
              builder: (context) => Home(
                onPick: (id, from) => log.add(('pick', id, from)),
                onOpen: (slug) => log.add(('open', slug)),
                onArchive: (id) => log.add(('archive', id)),
                onFilter: (label) => log.add(('filter', label)),
                onSearch: (text) => log.add(('search', text)),
                onLike: (id) => log.add(('like', id)),
                onAgree: (value) => log.add(('agree', value)),
                onSave: () => log.add('save'),
              ),
            ),
          ],
        ),
      ),
    );
    Future<Object?> tapped(Finder finder) async {
      log.clear();
      await tester.tap(finder);
      await tester.pumpAndSettle();
      return log.singleOrNull;
    }

    expect(await tapped(find.text('Item b2')), ('pick', 'b2', 'home'));
    expect(await tapped(find.text('open').at(2)), ('open', 'slug-c3'));
    expect(await tapped(find.text('archive').first), ('archive', 'a1'));
    expect(await tapped(find.text('Unread')), ('filter', 'Unread'));
    expect(await tapped(find.text('Agree')), ('agree', true));
    expect(await tapped(find.byType(HtmlCheckbox)), ('agree', false));
    expect(await tapped(find.text('Save')), 'save');

    expect(find.text('(yours)'), findsNothing);
    expect(await tapped(find.text('Like')), ('like', 'post-1'));
    expect(find.text('(yours)'), findsOneWidget);
    expect(await tapped(find.text('Like')), ('like', 'post-1'));
    expect(find.text('(yours)'), findsNothing);

    expect(find.text('Nothing saved'), findsNothing);
    await tapped(find.text('Bookmarks'));
    expect(find.text('Nothing saved'), findsOneWidget);
    await tapped(find.text('Everything'));
    expect(find.text('Nothing saved'), findsNothing);

    await tapped(find.byType(HtmlTextInput));
    await tester.enterText(find.byType(EditableText), 'shoes');
    await tester.pump();
    expect(log, [('search', 'shoes')]);
    log.clear();
    await tester.showKeyboard(find.byType(EditableText));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(log, ['save']);
  });

  testWidgets('a press works from the keyboard, and with no one listening', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 1200));
    final restored = <String>[];
    await tester.pumpWidget(
      WidgetsApp(color: const Color(0xFFFFFFFF), builder: (context, _) => More(onRestore: restored.add)),
    );
    await tester.tap(find.text('open'));
    await tester.tap(find.text('Item z9'));
    expect(restored, ['z9']);
    Focus.of(tester.element(find.text('Item z9'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(restored, ['z9', 'z9']);
  });
}
''');
    var got = await Process.run('flutter', ['pub', 'get', '--offline'], workingDirectory: out);
    if (got.exitCode != 0) got = await Process.run('flutter', ['pub', 'get'], workingDirectory: out);
    expect(got.exitCode, 0, reason: '${got.stdout}\n${got.stderr}');
    final analyzed = await Process.run('flutter', [
      'analyze',
      '--no-pub',
      '--fatal-infos',
      '--fatal-warnings',
    ], workingDirectory: out);
    expect(analyzed.exitCode, 0, reason: '${analyzed.stdout}\n${analyzed.stderr}');
    final ran = await Process.run('flutter', [
      'test',
      '--no-pub',
      'test/interactions_test.dart',
    ], workingDirectory: out);
    expect(ran.exitCode, 0, reason: '${ran.stdout}\n${ran.stderr}');
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('bounded state does in the app what it does in the browser', () async {
    final dir = Directory('${tmp.path}/state')..createSync();
    final site = _site(dir, {
      'Wizard.tsx': '''
import { useState } from "react";
function Panel({ title }: { title: string }) {
  const [open, setOpen] = useState(true);
  return (
    <section className="p-2">
      <button onClick={() => setOpen(false)}>{"Hide " + title}</button>
      <button onClick={() => setOpen(true)}>{"Show " + title}</button>
      {open ? <p>{title + " is open"}</p> : <p>{title + " is shut"}</p>}
    </section>
  );
}
export default function Wizard({ onDone }: { onDone?: (step: number) => void }) {
  const [step, setStep] = useState(1);
  const [plan, setPlan] = useState(null);
  const [help, setHelp] = useState(false);
  return (
    <main className="p-4">
      {[1, 2, 3].map((n) => <button key={n} onClick={() => setStep(n)} className={step === n ? "p-2 bg-black text-white" : "p-2 bg-white text-black"}>{"Step " + n}</button>)}
      {step === 1 && <p>First things</p>}
      {step === 2 && <p>Second things</p>}
      {step === 3 && <section>{help && <p>Help for the third</p>}</section>}
      <button onClick={() => setHelp(!help)}>Help</button>
      <button onClick={() => setPlan("pro")}>Pro</button>
      <button onClick={() => setPlan(null)}>None</button>
      {plan === null ? <p>No plan</p> : <p>{"On " + plan}</p>}
      <Panel title="Left" /><Panel title="Right" />
      <button onClick={() => { setStep(1); onDone?.(3); }}>Finish</button>
    </main>
  );
}
''',
    });
    final out = '${dir.path}/pkg';
    writePackage(
      [await _read(site, 'Wizard')],
      out,
      name: 'wizard_state',
      options: const Options(splitStyles: true, foldRepeats: true),
    );
    File('$out/test/state_test.dart').writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wizard_state/wizard_state.dart';

void main() {
  testWidgets('every state is reached and left', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    final done = <num>[];
    await tester.pumpWidget(WidgetsApp(color: const Color(0xFFFFFFFF), builder: (context, _) => Wizard(onDone: done.add)));
    void shows(List<String> on, List<String> off) {
      for (final t in on) {
        expect(find.textContaining(t, findRichText: true), findsOneWidget, reason: t);
      }
      for (final t in off) {
        expect(find.textContaining(t, findRichText: true), findsNothing, reason: t);
      }
    }

    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    shows(['First things', 'No plan', 'Left is open', 'Right is open'], ['Second things', 'On pro', 'Left is shut']);
    await tap('Step 2');
    shows(['Second things'], ['First things']);
    await tap('Step 3');
    shows([], ['First things', 'Second things', 'Help for the third']);
    await tap('Help');
    shows(['Help for the third'], []);
    await tap('Step 2');
    shows(['Second things'], ['Help for the third']);
    await tap('Pro');
    shows(['On pro', 'Second things'], ['No plan']);
    await tap('None');
    shows(['No plan'], ['On pro']);
    await tap('Hide Left');
    shows(['Left is shut', 'Right is open'], ['Left is open', 'Right is shut']);
    await tap('Hide Left');
    shows(['Left is shut'], ['Left is open']);
    await tap('Show Left');
    await tap('Hide Right');
    shows(['Left is open', 'Right is shut'], ['Left is shut', 'Right is open']);
    await tap('Finish');
    shows(['First things'], ['Second things']);
    expect(done, [3]);
  });
}
''');
    var got = await Process.run('flutter', ['pub', 'get', '--offline'], workingDirectory: out);
    if (got.exitCode != 0) got = await Process.run('flutter', ['pub', 'get'], workingDirectory: out);
    expect(got.exitCode, 0, reason: '${got.stdout}\n${got.stderr}');
    final analyzed = await Process.run('flutter', [
      'analyze',
      '--no-pub',
      '--fatal-infos',
      '--fatal-warnings',
    ], workingDirectory: out);
    expect(analyzed.exitCode, 0, reason: '${analyzed.stdout}\n${analyzed.stderr}');
    final ran = await Process.run('flutter', ['test', '--no-pub', 'test/state_test.dart'], workingDirectory: out);
    expect(ran.exitCode, 0, reason: '${ran.stdout}\n${ran.stderr}');
  }, timeout: const Timeout(Duration(minutes: 4)));

  group('event bindings', () {
    EventBinding parse(Map<String, Object?> json) => EventBinding.tryParse(json)!;

    test('an argument is named for where its author read it', () {
      String name(String? path) => EventArg(path: path, value: 'x').paramName;
      expect(name('item.id'), 'itemId');
      expect(name('t.id'), 'id');
      expect(name('props.user.address.city'), 'addressCity');
      expect(name('slug'), 'slug');
      expect(name(null), 'value');
    });

    test('types follow the arguments', () {
      expect(callbackType(const []), 'VoidCallback?');
      expect(callbackType(const [('String', 'id')]), 'ValueChanged<String>?');
      expect(callbackType(const [('num', 'id'), ('bool', 'on')]), 'void Function(num id, bool on)?');
    });

    test('an argument is traced through the components that pass it on', () {
      final b = parse({
        'event': 'click',
        'callback': 'onPick',
        'args': [
          {'path': 'id', 'type': 'string', 'value': 'a', 'from': 0},
          {'type': 'string', 'value': 'home'},
        ],
        'hops': [
          {
            'owner': 'Row',
            'prop': 'onSelect',
            'args': [
              {'path': 'item.id', 'type': 'string', 'value': 'a'},
            ],
          },
        ],
      });
      expect(b.originOf(b.args.first).path, 'item.id');
      expect([for (final a in b.args) b.argIndex(0, a)], [0, null]);
      expect(b.hopOf('Row')!.prop, 'onSelect');
      expect(b.hopOf('Card'), isNull);
      expect(b.signed(const []).args, isEmpty);
      expect(EventBinding.tryParse(b.toJson())!.toJson(), b.toJson());
    });

    test('what is no binding is left out', () {
      expect(EventBinding.tryParse({'event': 'hover', 'callback': 'onX'}), isNull);
      expect(EventBinding.tryParse({'event': 'click'}), isNull);
      expect(ItemKey.tryParse({'value': true}), isNull);
    });
  });
}
