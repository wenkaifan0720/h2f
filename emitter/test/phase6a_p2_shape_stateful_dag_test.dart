import 'package:h2f/src/code.dart';
import 'package:h2f/src/emitter.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:h2f/src/names.dart';
import 'package:h2f/src/page.dart';
import 'package:test/test.dart';

Page _page({String id = 'dag', List<Map<String, dynamic>> children = const [], List<String> components = const []}) =>
    Page.fromJson({
      'components': {
        for (final name in components)
          name: {
            'props': ['label'],
          },
      },
      'viewport': {'width': 390, 'height': 844},
      'root': {
        'id': 'root',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': children,
      },
    }, id: id);

Map<String, dynamic> _element(String id, String name, {Map<String, Object?>? component}) => {
  'id': id,
  'tag': 'div',
  'attrs': {'class': name},
  if (component != null) 'component': component,
  'style': {'display': 'block'},
};

Ref _ref(String id, X body, {String hint = 'Panel', Call? call, bool extractable = true}) =>
    Ref(body, id: id, hint: hint, forced: false, call: call, extractable: extractable);

Call _label(String text) => Call('Text', pos: [Lit.string(text)]);
Call _column(List<X> children) => Call('Column', named: {'children': ListX(children)});
List<X> _items(X root) => ((root as Call).named['children'] as ListX).items;
Call _toggle(String key, {String? group}) => Call(
  'StateToggle',
  named: {'toggle': Lit.string(key), if (group != null) 'group': Lit.string(group), 'child': _label('Open')},
);

void _checkGraph(PostStateGraphForTest graph) {
  final active = Set<Ref>.identity();
  final roots = [graph.tree, for (final name in graph.definitionNames) graph.definition(name).body];
  walkTree(ListX(roots), (node) {
    if (node is Ref) active.add(node);
    return true;
  });
  expect(graph.registeredRefs, unorderedEquals(active));
  for (final name in graph.definitionNames) {
    final def = graph.definition(name);
    expect(unreachableKeys(def.body, def.subst.keys), isEmpty);
  }
  expect(graph.emitter.verifyIr(), isEmpty);
}

