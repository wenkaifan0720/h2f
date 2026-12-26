/// Phase 6 Track B-P0: the states of a page once they are fields and notifiers.
/// What a state map shows, whom a toggle tells, which instance it is for, and
/// what the page declares for it.
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:h2f/src/emitter.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:test/test.dart';

import 'wave26c_support.dart';

/// A page with these checkboxes, by name, and whether each starts on.
Page _page([Map<String, bool> checkboxes = const {}]) => Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'root': {
    'id': 'root',
    'tag': 'body',
    'style': {'display': 'block'},
    'children': [
      for (final MapEntry(key: name, value: on) in checkboxes.entries)
        {
          'id': name,
          'tag': 'input',
          'attrs': {'type': 'checkbox', 'id': name, if (on) 'checked': ''},
          'style': {'display': 'none'},
          'children': [],
        },
    ],
  },
}, id: 'pure_states');

const _options = Options(plain: true, keys: false);

Ref _ref(X body, {Call? call}) => Ref(body, call: call, hint: 'example', forced: false);
Call _use(String name, [Map<String, X> args = const {}]) => Call(name, named: args, ctorConst: false);
Call _column(List<X> items) => _use('Column', {'children': ListX(items)});
Call _box(X width) => _use('SizedBox', {'width': width});
Call _text(X text) => Call('Text', pos: [text], ctorConst: false);
Call _filled(X color) => _use('DecoratedBox', {
  'decoration': _use('BoxDecoration', {'color': color}),
});

/// What [owner] shows by its states: the last of [arms] that applies, or [base].
Call _read(String owner, List<(String, X)> arms, X base) => Call(
  'context.stateOf',
  pos: [
    Lit.string(owner),
    base,
    MapX([for (final (key, _) in arms) key], [for (final (_, value) in arms) value]),
  ],
  ctorConst: false,
);

Call _toggle(String key, X child, {String action = 'toggle', X? onChanged}) => _use('StateToggle', {
  'toggle': Lit.string(key),
  'action': Lit.string(action),
  'onChanged': ?onChanged,
  'child': child,
});

/// What the animation `anim:badge` has a value go through, or [base].
Call _frames(X base, List<X> values) => Call(
  'context.keyframes',
  pos: [
    Lit.string('anim:badge'),
    base,
    ListX(const [Lit('0'), Lit('1')]),
    ListX(values),
  ],
  ctorConst: false,
);

PostStateGraphForTest _graph(X tree, [List<IrDef> defs = const [], Map<String, bool> checkboxes = const {}]) =>
    PostStateGraphForTest(_page(checkboxes), tree, defs: defs, options: _options);

Expression _parse(String code) {
  final unit = parseString(content: 'final value = $code;').unit;
  return (unit.declarations.single as TopLevelVariableDeclaration).variables.variables.single.initializer!;
}

/// What [e] comes to where the code it reads has the values of [facts].
Object? _evaluate(Expression e, Map<String, Object> facts) {
  Object? of(Expression e) => _evaluate(e, facts);
  return facts[e.toSource()] ??
      switch (e) {
        ParenthesizedExpression(:final expression) => of(expression),
        ConditionalExpression(:final condition, :final thenExpression, :final elseExpression) => of(
          of(condition)! as bool ? thenExpression : elseExpression,
        ),
        PrefixExpression(:final operator, :final operand) when operator.lexeme == '!' => !(of(operand)! as bool),
        BinaryExpression(:final leftOperand, :final operator, :final rightOperand) => switch (operator.lexeme) {
          '&&' => (of(leftOperand)! as bool) && (of(rightOperand)! as bool),
          '||' => (of(leftOperand)! as bool) || (of(rightOperand)! as bool),
          '==' => of(leftOperand) == of(rightOperand),
          '!=' => of(leftOperand) != of(rightOperand),
          _ => throw StateError('Cannot work out $e'),
        },
        BooleanLiteral(:final value) => value,
        IntegerLiteral(:final value) => value,
        _ => throw StateError('Nothing is known of $e'),
      };
}

/// Every order of [count] of [keys], each with every one of [values].
Iterable<List<(String, int)>> _cascades(List<String> keys, int count, List<int> values) sync* {
  if (count == 0) {
    yield const [];
    return;
  }
  for (final before in _cascades(keys, count - 1, values)) {
    for (final key in keys) {
      if (before.any((arm) => arm.$1 == key)) continue;
      for (final value in values) {
        yield [...before, (key, value)];
      }
    }
  }
}

/// The value that the last of [arms] to apply gives, as CSS has it.
int _winner(List<(String, int)> arms, Set<String> states) {
  bool holds(String clause) => switch (clause.split(':not(:')) {
    [final owner, final negated] => !states.contains('$owner:${negated.substring(0, negated.length - 1)}'),
    _ => states.contains(clause),
  };
  return arms.where((arm) => arm.$1.split(' ').every(holds)).lastOrNull?.$2 ?? 0;
}

List<Call> _callsIn(X root, String name) {
  final found = <Call>[];
  walkTree(root, (x) {
    if (x is Call && x.name == name) found.add(x);
    return true;
  });
  return found;
}

/// Expects the boxes in [lowered], one for each of [cascades], to be as wide as
/// CSS says in every one of [worlds]: the states that hold, by the code that is
/// true of them.
void _expectCascades(
  X lowered,
  List<List<(String, int)>> cascades,
  List<Map<(String state, String code), bool>> worlds,
) {
  final boxes = _callsIn(lowered, 'SizedBox');
  expect(boxes, hasLength(cascades.length));
  for (final (i, arms) in cascades.indexed) {
    final width = _parse(boxes[i].named['width']!.render());
    for (final world in worlds) {
      final facts = {for (final MapEntry(key: (_, code), :value) in world.entries) code: value};
      final states = {
        for (final MapEntry(key: (state, _), :value) in world.entries)
          if (value) state,
      };
      expect(_evaluate(width, facts), _winner(arms, states), reason: '$arms in $states is $width');
    }
  }
}

