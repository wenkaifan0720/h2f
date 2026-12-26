import 'package:h2f/src/code.dart';
import 'package:h2f/src/components.dart';
import 'package:h2f/src/emitter.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:h2f/src/layout/policy.dart';
import 'package:h2f/src/names.dart';
import 'package:h2f/src/page.dart';
import 'package:test/test.dart';

Page _page({
  String id = 'example',
  List<Map<String, Object?>> ranges = const [],
  List<Map<String, Object?>> children = const [],
}) => Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'root': {
    'id': 'root',
    'tag': 'body',
    'style': {'display': 'block'},
    'ranges': ranges,
    'children': children,
  },
}, id: id);

Call _column(ListX list) => Call('Column', named: {'children': list});
ListX _children(X x) => (x as Call).named['children']! as ListX;
Call _tile(X label) => Call('_Tile', named: {'label': label});
IrDef _tileDef() {
  final text = Lit.string('sample');
  return IrDef(
    '_Tile',
    Call('Text', pos: [text]),
    params: const [('label', 'String')],
    subst: {text: const Param('label')},
  );
}

Ref _ref(X body, {Call? call}) => Ref(body, id: 'panel', hint: 'Panel', forced: false, call: call);

void main() {
  group('persistent sibling folding', () {
    for (final reverse in [false, true]) {
      test('a shared list is expanded in each definition’s own bindings (reverse=$reverse)', () {
        final slot = Lit.string('same');
        final list = ListX(List.unmodifiable([_tile(Lit.string('same')), _tile(slot), _tile(Lit.string('same'))]));
        final column = _column(list);
        final body = _ref(column);
        final bound = IrDef('_Bound', body, params: const [('title', 'String')], subst: {slot: const Param('title')});
        final free = IrDef('_Free', body);
        final page = _page();
        final graph = PostStateGraphForTest(
          page,
          ListX([
            Call('_Bound', named: {'title': Lit.string('different')}),
            Call('_Free'),
          ]),
          defs: [
            _tileDef(),
            if (reverse) ...[free, bound] else ...[bound, free],
          ],
          origins: {body: page.root},
        );
        final original = graph.expandedTree();
        expect(original, contains("L('different')"));
        graph.foldRepeats();
        expect(graph.expandedTree(), original);
        final first = graph.definition('_Bound'), second = graph.definition('_Free');
        final local = first.body as Ref, plain = second.body as Ref;
        expect(local, isNot(same(plain)));
        expect(graph.originOf(local), same(page.root));
        expect(graph.originOf(plain), same(page.root));
        expect(graph.registeredRefs, unorderedEquals([local, plain]));
        final read = _children(local.body).items.single as ForX;
        expect((read.data as TypedListX).items[1], same(slot));
        expect(first.subst.keys.single, same(slot));
        expect((_children(plain.body).items.single as ForX).count, 3);
        expect(second.subst, isEmpty);
        expect(graph.emitter.verifyIr(), isEmpty);
        expect(graph.repeatData, isEmpty);
        expect(body.body, same(column));
        expect(_children(column), same(list));
        expect(list.items, hasLength(3));
        graph.foldRepeats(postState: true);
        expect(graph.expandedTree(), original);
        expect(graph.definition('_Bound').body, same(local));
      });
    }

    test('a coalesced binding survives on other edges and only dead aliases retire', () {
      final slots = [for (var i = 0; i < 3; i++) Lit.string('same')];
      final list = ListX(slots.map(_tile).toList());
      final body = ListX([
        _column(list),
        Call('Text', pos: [slots[1]]),
      ]);
      final graph = PostStateGraphForTest(
        _page(),
        Call('_Card', named: {'title': Lit.string('new')}),
        defs: [
          _tileDef(),
          IrDef(
            '_Card',
            body,
            params: const [('title', 'String')],
            subst: {for (final v in slots) v: const Param('title')},
          ),
        ],
      );
      final before = graph.expandedTree();
      graph.foldRepeats();
      final card = graph.definition('_Card');
      expect(graph.expandedTree(), before);
      expect(card.subst.keys, unorderedEquals(slots.take(2)));
      expect(unreachableKeys(card.body, card.subst.keys), isEmpty);
      expect(graph.emitter.verifyIr(), isEmpty);
      expect(list.items, hasLength(3));
    });

    test('active calls share a copy, dormant bodies and other argument lists stay unchanged', () {
      final page = _page();
      final list = TypedListX('Widget', [
        for (final s in ['A', 'B', 'C']) _tile(Lit.string(s)),
      ]);
      final dormant = _column(list);
      final call = Call('Grid', named: {'children': list, 'headers': list})..sourceNode = page.root;
      final use = _ref(dormant, call: call);
      final graph = PostStateGraphForTest(page, ListX([use, use]), defs: [_tileDef()], origins: {use: page.root});
      final before = graph.expandedTree();
      graph.foldRepeats();
      final items = (graph.tree as ListX).items;
      final copy = items.first as Ref;
      expect(copy, same(items.last));
      expect(copy, isNot(same(use)));
      expect(copy.body, same(dormant));
      expect(graph.originOf(copy), same(page.root));
      expect(copy.call!.sourceNode, same(page.root));
      expect(copy.call!.named['headers'], same(list));
      expect(_children(copy.call!), isA<TypedListX>());
      final loop = _children(copy.call!).items.single as ForX;
      expect((loop.data as Lit).code, graph.repeatData.keys.single);
      expect(graph.repeatData.values.single, hasLength(3));
      expect(graph.expandedTree(), before);
      expect(use.call, same(call));
      expect(list.items, hasLength(3));
    });

    test('a shared HTML component renders the committed loop and its coalesced parameter', () {
      final originals = <ListX>[];
      final emitters = <Emitter>[];
      for (final id in ['morning', 'evening']) {
        final page = _page(
          id: id,
          children: [
            {
              'id': 'panel',
              'tag': 'section',
              'style': {'display': 'block'},
            },
          ],
        );
        final list = ListX([
          for (var i = 0; i < 4; i++) Call('Text', pos: [Lit.string(id)]),
        ]);
        originals.add(list);
        final panel = _ref(_column(list));
        final graph = PostStateGraphForTest(
          page,
          _column(ListX([panel])),
          options: const Options(foldRepeats: true, splitStyles: true),
          origins: {panel: page.root.elementKids.single},
        );
        emitters.add(graph.emitter);
      }
      final names = DartNames();
      final factorer = CrossScreenFactorer.factor(emitters, names, null)!;
      expect(factorer.componentCount, 1);
      factorer.countTokens();
      for (final emitter in emitters) {
        emitter.tokens.frozen = true;
      }
      final styles = SharedStyleSheet(emitters.first.tokens);
      factorer.recordSharedStyles(styles);
      styles.freeze();
      final components = SharedComponents(sharedStyleNames: styles.promotedNames);
      factorer.emitInto(components, styles);
      components.freeze(names);
      final code = components.renderFile()!;
      expect(code, contains('for (var i = 0; i < 4; i++)'));
      expect('Text('.allMatches(code), hasLength(1));
      expect(code, isNot(contains('morning')));
      expect(code, isNot(contains('evening')));
      final field = RegExp(r'final String (\w+);').firstMatch(code)![1]!;
      expect(code, contains('Text($field)'));
      for (final original in originals) {
        expect(original.items, hasLength(4));
        expect(original.items, everyElement(isA<Call>()));
      }
    });

    test('ordered lists keep their positions while nested untagged lists fold', () {
      final list = ListX([
        for (final s in ['a', 'b']) _tile(Lit.string(s)),
      ]);
      final nested = _column(list);
      final ordered = ListX([nested, nested, nested], flexOrder: const [(1, 0), (2, 1), (2, 2)]);
      final graph = PostStateGraphForTest(_page(), _column(ordered), defs: [_tileDef()]);
      final before = graph.expandedTree();
      graph.foldRepeats();
      final next = _children(graph.tree);
      expect(next.flexOrder, same(ordered.flexOrder));
      expect(next.items.length, next.flexOrder!.length);
      expect(next.items.first, same(next.items.last));
      expect(_children(next.items.first).items.single, isA<ForX>());
      expect(graph.expandedTree(), before);
      expect(ordered.items.first, same(nested));
      expect(list.items, hasLength(2));
    });

    test('a rejected list publishes no data and reserves no declaration name', () {
      final slots = [for (var i = 0; i < 2; i++) Lit.string('same')];
      final rejected = _column(
        ListX([_tile(Lit.string('x')), _tile(Lit.string('y')), Call('Divider'), ...slots.map(_tile)]),
      );
      final accepted = _column(ListX([_tile(Lit.string('u')), _tile(Lit.string('v'))]));
      final graph = PostStateGraphForTest(
        _page(),
        ListX([Call('_First'), Call('_Second')]),
        defs: [
          _tileDef(),
          IrDef('_First', rejected, subst: {for (final slot in slots) slot: Lit.string('replacement')}),
          IrDef('_Second', accepted),
        ],
      );
      final before = graph.expandedTree();
      graph.foldRepeats();
      expect(graph.definition('_First').body, same(rejected));
      expect(graph.repeatData.keys, ['_tiles']);
      expect(graph.repeatData.values.single.cast<Lit>().map((x) => x.stringValue), ['u', 'v']);
      expect(graph.expandedTree(), before);
    });

    test('a failed binding check rolls back the entire batch before publication', () {
      final root = _column(ListX([_tile(Lit.string('a')), _tile(Lit.string('b'))]));
      final valid = _column(ListX([_tile(Lit.string('c')), _tile(Lit.string('d'))]));
      final invalid = _column(ListX([_tile(Lit.string('e')), _tile(Lit.string('f'))]));
      // Inject a stale key into the last definition to exercise preflight.
      final missing = Lit.string('absent');
      final graph = PostStateGraphForTest(
        _page(),
        root,
        defs: [
          _tileDef(),
          IrDef('_Valid', valid),
          IrDef('_Invalid', invalid, params: const [('text', 'String')], subst: {missing: const Param('text')}),
        ],
      )..foldRepeats();
      expect(graph.tree, same(root));
      expect(graph.definition('_Valid').body, same(valid));
      expect(graph.definition('_Invalid').body, same(invalid));
      expect(graph.definition('_Invalid').subst.keys.single, same(missing));
      expect(graph.repeatData, isEmpty);
    });

    test('a counted repeat keeps the binding of its enclosing loop visible', () {
      final column = _column(ListX([_tile(const Param('i')), _tile(const Param('i'))]));
      final data = TypedListX('String', [Lit.string('a'), Lit.string('b')]);
      final root = ListX([ForX('i', data, column)]);
      final graph = PostStateGraphForTest(_page(), root, defs: [_tileDef()]);
      final before = graph.expandedTree();
      graph.foldRepeats();
      final outer = (graph.tree as ListX).items.single as ForX;
      final inner = _children(outer.body).items.single as ForX;
      expect(inner.binders, isNot(contains('i')));
      expect(inner.body.render(), contains('label: i'));
      expect(graph.expandedTree(), before);
    });

    test('the same list in a closure and a loop cannot capture either binder', () {
      final column = _column(ListX([_tile(Lit.string('a')), _tile(Lit.string('b'))]));
      final tree = ListX([column, Fn('label', column), ForX.indexed('label', '2', column)]);
      final graph = PostStateGraphForTest(_page(), tree, defs: [_tileDef()])..foldRepeats();
      final items = (graph.tree as ListX).items;
      String binder(X x) => (_children(x).items.single as ForX).binder;
      expect(binder(items.first), 'label');
      expect(binder((items[1] as Fn).body), isNot('label'));
      expect((items[2] as ForX).body, same((items[1] as Fn).body));
      expect(graph.repeatData, hasLength(1));
    });

    test('a hoisted table never resolves to a local with the same name', () {
      final column = _column(ListX([_tile(Lit.string('a')), _tile(Lit.string('b'))]));
      final nested = Fn('_tiles', column);
      for (final first in [true, false]) {
        final tree = ListX(first ? [nested, column] : [column, nested]);
        final graph = PostStateGraphForTest(_page(), tree, defs: [_tileDef()]);
        final original = graph.expandedTree();
        graph.foldRepeats();
        final body = (graph.tree as ListX).items.whereType<Fn>().single.body;
        final loop = _children(body).items.single as ForX;
        expect(loop.data, isNot(isA<Lit>().having((lit) => lit.code, 'code', '_tiles')));
        expect(graph.expandedTree(), original);
      }
    });
  });

  group('state arguments in repeat expansion', () {
    const visible = r""""owner", 'owner', r'owner', 'own\u0065r', 'owner:hover'""";
    const comment = "/* context.isOn('owner:hover') */";
    for (final stateFirst in [false, true]) {
      test('IR state slots and visible text share literal identity (stateFirst=$stateFirst)', () {
        final shared = Lit.string('owner');
        final map = MapX(['owner:hover anim:owner'], [shared]);
        final label = Call('Text', pos: [shared]);
        final ordinaryMap = Call('Labels', pos: [map]);
        final host = Call('StateOwner', hostCall: true, named: {'id': shared});
        final read = Call('context.stateOf', pos: [shared, shared, map]);
        final state = Call(
          'context.stateOf',
          pos: [
            Lit.string('other'),
            shared,
            MapX(['other:hover anim:other'], [shared]),
          ],
        );
        X body(Call slot) => ListX([if (stateFirst) slot, label, ordinaryMap, host, if (!stateFirst) slot]);
        final graph = PostStateGraphForTest(
          _page(),
          Call('_Card', named: {'ownerId': const Lit('r"other"')}),
          defs: [
            IrDef('_Card', body(read), params: const [('ownerId', 'String')], owners: const {'owner': 'ownerId'}),
          ],
        );
        final expected = PostStateGraphForTest(_page(), body(state));
        expect(graph.repeatKeys(body(read), owners: const {'owner': 'other'}), expected.repeatKeys(body(state)));
        expect(graph.expandedTree(), expected.expandedTree());
      });
    }

    test('Dart expressions rewrite only state arguments in callbacks, conditions and suffixes', () {
      const code = """() { show($visible); $comment CssStates.activate(context, r"owner"); }""";
      const after = """() { show($visible); $comment CssStates.activate(context, 'other'); }""";
      const test = r'''context.isOn("own\u0065r:hover") && text == 'owner:hover' ''';
      const nextTest = "context.isOn('other:hover') && text == 'owner:hover'";
      const suffix = """.map((x) => context.stateOf(r'owner', 'owner', {"owner:focus": "owner"}))""";
      const nextSuffix = """.map((x) => context.stateOf('other', 'owner', {'other:focus': "owner"}))""";
      X body(String cb, String guard, String tail) => ListX([
        Lit(cb),
        Cond(guard, Then(const Lit('values'), tail)),
        Lit.string("context.isOn('owner:hover')"),
        const Lit("context.isOn('owner:hover')", hostExpr: true),
        const Lit(r"'own\u0065r'"),
        const Lit('r"owner"'),
      ]);
      final original = body(code, test, suffix);
      final expected = body(after, nextTest, nextSuffix);
      final graph = PostStateGraphForTest(
        _page(),
        Call('_Card', named: {'id': const Lit(r'"oth\u0065r"')}),
        defs: [
          IrDef('_Card', original, params: const [('id', 'String')], owners: const {'owner': 'id'}),
        ],
      );
      final keys = graph.repeatKeys(original, owners: const {'owner': 'other'});
      expect(keys, graph.repeatKeys(expected));
      expect(keys.$1, contains(visible));
      expect(keys.$1, contains(comment));
      expect(graph.expandedTree(), PostStateGraphForTest(_page(), expected).expandedTree());
    });

    test('a selected state value composes owner renames without rewriting its label', () {
      final literal = Lit.string('inner');
      final state = Sel(
        '',
        const Lit('true'),
        literal,
        Lit.string('unused'),
        renames: const {'inner': 'owner'},
        otherOn: true,
      );
      final body = Call(
        'StateOwner',
        named: {
          'id': state,
          'child': Call('Text', pos: [state]),
        },
      );
      final graph = PostStateGraphForTest(
        _page(),
        Call('_Card', named: {'id': Lit.string('outer')}),
        defs: [
          IrDef('_Card', body, params: const [('id', 'String')], owners: const {'owner': 'id'}),
        ],
      );
      expect(graph.expandedTree(), "C(StateOwner||child:C(Text|L('inner')|),id:L('outer'))");
    });
  });

  group('width intervals', () {
    final tokens = Tokens();
    final runs = <(int, X)>[
      for (final w in [0, 320, 640, 768, 900, 1024]) (w, Call('At$w')),
    ];
    final pick = Pick(runs, tokens);
    X narrow(String guard, [X? body]) {
      final graph = PostStateGraphForTest(_page(), Cond(guard, body ?? pick))..tidy();
      return (graph.tree as Cond).item;
    }

    List<int> kept(String guard) => (narrow(guard) as Pick).runs.map((r) => r.$1).toList();

    test('a disjunction with an unclassified arm keeps every reachable choice', () {
      expect(narrow('width >= 768 || isDark'), same(pick));
      expect(narrow('$viewportWidth >= 768 || context.isDark'), same(pick));
      expect(narrow('width >= 768 && flag || other'), same(pick));
      expect(narrow('!(width >= 768 && flag)'), same(pick));
      expect(narrow('width >= 768 ? flag : other'), same(pick));
      expect(narrow("label == 'a && width >= 768 && b'"), same(pick));
      expect(narrow('width < limit || width >= 768'), same(pick));
      expect(kept('width >= 768 && (flag || other)'), [768, 900, 1024]);
    });

    test('parentheses, complements, adjacent bands, and disjoint unions preserve exact endpoints', () {
      expect(kept('(width >= 640 && width < 1024)'), [640, 768, 900]);
      expect(kept('(width >= 640 && width < 900) || (width >= 1024)'), [640, 768, 1024]);
      expect(kept('!(width < 640 || width >= 1024)'), [640, 768, 900]);
      expect(kept('!(width >= 320 && width < 900)'), [0, 900, 1024]);
      expect(narrow('width < 768 || width >= 768'), same(pick));
      expect(narrow('context.w >= 640 && context.w < 768'), same(runs[2].$2));
      expect(kept('width >= 767.5 && width < 768.25'), [640, 768]);
      expect(kept('width >= 640 && width < 900 || width >= 1024'), [640, 768, 1024]);
      expect(kept('width < 640 || width >= 900 && width < 1024'), [0, 320, 900]);
    });

    test('known breakpoint names resolve only in the owning emitter', () {
      final graph = PostStateGraphForTest(_page(), Cond('width >= sm', pick));
      final name = graph.emitter.tokens.breakpoint(640);
      expect(name, 'sm');
      graph.tidy();
      expect(((graph.tree as Cond).item as Pick).runs.first.$1, 640);
      expect(narrow('width >= sm'), same(pick));
    });

    test('a disjoint nested guard retains the enclosing domain for later extraction', () {
      final body = Cond('width >= 640 && width < 900', pick);
      final result = narrow('width < 640 || width >= 900', body) as Cond;
      expect((result.item as Pick).runs.map((r) => r.$1), [0, 320, 900, 1024]);
      final intersecting = narrow('width >= 768 || width < 320', body) as Cond;
      expect(intersecting.item, same(runs[3].$2));
    });

    test('hoisting a repeated ref across disjoint intervals preserves each form', () {
      final a = _ref(Call('CardA')), b = _ref(Call('CardB'));
      final list = ListX([Cond('width < 640 || width >= 1024', a), Cond('width >= 640 && width < 1024', b)]);
      final emitter = Emitter(_page(), tokens);
      final next = emitter.hoistForTest(list, ListX([])).first as ListX;
      final refs = next.items.cast<Cond>().map((c) => c.item as Ref);
      expect(refs.first, same(refs.last));
      final choices = (refs.first.body as Pick).runs;
      expect(choices.map((r) => r.$1), [0, 640, 1024]);
      expect(choices.map((r) => (r.$2 as Call).name), ['CardA', 'CardB', 'CardA']);
    });

    test('merging bands simplifies a guard only when it holds across the entire band', () {
      final emitter = Emitter(_page(), Tokens());
      final ref = _ref(Call('Card'));
      String merged(String test) {
        ListX list(String guard) => ListX([Cond(guard, ref)], flexOrder: const [(0, 0)]);
        final result = emitter.mergeFlexOrderListsForTest([list(test), list('width < 300')], state: false);
        return (result.items.single as Cond).test;
      }

      final upper = emitter.tokens.breakpoint(501);
      expect(merged('width < 640'), '$viewportWidth < $upper');
      expect(merged('width >= 250.5'), contains('250.5'));
      expect(merged('width >= 640 || isDark'), contains('isDark'));
    });

    test('an unknown alternative cannot force two competing fractional forms into one', () {
      final page = _page(
        ranges: [
          {
            'min': 769,
            'minExact': 768.5,
            'style': {'display': 'flex'},
          },
        ],
      );
      expect(page.hasFractionalBands, isTrue);
      final a = _ref(Call('A')), b = _ref(Call('B'));
      final input = ListX([Cond('width >= 768.5 && isVisible || isDark', a), Cond('width < 768.5 && !isDark', b)]);
      final result = Emitter(page, tokens).hoistForTest(input, ListX([])).first as ListX;
      expect((result.items.first as Cond).item, same(a));
      expect((result.items.last as Cond).item, same(b));
    });
  });

  test('an emitter lowered in the opposite policy zone retains its construction policy across bands', () {
    Page page() => _page(
      children: [
        {
          'id': 'description',
          'tag': 'p',
          'style': {'display': 'block', 'width': '220px', 'font-size': '15px', 'line-height': '1.5'},
          'text': {'font-size': '15px', 'line-height': '22.5px'},
          'ranges': [
            {
              'min': 768,
              'text': {'font-size': '17px', 'line-height': '25.5px'},
            },
          ],
          'children': [
            {'text': 'Walk past the station and turn left onto the path along the river to reach the footbridge.'},
          ],
        },
      ],
    );
    String lower(LayoutPolicy construction, LayoutPolicy lowering, {Options options = const Options()}) {
      final emitter = LayoutPolicyConfig.run(construction, () => Emitter(page(), Tokens(), options: options));
      return LayoutPolicyConfig.run(lowering, () {
        emitter.lower();
        return emitter.render();
      });
    }

    const exact = LayoutPolicy.chromeExact, responsive = LayoutPolicy.responsive;
    final reference = lower(exact, exact);
    final growing = lower(responsive, responsive);
    expect(reference, contains('LineBox('));
    expect(growing, isNot(contains('LineBox(')));
    expect(lower(responsive, exact), growing);
    expect(lower(exact, responsive), reference);
    expect(lower(exact, exact, options: const Options(layoutPolicy: responsive)), growing);
    const referenceOnly = Options(referenceOnly: true);
    expect(lower(responsive, responsive, options: referenceOnly), lower(exact, exact, options: referenceOnly));
  });
}
