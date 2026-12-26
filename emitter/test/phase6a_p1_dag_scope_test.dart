import 'dart:io';

import 'package:h2f/h2f.dart' show emitPages;
import 'package:h2f/src/code.dart';
import 'package:h2f/src/emitter.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:h2f/src/page.dart';
import 'package:h2f/src/state_key.dart';
import 'package:test/test.dart';

final _page = Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'root': {
    'id': 'root',
    'tag': 'body',
    'style': {'display': 'block'},
    'children': [],
  },
}, id: 'dag_scope');

Ref _ref(X body, {Call? call}) => Ref(body, call: call, hint: 'node', forced: false);
Call _owner(String id, X child, {bool hover = true, X? cursor}) => Call(
  'StateOwner',
  named: {'id': Lit.string(id), if (hover) 'hover': const Lit('true'), 'cursor': cursor, 'child': child},
  ctorConst: false,
);
Call _read(String id) => Call(
  'context.stateOf',
  pos: [
    Lit.string(id),
    const Lit('0'),
    MapX(['$id:hover'], [const Lit('1')]),
  ],
  ctorConst: false,
);
X _child(X x) => (x as Call).named['child']!;

void _checkRead(X x, String id, {required bool local}) {
  final read = x as Call;
  expect(read.name, local ? 'context.state' : 'context.stateOf');
  expect(read.stateHolder, local ? isNull : id);
  expect(read.stateMap!.keys, [local ? ':hover' : '$id:hover']);
}

