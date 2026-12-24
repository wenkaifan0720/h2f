import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart' show Call, Lit, MapX;
import 'package:h2f/src/components.dart';
import 'package:h2f/src/emitter.dart' show SharedStyleSheet;
import 'package:h2f/src/names.dart';
import 'package:h2f/src/state_key.dart';
import 'package:test/test.dart';

Page _page(String id, {String? extra, String? activation}) => Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'stateIndex': {
    'card:hover': ['card'],
    'card:active': ['card'],
    'card:focus': ['card'],
    'scheme:dark card:hover': ['card'],
    if (extra != null) extra: ['other'],
  },
  if (activation != null)
    'openers': {
      activation: ['card'],
    },
  'root': {
    'id': 'root',
    'tag': 'body',
    'style': {'display': 'block'},
    'children': [
      {
        'id': 'card',
        'tag': 'button',
        'style': {
          'display': 'block',
          'width': '160px',
          'height': '48px',
          'background-color': 'rgb(32, 44, 55)',
          'border-top-left-radius': '12px',
          'border-bottom-left-radius': '12px',
          'border-top-right-radius': '12px',
          'border-bottom-right-radius': '12px',
        },
        'text': {'font-size': '16px', 'font-weight': '600', 'color': 'rgb(250, 251, 252)'},
        'states': {
          'card:hover': {
            'style': {'background-color': 'rgb(17, 76, 102)'},
          },
          'card:active': {
            'style': {'background-color': 'rgb(19, 41, 72)'},
          },
          'card:focus': {
            'style': {'background-color': 'rgb(48, 76, 99)'},
          },
          'scheme:dark card:hover': {
            'style': {'background-color': 'rgb(92, 106, 112)'},
          },
        },
        'children': [
          {'text': 'Select $id'},
        ],
      },
      {
        'id': 'other',
        'tag': 'div',
        'style': {'display': 'block', 'height': '30px'},
        if (extra != null)
          'states': {
            extra: {
              'style': {'display': 'none'},
            },
          },
        'children': [
          {'text': 'styles.fooStyle'},
        ],
      },
    ],
  },
}, id: id);

Future<void> _analyze(String dir) async {
  Future<ProcessResult> flutter(List<String> args) =>
      Process.run(Platform.environment['H2F_FLUTTER'] ?? 'flutter', args, workingDirectory: dir);
  var get = await flutter(['pub', 'get', '--offline']);
  if (get.exitCode != 0) get = await flutter(['pub', 'get']);
  expect(get.exitCode, 0, reason: '${get.stdout}\n${get.stderr}');
  final result = await flutter(['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings']);
  expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
}