void main() {
  test('generated key renaming preserves host calls, dormant bodies and shared ancestors', () {
    final page = _page();
    final host = Call('_Sk', hostCall: true);
    final generated = Call('_Sk', pos: [const Lit('3')])..sourceNode = page.root;
    final shared = _ref('x', generated);
    final active = _ref('y', generated, call: Call('Slot', named: {'key': generated}));
    final graph = PostStateGraphForTest(
      page,
      ListX([host, shared, active, shared]),
      origins: {shared: page.root, active: page.root},
    )..keyBoundaries();
    final items = (graph.tree as ListX).items;
    final next = items[1] as Ref;
    final slot = items[2] as Ref;
    expect(items.first, same(host));
    expect(next, same(items.last));
    expect(next, isNot(same(shared)));
    expect((next.body as Call).name, '_Sk2');
    expect((next.body as Call).sourceNode, same(page.root));
    expect(slot.call!.named['key'], same(next.body));
    expect(slot.body, same(generated));
    expect(graph.originOf(next), same(page.root));
    expect(graph.originOf(slot), same(page.root));
    expect(shared.body, same(generated));
    expect(active.call!.named['key'], same(generated));
  });

  test('builder conversion copies a shared owner once and preserves unrelated uses', () {
    final page = _page();
    final read = Call(
      'context.state',
      pos: [
        const Lit('0'),
        MapX([':hover'], [const Lit('1')]),
      ],
    );
    final child = Call('SizedBox', named: {'width': read});
    final owner = Call('StateOwner', named: {'child': child}, ctorConst: false)
      ..why = 'hover'
      ..sourceNode = page.root;
    final shared = _ref('anonymous', owner, extractable: false);
    final other = _ref('other', _label('Other'), extractable: false);
    final graph = PostStateGraphForTest(page, _column([shared, owner, other, shared]), origins: {shared: page.root})
      ..extractWidgets();
    final items = _items(graph.tree);
    final next = items.first as Ref;
    final mapped = next.body as Call;
    expect(next, same(items.last));
    expect(mapped, same(items[1]));
    expect(items[2], same(other));
    expect(mapped.named.containsKey('child'), isFalse);
    expect((mapped.named['builder'] as Fn).body, same(child));
    expect(mapped.why, 'hover');
    expect(mapped.ctorConst, isFalse);
    expect(mapped.sourceNode, same(page.root));
    expect(graph.originOf(next), same(page.root));
    expect(shared.body, same(owner));
    expect(owner.named, {'child': child});
    _checkGraph(graph);
  });

  test('the extraction sweep retains established calls and restores only dangling ones', () {
    final page = _page();
    final dormant = _label('Unreachable');
    final active = Call('_Existing');
    final use = _ref('active', dormant, call: active);
    final fallback = _label('Fallback');
    final missing = Call('_Missing');
    final dropped = _ref('dangling', fallback, call: missing);
    final graph = PostStateGraphForTest(
      page,
      _column([use, dropped, dropped, use]),
      origins: {use: page.root, dropped: page.root},
      defs: [IrDef('_Existing', _label('Existing'))],
    )..extractWidgets();
    final items = _items(graph.tree);
    final restored = items[1] as Ref;
    expect(items.first, same(use));
    expect(items.last, same(use));
    expect(use.call, same(active));
    expect(restored, same(items[2]));
    expect(restored.body, same(fallback));
    expect(restored.call, isNull);
    expect(graph.originOf(restored), same(page.root));
    expect(dropped.call, same(missing));
    expect(graph.definitionNames, ['_Existing']);
    _checkGraph(graph);
  });

  test('nested calls share a single inner definition and retain live binding keys', () {
    final page = _page(
      children: [
        for (final i in [0, 1]) ...[_element('p$i', 'panel'), _element('b$i', 'badge')],
      ],
    );
    final inner = [
      for (final i in [0, 1]) _ref('b$i', _label('Badge $i'), hint: 'Badge'),
    ];
    final outer = [
      for (final i in [0, 1]) _ref('p$i', _column([inner[i], _label('Header $i')])),
    ];
    final graph = PostStateGraphForTest(page, _column([outer.first, outer.last, outer.first]))..extractWidgets();
    final items = _items(graph.tree);
    final first = items.first as Ref;
    expect(items.last, same(first));
    expect(first.call?.name, '_Panel');
    expect((items[1] as Ref).call?.name, '_Panel');
    final panel = graph.definition('_Panel');
    final badge = _items(panel.body).first as Ref;
    expect(badge.call?.name, '_Badge');
    expect(panel.subst, isNotEmpty);
    expect(graph.originOf(badge)?.id, 'b0');
    expect(graph.originOf(first)?.id, 'p0');
    expect(first.body, same(outer.first.body));
    for (final r in [...inner, ...outer]) {
      expect(r.call, isNull);
    }
    expect(graph.definitionNames, unorderedEquals(['_Panel', '_Badge']));
    _checkGraph(graph);
  });

  test('rolling back a parent with a captured guard reactivates its inner calls', () {
    final page = _page(
      children: [
        for (final i in [0, 1]) ...[_element('p$i', 'panel'), _element('b$i', 'badge')],
      ],
    );
    final children = [
      for (final i in [0, 1]) _ref('b$i', _label('Badge $i'), hint: 'Badge'),
    ];
    final parents = [
      for (final i in [0, 1])
        _ref('p$i', _column([Cond(const BoolParamTest('visible'), children[i]), _label('Details $i')])),
    ];
    final original = _column([parents.first, parents.last, parents.first]);
    final graph = PostStateGraphForTest(page, Fn('visible', original))..extractWidgets();
    final items = _items((graph.tree as Fn).body);
    expect(items.first, same(items.last));
    expect(graph.definitionNames, ['_Badge']);
    for (final i in [0, 1]) {
      final restored = items[i] as Ref;
      expect(restored.call, isNull);
      expect(graph.originOf(restored)?.id, parents[i].id);
      final inner = (_items(restored.body).first as Cond).item as Ref;
      expect(inner.call?.name, '_Badge');
      expect(inner.call!.named.values.single.render(), "'Badge $i'");
      expect(children[i].call, isNull);
      expect(parents[i].call, isNull);
      expect((_items(parents[i].body).first as Cond).item, same(children[i]));
    }
    _checkGraph(graph);
  });

  test('an attribute join does not change the same element outside the joined panels', () {
    final page = _page(
      children: [
        for (final i in [0, 1])
          {
            ..._element('p$i', 'panel'),
            'attrs': {'class': 'panel', 'aria-selected': '${i == 0}'},
          },
        _element('a', 'content'),
        _element('b', 'content'),
      ],
    );
    final a = _ref('a', _column([_label('Name'), _label('Extra')]), extractable: false);
    final b = _ref('b', _column([_label('Name'), Call('SizedBox')]), extractable: false);
    final first = _ref('p0', _column([a, _label('Same')]));
    final second = _ref('p1', _column([b, _label('Same')]));
    final graph = PostStateGraphForTest(page, _column([first, second, a, a]))..extractWidgets();
    final items = _items(graph.tree);
    expect(graph.definitionNames, ['_Panel']);
    expect(graph.definition('_Panel').params, contains(('selected', 'bool')));
    expect(items[2], same(a));
    expect(items[3], same(a));
    expect(graph.originOf(a)?.id, 'a');
    expect(_items(a.body).whereType<Sel>(), isEmpty);
    _checkGraph(graph);
  });

  test('a component-only condition cannot escape through a shared nested ref', () {
    final page = _page(
      children: [
        for (final i in [0, 1])
          _element(
            'p$i',
            'panel',
            component: {
              'name': 'Panel',
              'props': {'expanded': i == 0},
            },
          ),
        _element('a', 'content'),
        _element('b', 'content'),
      ],
    );
    final a = _ref('a', _column([_label('Name'), _label('Extra')]), extractable: false);
    final b = _ref('b', _column([_label('Name')]), extractable: false);
    final first = _ref('p0', _column([a, _label('More')]));
    final second = _ref('p1', _column([b, _label('Less')]));
    final graph = PostStateGraphForTest(page, _column([first, second, a, a]))..extractWidgets();
    final items = _items(graph.tree);
    expect(graph.definitionNames, ['_Panel']);
    expect(graph.definition('_Panel').params, contains(('expanded', 'bool')));
    expect(items[2], same(a));
    expect(items[3], same(a));
    expect(graph.originOf(a)?.id, 'a');
    expect(_items(a.body).whereType<Cond>(), isEmpty);
    _checkGraph(graph);
  });

  for (final count in [1, 7]) {
    test('optional JSX slot with $count varying labels commits or restores the entire group', () {
      final page = _page(
        children: [
          for (final i in [0, 1]) _element('p$i', 'panel', component: {'name': 'Panel'}),
          _element('icon', 'icon', component: {'slot': 'trailing'}),
        ],
      );
      final slot = _ref('icon', _label('Icon'), extractable: false);
      final originals = [
        for (final i in [0, 1])
          _ref('p$i', _column([for (var j = 0; j < count; j++) _label('Item $i-$j'), if (i == 0) slot])),
      ];
      final tree = _column([...originals, originals.first]);
      final graph = PostStateGraphForTest(page, tree)..extractWidgets();
      final items = _items(graph.tree);
      expect(items.first, same(items.last));
      if (count == 1) {
        final use = items.first as Ref;
        expect(use.call?.named['trailing'], same(slot));
        expect((items[1] as Ref).call!.named.containsKey('trailing'), isFalse);
        final def = graph.definition(use.call!.name);
        expect(def.params, contains(('trailing', 'Widget?')));
        expect(def.subst.containsKey(slot), isTrue);
      } else {
        expect(graph.definitionNames, isEmpty);
        expect(graph.tree, same(tree));
        expect(items.first, same(originals.first));
        expect(items[1], same(originals.last));
        expect(graph.tree.render(), isNot(contains('trailing')));
      }
      for (final r in originals) {
        expect(r.call, isNull);
        expect(_items(r.body).whereType<Cond>(), isEmpty);
      }
      _checkGraph(graph);
    });
  }

  for (final grouped in [false, true]) {
    for (final fuel in [0, 200000]) {
      test('local ${grouped ? 'group' : 'disclosure'} is atomic at fuel $fuel', () {
        final page = _page();
        final group = grouped ? 'tabs' : null;
        final toggles = grouped
            ? [_toggle('first:checked', group: group), _toggle('second:checked', group: group)]
            : [_toggle('details:open')];
        final home = _ref('home', _column(toggles));
        final parent = _ref('holder', _column([home, home]), extractable: false);
        final graph =
            PostStateGraphForTest(
              page,
              _column([parent, parent]),
              options: Options(rewriteFuel: fuel),
              origins: {parent: page.root, home: page.root},
            )..lowerHomes(
              groups: {
                if (group != null) group: ['first:checked', 'second:checked'],
              },
            );
        final parents = _items(graph.tree);
        final holder = parents.first as Ref;
        expect(parents.last, same(holder));
        final uses = _items(holder.body);
        final next = uses.first as Ref;
        expect(uses.last, same(next));
        expect(home.call, isNull);
        expect(_items(parent.body).first, same(home));
        if (fuel == 0) {
          expect(next, same(home));
          expect(holder, same(parent));
          expect(graph.definitionNames, isEmpty);
        } else {
          expect(next.call?.name, '_Panel');
          expect(next.body, same(home.body));
          expect(graph.originOf(next), same(page.root));
          expect(graph.originOf(holder), same(page.root));
          final def = graph.definition('_Panel');
          expect(def.body.render(), contains('setState'));
          expect(def.body.render(), isNot(contains('StateToggle')));
          _checkGraph(graph);
        }
      });
    }
  }

  test('stripping consumed disclosure IDs edits only active calls and protects owner bindings', () {
    final page = _page();
    final call = Call('_Disclosure', named: {'id': Lit.string('faq'), 'title': Lit.string('More')})
      ..sourceNode = page.root;
    final use = _ref('site', _label('Dormant'), call: call);
    final title = Lit.string('Title');
    final graph = PostStateGraphForTest(
      page,
      _column([use, use]),
      origins: {use: page.root},
      defs: [
        IrDef(
          '_Disclosure',
          _column([
            _toggle('template:open'),
            Call('Text', pos: [title]),
          ]),
          params: const [('id', 'String'), ('title', 'String')],
          owners: const {'template': 'id'},
          subst: {title: const Param('title')},
        ),
      ],
    )..lowerHomes();
    final items = _items(graph.tree);
    final mapped = items.first as Ref;
    expect(mapped, same(items.last));
    expect(mapped.body, same(use.body));
    expect(mapped.call!.named.keys, ['title']);
    expect(mapped.call!.sourceNode, same(page.root));
    expect(graph.originOf(mapped), same(page.root));
    expect(graph.definition('_Disclosure').subst.keys.single, same(title));
    expect(use.call, same(call));
    expect(call.named.keys, ['id', 'title']);
    _checkGraph(graph);
  });

  test('a parameterized row and its caller share only references with the same bindings', () {
    final page = _page();
    final width = Call(
      'context.state',
      pos: [
        const Lit('1'),
        MapX(['scheme:dark'], [const Lit('2')]),
      ],
      ctorConst: false,
    );
    final inner = _ref('cell', Call('SizedBox', named: {'width': width}));
    final unbound = _ref('label', _label('Common'));
    final row = _column([inner, inner, unbound]);
    final graph = PostStateGraphForTest(
      page,
      _column([
        Call('_Row', named: {'width': const Lit('3')}),
        Call('_Card'),
        inner,
      ]),
      origins: {inner: page.root, unbound: page.root},
      defs: [
        IrDef('_Row', row, params: const [('width', 'double')], subst: {width: const Param('width')}),
        IrDef('_Card', row),
      ],
    )..extractWidgets();
    final bound = _items(graph.definition('_Row').body);
    final plain = _items(graph.definition('_Card').body);
    expect(bound[0], same(bound[1]));
    expect(plain[0], same(plain[1]));
    expect(bound.first, isNot(same(plain.first)));
    expect(plain.first, same(_items(graph.tree).last));
    expect(bound.last, same(plain.last));
    expect(graph.originOf(bound.first as Ref), same(page.root));
    expect(graph.originOf(plain.first as Ref), same(page.root));
    graph.lowerCssStates();
    final def = graph.definition('_Row');
    expect(def.subst.keys.single, same(width));
    expect(((_items(def.body).first as Ref).body as Call).named['width'], same(width));
    _checkGraph(graph);
  });

  test('distributing state maps preserves the original extracted call and its provenance', () {
    final page = _page();
    final maps = Sel(
      '',
      const Lit('true'),
      MapX(['scheme:dark'], [const Lit('1')]),
      MapX(['scheme:dark'], [const Lit('2')]),
    );
    final read = Call('context.state', pos: [const Lit('0'), maps], ctorConst: false);
    final call = Call('SizedBox', named: {'width': read});
    final dormant = _label('Dormant');
    final original = _ref('use', dormant, call: call);
    final graph = PostStateGraphForTest(page, _column([original, original]), origins: {original: page.root})
      ..lowerCssStates();
    final items = _items(graph.tree);
    final updated = items.first as Ref;
    expect(updated, same(items.last));
    expect(updated, isNot(same(original)));
    expect(updated.call!.named['width'], isNot(same(read)));
    expect(updated.body, same(dormant));
    expect(graph.originOf(updated), same(page.root));
    expect(original.call, same(call));
    expect(call.named['width'], same(read));
    expect(read.pos.last, same(maps));
    _checkGraph(graph);
  });

  test('depth splitting leaves a shared substitution key opaque in its own definition', () {
    final page = _page();
    X body = _label('Deep');
    for (var i = 0; i < 26; i++) {
      body = Call('Center', named: {'child': body});
    }
    final shared = _ref('deep', body);
    final graph = PostStateGraphForTest(
      page,
      _column([shared, shared]),
      origins: {shared: page.root},
      defs: [
        IrDef('_Host', shared, params: const [('content', 'Widget')], subst: {shared: const Param('content')}),
      ],
    )..splitBuilds(20);
    final items = _items(graph.tree);
    final split = items.first as Ref;
    expect(split, same(items.last));
    expect(split.body.render(), contains('_Section('));
    expect(graph.originOf(split), same(page.root));
    expect(graph.definition('_Host').body, same(shared));
    expect(graph.definition('_Host').subst.keys.single, same(shared));
    expect(shared.body, same(body));
    expect(body.render(), isNot(contains('_Section(')));
    _checkGraph(graph);
  });

  test('an unpromoted JSX frame leaves the original layout and bound token intact', () {
    final page = _page(
      components: ['CardTitle', 'TitleBody'],
      children: [
        _element(
          'header',
          'header',
          component: {
            'name': 'CardTitle',
            'bind': {'style.color': 'color'},
            'frames': [
              {'name': 'CardTitle'},
              {'name': 'TitleBody'},
            ],
          },
        ),
      ],
    );
    final token = Tok(Tokens(), 't', Call('TextStyle', named: {'color': const Lit('Colors.red')}));
    final body = Call('Text', pos: [Lit.string('Title')], named: {'style': token});
    final ref = _ref('header', body, hint: 'CardTitle');
    final tree = _column([ref, ref]);
    final origin = page.root.elementKids.single;
    final graph = PostStateGraphForTest(page, tree, origins: {ref: origin});
    final other = PostStateGraphForTest(_page(id: 'other'), _label('Elsewhere'));
    expect(CrossScreenFactorer.factor([graph.emitter, other.emitter], DartNames(), null), isNull);
    expect(graph.tree, same(tree));
    expect(ref.body, same(body));
    expect(body.named['style'], same(token));
    expect(graph.originOf(ref), same(origin));
    _checkGraph(graph);
  });

  test('cross-screen promotion retires nested frames without mutating either layout', () {
    final graphs = <PostStateGraphForTest>[];
    final originals = <Ref>[];
    for (final id in ['alpha', 'beta']) {
      final page = _page(
        id: id,
        components: ['StatusBadge', 'BadgeBody'],
        children: [
          _element(
            'badge',
            'badge',
            component: {
              'name': 'StatusBadge',
              'props': {'label': id},
              'frames': [
                {'name': 'StatusBadge'},
                {
                  'name': 'BadgeBody',
                  'props': {'label': id},
                },
              ],
            },
          ),
        ],
      );
      final outer = _ref('badge', _column([_label(id), _label('Status')]), hint: 'StatusBadge');
      originals.add(outer);
      graphs.add(PostStateGraphForTest(page, _column([outer, outer]), origins: {outer: page.root.elementKids.single}));
    }
    final result = CrossScreenFactorer.factor([for (final g in graphs) g.emitter], DartNames(), null);
    expect(result?.componentCount, 2);
    for (final (i, graph) in graphs.indexed) {
      final items = _items(graph.tree);
      final promoted = items.first as Ref;
      expect(promoted, same(items.last));
      expect(promoted.call, isNull);
      expect(promoted.extractable, isFalse);
      expect((promoted.body as Call).name, 'StatusBadge');
      expect(graph.originOf(promoted)?.component?.name, 'StatusBadge');
      expect(originals[i].extractable, isTrue);
      expect((originals[i].body as Call).name, 'Column');
      expect(originals[i].call, isNull);
      expect(graph.registeredRefs, [promoted]);
      _checkGraph(graph);
    }
  });
}
