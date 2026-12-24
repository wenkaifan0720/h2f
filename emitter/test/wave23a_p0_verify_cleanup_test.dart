import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:h2f/src/codegen/templates.dart';
import 'package:h2f/src/components.dart';
import 'package:h2f/src/emitter.dart' show SharedStyleSheet, loopExpansionKey, tapExpansionKey;
import 'package:h2f/src/ir_verify.dart';
import 'package:test/test.dart';

Directory _temp() {
  final dir = Directory.systemTemp.createTempSync('h2f_w23a_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

Map<String, dynamic> _node(
  String id,
  String tag, {
  List<Object> children = const [],
  Map<String, String> attrs = const {},
}) => {
  'id': id,
  'tag': tag,
  'attrs': attrs,
  'style': {'display': 'block'},
  'children': [
    for (final child in children) child is String ? {'text': child} : child,
  ],
};

Map<String, dynamic> _radio(String id, String name, {bool checked = false}) => {
  ..._node(id, 'input', attrs: {'type': 'radio', 'name': name, if (checked) 'checked': ''}),
  'control': {'kind': 'radio', 'checked': checked},
};

// A synchronous spin cannot be cancelled by a timeout in the same isolate.
void _exerciseGroups((SendPort, int) args) {
  final (reply, count) = args;
  final actions = {
    for (var i = 0; i < 2 * count; i++) 'd$i:open': ['s$i'],
  };
  final page = Page.fromJson({
    'root': _node(
      'root',
      'div',
      children: [
        for (var i = 0; i < 2 * count; i++) ...[
          _radio('r$i', 'plan${i ~/ 2}'),
          _node(
            'd$i',
            'details',
            attrs: {'name': 'faq${i ~/ 2}'},
            children: [
              _node('s$i', 'summary', children: ['Item $i']),
            ],
          ),
        ],
      ],
    ),
    'openers': actions,
    'closers': actions,
    'stateIndex': {for (var i = 0; i < 2 * count; i += 2) 'r$i:checked': <String>[]},
  }, id: 'groups');
  final emitter = Emitter(page, Tokens(), options: const Options(keys: true))..lower();
  final source = emitter.render();
  int groups(String base) => RegExp("group: '($base[0-9]*)'").allMatches(source).map((m) => m[1]).toSet().length;
  reply.send((groups('radio'), groups('details')));
}

Future<ProcessResult> _convert(String input, String out, {List<String> flags = const [], bool envStrict = false}) =>
    Process.run(
      Platform.resolvedExecutable,
      ['run', 'bin/h2f.dart', 'convert', input, '-o', out, '--name', 'sample', ...flags],
      environment: {'H2F_VERIFY_IR': envStrict ? '1' : '0'},
    );

void main() {
  for (final n in [38, 39, 100]) {
    test('$n independent groups each for radios and details terminate', () async {
      final messages = ReceivePort();
      final isolate = await Isolate.spawn(_exerciseGroups, (messages.sendPort, n), onError: messages.sendPort);
      try {
        expect(await messages.first.timeout(const Duration(seconds: 15)), (n, n));
      } finally {
        isolate.kill(priority: Isolate.immediate);
        messages.close();
      }
    });
  }

  test('a checked plan hides its panel only for siblings belonging to the same form', () {
    final page = Page.fromJson({
      'root': _node(
        'root',
        'div',
        children: [
          for (final prefix in ['a', 'b'])
            _node(
              prefix,
              'form',
              children: [
                _radio('${prefix}1', 'plan', checked: true),
                _radio('${prefix}2', 'plan'),
                {
                  ..._node('${prefix}Panel', 'section', children: ['$prefix contents']),
                  'states': {
                    '${prefix}1:not(:checked)': {
                      'style': {'display': 'none'},
                    },
                  },
                },
              ],
            ),
        ],
      ),
      'stateIndex': {
        for (final prefix in ['a', 'b']) ...{
          '${prefix}1:not(:checked)': ['${prefix}Panel'],
          '${prefix}2:checked': <String>[],
        },
      },
    }, id: 'forms');
    Emitter(page, Tokens()).lower();
    for (final prefix in ['a', 'b']) {
      final panel = page.elements.singleWhere((e) => e.id == '${prefix}Panel');
      expect(panel.states.keys, unorderedEquals(['${prefix}1:not(:checked)', '${prefix}2:checked']));
      expect(panel.states['${prefix}2:checked']!.style['display'], 'none');
    }
  });

  test('the expansion oracles distinguish indexed bounds, index binders and action identity', () {
    const item = Lit('item');
    expect({
      loopExpansionKey(ForX.indexed('i', 'rows.length', item)),
      loopExpansionKey(ForX.indexed('i', 'rows.length - 1', item)),
      loopExpansionKey(ForX('i', item, item)),
      loopExpansionKey(ForX('i', item, item, indexBinder: 'x')),
      loopExpansionKey(ForX('i', item, item, indexBinder: 'y')),
      loopExpansionKey(ForX.repeat(2, item)),
    }, hasLength(6));
    expect({
      tapExpansionKey(const Tap('a', 'onSave')),
      tapExpansionKey(const Tap('a', 'onDelete')),
      tapExpansionKey(const Tap('b', 'onSave')),
      tapExpansionKey(const Tap('a', 'onSave', explicit: true)),
    }, hasLength(4));
  });

  test('I3 requires the right non-null fact along every path to the same loop', () {
    final loop = ForX('s', ListX([Then(Param('title'), '!')]), Call('Text', pos: [Param('s')]));
    Iterable<IrViolation> i3(X item) => verifyIrInvariants(
      tree: Call('Example'),
      sources: const {},
      defs: [
        IrDef('Example', ListX([item]), params: const [('title', 'String?'), ('flag', 'bool')]),
      ],
    ).where((v) => v.invariant == 'I3');
    expect(i3(Cond('flag', loop)), isNotEmpty);
    expect(i3(Cond('title == null', loop)), isNotEmpty);
    expect(i3(Cond('flag && title != null', loop)), isEmpty);
    expect(i3(Sel('', Param('title == null'), ListX([]), ListX([loop]))), isEmpty);
    expect(i3(Sel('', Param('flag'), ListX([loop]), ListX([]))), isNotEmpty);
    expect(i3(ListX([Cond('title != null', loop), loop])), isNotEmpty);
    expect(
      i3(
        Pick([
          (0, ListX([])),
          (420, ListX([loop])),
        ], Tokens()),
      ),
      isNotEmpty,
    );
  });

  test('I5 a dormant Ref body cannot satisfy a substitution missing from the active call', () {
    final original = Lit.string('first');
    Iterable<IrViolation> check(X active) {
      final ref = Ref(original, hint: 'example', forced: false)..call = Call('Text', pos: [active]);
      return verifyIrInvariants(
        tree: Call('Example'),
        sources: const {},
        defs: [
          IrDef('Example', ref, params: const [('label', 'String')], subst: {original: Param('label')}),
        ],
      ).where((v) => v.invariant == 'I5');
    }

    expect(check(original), isEmpty);
    expect(check(Lit.string('first')), isNotEmpty);
    expect(check(Lit.string('other')).single.message, contains('missing from its body'));
  });

  test('I4 checks constructor defaults, including imported final styles', () {
    Iterable<IrViolation> check(String value) => verifyLibraries({
      'styles.dart':
          'final dynamicStyle = TextStyle(); const fixedStyle = TextStyle(); TextStyle makeStyle() => fixedStyle;',
      'screen.dart':
          "import 'styles.dart' as styles; class Entry { Entry({this.style = $value}); final TextStyle style; }",
    }).where((v) => v.invariant == 'I4');
    expect(check('styles.fixedStyle'), isEmpty);
    expect(check('styles.dynamicStyle'), isNotEmpty);
    expect(check('new TextStyle()'), isNotEmpty);
    expect(check('styles.makeStyle()'), isNotEmpty);
  });

  test('I4 distinguishes non-const constructors and calls from constant tear-offs', () {
    Iterable<IrViolation> check(String value) => verifyLibraries({
      'entry.dart':
          '''
class Badge { Badge(); const Badge.fixed(); }
int read() => 1;
class Entry { Entry([this.value = $value]); final Object value; }
''',
    }).where((v) => v.invariant == 'I4');
    expect(check('Badge()'), isNotEmpty);
    expect(check('Badge.fixed()'), isEmpty);
    expect(check('DateTime.now()'), isNotEmpty);
    expect(check('read()'), isNotEmpty);
    expect(check('read'), isEmpty);
  });

  test('promoted calls and helper expressions preserve strings, comments, receivers and labels', () {
    const code = """_Card(child: Text('_Card'), other: r'_Card()', _Card: x, nested: _Card()) // _Card()
/* _Card */ holder._Card(); _Interact(); Text('_Interact(');""";
    final result = SharedComponents.rewriteCallSites(code, const {
      '_Card': PromotedComponentRef('Card'),
      '_Interact': PromotedComponentRef('Interact'),
    });
    expect(result, """Card(child: Text('_Card'), other: r'_Card()', _Card: x, nested: Card()) // _Card()
/* _Card */ holder._Card(); Interact(); Text('_Interact(');""");
    expect(
      SharedComponents.rewriteCallSites("Row(children: [_Card(/* kept */), _Card(child: Text('_Card()'))])", const {
        '_Card': PromotedComponentRef('Card', [('style', 'styles.body')]),
      }),
      "Row(children: [Card(style: styles.body/* kept */), Card(style: styles.body, child: Text('_Card()'))])",
    );
  });

  test('public and private animation drivers have one controller implementation', () {
    String controller(String code) => code
        .substring(code.indexOf('late final AnimationController'))
        .replaceAll('covariant _KeyframeDriver', 'covariant KeyframeDriver');
    expect(controller(publicKeyframeDriverSource), controller(keyframeDriverSource));
    expect(publicKeyframeDriverSource, contains('super.key'));
    expect(keyframeDriverSource, isNot(contains('super.key')));
  });

  test('a nullable style override cannot retain the color of a non-null base', () {
    for (final override in ['maybeColor', 'other.color', 'null']) {
      final styles = SharedStyleSheet(Tokens());
      for (final screen in ['one', 'two']) {
        for (final (name, color) in [('red', 'Color(0xFFFF0000)'), ('variable', override)]) {
          styles.recordFn(
            screen,
            name,
            'TextStyle',
            'BuildContext context',
            ['final width = MediaQuery.sizeOf(context).width;'],
            'TextStyle(fontSize: width * 0.04, letterSpacing: width * 0.02, height: 1.4, color: $color)',
            name,
            {},
          );
        }
      }
      styles.freeze();
      final code = styles.renderFile()!;
      expect(code, contains('color: $override'));
      expect(code, isNot(contains('red(context).copyWith(color: $override)')));
    }
  });

  test('a 768.5px media edge survives the reader, exact projection and repeated rendering', () async {
    final dir = _temp().path;
    final input = File('$dir/media.html')
      ..writeAsStringSync('''
<style>
  main { width: 100%; height: 24px; background: #123456; }
  @media (min-width: 768.5px) { main { background: #654321; } }
</style><main>Banner</main>''');
    final read = await Process.run('bun', ['../reader/src/cli.ts', input.path, '-o', '$dir/ir']);
    expect(read.exitCode, 0, reason: '${read.stderr}');
    final page = Page.read('$dir/ir/media/page.json');
    expect(page.bandWidths, [0, 768.5]);
    final banner = page.elements.firstWhere((n) => n.tag == 'main');
    expect(banner.bandAt(768.49), isNull);
    expect(banner.bandAt(768.5)!.min, 768.5);
    final emitted = emitPages([page], '$dir/dart', const Options(verifyIr: true));
    final screen = emitted.emitters.single;
    expect(emitted.sources.values.join(), contains('>= 768.5'));
    expect(screen.render(), screen.render());
    expect(verifyEmitterInvariants(emitted), isEmpty);
  });

  test('I7 correlates fractional media predicates across flex axes and guarded children', () {
    Iterable<IrViolation> check(String at) {
      final line = Call(
        'Flex',
        named: {
          'direction': Sel(
            '',
            const Lit('$viewportWidth >= 768.5', k: false),
            const Lit('.horizontal'),
            const Lit('.vertical'),
          ),
          'children': ListX([
            Cond('$viewportWidth >= $at', Call('Expanded', named: {'child': Call('SizedBox')})),
          ]),
        },
      );
      return verifyIrInvariants(
        tree: Call('SingleChildScrollView', named: {'child': line}),
        sources: const {},
      ).where((v) => v.invariant == 'I7');
    }

    expect(check('769.0'), isEmpty);
    expect(check('768.49'), isNotEmpty);
  });

  test('a closed subpixel window is distinct from either open side', () {
    final page = Page.fromJson({
      'root': {
        ..._node('root', 'div'),
        'ranges': [
          {
            'min': 769,
            'max': 768,
            'minExact': 768.5,
            'maxExact': 768.5,
            'style': {'height': '2px'},
          },
          {
            'min': 769,
            'minExact': 768.5,
            'minExclusive': true,
            'style': {'height': '3px'},
          },
        ],
      },
    }, id: 'window');
    expect(page.bandWidths, hasLength(3));
    expect(page.root.bandAt(768.49), isNull);
    expect(page.atWidth(768.5).root['height'], '2px');
    expect(page.atWidth(768.50001).root['height'], '3px');
  });

  test('an invalid promotion retries once and rechecks both local definitions before publication', () {
    final dir = _temp().path;
    List<Page> pages() {
      final result = <Page>[];
      for (final name in ['billing', 'team']) {
        final page = Page.fromJson({
          'root': _node(
            'root',
            'div',
            children: [
              _node('title', 'h1', children: [name]),
              for (var i = 0; i < 2; i++)
                {
                  ..._node(
                    'c$i',
                    'div',
                    children: [
                      _node('t$i', 'span', children: ['Hello $i']),
                      _node('t2$i', 'span', children: ['world']),
                    ],
                  ),
                  'component': {
                    'name': 'UserRow',
                    'props': {'name': 'Hello $i'},
                  },
                },
            ],
          ),
        }, id: name);
        // Simulate a dependency missed by the promotion pass. The host
        // expression arrives after the eligibility scan has cached hasSlots.
        expect(page.root.hasSlots, isFalse);
        for (final n in page.elements.where((n) => n.component != null).toList()) {
          n.kids.add(Node.fromJson({..._node('slot${n.id}', 'div'), 'slotExpr': 'missingBinding(context)'}, n));
        }
        result.add(page);
      }
      return result;
    }

    Emitted convert() => emitPages(pages(), dir, const Options(verifyIr: true, splitStyles: true));
    Matcher failsIn(List<String> paths) => throwsA(
      isA<IrInvariantError>().having((e) => e.violations.map((v) => v.where), 'violations', unorderedEquals(paths)),
    );
    expect(() => withStrictIrVerification(convert), failsIn(['components.dart UserRow']));
    expect(convert, failsIn(['billing.dart _UserRow', 'team.dart _UserRow']));
    expect(Directory(dir).listSync(), isEmpty);
  }, skip: Platform.environment['H2F_VERIFY_IR'] == '1' ? 'strict verification forced by environment' : false);

  test('CLI verifies by default, opt-out works and strict mode exits 64 without publishing', () async {
    final dir = _temp().path;
    final input = File('$dir/input/page.json')..parent.createSync();
    input.writeAsStringSync(
      jsonEncode({
        'root': _node(
          'root',
          'div',
          children: [
            {..._node('slot', 'div'), 'slotExpr': 'undeclaredWidget(context)'},
          ],
        ),
      }),
    );
    for (final (flags, env) in [
      (<String>[], false),
      (['--strict-verify'], false),
      (['--no-verify-ir'], true),
    ]) {
      final result = await _convert(input.path, '$dir/out', flags: flags, envStrict: env);
      expect(result.exitCode, 64, reason: '${result.stdout}\n${result.stderr}');
      expect(result.stderr, contains('I2'));
      expect(Directory('$dir/out/lib').existsSync(), isFalse);
    }
    final unchecked = await _convert(input.path, '$dir/out', flags: ['--no-verify-ir']);
    expect(unchecked.exitCode, 0, reason: '${unchecked.stderr}');
    expect(File('$dir/out/lib/src/input.dart').readAsStringSync(), contains('undeclaredWidget(context)'));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('Billing + Team share UserRow with admin correctly bound and compile in Flutter', () async {
    final dir = _temp().path;
    final src = Directory('$dir/src')..createSync();
    File('${src.path}/UserRow.jsx').writeAsStringSync('''
export function UserRow({ name, role, color, admin }) {
  return <div className="flex items-center gap-3 p-4">
    <span style={{color}}>{name}</span><span>{role}</span>{admin && <span>Admin</span>}
  </div>;
}
''');
    for (final (screen, users) in [
      ('Billing', ['Ava', 'Ben']),
      ('Team', ['Eve', 'Fred']),
    ]) {
      File('${src.path}/$screen.jsx').writeAsStringSync('''
import {UserRow} from './UserRow';
export default function $screen() {
  return <div className="flex flex-col"><h1>$screen</h1>
    <UserRow name="${users.first}" role="${users.first} role" color="#${users.first.codeUnitAt(0)}5511" admin={true} />
    <UserRow name="${users.last}" role="${users.last} role" color="#${users.last.codeUnitAt(0)}5511" admin={false} />
  </div>;
}
''');
    }
    final out = '$dir/package';
    final result = await _convert(src.path, out, flags: ['--strict-verify']);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, contains('2 screens'));
    final components = File('$out/lib/src/components.dart').readAsStringSync();
    expect(components, contains('class UserRow'));
    expect(components, contains('final bool admin;'));
    expect(components, contains('if (admin)'));
    for (final screen in ['billing', 'team']) {
      final source = File('$out/lib/src/$screen.dart').readAsStringSync();
      expect(source, contains('admin: true'));
      expect(source, contains('admin: false'));
    }
    Future<ProcessResult> flutter(List<String> args) =>
        Process.run(Platform.environment['H2F_FLUTTER'] ?? 'flutter', args, workingDirectory: out);
    var pub = await flutter(['pub', 'get', '--offline']);
    if (pub.exitCode != 0) pub = await flutter(['pub', 'get']);
    expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
    for (final args in [
      ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
      ['test', '--no-pub', 'test/screens_test.dart'],
    ]) {
      final process = await flutter(args);
      expect(process.exitCode, 0, reason: '${process.stdout}\n${process.stderr}');
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