/// What a tap on the toggle in [widget] does where [state], the code that reads
/// its state, is [before]: what it is then, and what the listeners are told.
({Object? state, List<Object?> told}) _tap(X widget, String state, {required bool before}) {
  final facts = <String, Object>{state: before};
  final told = <Object?>[];
  void run(Expression e) {
    switch (e) {
      case AssignmentExpression(:final leftHandSide, :final rightHandSide):
        facts[leftHandSide.toSource()] = _evaluate(rightHandSide, facts)!;
      case MethodInvocation(
        methodName: SimpleIdentifier(name: 'setState'),
        argumentList: ArgumentList(arguments: [FunctionExpression(body: ExpressionFunctionBody(:final expression))]),
      ):
        run(expression);
      case MethodInvocation(
        methodName: SimpleIdentifier(name: 'call'),
        argumentList: ArgumentList(arguments: [final Expression value]),
      ):
        told.add(_evaluate(value, facts));
      case MethodInvocation(methodName: SimpleIdentifier(name: 'unfocus')):
        break;
      default:
        throw StateError('Nothing is known of $e');
    }
  }

  final toggle = [..._callsIn(widget, 'TapAction'), ..._callsIn(widget, 'GestureDetector')].single;
  final onTap = _parse(toggle.named['onTap']!.render()) as FunctionExpression;
  for (final statement in (onTap.body as BlockFunctionBody).block.statements) {
    run((statement as ExpressionStatement).expression);
  }
  return (state: facts[state], told: told);
}

/// The library of the screen that [graph] is, by all the passes from the states
/// on.
String _library(PostStateGraphForTest graph) {
  graph
    ..lowerHomes()
    ..emitter.finishLowering();
  return graph.emitter.render();
}

X _boxes(List<List<(String, int)>> cascades, String owner) => _column([
  for (final arms in cascades)
    _box(_read(owner, [for (final (key, value) in arms) (key, Lit('$value'))], const Lit('0'))),
]);

/// A page and its use: the points whose colours are looked at, before the first
/// of the steps and after each. A step is a `tap`, a `click` or a `hover` at
/// some point, to `leave` with the mouse, or to `wait` some milliseconds.
typedef _Play = ({String css, String body, List<(int, int)> points, List<String> steps});

