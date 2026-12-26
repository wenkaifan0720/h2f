import 'dart:io';

import 'package:h2f/src/code.dart';
import 'package:h2f/src/emitter.dart';
import 'package:h2f/src/page.dart';
import 'package:h2f/src/state_key.dart';
import 'package:test/test.dart';

// Exercise the production factoring and literal-hoisting passes, including
// their declaration groups, name allocation, imports and final source edits.
String _styles({
  Tokens? tokens,
  Map<String, String> constants = const {},
  Map<String, ({String type, String params, List<String> locals, String body})> functions = const {},
}) {
  final shared = SharedStyleSheet(tokens ?? Tokens());
  for (final screen in ['one', 'two']) {
    for (final e in constants.entries) {
      shared.recordConst(screen, e.key, e.value, null, e.key, {});
    }
    for (final MapEntry(:key, :value) in functions.entries) {
      shared.recordFn(screen, key, value.type, value.params, value.locals, value.body, key, {});
    }
  }
  shared.freeze();
  return shared.renderFile(constRequired: constants.keys.toSet())!;
}

({String type, String params, List<String> locals, String body}) _repeat(
  String expression, {
  String type = 'BoxDecoration',
  String params = '',
  List<String> locals = const [],
  int count = 3,
}) => (type: 'List<$type>', params: params, locals: locals, body: '[${List.filled(count, expression).join(', ')}]');

Future<void> _analyzeLibrary(String code) async {
  final dir = Directory.systemTemp.createTempSync('h2f_const_styles_');
  addTearDown(() => dir.deleteSync(recursive: true));
  File('${dir.path}/pubspec.yaml').writeAsStringSync('''
name: style_proof
environment:
  sdk: ^3.13.0
dependencies:
  flutter:
    sdk: flutter
''');
  File('${dir.path}/shared_styles.dart').writeAsStringSync(code);
  final get = await Process.run(Platform.environment['H2F_FLUTTER'] ?? 'flutter', [
    'pub',
    'get',
    '--offline',
  ], workingDirectory: dir.path);
  expect(get.exitCode, 0, reason: '${get.stdout}\n${get.stderr}');
  final analyze = await Process.run(Platform.resolvedExecutable, [
    'analyze',
    '--fatal-infos',
    '--fatal-warnings',
    'shared_styles.dart',
  ], workingDirectory: dir.path);
  expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}\n$code');
}

final _page = Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'root': {
    'id': 'root',
    'tag': 'body',
    'style': {'display': 'block'},
    'children': [],
  },
}, id: 'state_strings');