void main() {
  test('an extracted child reads its parent toggle even if a sibling writes it', () {
    final triggers = {
      for (var i = 1; i <= 3; i++) 'row$i:open': ['summary$i'],
    };
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'stateIndex': {
        for (var i = 1; i <= 3; i++) ...{
          'row$i:open': ['row$i', 'detail$i'],
          'row$i:hover': ['row$i'],
        },
      },
      'openers': triggers,
      'closers': triggers,
      'root': {
        'id': 'root',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          for (var i = 1; i <= 3; i++)
            {
              'id': 'row$i',
              'tag': 'details',
              'component': {'name': 'QuestionRow'},
              'style': {'display': 'block', 'background-color': 'rgb(240, 240, 240)'},
              'states': {
                'row$i:hover': {
                  'style': {'background-color': 'rgb(220, 220, 220)'},
                },
                'row$i:open': {
                  'attrs': {'open': ''},
                },
              },
              'children': [
                {
                  'id': 'summary$i',
                  'tag': 'summary',
                  'style': {'display': 'block'},
                  'children': [
                    {'text': 'Question $i'},
                  ],
                },
                {
                  'id': 'detail$i',
                  'tag': 'div',
                  'component': {'name': 'AnswerPanel'},
                  'style': {'display': 'block', 'background-color': 'rgb(20, 20, 20)', 'padding-left': '12px'},
                  'states': {
                    'row$i:open': {
                      'style': {'background-color': 'rgb(180, 180, 180)'},
                    },
                  },
                  'children': [
                    for (var k = 0; k < 4; k++)
                      {
                        'id': 'p${i}_$k',
                        'tag': 'p',
                        'style': {'display': 'block', 'font-size': '14px'},
                        'children': [
                          {'text': 'Answer $k'},
                        ],
                      },
                  ],
                },
              ],
            },
        ],
      },
    }, id: 'questions');
    // Zero fuel leaves the parent toggle for the general state lowering pass.
    final emitter = Emitter(
      page,
      Tokens(),
      options: const Options(
        states: true,
        plain: true,
        fillFrame: true,
        sourceShapeOnly: true,
        splitStyles: true,
        webLinks: true,
        foldRepeats: true,
        rewriteFuel: 0,
      ),
    )..lower();
    final code = emitter.render();
    expect(emitter.unresolvedStateKeys, isEmpty);
    expect(code, contains('final bool open;'));
    expect(code, contains('_AnswerPanel(open: _open'));
    expect(code, contains('open ? const Color(0xFFB4B4B4)'));
  });

  test('keys preserve order, local scopes, negated atoms and media predicates', () {
    for (final key in [
      ':hover',
      ':focus',
      'field:focus-visible',
      'form:focus-within',
      'card:active',
      'check:checked',
      'dialog:open',
      'dialog:not(:open)',
      'radio:checked',
      '~group:3',
      '~group:not(:2)',
      '~toggle:checked',
      'scheme:dark',
      'owner:hover:not(:checked) scheme:dark :focus media:w>=600',
      'anim:hero',
      'x:target-within',
      'dialog:modal',
      'popup:popover-open',
    ]) {
      final parsed = ParsedStateKey.parse(key);
      expect(parsed.toString(), key);
      expect(parsed.owners.every((o) => o.recognized), isTrue, reason: key);
    }
    final slots = parseStateSlots(['first:not(:checked)', 'second:checked'])!;
    expect(slots.first.owner, 'first');
    expect(slots.first.pseudo.negated, isTrue);
    expect(slots.last.pseudo.name, 'checked');
    expect(parseStateSlots(['first:checked', 'second:hover:checked']), isNull);
    expect(
      stateGroupOwners([
        ['one:hover|two:focus', 'three:checked scheme:dark'],
      ]),
      ['one', 'two', 'three'],
    );
    final parsed = ParsedStateKey.parse('owner:hover:not(:checked) scheme:dark :focus media:w>=600');
    expect(parsed.names, ['owner']);
    expect(parsed.hasLocal, isTrue);
    expect(parsed.localAtoms, ['focus']);
    expect(parsed.owners.first.pseudos.last.name, 'checked');
    expect(parsed.owners.first.pseudos.last.negated, isTrue);
    expect(parsed.clauses[1], isA<SchemeClause>());
    expect(parsed.clauses.last, isA<MediaClause>());
    expect(parsed.rename((name) => 'box'), 'box:hover:not(:checked) scheme:dark :focus media:w>=600');
    expect(() => parsed.clauses.clear(), throwsUnsupportedError);
    expect(() => parsed.owners.first.pseudos.clear(), throwsUnsupportedError);
    expect(ParsedStateKey.parse('~group:not(:2)').owners.single.groupIndex, 2);
    for (final malformed in [
      'x:unknown',
      'x:not(:checked',
      '~group:foo',
      '~group:0x10',
      '~group:-1',
      '~unknown:open',
      'x::hover',
    ]) {
      expect(ParsedStateKey.parse(malformed).owners.single.recognized, isFalse);
    }
  });

  test('only real context tests and state map keys are remapped', () {
    const test = '''!context.isOn('x:checked') || context.isOn( ":focus" )
        || other.isOn(':active') || f("context.isOn('x:checked')") /* context.isOn(':hover') */''';
    expect(stateTests(test), ['x:checked', ':focus']);
    expect(readsNearestState(test), isTrue);
    expect(readsNearestState("context.isOn('owner:focus')"), isFalse);
    expect(rewriteStateTests(test, (k) => 'ok', negated: (k) => 'off'), '''off || ok
        || other.isOn(':active') || f("context.isOn('x:checked')") /* context.isOn(':hover') */''');
    expect(stateTests(mapStateTests(test, (k) => 'new$k')), ['newx:checked', 'new:focus']);
    for (final held in [false, true]) {
      final map = MapX(['x:checked'], [const Lit('1')]);
      final call = Call(
        held ? 'context.stateOf' : 'context.state',
        pos: [if (held) Lit.string('box'), const Lit('0'), map],
        named: {'motion': map},
        ctorConst: false,
      );
      final next = call.mapStateKeys((k) => 'y:checked');
      expect(next.stateHolder, held ? 'box' : null);
      expect(next.stateMap!.keys, ['y:checked']);
      expect((next.named['motion'] as MapX).keys, ['y:checked']);
      expect(call.stateMap!.keys, ['x:checked']);
    }
  });

  test('unresolved reads and writes reach verifyIr while URL targets stay inert', () {
    for (final page in [_page('read', extra: 'card:hover:unknown'), _page('write', activation: 'card:unknown')]) {
      final emitter = Emitter(page, Tokens())..lower();
      final errors = emitter.verifyIr().where((e) => e.invariant == 'I10');
      expect(errors.map((v) => v.code), contains(contains('unknown')), reason: page.id);
    }
    final missing = Emitter(_page('missing', extra: 'absent:hover'), Tokens())..lower();
    expect(missing.verifyIr().where((e) => e.invariant == 'I10').map((e) => e.code), contains('absent:hover'));
    final disabled = Emitter(_page('disabled', extra: 'card:disabled'), Tokens())..lower();
    expect(disabled.unresolvedStateKeys, isEmpty);
    final target = Emitter(_page('target', activation: 'card:target'), Tokens())..lower();
    expect(target.unresolvedStateKeys, isEmpty);
  });

  test('typed references override misleading names, including directional types', () {
    final components = SharedComponents(
      sharedStyleNames: {},
      declaredTypes: const {
        'wideText': 'BoxDecoration',
        'odd': 'Decoration',
        'aSurface': 'EdgeInsetsDirectional',
        'other': 'EdgeInsets',
        'titlePadding': 'BorderRadiusDirectional',
        'heading': 'TextStyle?',
      },
    );
    const decl = '''
class _Panel extends StatelessWidget {
  const _Panel();
  Widget build(BuildContext context) {
    return Column(children: [
      const
      Padding(padding: styles.aSurface, child: DecoratedBox(decoration: styles.wideText)),
      const Padding(padding: styles.other, child: DecoratedBox(decoration: styles.odd)),
      const ClipRRect(borderRadius: styles.titlePadding),
      Text('styles.wideText', style: styles.heading(context)),
      // styles.doesNotExist
      const Text('styles.odd'),
    ]);
  }
}''';
    for (final id in ['one', 'two']) {
      components.recordDef(id, decl, isAuthoredJsx: true);
    }
    components.freeze(DartNames());
    final output = components.renderFile()!;
    final types = components.liftedFields.values.single.map((p) => p.$2);
    expect(types, [
      'EdgeInsetsDirectional',
      'BoxDecoration',
      'EdgeInsets',
      'Decoration',
      'BorderRadiusDirectional',
      'TextStyle? Function(BuildContext)',
    ]);
    expect(output, contains("Text('styles.wideText'"));
    expect(output, contains('// styles.doesNotExist'));
    expect(output, contains("const Text('styles.odd')"));
    expect(output, isNot(contains(RegExp(r'const\s+Padding'))));
  });

  test('lifting through a generic record collection removes just the enclosing expression const', () {
    final components = SharedComponents(sharedStyleNames: {}, declaredTypes: const {'opaque': 'TextStyle'});
    const decl = '''
class _Rows extends StatelessWidget {
  const _Rows();
  Widget build(BuildContext context) {
    return Column(children: [
      for (final item in const
          <({TextStyle s})>[(s: styles.opaque,)])
        Text('item', style: item.s),
    ]);
  }
}''';
    for (final id in ['one', 'two']) {
      components.recordDef(id, decl, isAuthoredJsx: true);
    }
    components.freeze(DartNames());
    final out = components.renderFile()!;
    expect(out, contains('in <({TextStyle s})>[(s: textStyle,)]'));
    expect(out, contains('const Rows({super.key, required this.textStyle});'));
  });

  test('promoted constructors preserve defaults with records, nested calls and commas', () {
    final components = SharedComponents(sharedStyleNames: {'keep'}, declaredTypes: const {'opaque': 'TextStyle'});
    const decl = '''
class _Rows extends StatelessWidget {
  const _Rows({this.values = const <({String name, TextStyle style})>[
    (name: 'styles.opaque, //', style: styles.keep),
  ], this.hint = 'a,b; c'});
  final List<({String name, TextStyle style})> values;
  final String hint;
  Widget build(BuildContext context) => const Text('styles.opaque', style: styles.opaque);
}''';
    for (final id in ['one', 'two']) {
      components.recordDef(id, decl, isAuthoredJsx: true);
    }
    components.freeze(DartNames());
    final out = components.renderFile()!;
    expect(
      out,
      contains(
        'const Rows({super.key, required this.textStyle, this.values = const <({String name, TextStyle style})>[',
      ),
    );
    expect(out, contains("(name: 'styles.opaque, //', style: styles.keep),"));
    expect(out, contains("this.hint = 'a,b; c'});"));
    expect(out, contains("=> Text('styles.opaque', style: textStyle);"));
  });

  test('fixed point crosses long chains without touching labels, strings, comments or shadowed locals', () {
    const source = r'''
class Example {
  const Example({this.s = styles.pinned});
  final TextStyle s;
  Widget build(BuildContext context) {
    const TextStyle a = styles.fooStyle;
    const b = a;
    const c = b;
    const d = c;
    const e = d;
    const f = e;
    const g = f;
    const table = const
      <({TextStyle s})>[(s: g,)];
    const ok = Thing(g: 'styles.fooStyle', s: r"styles.fooStyle");
    /* styles.fooStyle /* styles.fooStyle */ */
    const literal = Text('fooStyle');
    return const Wrap(children: const [const Text('styles.fooStyle'), const Thing(table)]);
  }
  void other() {
    const a = styles.stable;
    const local = a;
    const untouched = Thing(g: 1, a: elsewhere.a);
  }
}
''';
    final out = SharedStyleSheet.stripConstAroundRefs(source, {'fooStyle'});
    expect(out, contains('const Example({this.s = styles.pinned});'));
    expect(out, contains('final TextStyle a = styles.fooStyle;'));
    expect(out, contains('final g = f;'));
    expect(out, contains('final table = <({TextStyle s})>'));
    expect(out, contains("return Wrap(children: [const Text('styles.fooStyle'), Thing(table)]);"));
    expect(out, contains('const ok = Thing(g:'));
    expect(out, contains("const literal = Text('fooStyle');"));
    expect(out, contains('const local = a;'));
    expect(out, contains('const untouched = Thing(g: 1, a: elsewhere.a);'));
    expect(SharedStyleSheet.stripConstAroundRefs(out, {'fooStyle'}), out);
  });

  test('bare names ignore labels, member names and comments and handle both sides of a conditional', () {
    const source = '''
const a = Thing(fooStyle: 'fooStyle', value: other.fooStyle);
const b = Thing(/* fooStyle */ value: true ? fooStyle : quiet);
const c = (fooStyle: 'text', label: #fooStyle);
const d = {fooStyle: 3};
''';
    final out = SharedStyleSheet.stripConstAroundRefs(source, {'fooStyle'}, qualifierPrefix: '');
    expect(out, source.replaceFirst('const b', 'final b').replaceFirst('const d', 'final d'));
    expect(
      SharedStyleSheet.stripConstAroundRefs('const\nText("abc", style: styles.fooStyle)', {'fooStyle'}),
      'Text("abc", style: styles.fooStyle)',
    );
  });

  test('shared copyWith factoring pins nested defaults and resolves local and shared changes together', () {
    final shared = SharedStyleSheet(Tokens());
    for (final id in ['a', 'b']) {
      for (final (i, name) in ['one', 'two', 'three'].indexed) {
        const family = "fontFamily: 'const styles.two', fontSize: 18, height: 1.5, letterSpacing: 0.2";
        final expr = 'TextStyle($family, fontWeight: FontWeight.w500, color: Color(0xFF00000$i))';
        shared.recordConst(id, name, expr, null, name, {});
      }
    }
    const source = '''
class Demo {
  const Demo({this.items = <({TextStyle s})>[(s: styles.one,)], this.other = styles.two});
  final List<({TextStyle s})> items;
  final TextStyle other;
  Widget build(BuildContext context) {
    const text = Text('styles.three', style: styles.three);
    const local = Text('local', style: styles.own);
    return const Column(children: [text, local]);
  }
}
''';
    shared
      ..freeze()
      ..beginFiles()
      ..stageFile('demo.dart', source, local: {'own'});
    expect(shared.declaredTypes, containsPair('one', 'TextStyle'));
    final styles = shared.renderFile()!;
    expect(styles, contains("fontFamily: 'const styles.two'"));
    expect(styles, contains('const one ='));
    expect(styles, contains('const two ='));
    expect(styles, contains('final three = one.copyWith('));
    final out = shared.finishFile('demo.dart', source);
    expect(out, contains('final text ='));
    expect(out, contains('final local ='));
    expect(out, contains('return Column(children: [text, local]);'));
    expect(out, contains('const Demo({this.items = <({TextStyle s})>[(s: styles.one,)], this.other = styles.two});'));
  });

  test('apparent declarations inside strings and comments never get hoisted', () {
    final shared = SharedStyleSheet(Tokens());
    const text = "label(package: 'pkg', fontFamily: 'Alpha Bravo')";
    for (final id in ['a', 'b']) {
      for (var n = 0; n < 4; n++) {
        final expr = '''TextStyle(fontFamily: "$text $n" /* (package: 'pkg', fontFamily: 'Alpha Bravo') */)''';
        shared.recordConst(id, 'k$n', expr, null, 's$n', {});
      }
    }
    shared.freeze();
    final code = shared.renderFile()!;
    expect(text.allMatches(code), hasLength(4));
    expect(code, isNot(contains('const _pkg')));
    expect(code, isNot(contains('const _fam')));
  });

  for (final count in [1, 2]) {
    test('Flutter analyzes $count emitted interactive screen(s) with fatal warnings and infos', () async {
      final dir = Directory.systemTemp.createTempSync('h2f_wave24c_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final pages = [_page('inbox'), if (count == 2) _page('archive')];
      withStrictIrVerification(
        () => writePackage(
          pages,
          dir.path,
          name: 'state_styles',
          options: const Options(
            verifyIr: true,
            layout: PackageLayout.modular,
            splitComponents: true,
            splitStyles: true,
            splitSections: true,
          ),
        ),
      );
      final sources = Directory('${dir.path}/lib/src')
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => f.readAsStringSync())
          .join('\n');
      expect(sources, contains('StatefulWidget'));
      expect(sources, contains('styles.fooStyle'));
      if (count == 2) expect(sources, contains('shared_styles.dart'));
      await _analyze(dir.path);
    }, timeout: const Timeout(Duration(seconds: 180)));
  }
}