void main() {
  group('Counterexample C', () {
    for (final ids in [
      const ['o1', 'o2'],
      const ['o2', 'o1'],
    ]) {
      for (final keys in [false, true]) {
        test('siblings $ids localize only their own reads and guards (keys=$keys)', () {
          final body = ListX([
            _read('o1'),
            _read('o2'),
            Cond("context.isOn('o1:hover')", Call('Visible'), emitterOwned: true),
          ]);
          final shared = _ref(body);
          final branch = ListX([shared, shared, body]);
          final owners = [for (final id in ids) _owner(id, branch)];
          final graph = PostStateGraphForTest(
            _page,
            ListX(owners),
            options: Options(keys: keys),
            origins: {shared: _page.root},
          )..scopeStates();
          final result = (graph.tree as ListX).items;
          for (final (i, id) in ids.indexed) {
            final children = (_child(result[i]) as ListX).items;
            final use = children.first as Ref;
            expect(children[1], same(use));
            expect(children.last, same(use.body));
            expect(graph.originOf(use), same(_page.root));
            final items = (use.body as ListX).items;
            _checkRead(items[0], 'o1', local: id == 'o1');
            _checkRead(items[1], 'o2', local: id == 'o2');
            expect((items[2] as Cond).test, "context.isOn('${id == 'o1' ? '' : 'o1'}:hover')");
            expect((items[2] as Cond).emitterOwned, isTrue);
          }
          expect(_child(result.first), isNot(same(_child(result.last))));
          expect(shared.body, same(body));
          expect(branch.items.first, same(shared));
          _checkRead(body.items[0], 'o1', local: false);
          _checkRead(body.items[1], 'o2', local: false);
          expect((body.items[2] as Cond).test, "context.isOn('o1:hover')");
        });
      }
    }

    test('nested owners shadow and restore the outer scope, including active calls and cursors', () {
      final dormant = _read('o2');
      final call = Call('Box', named: {'child': _read('o1')});
      final shared = _ref(dormant, call: call);
      final inner = _owner('o2', shared, cursor: call.named['child']);
      final outer = _owner('o1', ListX([shared, inner, shared]));
      final graph = PostStateGraphForTest(_page, outer, options: const Options(keys: true))..scopeStates();
      final items = (_child(graph.tree) as ListX).items;
      final region = _child(items[1]) as Call;
      expect(region.name, 'MouseRegion');
      final first = items.first as Ref, nested = _child(region) as Ref;
      expect(first, same(items.last));
      _checkRead(_child(first.call!), 'o1', local: true);
      _checkRead(_child(nested.call!), 'o1', local: false);
      _checkRead(region.named['cursor']!, 'o1', local: false);
      expect(first.body, same(dormant));
      expect(nested.body, same(dormant));
      expect(shared.call, same(call));
      _checkRead(_child(call), 'o1', local: false);
      _checkRead(dormant, 'o2', local: false);
    });

    test('anonymous owners prune local reads independently through a shared parent', () {
      final read = Call(
        'context.state',
        pos: [
          const Lit('0'),
          MapX([':hover'], [const Lit('1')]),
        ],
        ctorConst: false,
      );
      final ref = _ref(read);
      final branch = ListX([ref]);
      final a = _owner('o1', branch), b = _owner('o2', branch, hover: false);
      final graph = PostStateGraphForTest(_page, ListX([a, b]))..scopeStates();
      final result = (graph.tree as ListX).items;
      expect((result.first as Call).named, isNot(contains('id')));
      _checkRead(((_child(result.first) as ListX).items.single as Ref).body, 'o1', local: true);
      expect(((result.last as ListX).items.single as Ref).body, same(read.pos.first));
      expect(a.named, contains('id'));
      expect(b.named, contains('id'));
      expect(ref.body, same(read));
    });
  });

  test('merged toggles and unmounted reads leave the input owner and refs unchanged', () {
    final dead = _read('gone');
    final toggle = Call('StateToggle', named: {'toggle': Lit.string('box:checked'), 'child': dead});
    final ref = _ref(toggle);
    final owner = _owner('label', ref);
    final graph = PostStateGraphForTest(_page, owner, origins: {ref: _page.root})..scopeStates();
    final nextOwner = graph.tree as Call;
    expect(nextOwner.named, isNot(contains('id')));
    final use = _child(nextOwner) as Ref;
    expect(graph.originOf(use), same(_page.root));
    expect((use.body as Call).named['toggle']!.render(), "':checked'");
    expect(_child(use.body), same(dead.pos[1]));
    expect(ref.body, same(toggle));
    expect(toggle.named['toggle']!.render(), "'box:checked'");
    expect(_child(toggle), same(dead));
    expect(owner.named, contains('id'));
  });

  test('redundant nested toggles are pruned only on paths under the same toggle', () {
    Call toggle(X child) => Call('StateToggle', named: {'toggle': Lit.string('o:checked'), 'child': child});
    final leaf = Call('Leaf');
    final shared = _ref(toggle(leaf));
    final graph = PostStateGraphForTest(_page, _owner('o', ListX([toggle(shared), shared])))..scopeStates();
    final items = (_child(graph.tree) as ListX).items;
    expect((_child(items.first) as Ref).body, same(leaf));
    expect(_child((items.last as Ref).body), same(leaf));
    expect((shared.body as Call).named['toggle']!.render(), "'o:checked'");
  });

  test('width and scheme narrowing specialize a shared ref without editing the original', () {
    final light = Call('Light'), dark = Call('Dark'), wide = Call('Wide');
    final small = Call(darkScheme, pos: [light, dark]);
    final pick = Pick([(0, small), (640, wide)], Tokens());
    final shared = _ref(pick);
    final tree = ListX([
      Cond('$viewportWidth < 640 && !context.isDark', shared),
      Cond('$viewportWidth < 640 && context.isDark', shared),
      Cond('$viewportWidth >= 640', shared),
    ]);
    final graph = PostStateGraphForTest(_page, tree, origins: {shared: _page.root})..tidy();
    final result = (graph.tree as ListX).items.cast<Cond>();
    for (final (i, expected) in [light, dark, wide].indexed) {
      final use = result[i].item as Ref;
      expect(use.body, same(expected));
      expect(graph.originOf(use), same(_page.root));
    }
    expect(shared.body, same(pick));
    expect(pick.runs.first.$2, same(small));
  });

  test('tidy shares one fused card across irrelevant width and scheme guards', () {
    final padding = Call('Padding', named: {'padding': const Lit('EdgeInsets.all(8)'), 'child': Call('Leaf')});
    final box = Call('ColoredBox', named: {'color': const Lit('Colors.red'), 'child': padding});
    final card = _ref(box);
    final branch = ListX([card, card]);
    final graph = PostStateGraphForTest(
      _page,
      ListX([
        Cond('$viewportWidth < 640 && !context.isDark', branch),
        Cond('$viewportWidth >= 640 && context.isDark', branch),
      ]),
      origins: {card: _page.root},
    )..tidy();
    final items = (graph.tree as ListX).items.cast<Cond>();
    final first = items.first.item as ListX;
    expect(items.last.item, same(first));
    final fused = first.items.first as Ref;
    expect(first.items.last, same(fused));
    expect((fused.body as Call).name, 'Container');
    expect(graph.originOf(fused), same(_page.root));
    expect(card.body, same(box));
    expect(_child(box), same(padding));
  });

  test('tidy retains the responsive body of a widget hoisted across both bands', () {
    final flex = Pick([(0, const Lit('0')), (640, const Lit('1'))], Tokens());
    final expanded = Call('Expanded', named: {'flex': flex, 'child': Call('Leaf')});
    final body = Call('Opacity', named: {'opacity': const Lit('1'), 'child': expanded});
    final card = Ref(body, hint: 'card', forced: true);
    final fork = Pick([
      (0, Call('Narrow', named: {'child': card})),
      (640, Call('Wide', named: {'child': card})),
    ], Tokens());
    final graph = PostStateGraphForTest(_page, fork)..tidy();
    final runs = (graph.tree as Pick).runs;
    final use = _child(runs.first.$2) as Ref;
    expect(_child(runs.last.$2), same(use));
    expect(use.body, same(expanded));
    expect(card.body, same(body));
  });

  test('disjoint width guards do not leave unreachable hover reads in nested picks', () {
    final base = Call('Base');
    final inner = Pick([(0, base), (1100, _read('table'))], Tokens());
    final outer = Pick([(0, inner), (1100, base)], Tokens());
    final graph = PostStateGraphForTest(
      _page,
      Cond('$viewportWidth >= 1100', Cond('$viewportWidth < 768', _ref(outer))),
    )..tidy();
    final cell = ((graph.tree as Cond).item as Cond).item as Ref;
    expect(cell.body, same(base));
    expect(inner.runs.last.$2, isA<Call>().having((call) => call.name, 'name', 'context.stateOf'));
  });

  test('H6-B verifies a hover shadow on a table that becomes flex at the widest band', () {
    final cell = {
      'id': 'header',
      'tag': 'th',
      'style': {'display': 'table-cell'},
      'children': [
        {'text': 'Cell'},
      ],
    };
    final row = {
      'id': 'row',
      'tag': 'tr',
      'style': {'display': 'table-row'},
      'children': [cell],
    };
    final table = {
      'id': 'table',
      'tag': 'table',
      'style': {
        'display': 'table',
        'border-collapse': 'collapse',
        'border-left-width': '4px',
        'border-left-style': 'solid',
        'border-left-color': 'rgb(51, 153, 51)',
      },
      'states': {
        'table:hover': {
          'style': {'filter': 'drop-shadow(rgb(51, 51, 51) 0px 2px 3px)'},
        },
      },
      'ranges': [
        {
          'min': 768,
          'max': 1099,
          'style': {'opacity': '0.5'},
        },
        {
          'min': 1100,
          'style': {'opacity': '0.5', 'display': 'flex'},
        },
      ],
      'children': [row],
    };
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'stateIndex': {
        'table:hover': ['table'],
      },
      'root': {
        'tag': 'body',
        'id': 'root',
        'style': {'display': 'block'},
        'children': [table],
      },
    }, id: 'matrix');
    final dir = Directory.systemTemp.createTempSync('h2f_hover_table_');
    addTearDown(() => dir.deleteSync(recursive: true));
    // I5 checks the required parameters against reads in the emitted Dart.
    final result = emitPages([page], dir.path, const Options(splitStyles: true, verifyIr: true));
    final code = result.sources['matrix.dart']!;
    expect(code, contains('hovered'));
    expect(code, contains('ImageFiltered'));
  });

  test('final fusion respects per-definition substitutions and active calls', () {
    final alpha = Lit('1');
    final leaf = Call('Leaf');
    final opacity = Call('Opacity', named: {'opacity': alpha, 'child': leaf});
    final dormant = Call('Dormant');
    final shared = _ref(dormant, call: opacity);
    final graph = PostStateGraphForTest(
      _page,
      ListX([shared, shared]),
      defs: [
        IrDef('_B', shared, params: const [('amount', 'double')], subst: {alpha: const Param('amount')}),
      ],
      origins: {shared: _page.root},
    )..fuseContainers();
    final uses = (graph.tree as ListX).items;
    final use = uses.first as Ref;
    expect(uses.last, same(use));
    expect(use.call, same(leaf));
    expect(use.body, same(dormant));
    expect(graph.originOf(use), same(_page.root));
    final b = graph.definition('_B');
    expect(b.body, same(shared));
    expect(b.body.render(b.context), contains('opacity: amount'));
    expect(shared.call, same(opacity));
  });

  test('shared parent-data refs get distinct sibling keys without a KeyedSubtree wrapper', () {
    final box = Call('Expanded', named: {'child': Call('HtmlCheckbox')});
    final ref = _ref(box);
    final root = Call(
      'Row',
      named: {
        'children': ListX([Cond('visible', ref), ref]),
      },
    );
    final graph = PostStateGraphForTest(_page, root, origins: {ref: _page.root})..keyBoundaries();
    final items = ((graph.tree as Call).named['children'] as ListX).items;
    final first = (items.first as Cond).item as Ref, last = items.last as Ref;
    final keys = <String>{};
    for (final use in [first, last]) {
      expect(graph.originOf(use), same(_page.root));
      final expanded = use.body as Call;
      expect(expanded.name, 'Expanded');
      keys.add(expanded.named['key']!.render());
    }
    expect(keys, hasLength(2));
    expect(ref.body, same(box));
    expect(box.named, isNot(contains('key')));
  });

  for (final loopFirst in [true, false]) {
    test('shared extraction flags stay local to the loop (loop first=$loopFirst)', () {
      final input = Call(
        'HtmlTextInput',
        named: {
          'key': Call('_Sk', pos: [const Lit('7')]),
        },
      );
      final ref = Ref(input, hint: 'field', forced: true);
      final loop = ForX.indexed('row', '2', ref);
      final graph = PostStateGraphForTest(
        _page,
        ListX(loopFirst ? [loop, ref] : [ref, loop]),
        origins: {ref: _page.root},
      )..keyBoundaries();
      final items = (graph.tree as ListX).items;
      final inside = (items.whereType<ForX>().single.body as Ref);
      final outside = items.whereType<Ref>().single;
      expect((inside.forced, inside.extractable), (false, false));
      expect((outside.forced, outside.extractable), (true, true));
      expect(inside.render(), contains(', row)'));
      expect(outside.render(), isNot(contains(', row)')));
      expect(graph.originOf(inside), same(_page.root));
      expect((ref.forced, ref.extractable), (true, true));
      expect(ref.body, same(input));
    });
  }

  test('inlining replaces the active use and copies nested template refs with their origins', () {
    final placeholder = Lit.string('placeholder');
    final template = _ref(Call('Text', pos: [placeholder]));
    final call = Call('_Label', named: {'label': Lit.string('actual')});
    final dormant = Call('Dormant');
    final use = _ref(dormant, call: call);
    final parent = _ref(Call('Outer', named: {'child': use}));
    final graph = PostStateGraphForTest(
      _page,
      ListX([parent, parent]),
      defs: [
        IrDef('_Label', template, params: const [('label', 'String')], subst: {placeholder: const Param('label')}),
      ],
      origins: {parent: _page.root, use: _page.root, template: _page.root},
    )..inlineDefs();
    final items = (graph.tree as ListX).items;
    expect(items.first, same(items.last));
    final outer = items.first as Ref;
    final inlined = _child(outer.body) as Ref;
    expect(inlined.call, isNull);
    expect(inlined.render(), contains("Text('actual')"));
    for (final copy in [outer, inlined, inlined.body as Ref]) {
      expect(graph.originOf(copy), same(_page.root));
    }
    expect(_child(parent.body), same(use));
    expect(use.call, same(call));
    expect(use.body, same(dormant));
    expect((template.body as Call).pos.single, same(placeholder));
    expect(graph.emitter.verifyIr(), isEmpty);
  });

  test('post-state unification rewrites shared extracted uses and keeps dormant templates', () {
    final template = Call('Dormant');
    final call = Call('_B')..why = 'source';
    final use = _ref(template, call: call);
    final graph = PostStateGraphForTest(
      _page,
      ListX([Call('_A'), use, use, Call('_C')]),
      defs: [
        for (final name in ['_A', '_B', '_C'])
          IrDef(
            name,
            Call(
              'Center',
              named: {
                'child': Call('Text', pos: [Lit.string(name)]),
              },
            ),
          ),
      ],
      origins: {use: _page.root},
    )..unifyDefs();
    final items = (graph.tree as ListX).items;
    final updated = items[1] as Ref;
    expect(items[2], same(updated));
    expect(updated.call!.name, '_A');
    expect(updated.call!.why, 'source');
    expect(updated.render(), contains("'_B'"));
    expect(updated.body, same(template));
    expect(graph.originOf(updated), same(_page.root));
    expect(use.call, same(call));
    expect(call.name, '_B');
    expect(graph.emitter.verifyIr(), isEmpty);
  });

  test('Sel pairing resolves the same call separately under a literal and a bound flag', () {
    final flag = Lit('false');
    final on = Lit.string('on'), off = Lit.string('off');
    final call = Call('_Option', named: {'flag': flag, 'label': on, 'other': off});
    final dormant = Call('Dormant');
    final shared = _ref(dormant, call: call);
    final graph = PostStateGraphForTest(
      _page,
      shared,
      defs: [
        IrDef(
          '_Option',
          Sel('', const Param('flag'), const Param('label'), const Param('other')),
          params: const [('flag', 'bool'), ('label', 'String'), ('other', 'String')],
        ),
        IrDef('_Outer', shared, params: const [('enabled', 'bool')], subst: {flag: const Param('enabled')}),
        IrDef('_BoundValue', shared, params: const [('title', 'String')], subst: {on: const Param('title')}),
      ],
      origins: {shared: _page.root},
    )..optimizeSelParams();
    final outer = graph.definition('_Outer');
    final root = graph.tree as Ref, bound = outer.body as Ref;
    expect(root.call!.named['label'], same(off));
    expect(bound.call!.named['label'], isA<Sel>());
    expect(outer.body.render(outer.context), contains("enabled ? 'on' : 'off'"));
    final boundValue = graph.definition('_BoundValue');
    expect(unreachableKeys(boundValue.body, boundValue.subst.keys), isEmpty);
    expect(boundValue.body.render(boundValue.context), contains("label: 'off'"));
    for (final ref in [root, bound, boundValue.body as Ref]) {
      expect(ref.call!.named, isNot(contains('other')));
      expect(ref.body, same(dormant));
      expect(graph.originOf(ref), same(_page.root));
    }
    expect(shared.call, same(call));
    expect(call.named['label'], same(on));
    expect(call.named['other'], same(off));
    expect(graph.emitter.verifyIr(), isEmpty);
  });

  test('unsizing a use never removes a size from its sibling or dormant template', () {
    final box = Call('SizedBox', named: {'width': const Lit('5'), 'height': const Lit('6')})
      ..why = 'sized'
      ..sourceNode = _page.root;
    final dormant = Call('Dormant');
    final ref = _ref(dormant, call: box);
    final graph = PostStateGraphForTest(_page, ref, origins: {ref: _page.root});
    final next = graph.unsized(width: const Lit('5')) as Ref;
    expect(next.body, same(dormant));
    expect(next.call!.named.keys, ['height']);
    expect(next.call!.why, 'sized');
    expect(next.call!.sourceNode, same(_page.root));
    expect(graph.originOf(next), same(_page.root));
    expect(graph.unsized(width: const Lit('7')), same(ref));
    expect(ref.call, same(box));
    expect(box.named, contains('width'));
  });

  test('repeated checkbox scopes retain origins and refuse a read shared outside the card', () {
    final page = Page.fromJson({
      'viewport': {'width': 390, 'height': 844},
      'root': {
        'tag': 'body',
        'id': 'root',
        'children': [
          for (var i = 0; i < 3; i++)
            {
              'tag': 'section',
              'id': 'card$i',
              'attrs': {'class': 'product-card'},
            },
        ],
      },
    }, id: 'cards');
    final reads = [
      for (var i = 0; i < 3; i++)
        _ref(
          Call(
            'context.stateOf',
            pos: [
              Lit.string('card$i'),
              const Lit('0'),
              MapX(['box$i:checked'], [const Lit('1')]),
            ],
            ctorConst: false,
          ),
        ),
    ];
    final cards = [
      for (var i = 0; i < 3; i++)
        _ref(Call('StateToggle', named: {'toggle': Lit.string('box$i:checked'), 'child': reads[i]})),
    ];
    final nodes = page.root.elementKids.toList();
    final graph = PostStateGraphForTest(
      page,
      ListX([...cards, reads.last]),
      origins: {for (final (i, card) in cards.indexed) card: nodes[i]},
    )..scopeStates();
    final out = (graph.tree as ListX).items;
    for (var i = 0; i < 2; i++) {
      final card = out[i] as Ref;
      expect(graph.originOf(card), same(nodes[i]));
      expect((card.body as Call).named, contains('localToggle'));
      expect(card.render(), contains('~toggle:checked'));
      expect(card.render(), isNot(contains('box$i:checked')));
      expect(cards[i].render(), contains('box$i:checked'));
    }
    expect(out[2].render(), contains('box2:checked'));
    expect(out[2].render(), isNot(contains('localToggle')));
    expect(_child((out[2] as Ref).body), same(out[3]));
  });

  for (final drawn in [false, true]) {
    test('backdrop settlement copies the wrapper chain and stack children (drawn=$drawn)', () {
      const blur = {'backdrop-filter': 'blur(2px)', 'display': 'block'};
      final page = Page.fromJson({
        'viewport': {'width': 390, 'height': 844},
        'root': {
          'tag': 'body',
          'id': 'root',
          'children': [
            {
              'tag': 'div',
              'id': 'outer',
              'style': drawn ? blur : {'display': 'block', 'opacity': '0.8'},
              'children': [
                {'tag': 'div', 'id': 'inner', 'style': blur},
                if (drawn) {'tag': 'p', 'id': 'another'},
              ],
            },
          ],
        },
      }, id: 'backdrop');
      final outer = page.root.elementKids.single;
      final node = drawn ? outer : outer.elementKids.single;
      final content = Call('Leaf');
      final graph = PostStateGraphForTest(page, content);
      final layer = graph.paintBackdrop(node);
      final under = Call(
        'Positioned.fill',
        named: {
          'child': Call('ClipRect', named: {'child': layer}),
        },
      );
      final children = TypedListX('Widget', [under, content]);
      final stack = Call('Stack', named: {'children': children});
      final inner = Call('ClipRect', named: {'child': stack})..sourceNode = node;
      final wrapper = Call('DecoratedBox', named: {'child': inner})..why = 'background';
      final result = graph.settleBackdrop(node, wrapper) as Call;
      expect(result.why, 'background');
      expect((_child(result) as Call).sourceNode, same(node));
      final settled = _child(_child(result));
      if (drawn) {
        final list = (settled as Call).named['children'] as TypedListX;
        expect(list.items.first, same(under));
        expect((list.items.last as Call).name, 'ColorFiltered');
        expect(_child(list.items.last), same(content));
      } else {
        expect(settled, same(content));
      }
      expect(_child(wrapper), same(inner));
      expect(_child(inner), same(stack));
      expect(stack.named['children'], same(children));
      expect(children.items, [under, content]);
    });
  }
}