/// The colours that Flutter paints in the course of [plays], by page and scheme,
/// as 'page' and 'page dark'.
Map<String, List<String>> _played(Map<String, _Play> plays) => withPages(
  {for (final MapEntry(key: name, value: play) in plays.entries) name: htmlPage(play.body, css: play.css)},
  (pages) => inTempDir((dir) {
    const name = 'pure_states_live';
    writePackage(
      pages,
      dir.path,
      name: name,
      options: const Options(states: true, plain: true, foldRepeats: true, verifyIr: true),
    );
    final manifest = jsonDecode(File('${dir.path}/h2f_manifest.json').readAsStringSync()) as Map<String, dynamic>;
    final screens = [for (final s in manifest['screens'] as List) (s as Map)['className'] as String];
    final list = [
      for (final (i, MapEntry(key: page, value: play)) in plays.entries.indexed)
        "  ('$page', ${screens[i]}(), "
            "[${[for (final (x, y) in play.points) 'Offset($x, $y)'].join(', ')}], ${jsonEncode(play.steps)}),",
    ];
    File('${dir.path}/test/play_test.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('''
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$name/$name.dart';

const plays = <(String, Widget, List<Offset>, List<String>)>[
${list.join('\n')}
];

void main() {
  testWidgets('plays', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final seen = <String, List<String>>{};
    for (final (name, page, points, steps) in plays) {
      for (final scheme in Brightness.values.reversed) {
        final shot = GlobalKey();
        final colors = seen[scheme == Brightness.dark ? '\$name dark' : name] = [];
        Future<void> look() => tester.runAsync(() async {
          final drawn = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await drawn.toImage();
          final bytes = (await image.toByteData())!;
          colors.add([
            for (final Offset(:dx, :dy) in points)
              (bytes.getUint32((dy.toInt() * image.width + dx.toInt()) * 4) >> 8).toRadixString(16).padLeft(6, '0'),
          ].join(' '));
          image.dispose();
        });

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: MediaQueryData(size: const Size(390, 844), platformBrightness: scheme),
              child: RepaintBoundary(key: shot, child: page),
            ),
          ),
        );
        const away = Offset(380, 840);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: away);
        await tester.pump();
        await look();
        for (final step in steps) {
          final [what, ...numbers] = step.split(' ');
          switch ((what, [for (final number in numbers) double.parse(number)])) {
            case ('tap', [final x, final y]):
              await tester.tapAt(Offset(x, y));
            case ('click', [final x, final y]):
              await mouse.moveTo(Offset(x, y));
              await mouse.down(Offset(x, y));
              await mouse.up();
            case ('hover', [final x, final y]):
              await mouse.moveTo(Offset(x, y));
            case ('leave', []):
              await mouse.moveTo(away);
            case ('wait', [final ms]):
              await tester.pump(Duration(milliseconds: ms.toInt()));
            default:
              throw ArgumentError.value(step, 'step');
          }
          await tester.pump();
          await look();
        }
        await mouse.removePointer();
        await tester.pumpWidget(const SizedBox());
      }
    }
    File('played.json').writeAsStringSync(jsonEncode(seen));
  });
}
''');
    void flutter(List<String> args) {
      final ran = Process.runSync(flutterBin, args, workingDirectory: dir.path);
      if (ran.exitCode != 0) throw StateError('flutter ${args.first} failed: ${ran.stdout}${ran.stderr}');
    }

    flutter(['test', 'test/play_test.dart']);
    flutter(['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings', 'lib']);
    final seen = jsonDecode(File('${dir.path}/played.json').readAsStringSync()) as Map<String, dynamic>;
    return {for (final MapEntry(:key, :value) in seen.entries) key: (value as List).cast<String>()};
  }),
);

void main() {
  group('the arms of a state map', () {
    test('win in their order where the screen holds the states', () {
      const keys = [
        'a:checked',
        'a:not(:checked)',
        'b:checked',
        'scheme:dark a:checked',
        'scheme:dark b:checked',
        'a:checked b:checked',
        'scheme:dark',
      ];
      final cascades = [
        for (final count in [1, 2, 3]) ..._cascades(keys, count, const [1, 2]),
      ];
      final graph = _graph(
        _column([
          _toggle('a:checked', const Lit('null')),
          _toggle('b:checked', const Lit('null')),
          _boxes(cascades, 'a'),
        ]),
      )..lowerCssStates();
      _expectCascades(graph.tree, cascades, [
        for (final a in [false, true])
          for (final b in [false, true])
            for (final dark in [false, true])
              {
                ('a:checked', '_aChecked.value'): a,
                ('b:checked', '_bChecked.value'): b,
                ('scheme:dark', 'context.isDark'): dark,
              },
      ]);
    });

    for (final (name, key, field) in [
      ('a checkbox', 'sw:checked', '_checked'),
      ('a checkbox that starts on', 'sw:not(:checked)', '_checked'),
      ('a disclosure', 'sw:open', '_open'),
      ('a disclosure that starts open', 'sw:not(:open)', '_open'),
    ]) {
      test('win in their order where a widget keeps $name to itself', () {
        final cascades = [
          for (final count in [1, 2]) ..._cascades([key, 'scheme:dark $key'], count, const [0, 1, 2]),
        ];
        final graph = _graph(_use('_Switch'), [IrDef('_Switch', _toggle(key, _boxes(cascades, 'sw')))])
          ..lowerCssStates();
        final body = graph.definition('_Switch').body;
        expect(body.render(), contains('setState(() => $field = !$field)'));
        final state = 'sw:${field.substring(1)}';
        _expectCascades(body, cascades, [
          for (final on in [false, true])
            for (final dark in [false, true]) {(state, field): on, ('scheme:dark', 'context.isDark'): dark},
        ]);
      });
    }

    test('win in their order where a disclosure is hovered', () {
      for (final open in ['acc:open', 'acc:not(:open)']) {
        final keys = [open, 'scheme:dark $open', 'card:hover'];
        for (final arms in [
          for (final count in [1, 2, 3]) ..._cascades(keys, count, const [1, 2]),
        ]) {
          final body = _column([
            _toggle(open, const Lit('null')),
            _boxes([arms], 'acc'),
          ]);
          final graph =
              _graph(_use('_Card'), [
                  IrDef(
                    '_Card',
                    _use('StateOwner', {'id': Lit.string('card'), 'hover': const Lit('true'), 'child': body}),
                  ),
                ])
                ..lowerHomes()
                ..lowerCssStates();
          _expectCascades(
            graph.definition('_Card').body,
            [arms],
            [
              for (final isOpen in [false, true])
                for (final hovered in [false, true])
                  for (final dark in [false, true])
                    {
                      ('acc:open', '_open'): isOpen,
                      ('card:hover', '_hovered'): hovered,
                      ('scheme:dark', 'context.isDark'): dark,
                    },
            ],
          );
        }
      }
    });
  });

  group('a widget that toggles something in a loop', () {
    test('has a state for each item, whichever of its children comes first', () {
      List<String> children({required bool loopFirst}) {
        final one = _toggle('sw:checked', _box(_read('sw', const [('sw:checked', Lit('1'))], const Lit('0'))));
        final loop = ForX.repeat(2, one);
        final graph = _graph(_use('_Switches'), [
          IrDef('_Switches', _column(loopFirst ? [loop, one] : [one, loop])),
        ])..lowerCssStates();
        final body = graph.definition('_Switches').body as Call;
        return [for (final child in (body.named['children']! as ListX).items) child.render()];
      }

      final oneFirst = children(loopFirst: false);
      expect(children(loopFirst: true), oneFirst.reversed);
      for (final child in oneFirst) {
        expect(child, contains('_LocalNotifier<bool>(initial: false, builder: (swChecked) => '));
        expect(child, isNot(contains('_checked')));
      }
    });
  });

  group('the listener of a toggle', () {
    final listener = Tap('n', 'switchChanged', args: 'checked', type: 'ValueChanged<bool>?');

    void isTold(
      String where, {
      required X Function(Call toggle) body,
      required X Function(Call Function(String name) use, Call Function(String name) shown) screen,
      required String Function(String atom) state,
      bool named = false,
    }) {
      test('is told the new state where $where', () {
        for (final (key, atom) in const [
          ('checked', 'checked'),
          ('not(:checked)', 'checked'),
          ('open', 'open'),
          ('not(:open)', 'open'),
        ]) {
          Call shown(String name) => _box(_read(name, [('$name:$key', const Lit('1'))], const Lit('0')));
          Call use(String name) => _use('_Switch', {if (named) 'id': Lit.string(name), 'onChanged': const Lit('null')});
          for (final action in ['toggle', 'open', 'close']) {
            final graph = _graph(screen(use, shown), [
              IrDef(
                '_Switch',
                body(_toggle('sw:$key', shown('sw'), action: action, onChanged: listener)),
                params: [if (named) ('id', 'String'), ('onChanged', 'ValueChanged<bool>?')],
                subst: {listener: const Param('onChanged')},
                owners: {if (named) 'sw': 'id'},
              ),
            ])..lowerCssStates();
            for (final before in [false, true]) {
              final tapped = _tap(graph.definition('_Switch').body, state(atom), before: before);
              final after = switch (action) {
                'toggle' => !before,
                // To enter `:not(:open)` is to close.
                _ => (action == 'open') != (key == 'not(:open)'),
              };
              expect(tapped.state, after, reason: '$action of $key where it is $before');
              expect(tapped.told, [after], reason: '$action of $key where it is $before');
            }
          }
        }
      });
    }

    String capital(String atom) => '${atom[0].toUpperCase()}${atom.substring(1)}';
    isTold(
      'the widget keeps it to itself',
      body: (toggle) => toggle,
      screen: (use, _) => use('sw'),
      state: (atom) => '_$atom',
    );
    isTold(
      'the screen shows it too',
      body: (toggle) => toggle,
      screen: (use, shown) => _column([use('sw'), shown('sw')]),
      state: (atom) => '_PureStatesStateScope.of(context).sw${capital(atom)}.value',
    );
    isTold(
      'each use of the widget has its own',
      body: (toggle) => toggle,
      screen: (use, shown) => _column([
        for (final name in ['one', 'two']) ...[use(name), shown(name)],
      ]),
      state: (atom) => '$atom.value',
      named: true,
    );
    isTold(
      'each item of a loop has its own',
      body: (toggle) => _column([ForX.repeat(2, toggle)]),
      screen: (use, _) => use('sw'),
      state: (atom) => 'sw${capital(atom)}.value',
    );

    test('is told where the author named it and no parameter stands for it', () {
      final named = Tap('n', 'switchChanged', args: 'checked', type: 'ValueChanged<bool>?', explicit: true);
      final graph = _graph(_use('_Switch'), [
        IrDef(
          '_Switch',
          _toggle('sw:checked', _box(_read('sw', const [('sw:checked', Lit('1'))], const Lit('0'))), onChanged: named),
        ),
      ])..lowerCssStates();
      expect(
        graph.definition('_Switch').body.render(),
        contains('setState(() => _checked = !_checked); onChanged?.call(_checked); })(${named.render()})'),
      );
    });
  });

  group('what the screen declares', () {
    X panel([String owner = 'menu']) =>
        _filled(_read(owner, [('$owner:checked', const Lit('Color(0xFF00FF00)'))], const Lit('Color(0xFFCCCCCC)')));
    X toggle() => _toggle('menu:checked', _box(const Lit('10')));

    /// The widget `_Card` with [body], which is given the parameter `open`.
    IrDef card(X Function(Call Function(X on, X off) ifOpen) body) {
      final open = Lit('open', k: false);
      return IrDef(
        '_Card',
        body((on, off) => Sel('open', open, on, off)),
        params: const [('open', 'bool')],
        subst: {open: const Param('open')},
      );
    }

    X cards() => _column([
      for (final open in ['false', 'true']) _use('_Card', {'open': Lit(open)}),
    ]);

    /// Expects [code] to declare the controller and the scope where they are
    /// asked for, and to read each only where it has it.
    void declares(String code, {required bool controller, required bool scope}) {
      for (final part in [
        'class _PureStatesStateController ',
        'late final _state = _PureStatesStateController();',
        '_state.dispose();',
      ]) {
        expect(part.allMatches(code), hasLength(controller ? 1 : 0), reason: '$part in $code');
      }
      for (final part in ['class _PureStatesStateScope ', 'return _PureStatesStateScope(controller: _state, child: ']) {
        expect(part.allMatches(code), hasLength(scope ? 1 : 0), reason: '$part in $code');
      }
      expect(code.contains('_PureStatesStateScope.of(context)'), scope, reason: code);
      expect(RegExp(r'\b_state\.\w+Checked\b').hasMatch(code), controller, reason: code);
    }

    test('is a scope while a widget reads it', () {
      final graph = _graph(_column([toggle(), panel(), cards()]), [
        card((ifOpen) => ifOpen(panel(), _box(const Lit('9')))),
      ]);
      declares(_library(graph), controller: true, scope: true);
    });

    test('is no scope once the branch that read it is pruned', () {
      final graph = _graph(_column([toggle(), panel(), cards()]), [
        card((ifOpen) => ifOpen(ifOpen(_box(const Lit('8')), panel()), _box(const Lit('9')))),
      ]);
      final code = _library(graph);
      declares(code, controller: true, scope: false);
      expect(code, contains('open ? SizedBox(width: 8) : SizedBox(width: 9)'));
    });

    test('is no scope once the widget that was passed a state from it is inlined', () {
      final graph = _graph(_column([toggle(), panel(), _use('_Outer')]), [
        IrDef(
          '_Outer',
          _column([
            _use('_Inner', {'id': Lit.string('menu')}),
            _box(const Lit('7')),
          ]),
        ),
        IrDef(
          '_Inner',
          Sel('open', const Lit('false'), panel('sw'), _box(const Lit('8'))),
          params: const [('id', 'String')],
          owners: const {'sw': 'id'},
        ),
      ]);
      final code = _library(graph);
      declares(code, controller: true, scope: false);
      expect(code, contains('Column(children: [SizedBox(width: 8), SizedBox(width: 7),],)'));
    });

    test('is nothing for widgets that are no longer built', () {
      final graph = _graph(cards(), [
        card(
          (ifOpen) =>
              ifOpen(ifOpen(_box(const Lit('8')), _column([_use('_Switch'), _use('_Panel')])), _box(const Lit('9'))),
        ),
        IrDef('_Switch', toggle()),
        IrDef('_Panel', panel()),
      ]);
      final code = _library(graph);
      declares(code, controller: false, scope: false);
      expect(code, isNot(contains('menu')));
      expect(code, isNot(contains('_Panel')));
    });

    test('is no scope for what the screen reads itself', () {
      final read = Call(
        'Text',
        pos: [const Lit(r"'${_PureStatesStateScope.of(context).menuChecked.value}'", k: false)],
        ctorConst: false,
      );
      final code = _library(_graph(_column([toggle(), read])));
      declares(code, controller: true, scope: false);
      expect(code, contains(r"Text('${_state.menuChecked.value}')"));
    });

    test('is a scope for a section that is split from a deep widget', () {
      X deep = toggle();
      for (var i = 0; i < 80; i++) {
        deep = _use('Center', {'child': deep});
      }
      final graph = _graph(_column([panel(), _use('_Card')]), [IrDef('_Card', deep)]);
      final code = _library(graph);
      declares(code, controller: true, scope: true);
      final widgets = code.split(RegExp(r'\n(?=class )'));
      bool reads(String name) => widgets
          .singleWhere((widget) => widget.startsWith('class $name '))
          .contains('_PureStatesStateScope.of(context)');
      expect((reads('_Card'), reads('_Section')), (false, true));
    });

    test('is a scope for an animation that moves out of the screen', () {
      final badge = _use('Center', {
        'widthFactor': _frames(const Lit('1'), const [Lit('1'), Lit('2')]),
        'heightFactor': _read('menu', const [('menu:checked', Lit('3'))], const Lit('4')),
        'child': _box(const Lit('5')),
      });
      final graph = _graph(_column([toggle(), badge]))..animate('anim:badge', owner: 'badge');
      final code = _library(graph);
      declares(code, controller: true, scope: true);
      expect(
        code.substring(code.indexOf('class _BadgeAnim ')),
        contains('heightFactor: (_PureStatesStateScope.of(context).menuChecked.value ? 3 : 4)'),
      );
    });
  });

  group('a node that several widgets share is left as it is by', () {
    final toggle = _toggle('sw:checked', _box(const Lit('10')));

    /// Expects [run] to leave every node as it is that the screen of [graph] and
    /// its widgets [names] were made of.
    void leaves(PostStateGraphForTest graph, List<String> names, void Function() run) {
      final before = [
        IrGraphFingerprint.capture([graph.tree]),
        for (final name in names)
          IrGraphFingerprint.capture([graph.definition(name).body], subst: Map.of(graph.definition(name).subst)),
      ];
      run();
      for (final nodes in before) {
        nodes.verifyUnchanged();
      }
    }

    /// [part] in two widgets, `_One` and `_Two`, that differ beside it.
    List<IrDef> two(X part, {List<(String, String)> params = const [], Map<X, X> subst = const {}}) => [
      IrDef('_One', _column([part]), params: params, subst: subst),
      IrDef('_Two', _column([part, _box(const Lit('3'))]), params: params, subst: subst),
    ];

    test('the split of a state map that depends on a parameter', () {
      final wide = Lit('wide', k: false);
      final width = Call(
        'context.stateOf',
        pos: [
          Lit.string('sw'),
          const Lit('0'),
          Sel('wide', wide, MapX(['sw:checked'], [const Lit('1')]), MapX(['sw:checked'], [const Lit('2')])),
        ],
        ctorConst: false,
      );
      final graph = _graph(
        _column([
          toggle,
          for (final name in ['_One', '_Two']) _use(name, {'wide': const Lit('true')}),
        ]),
        two(_ref(_box(width)), params: const [('wide', 'bool')], subst: {wide: const Param('wide')}),
      );
      leaves(graph, ['_One', '_Two'], graph.lowerCssStates);
      for (final name in ['_One', '_Two']) {
        final def = graph.definition(name);
        final code = _parse(_callsIn(def.body, 'SizedBox').first.named['width']!.render(def.context));
        for (final isWide in [false, true]) {
          for (final on in [false, true]) {
            expect(
              _evaluate(code, {'wide': isWide, '_PureStatesStateScope.of(context).swChecked.value': on}),
              on ? (isWide ? 1 : 2) : 0,
            );
          }
        }
      }
    });

    test('the move of a condition into the loop that writes its state', () {
      final graph = _graph(
        _column([_use('_One'), _use('_Two')]),
        two(_ref(_column([Cond("context.isOn('sw:checked')", ForX.repeat(2, toggle))]))),
      );
      leaves(graph, ['_One', '_Two'], graph.lowerCssStates);
      for (final name in ['_One', '_Two']) {
        expect(
          graph.definition(name).body.render(),
          contains('for (var i = 0; i < 2; i++) if (_PureStatesStateScope.of(context).swChecked.value) TapAction('),
        );
      }
    });

    test('a state that becomes a field', () {
      final label = _ref(_text(Lit.string('Same')));
      final shown = _ref(_box(_read('sw', const [('sw:checked', Lit('1'))], const Lit('0'))));
      final graph = _graph(_column([_use('_Switch'), label]), [
        IrDef('_Switch', _ref(_toggle('sw:checked', _column([shown, label])))),
      ]);
      leaves(graph, ['_Switch'], graph.lowerCssStates);
      final code = graph.definition('_Switch').body.render();
      expect(code, contains("SizedBox(width: (_checked ? 1 : 0)), Text('Same')"));
      expect(graph.tree.render(), "Column(children: [_Switch(), Text('Same'),])");
    });

    test('a loop that loses the names of its rows', () {
      final loop = _ref(
        _column([
          ForX('id', const Lit('_ids'), _use('_Switch', {'id': const Param('id')})),
        ]),
      );
      final graph = _graph(_column([_use('_One'), _use('_Two')]), [
        IrDef(
          '_Switch',
          _toggle('sw:checked', _box(_read('sw', const [('sw:checked', Lit('1'))], const Lit('0')))),
          params: const [('id', 'String')],
          owners: const {'sw': 'id'},
        ),
        ...two(loop),
      ])..addData('_ids', 'String', [Lit.string('one'), Lit.string('two')]);
      leaves(graph, ['_Switch', '_One', '_Two'], () {
        graph
          ..lowerCssStates()
          ..simplifyDeadLoops();
      });
      for (final name in ['_One', '_Two']) {
        expect(graph.definition(name).body.render(), contains('for (var i = 0; i < 2; i++) _Switch()'));
      }
    });

    test('a list whose rows say how the items start', () {
      final names = [Lit.string('one'), Lit.string('two')];
      final graph = _graph(
        _column([
          ForX('id', const Lit('_ids'), _use('_Switch', {'id': const Param('id')})),
          ForX('name', TypedListX('String', names), _text(const Param('name'))),
        ]),
        [
          IrDef(
            '_Switch',
            _toggle('sw:checked', _box(_read('sw', const [('sw:checked', Lit('1'))], const Lit('0')))),
            params: const [('id', 'String')],
            owners: const {'sw': 'id'},
          ),
        ],
        {'one': false, 'two': true},
      )..addData('_ids', 'String', names);
      leaves(graph, ['_Switch'], graph.lowerCssStates);
      expect([for (final row in graph.repeatData['_ids']!) row.render()], ['false', 'true']);
      expect(graph.tree.render(), contains("for (final name in const <String>['one', 'two',]) Text(name)"));
    });

    test('an animation', () {
      final badge = _ref(
        _use('Opacity', {
          'opacity': _frames(const Lit('1'), const [Lit('0.5'), Lit('1')]),
          'child': _ref(_box(_frames(const Lit('4'), const [Lit('2'), Lit('4')]))),
        }),
      );
      final graph = _graph(_column([badge, _use('_One'), _use('_Two')]), two(badge))
        ..animate('anim:badge', owner: 'badge');
      leaves(graph, ['_One', '_Two'], graph.lowerKeyframes);
      expect(graph.tree.render(), 'Column(children: [const _BadgeAnim(), _One(), _Two(),],)');
      expect(
        graph.animationBodies['_BadgeAnim']!.render(),
        'Opacity(opacity: _track1.evaluate(_controller), child: SizedBox(width: _track2.evaluate(_controller)),)',
      );
      for (final name in ['_One', '_Two']) {
        expect(
          graph.definition(name).body.render(),
          matches(
            RegExp(
              r'_BadgeAnim2\(builder: \(context, (kf\d), (kf\d)\) => '
              r'Opacity\(opacity: \1, child: SizedBox\(width: \2\),\),?\)',
            ),
          ),
        );
      }
    });
  });

  group('the rows of a list whose items toggle', () {
    IrDef item([X? label]) => IrDef(
      '_Switch',
      _toggle(
        'sw:checked',
        _column([
          _box(_read('sw', const [('sw:checked', Lit('1'))], const Lit('0'))),
          if (label != null) _text(label),
        ]),
      ),
      params: [('id', 'String'), if (label != null) ('text', 'String')],
      owners: const {'sw': 'id'},
      subst: {if (label != null) label: const Param('text')},
    );
    X list(X row) => _column([ForX('id', const Lit('_ids'), row)]);
    final use = _use('_Switch', {'id': const Param('id')});
    final names = [Lit.string('one'), Lit.string('two')];

    test('go where they only name the items', () {
      final graph = _graph(list(use), [item()], {'one': false, 'two': false})..addData('_ids', 'String', names);
      final code = _library(graph);
      expect(code, contains('for (var i = 0; i < 2; i++) _Switch()'));
      expect(code, isNot(contains('_ids')));
    });

    test('say which items start on', () {
      final graph = _graph(list(use), [item()], {'one': false, 'two': true})..addData('_ids', 'String', names);
      final code = _library(graph);
      expect(code, contains('for (final id in _ids) _Switch(initialChecked: id)'));
      expect(code, contains('late var _checked = widget.initialChecked;'));
      expect(code, contains('const _ids = <bool>[false, true,];'));
    });

    test('stay names where they are also shown', () {
      for (final (on, called, state) in [
        (false, '_Switch()', 'setState(() => _checked = !_checked)'),
        (true, '_Switch(id: id)', r"state.flag('$id:checked').value = !state.flag('$id:checked').value"),
      ]) {
        final row = _column([use, _text(const Param('id'))]);
        final graph = _graph(list(row), [item()], {'one': false, 'two': on})..addData('_ids', 'String', names);
        final code = _library(graph);
        expect(code, contains('for (final id in _ids) Column(children: [$called, Text(id),])'));
        expect(code, contains("const _ids = <String>['one', 'two',];"));
        expect(code, contains(state));
        expect(code.contains("_initialTrueFlags = <String>{'two:checked'}"), on);
      }
    });

    test('lose the name and keep the rest where each is a record', () {
      for (final on in [false, true]) {
        final graph =
            _graph(
              _column([
                ForX(
                  'row',
                  const Lit('_rows'),
                  _use('_Switch', {'id': const Param('row.id'), 'text': const Param('row.text')}),
                ),
              ]),
              [item(Lit.string('label'))],
              {'one': false, 'two': on},
            )..addData('_rows', '({String id, String text})', [
              for (final id in ['one', 'two']) RecordX([('id', Lit.string(id)), ('text', Lit.string('Row $id'))]),
            ]);
        final code = _library(graph);
        expect(
          code,
          contains(
            on
                ? "<({bool initialChecked, String text})>[(initialChecked: false, text: 'Row one'), "
                      "(initialChecked: true, text: 'Row two'),]"
                : "<({String text})>[(text: 'Row one',), (text: 'Row two',),]",
          ),
        );
      }
    });
  });

  test('a label that spells the name of a state or a parameter is only a label', () {
    for (final label in ['sw', 'sw:checked', 'id', 'Same']) {
      final graph = _graph(
        _column([
          _toggle('menu:checked', _box(const Lit('10'))),
          for (final id in ['one', 'two']) _use('_Row', {'id': Lit.string(id)}),
        ]),
        [
          IrDef(
            '_Row',
            _column([
              _box(_read('sw', const [('menu:checked', Lit('1'))], const Lit('0'))),
              _text(Lit.string(label)),
            ]),
            params: const [('id', 'String')],
            owners: const {'sw': 'id'},
          ),
        ],
      )..lowerCssStates();
      final row = graph.definition('_Row');
      expect(row.body.render(row.context), contains("Text('$label')"));
      expect(row.params, isEmpty, reason: label);
      expect(graph.tree.render(), contains('_Row(), _Row()'));
    }
  });

  group('as Flutter runs it,', () {
    const gray = 'cccccc', green = '00ff00', blue = '0000ff', red = 'ff0000', white = 'ffffff';
    const checkbox =
        'input{display:none}.box{height:40px;background:#cccccc}'
        'input:checked+.box{background:#00ff00}'
        '@media(prefers-color-scheme:dark){input:checked+.box{background:#0000ff}}';
    late final Map<String, List<String>> seen;
    setUpAll(
      () => seen = _played({
        'details': (
          css:
              'details{background:#cccccc}details[open]{background:#00ff00}'
              '@media(prefers-color-scheme:dark){details[open]{background:#0000ff}}',
          body: '<details><summary>Toggle</summary><div>Read</div></details>',
          points: [(300, 10)],
          steps: ['tap 20 10', 'tap 20 10'],
        ),
        'details_open': (
          css:
              'details{background:#00ff00}details:not([open]){background:#cccccc}'
              '@media(prefers-color-scheme:dark){details:not([open]){background:#0000ff}}',
          body: '<details open><summary>Toggle</summary><div>Read</div></details>',
          points: [(300, 10)],
          steps: ['tap 20 10', 'tap 20 10'],
        ),
        'checkbox': (
          css: '$checkbox.card{padding:8px}h3{margin:0;height:20px}',
          body:
              '<div class="card"><h3>One</h3><label><input type="checkbox"><div class="box">Only</div></label></div>'
              '<div class="card"><h3>Two</h3><p>Plain</p></div>',
          points: [(300, 40)],
          steps: ['tap 300 50', 'tap 300 50'],
        ),
        'checkbox_on': (
          css:
              'input,.panel{display:none}#a:checked~.a,#b:checked~.b{display:block}.track{height:40px;background:#00ff00}'
              'input:not(:checked)+.track{background:#cccccc}'
              '@media(prefers-color-scheme:dark){input:not(:checked)+.track{background:#0000ff}}',
          body:
              '<input type="radio" name="tab" id="a" checked><label for="a">A</label>'
              '<input type="radio" name="tab" id="b"><label for="b">B</label>'
              '<div class="panel a"><label><input type="checkbox" checked><div class="track">Sync</div></label></div>'
              '<div class="panel b"><p>Empty</p></div>',
          points: [(300, 30)],
          steps: ['tap 300 40', 'tap 300 40'],
        ),
        'checkboxes': (
          css: checkbox,
          body:
              '<label><input type="checkbox"><div class="box">One</div></label>'
              '<label><input type="checkbox" checked><div class="box">Two</div></label>',
          points: [(300, 10), (300, 50)],
          steps: ['tap 300 20', 'tap 300 60', 'tap 300 20'],
        ),
        'rows': (
          css: checkbox,
          body: '<label><input type="checkbox"><div class="box">Row</div></label>' * 4,
          points: [(300, 10), (300, 50), (300, 90), (300, 130)],
          steps: ['tap 300 60', 'tap 300 140', 'tap 300 60'],
        ),
        'hovered': (
          css: '.box{background:#cccccc}.card:hover .box{background:#ff0000}.card .box[open]{background:#00ff00}',
          body: '<div class="card"><details class="box"><summary>Toggle</summary><div>Read</div></details></div>' * 2,
          points: [(300, 10)],
          steps: ['hover 200 10', 'click 20 10', 'leave', 'tap 20 10'],
        ),
        'paused': (
          css:
              '.box{height:40px;animation:blink 1s linear infinite}.card:hover .box{animation-play-state:paused}'
              '@keyframes blink{0%,49.9%{background:#ff0000}50%,100%{background:#0000ff}}',
          body: '<div class="card"><div class="box"></div></div>' * 2,
          points: [(300, 10), (300, 50)],
          steps: ['wait 100', 'wait 500', 'hover 200 10', 'wait 500', 'leave', 'wait 500'],
        ),
        'animated': (
          css:
              'input{display:none}.card{width:100px;animation:slide 1s linear infinite}'
              '.box{height:40px;background:#cccccc}input:checked+.card .box{background:#00ff00}'
              '@media(prefers-color-scheme:dark){input:checked+.card .box{background:#0000ff}}'
              '@keyframes slide{to{transform:translateX(100px)}}',
          body: '<label><input type="checkbox"><div class="card"><div class="box"></div></div></label>',
          points: [(20, 10), (120, 10)],
          steps: ['tap 75 10', 'wait 500', 'tap 75 10'],
        ),
      }),
    );

    /// Tests that [page] shows [light] in the course of its use, and [dark], or
    /// the same, in the dark scheme.
    void shows(String page, {required String what, required List<String> light, List<String>? dark}) => test(what, () {
      expect(seen[page], light);
      expect(seen['$page dark'], dark ?? light, reason: 'dark');
    });

    shows(
      'details',
      what: 'an open disclosure has the colour of its scheme',
      light: [gray, green, gray],
      dark: [gray, blue, gray],
    );
    shows(
      'details_open',
      what: 'a disclosure that starts open has the colour of its scheme once it is closed',
      light: [green, gray, green],
      dark: [green, blue, green],
    );
    shows(
      'checkbox',
      what: 'a checkbox that is on has the colour of its scheme',
      light: [gray, green, gray],
      dark: [gray, blue, gray],
    );
    shows(
      'checkbox_on',
      what: 'a checkbox that starts on has the colour of its scheme once it is off',
      light: [green, gray, green],
      dark: [green, blue, green],
    );
    shows(
      'checkboxes',
      what: 'each use of a widget has its own state',
      light: ['$gray $green', '$green $green', '$green $gray', '$gray $gray'],
      dark: ['$gray $blue', '$blue $blue', '$blue $gray', '$gray $gray'],
    );
    shows(
      'rows',
      what: 'each item of a loop has its own state',
      light: [
        '$gray $gray $gray $gray',
        '$gray $green $gray $gray',
        '$gray $green $gray $green',
        '$gray $gray $gray $green',
      ],
      dark: [
        '$gray $gray $gray $gray',
        '$gray $blue $gray $gray',
        '$gray $blue $gray $blue',
        '$gray $gray $gray $blue',
      ],
    );
    shows(
      'hovered',
      what: 'a disclosure in a hovered card is open first and hovered second',
      light: [gray, red, green, green, gray],
    );
    shows(
      'paused',
      what: 'an animation stands still while its card is hovered, and only that one',
      light: ['$red $red', '$red $red', '$blue $blue', '$blue $blue', '$blue $red', '$blue $red', '$red $blue'],
    );
    shows(
      'animated',
      what: 'what an animation moves follows a state of the screen',
      light: ['$gray $white', '$green $white', '$white $green', '$white $gray'],
      dark: ['$gray $white', '$blue $white', '$white $blue', '$white $gray'],
    );
  });

  group('Phase 6B-P0 closure polish', () {
    test('non-literal context.keyframes key (Sel/Param) lowers without null-check crash', () {
      final selKey = Sel('', Param('isAlt'), Lit.string('anim:barA'), Lit.string('anim:barB'));
      final kfCall = Call(
        'context.keyframes',
        pos: [
          selKey,
          const Lit('0.5'),
          ListX(const [Lit('0'), Lit('1')]),
          ListX(const [Lit('0.5'), Lit('1.0')]),
        ],
        ctorConst: false,
      );
      final def = IrDef(
        '_EqBar',
        _column([
          _use('Opacity', {'opacity': kfCall, 'child': _box(const Lit('4'))}),
          _use('Opacity', {
            'opacity': Call(
              'context.keyframes',
              pos: [
                const Param('animKey'),
                const Lit('0.2'),
                ListX(const [Lit('0'), Lit('1')]),
                ListX(const [Lit('0.2'), Lit('1.0')]),
              ],
              ctorConst: false,
            ),
            'child': _box(const Lit('4')),
          }),
        ]),
        params: const [('isAlt', 'bool'), ('animKey', 'String')],
      );
      final g = _graph(
        _use('_EqBar', {'isAlt': const Lit('true'), 'animKey': Lit.string('anim:barA')}),
        [def],
      )..animate('anim:barA', owner: 'barA')
       ..animate('anim:barB', owner: 'barB');
      expect(g.lowerCssStates, returnsNormally);
    });

    test('_redirectReads rewrites hostCall StateToggle onChanged wrappers inside extracted animations', () {
      final animatedToggle = _use('Center', {
        'widthFactor': _frames(const Lit('1'), const [Lit('1'), Lit('2')]),
        'child': _toggle(
          'sw:checked',
          _box(const Lit('10')),
          onChanged: const Tap('sw', 'onSwChanged', args: 'checked', type: 'ValueChanged<bool>?', explicit: true),
        ),
      });
      final g = _graph(
        _column([
          animatedToggle,
          _box(_read('sw', [('sw:checked', const Lit('24'))], const Lit('12'))),
        ]),
        const [],
        {'sw': false},
      )..animate('anim:badge', owner: 'badge');
      final rendered = _library(g);
      final animDecl = rendered.substring(rendered.indexOf('class _BadgeAnim '));
      expect(animDecl, isNot(contains('_state.')));
      expect(rendered, contains('ValueChanged<bool>? onChanged'));
    });

    test('_retainReached keeps Then-accessed controller members without underscore in suffix', () {
      final g = _graph(
        _column([
          _toggle('tab:checked', _box(const Lit('10'))),
          _use('SizedBox', {
            'width': Sel('', Then(const Lit('_PureStatesStateScope.of(context)'), '.tabChecked.value'), const Lit('20'), const Lit('10')),
          }),
        ]),
        const [],
        {'tab': false},
      );
      final rendered = _library(g);
      expect(rendered, contains('tabChecked'));
      expect(rendered, contains('ValueNotifier<bool>(false)'));
    });

    test('_dropUnreadParams strips dropped named args and recordFields cleanly', () {
      final inner = IrDef(
        '_Inner',
        _column([
          _box(const Param('live')),
          _box(const Lit('6')),
        ]),
        params: const [('live', 'double'), ('dead', 'String')],
      );
      final g = _graph(
        _column([
          _use('_Inner', {'live': const Lit('12'), 'dead': Lit.string('a')}),
          _use('_Inner', {'live': const Lit('16'), 'dead': Lit.string('b')}),
        ]),
        [inner],
      );
      final rendered = _library(g);
      expect(rendered, contains('class _Inner'));
      expect(rendered, isNot(contains('dead')));
      expect(rendered, contains('live: 12'));
      expect(rendered, contains('live: 16'));
    });

    test('hoisted-list loop with unread binder collapses to ForX.repeat', () {
      final def = IrDef(
        '_Tile',
        _toggle(
          't1:checked',
          _box(_read('t1', [('t1:checked', const Lit('20'))], const Lit('10'))),
        ),
        params: const [('ownerId', 'String')],
        owners: const {'t1': 'ownerId'},
      );
      final g = _graph(
        _column([
          ForX('item', const Lit('_tileIds'), _use('_Tile', {'ownerId': const Param('item')})),
        ]),
        [def],
        {'t1': false, 't2': false, 't3': false},
      )..addData(
        '_tileIds',
        'String',
        [Lit.string('t1'), Lit.string('t2'), Lit.string('t3')],
      );
      final rendered = _library(g);
      expect(rendered, isNot(contains('for (final item in _tileIds)')));
      expect(rendered, isNot(contains('const _tileIds')));
      expect(rendered, contains('_Tile()'));
    });
  });
}