void main() {
  const radius = 'BoxDecoration(borderRadius: BorderRadius.all(Radius.circular(edgeRadius)))';
  const border = 'Border.all(color: edgeColor, style: BorderStyle.solid)';

  test('closed styles hoist across groups while the audit examples remain in scope and analyze', () async {
    const closed =
        'BoxDecoration('
        'border: Border.fromBorderSide(BorderSide(color: Colors.blue, width: 2, style: BorderStyle.solid)), '
        'borderRadius: BorderRadius.all(Radius.circular(12)), '
        'boxShadow: [BoxShadow(color: Color(0x77000000), offset: Offset(-1, 2), blurStyle: BlurStyle.normal)])';
    final code = _styles(
      constants: {'card': closed},
      functions: {
        'closed': _repeat('const $closed', count: 2),
        for (final color in ['green', 'orange'])
          'paint$color': (
            type: 'BoxDecoration',
            params: 'BuildContext context',
            locals: const [],
            body:
                'BoxDecoration(color: Colors.$color, shape: BoxShape.rectangle, '
                'borderRadius: BorderRadius.all(Radius.circular(6)), '
                'border: Border.all(color: Colors.black), boxShadow: [BoxShadow(blurRadius: 7)])',
          ),
        'sized': _repeat(radius, params: 'double edgeRadius'),
        'tinted': _repeat('BoxDecoration(border: $border)', params: 'Color edgeColor'),
        'local': _repeat(
          'BoxDecoration(border: Border.fromBorderSide(BorderSide(color: localColor)))',
          params: 'Color edgeColor',
          locals: ['final localColor = edgeColor;'],
        ),
        'short': _repeat('const BoxDecoration(borderRadius: .all(.circular(8)))'),
        'nested': _repeat('BoxDecoration(borderRadius: .all(const Radius.circular(9)))'),
        'typed': _repeat('BoxDecoration(boxShadow: const <BoxShadow>[BoxShadow(offset: Offset(4, 9))])'),
        'explicit': _repeat('BoxDecoration(borderRadius: const BorderRadius.all(Radius.circular(12)))'),
        'shadowed': _repeat(
          'BoxDecoration(borderRadius: BorderRadius.all(Radius.circular(12)))',
          params: 'dynamic Radius',
        ),
        'colorFactory': _repeat('BoxDecoration(border: Border.all(color: Colors.red, style: BorderStyle.solid))'),
        'mutable': _repeat('BoxDecoration(boxShadow: [BoxShadow(offset: Offset(12, 4))])'),
        'mutableAxes': _repeat("TextStyle(fontVariations: [FontVariation('wght', 500)])", type: 'TextStyle'),
        'family': _repeat(
          r"TextStyle(fontFamily: 'family$label')",
          type: 'TextStyle',
          params: 'String label',
          count: 4,
        ),
      },
    );
    for (final part in [
      radius,
      border,
      'BorderSide(color: localColor)',
      'Border.all(color: Colors.red',
      'boxShadow: [BoxShadow(offset: Offset(12, 4))]',
      "fontVariations: [FontVariation('wght', 500)]",
      'border: _border',
      'borderRadius: BorderRadius.all(Radius.circular(12))',
    ]) {
      expect(part.allMatches(code), hasLength(3), reason: '$part\n$code');
    }
    expect('border: Border.all(color: Colors.black)'.allMatches(code), hasLength(2), reason: code);
    expect('boxShadow: [BoxShadow(blurRadius: 7)]'.allMatches(code), hasLength(2));
    expect('.copyWith('.allMatches(code), hasLength(2));
    expect('const _radius'.allMatches(code), hasLength(3), reason: code);
    expect('borderRadius: _radius'.allMatches(code), hasLength(12));
    expect('boxShadow: _shadow'.allMatches(code), hasLength(6));
    expect(code, contains('= <BoxShadow>[BoxShadow(offset: Offset(4, 9))];'));
    expect(code, contains('= BorderRadius.all(Radius.circular(9));'));
    expect(r"fontFamily: 'family$label'".allMatches(code), hasLength(4));
    expect(code, contains('= [BoxShadow(color: Color(0x77000000),'));
    expect(code, contains('const _border = Border.fromBorderSide('));
    await _analyzeLibrary(code);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('unknown calls, shadowed names and unsupported dependencies fail closed', () {
    for (final (params, value) in [
      ('double Function() sizeOfEdge', 'sizeOfEdge()'),
      ('dynamic styles', 'styles.radius'),
      ('dynamic tokens', 'tokens.radius'),
      ('dynamic theme', 'theme.radius'),
      ('dynamic Radius', 'Radius.size'),
      ('', 'unbound'),
      ('', 'this.edgeRadius'),
      ('', 'readRadius()'),
      ('', 'styles.unproven'),
      ('', 'tokens.unproven'),
      ('', 'unknown.radius'),
      ('', 'const Other(1)'),
      ('', 'double.parse("10")'),
      ('', r"'$size'.length"),
      ('', '1 + variable'),
      ('', '1 /* preserve */'),
      ('', '1 +'),
    ]) {
      final expr = 'BoxDecoration(borderRadius: BorderRadius.all(Radius.circular($value)))';
      final code = _styles(functions: {'sized': _repeat(expr, params: params)});
      expect(expr.allMatches(code), hasLength(3), reason: code);
      expect(code, isNot(contains('const _radius')));
    }
    final code = _styles(
      functions: {
        'shadowed': _repeat(
          'BoxDecoration(border: Border.fromBorderSide(BorderSide(color: Colors.blue)))',
          params: 'dynamic Colors',
        ),
        'constructor': _repeat(
          'BoxDecoration(borderRadius: BorderRadius.all(Radius.circular(8)))',
          params: 'dynamic Radius',
        ),
        'localType': _repeat(
          'BoxDecoration(borderRadius: BorderRadius.all(Radius.circular(12)))',
          params: 'dynamic factory',
          locals: ['final BorderRadius = factory;'],
        ),
        'different': _repeat('BoxDecoration(border: Border.fromBorderSide(BorderSide(color: Colors.notAColor)))'),
        'explicitNew': _repeat('BoxDecoration(borderRadius: new BorderRadius.all(Radius.circular(12)))'),
        'unsupported': _repeat('BoxDecoration(border: Border.fromBorderSide(makeSide()))'),
        'unknown': _repeat('Other(borderRadius: .all(.circular(100)))', type: 'Other'),
      },
    );
    expect(code, isNot(contains('const _radius')), reason: code);
    expect(code, isNot(contains('const _border')), reason: code);
  });

  test('only unshadowed tokens declared constant may move into a helper', () {
    final tokens = Tokens()..frozen = true;
    final color = Tok(tokens, 'c', const Lit('Color(0xff113355)'));
    final name = tokens.nameOf(color)!;
    final runtime = tokens.responsive(Pick([(0, Tok(tokens, 't', const Lit('TextStyle()')))], tokens));
    String borderWith(String value) => 'BoxDecoration(border: Border.fromBorderSide(BorderSide(color: $value)))';
    final code = _styles(
      tokens: tokens,
      functions: {
        'bare': _repeat(borderWith(name)),
        'qualified': _repeat(borderWith('tokens.$name')),
        'shadowed': _repeat(borderWith(name), params: 'Color $name'),
        'receiver': _repeat(borderWith('tokens.$name'), params: 'dynamic tokens'),
        'dynamicToken': _repeat(borderWith('tokens.$runtime')),
      },
    );
    expect('const _border'.allMatches(code), hasLength(2), reason: code);
    expect('border: _border'.allMatches(code), hasLength(6));
    for (final value in [name, 'tokens.$name', 'tokens.$runtime']) {
      expect(borderWith(value).allMatches(code), hasLength(3));
    }
  });

  test('AST edits preserve quoted text, escape sequences, comments and local names', () {
    const label = r"TextStyle(package: 'fonts', fontFamily: 'D\'Angelo \$ Regular')";
    const comment = "/* TextStyle(package: 'hidden', fontFamily: 'not a family') */";
    const text = '''"TextStyle(package: 'other', fontFamily: 'fake family')"''';
    final code = _styles(
      functions: {
        'labels': _repeat('$comment $label', params: 'String _pkg', type: 'TextStyle', count: 4),
        'visible': _repeat(text, type: 'String', count: 4),
        'axes': _repeat("TextStyle(fontVariations: const [FontVariation('wght', 450)])", type: 'TextStyle'),
      },
    );
    expect(code, contains("const _pkg2 = 'fonts';"));
    expect(code, contains(r"= 'D\'Angelo \$ Regular';"));
    expect(code, contains("const _w450 = [FontVariation('wght', 450)];"));
    expect(comment.allMatches(code), hasLength(4));
    expect(text.allMatches(code), hasLength(4));
    expect('fontFamily: _fam'.allMatches(code), hasLength(4));
    expect(code, isNot(contains("= 'hidden';")));
  });

  test('literal decoding handles typed, escaped, raw and double quoted strings without evaluating code', () {
    const key = r"O'Brien$box:checked";
    for (final x in [Lit.string(key), Lit(str(key)), const Lit(r'''r"O'Brien$box:checked"''')]) {
      expect(quotedStateText(x), key);
    }
    expect(quotedStateText(const Lit(r'"owner\u003ahover"')), 'owner:hover');
    for (final code in [r"'$user:hover'", "'x' + 'y'", "'x' 'y'", "'x'; final y = 'z'", "'unterminated"]) {
      expect(quotedStateText(Lit(code)), isNull, reason: code);
    }
    expect(quotedStateText(const Param('name')), isNull);
    final text = Lit.string(key);
    expect(stateReferences(Call('Text', pos: [text])), isEmpty);
    expect(stateReferences(Call('StateToggle', named: {'toggle': text, 'child': text})), [key]);
    expect(
      stateReferences(
        Call(
          'context.stateOf',
          pos: [
            text,
            text,
            MapX([':hover'], [text]),
          ],
        ),
      ),
      [key, ':hover'],
    );
    expect(
      stateReferences(
        Call(
          'HtmlRequest.form',
          named: {
            'fields': MapX([key], [text]),
          },
        ),
      ),
      isEmpty,
    );
  });

  test('only actual state arguments in raw callbacks and conditions are read or edited', () {
    const callback = r'''() {
      CssStates.activate(context, 'O\'Brien:open');
      RouteScope.go(context, 'route:hover');
      print("context.isOn('label:checked')");
      /* CssStates.activate(context, 'comment:hover'); */
      print("${context.isOn('interpolated:hover')}");
      context.isOn('$id:hover');
      other.isOn('foreign:checked');
      context.isOn("real:checked");
    }''';
    expect(stateCodeReferences(callback), ["O'Brien:open", 'real:checked']);
    expect(imperativeStateReferences(const Lit(callback, k: false)), ["O'Brien:open"]);
    expect(imperativeStateReferences(Lit.string(callback)), isEmpty);
    expect(stateTests(callback), ['real:checked']);
    expect(stateTests("context.isOn('broken:focus') +"), isEmpty);
    final edited = rewriteStateArguments(callback, (k) => str('updated:$k'));
    expect(
      edited,
      callback
          .replaceFirst(r"O\'Brien:open", r"updated:O\'Brien:open")
          .replaceFirst('"real:checked"', "'updated:real:checked'"),
    );
    const suffix = ".when('visible:open', context.isOn('actual:open'))";
    expect(stateReferences(Then(const Lit('value'), suffix)), ['actual:open']);
    expect(rewriteStateArguments(suffix, (k) => "'new'", suffix: true), ".when('visible:open', context.isOn('new'))");
  });

  test('visible labels and comments cannot keep a local owner externally addressable', () {
    final read = Call(
      'context.state',
      pos: [
        const Lit('0'),
        MapX([':hover'], [const Lit('1')]),
      ],
      ctorConst: false,
    );
    final owner = Call('StateOwner', named: {'id': Lit.string('card'), 'hover': const Lit('true'), 'child': read});
    final graph = PostStateGraphForTest(
      _page,
      ListX([
        owner,
        Call('Text', pos: [Lit.string('card:hover')]),
        const Lit("() => log('card:hover') /* context.isOn('card:hover') */", k: false),
        Then(const Lit('value'), ".label('card:hover')"),
        Cond("label == 'card:hover'", Call('Visible')),
      ]),
    )..scopeStates();
    expect(((graph.tree as ListX).items.first as Call).named, isNot(contains('id')));
    expect(owner.named, contains('id'));
  });

  test('a real stateOf holder remains addressable across siblings', () {
    const id = "O'Brien";
    final owner = Call('StateOwner', named: {'id': Lit.string(id), 'hover': const Lit('true'), 'child': Call('Icon')});
    final read = Call(
      'context.stateOf',
      pos: [
        Lit(str(id)),
        const Lit('0'),
        MapX([':hover'], [const Lit('1')]),
      ],
      ctorConst: false,
    );
    final graph = PostStateGraphForTest(_page, ListX([owner, read]))..scopeStates();
    final items = (graph.tree as ListX).items;
    expect(quotedStateText((items.first as Call).named['id']), id);
    expect((items.last as Call).stateHolder, id);
  });

  for (final grouped in [false, true]) {
    test('a sibling label matching a ${grouped ? 'group' : 'disclosure'} key does not move its state', () {
      final keys = grouped ? ['first:checked', 'second:checked'] : ["O'Brien:open"];
      final home = Ref(
        Call(
          'Column',
          named: {
            'children': ListX([
              for (final key in keys)
                Call(
                  'StateToggle',
                  named: {'toggle': Lit(str(key)), if (grouped) 'group': Lit.string('tabs'), 'child': Call('Icon')},
                ),
            ]),
          },
        ),
        hint: 'Panel',
        forced: false,
        id: 'panel',
      );
      final sibling = Call('Text', pos: [Lit.string(grouped ? 'tabs' : keys.first)]);
      final graph = PostStateGraphForTest(_page, ListX([home, sibling]), origins: {home: _page.root})
        ..lowerHomes(groups: {if (grouped) 'tabs': keys});
      expect(graph.definitionNames, ['_Panel']);
      expect(graph.definition('_Panel').body.render(), contains('setState'));
      expect((graph.tree as ListX).items.last, same(sibling));
    });
  }
}
