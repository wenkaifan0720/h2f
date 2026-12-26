import 'package:h2f/src/code.dart';
import 'package:h2f/src/emitter.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:h2f/src/page.dart';
import 'package:test/test.dart';

final _page = Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'root': {
    'id': 'root',
    'tag': 'body',
    'style': {'display': 'block'},
    'children': [],
  },
}, id: 'contracts');

Ref _ref(X body, {Call? call}) => Ref(body, call: call, hint: 'example', forced: false);
Call _text(X value) => Call('Text', pos: [value]);
Call _column(List<X> items) => Call('Column', named: {'children': ListX(items)});

IrDef _label({bool extra = false}) {
  final slot = Lit.string('placeholder');
  return IrDef(
    '_Label',
    _text(slot),
    params: [('label', 'String'), if (extra) ('extra', 'String')],
    subst: {slot: const Param('label')},
  );
}

PostStateGraphForTest _caller(X body, Map<X, X> bindings, IrDef target) => PostStateGraphForTest(
  _page,
  Call('_Owner', named: {'flag': const Lit('true'), 'a': Lit.string('A'), 'b': Lit.string('B')}),
  defs: [
    IrDef('_Owner', body, params: const [('flag', 'bool'), ('a', 'String'), ('b', 'String')], subst: bindings),
    target,
  ],
);

IrDef _card(String name) {
  final key = Lit.string('label');
  // A two-member unification requires at least eight widget calls.
  return IrDef(
    name,
    _column([_text(key), _text(Lit.string(name)), for (var i = 0; i < 5; i++) _text(Lit.string('row $i'))]),
    params: const [('label', 'String')],
    subst: {key: const Param('label')},
  );
}

Call _cardCall(String name) => Call(name, named: {'label': Lit.string('caption')});

PostStateGraphForTest _cards({bool protectedCall = false, bool missingKey = false}) {
  final use = _ref(Call('Template'), call: _cardCall('_Second')..why = 'source');
  final slot = Lit.string('bound');
  final sibling = _cardCall('_Second');
  final owner = IrDef(
    '_Sibling',
    _column([_text(slot), sibling]),
    params: [('caption', 'String'), if (protectedCall) ('content', 'Widget')],
    subst: {
      (missingKey ? Lit.string('bound') : slot): const Param('caption'),
      if (protectedCall) sibling: const Param('content'),
    },
  );
  return PostStateGraphForTest(
      _page,
      _column([
        _cardCall('_First'),
        use,
        use,
        for (var i = 0; i < 2; i++)
          Call('_Sibling', named: {'caption': Lit.string('title'), if (protectedCall) 'content': Call('Placeholder')}),
      ]),
      defs: [_card('_First'), _card('_Second'), owner],
      origins: {use: _page.root},
    )
    ..addData('_items', 'Widget', List.unmodifiable([_cardCall('_Second')]))
    ..addTone('_theme', RecordX([('child', _cardCall('_Second'))]))
    ..addAnimation('_Fade', _ref(_cardCall('_Second')));
}

List<X> _roots(PostStateGraphForTest graph) => [
  graph.tree,
  for (final name in graph.definitionNames) graph.definition(name).body,
  ...graph.repeatData.values.expand((rows) => rows),
  ...graph.tones.values,
  ...graph.animationBodies.values,
];

// Ask the normal allocator for the same name that unification would reserve.
String? _textTokenName(PostStateGraphForTest graph) {
  final tokens = graph.emitter.tokens;
  final token = Tok(tokens, 'c', const Lit('Color(0xFF112233)'), use: 'text');
  tokens
    ..count(token)
    ..frozen = true;
  return tokens.nameOf(token);
}

void main() {
  group('witnessed inlining', () {
    for (final on in [true, false]) {
      test('known flag=$on retires only the unreachable argument arm', () {
        const flag = Param('flag');
        final a = Lit.string('first'), b = Lit.string('second');
        final call = Call('_Label', named: {'label': Sel('', flag, a, b)});
        final ref = _ref(Call('Dormant'), call: call);
        final other = _text(Lit.string('other'));
        final root = Sel('', flag, on ? ref : other, on ? other : ref);
        final graph = _caller(root, {a: const Param('a'), b: const Param('b')}, _label());
        final snapshot = IrGraphFingerprint.capture([root]);
        graph.inlineDefs();
        expect(graph.definitionNames, ['_Owner']);
        final owner = graph.definition('_Owner');
        final folded = owner.body as Sel;
        final inlined = (on ? folded.on : folded.off) as Ref;
        expect(inlined.call, isNull);
        expect((inlined.body as Call).pos.single, same(on ? a : b));
        expect(owner.subst.keys.single, same(on ? a : b));
        expect(owner.subst.values.single, same(on ? const Param('a') : const Param('b')));
        expect(ref.call, same(call));
        snapshot.verifyUnchanged();
        expect(graph.emitter.verifyIr(), isEmpty);
      });
    }

    test('an unused declared parameter can retire a key, a shared live use retains it', () {
      final a = Lit.string('live'), b = Lit.string('unused');
      final call = Call('_Label', named: {'label': a, 'extra': Sel('', const Param('flag'), a, b)});
      final graph = _caller(call, {a: const Param('a'), b: const Param('b')}, _label(extra: true))..inlineDefs();
      final owner = graph.definition('_Owner');
      expect(graph.definitionNames, ['_Owner']);
      expect(owner.subst.keys.single, same(a));
      expect((owner.body as Call).pos.single, same(a));
      expect(graph.emitter.verifyIr(), isEmpty);
    });

    test('a bound predicate is not part of the dead arm', () {
      final key = Lit('false'), a = Lit.string('keep'), b = Lit.string('drop');
      final call = Call('_Label', named: {'label': Sel('', key, a, b)});
      final root = Sel('', const Param('flag'), _ref(Call('Dormant'), call: call), Call('Placeholder'));
      final graph = _caller(root, {key: const Param('flag'), a: const Param('a'), b: const Param('b')}, _label());
      final before = graph.definition('_Owner');
      final snapshot = IrGraphFingerprint.capture([root], subst: before.subst);
      graph.inlineDefs();
      expect(graph.definitionNames, ['_Owner', '_Label']);
      expect(graph.definition('_Owner').body, same(root));
      snapshot.verifyUnchanged();
      expect(graph.emitter.verifyIr(), isEmpty);
    });

    test('an unused argument cannot witness the same key lost from a used record', () {
      final slot = Lit.string('label'), alias = Lit.string('alias');
      final target = IrDef(
        '_Row',
        _text(slot),
        params: const [('data', '({String label, String other})'), ('unused', 'String')],
        subst: {slot: const Param('data.label')},
      );
      final call = Call(
        '_Row',
        named: {
          'data': RecordX([('label', Lit.string('shown')), ('other', alias)]),
          'unused': alias,
        },
      );
      final graph = _caller(call, {alias: const Param('b')}, target)..inlineDefs();
      expect(graph.definitionNames, ['_Owner', '_Row']);
      expect(graph.definition('_Owner').body, same(call));
      expect(graph.definition('_Owner').subst.keys.single, same(alias));
      expect(graph.emitter.verifyIr(), isEmpty);
    });

    test('a direct guard read prevents an unused-parameter witness', () {
      final arg = Lit.string('live');
      final target = IrDef(
        '_Guarded',
        _column([Cond(const RawTest('name.isNotEmpty'), Call('Placeholder'))]),
        params: const [('name', 'String')],
      );
      final call = Call('_Guarded', named: {'name': arg});
      final graph = _caller(call, {arg: const Param('a')}, target)..inlineDefs();
      expect(graph.definitionNames, ['_Owner', '_Guarded']);
      expect(graph.definition('_Owner').body, same(call));
      expect(graph.definition('_Owner').subst.keys.single, same(arg));
      expect(graph.emitter.verifyIr(), isEmpty);
    });

    for (final missing in [false, true]) {
      test(
        missing ? 'missing parameter path declines the inline' : 'projecting a record cannot consume its other fields',
        () {
          final slot = Lit.string('slot'), a = Lit.string('first'), b = Lit.string('second');
          final target = IrDef(
            '_RecordLabel',
            _ref(_text(slot)),
            params: const [('data', '({String first, String second})')],
            subst: {slot: Param(missing ? 'data.absent' : 'data.first')},
          );
          final call = Call(
            '_RecordLabel',
            named: {
              'data': RecordX([('first', a), ('second', b)]),
            },
          );
          final graph = _caller(call, {a: const Param('a'), b: const Param('b')}, target);
          final owner = graph.definition('_Owner');
          final snapshot = IrGraphFingerprint.capture([call, target.body], subst: owner.subst);
          graph.inlineDefs();
          expect(graph.definitionNames, ['_Owner', '_RecordLabel']);
          expect(graph.definition('_Owner').body, same(call));
          expect(owner.subst.keys, unorderedEquals([a, b]));
          snapshot.verifyUnchanged();
          expect(graph.emitter.verifyIr(), isEmpty);
        },
      );
    }

    test('a call below a shared ancestor cannot specialize to the first incoming branch', () {
      const flag = Param('flag');
      final arg = Sel('', flag, Lit.string('yes'), Lit.string('no'));
      final ref = _ref(Call('Dormant'), call: Call('_Label', named: {'label': arg}));
      final shared = _ref(Call('Center', named: {'child': ref}));
      final root = Sel('', flag, Call('Left', pos: [shared]), Call('Right', pos: [shared]));
      final graph = PostStateGraphForTest(_page, root, defs: [_label()], origins: {ref: _page.root});
      final snapshot = IrGraphFingerprint.capture([root]);
      graph.inlineDefs();
      expect(graph.definitionNames, isEmpty);
      final result = graph.tree as Sel;
      final parent = (result.on as Call).pos.single as Ref;
      expect((result.off as Call).pos.single, same(parent));
      final use = (parent.body as Call).named['child']! as Ref;
      expect(use.call, isNull);
      expect((use.body as Call).pos.single, same(arg));
      expect(graph.originOf(use), same(_page.root));
      snapshot.verifyUnchanged();
      expect(graph.emitter.verifyIr(), isEmpty);
    });

    for (final closure in [false, true]) {
      test('shared ancestor protects descendant ${closure ? 'closure' : 'responsive'} calls', () {
        final use = _ref(Call('Dormant'), call: Call('_Child'));
        final shared = _ref(Call('Center', named: {'child': closure ? Fn('value', use) : use}));
        final root = closure ? ListX([Fn('a', shared), Fn('b', shared)]) : ListX([shared, shared]);
        final child = closure ? Call('Placeholder') : Pick([(0, Call('Narrow')), (600, Call('Wide'))], Tokens());
        final graph = PostStateGraphForTest(_page, root, defs: [IrDef('_Child', child)]);
        final snapshot = IrGraphFingerprint.capture([root, child]);
        graph.inlineDefs();
        expect(graph.definitionNames, ['_Child']);
        expect(graph.tree, same(root));
        snapshot.verifyUnchanged();
        expect(graph.emitter.verifyIr(), isEmpty);
      });
    }

    test('a descendant also reachable through a protected ancestor keeps its definition', () {
      final shared = _ref(Call('Dormant'), call: Call('_Child'));
      final slot = _ref(Call('Center', named: {'child': shared}));
      final body = _column([shared, slot]);
      final graph = PostStateGraphForTest(
        _page,
        Call('_Owner', named: {'show': const Lit('true'), 'child': Call('Placeholder')}),
        defs: [
          IrDef(
            '_Owner',
            body,
            params: const [('show', 'bool'), ('child', 'Widget')],
            subst: {slot: const Param('child')},
          ),
          IrDef('_Child', Call('Placeholder')),
        ],
      );
      final snapshot = IrGraphFingerprint.capture(_roots(graph), subst: graph.definition('_Owner').subst);
      graph.inlineDefs();
      expect(graph.definitionNames, ['_Owner', '_Child']);
      expect(graph.definition('_Owner').body, same(body));
      snapshot.verifyUnchanged();
      expect(graph.emitter.verifyIr(), isEmpty);
    });
  });

  group('atomic unification', () {
    test('publishes one schema and rewrites all call sites without mutating retained inputs', () {
      final graph = _cards();
      final before = graph.definition('_First');
      final sibling = graph.definition('_Sibling');
      final snapshot = IrGraphFingerprint.capture(_roots(graph), subst: before.subst);
      final original = ((graph.tree as Call).named['children'] as ListX).items[1] as Ref;
      expect(graph.emitter.verifyIr(), isEmpty);
      graph.unifyDefs();

      expect(graph.definitionNames, ['_First', '_Sibling']);
      final unified = graph.definition('_First');
      expect(unified.subst, isEmpty);
      expect(unified.params, [('label', 'String'), ('text', 'String')]);
      expect(unified.body.render(unified.context), contains('Text(label)'));
      expect(unified.body.render(unified.context), contains('Text(text)'));
      final nextSibling = graph.definition('_Sibling');
      expect(nextSibling.body, isNot(same(sibling.body)));
      expect(nextSibling.subst.keys.single, same(sibling.subst.keys.single));
      expect(unreachableKeys(nextSibling.body, nextSibling.subst.keys), isEmpty);
      final items = ((graph.tree as Call).named['children'] as ListX).items;
      final use = items[1] as Ref;
      expect(items[2], same(use));
      expect(use.body, same(original.body));
      expect(use.call!.why, 'source');
      expect(graph.originOf(use), same(_page.root));
      expect(graph.repeatData.keys, ['_items']);
      expect(graph.tones.keys, ['_theme']);
      expect(graph.animationBodies.keys, ['_Fade']);
      final sites = [
        items.first,
        use,
        nextSibling.body,
        graph.repeatData['_items']!.single,
        graph.tones['_theme']!,
        graph.animationBodies['_Fade']!,
      ];
      for (final (i, site) in sites.indexed) {
        final calls = <Call>[];
        walkTree(site, (node) {
          if (node is Call && node.name == '_First') calls.add(node);
          return true;
        });
        expect(calls, hasLength(1), reason: 'site $i');
        expect((calls.single.named['text'] as Lit).stringValue, i == 0 ? '_First' : '_Second');
        expect((calls.single.named['label'] as Lit).stringValue, 'caption');
      }
      for (final root in _roots(graph)) {
        expect(anyInTree(root, (x) => x is Call && x.name == '_Second'), isFalse);
      }
      expect(graph.emitter.verifyIr(), isEmpty);
      expect(before.params, [('label', 'String')]);
      snapshot.verifyUnchanged();
      expect(_textTokenName(graph), isNot('text'));
    });

    test('stateful survivors keep their fields and get distinct keys for each former class', () {
      const names = ['_One', '_Two', '_Three'];
      final graph = PostStateGraphForTest(
        _page,
        ListX([for (final name in names) Call(name)]),
        defs: [
          for (final name in names)
            IrDef(name, Sel('', const Param('_hovered'), _text(Lit.string(name)), Call('Placeholder'))),
        ],
      );
      names.forEach(graph.addHoverState);
      graph.unifyDefs();
      expect(graph.definitionNames, ['_One']);
      final survivor = graph.definition('_One');
      expect(survivor.fields, contains(('_hovered', 'bool')));
      expect(survivor.body.render(), contains('widget.text'));
      final calls = (graph.tree as ListX).items.cast<Call>();
      expect(calls.map((c) => c.name).toSet(), {'_One'});
      expect(calls.map((c) => c.named['key']!.render()).toSet(), hasLength(3));
      expect(calls.map((c) => (c.named['text'] as Lit).stringValue), names);
      expect(graph.emitter.verifyIr(), isEmpty);
    });

    test('a positional call in a tone record cannot be left behind', () {
      final graph = _cards()
        ..addTone(
          '_other',
          RecordX([
            ('child', Call('_Second', pos: [Lit.string('bad')])),
          ]),
        );
      final roots = _roots(graph);
      final before = graph.definition('_First');
      final snapshot = IrGraphFingerprint.capture(roots, subst: before.subst);
      graph.unifyDefs();
      expect(_roots(graph), orderedEquals(roots));
      expect(graph.definition('_First').params, same(before.params));
      expect(_textTokenName(graph), 'text');
      snapshot.verifyUnchanged();
    });

    test('an unrewritable edge in a later group also rolls back the first group and cleanup', () {
      final protected = Call('_End');
      final inner = _column([
        _cardCall('_First'),
        _cardCall('_Second'),
        Call('_Start'),
        Call('_Middle'),
        Call('_End'),
        Call('_Outer', named: {'child': Call('Placeholder')}),
      ]);
      final tree = Call('Opacity', named: {'opacity': const Lit('1'), 'child': inner});
      final graph = PostStateGraphForTest(
        _page,
        tree,
        defs: [
          _card('_First'),
          _card('_Second'),
          for (final name in ['_Start', '_Middle', '_End'])
            IrDef(name, Call('Center', named: {'child': _text(Lit.string(name))})),
          IrDef('_Outer', protected, params: const [('child', 'Widget')], subst: {protected: const Param('child')}),
        ],
      );
      final roots = _roots(graph);
      final before = graph.definition('_First');
      final snapshot = IrGraphFingerprint.capture(roots, subst: before.subst);
      graph.unifyDefs();
      expect(_roots(graph), orderedEquals(roots));
      expect(graph.definition('_First').params, same(before.params));
      expect(before.params, [('label', 'String')]);
      expect(graph.definition('_Outer').subst.keys.single, same(protected));
      expect(_textTokenName(graph), 'text');
      expect(graph.emitter.verifyIr(), isEmpty);
      snapshot.verifyUnchanged();
    });

    for (final missing in [false, true]) {
      test(
        missing ? 'rejects an invalid input binding' : 'an opaque use of a removed member rejects the entire plan',
        () {
          final graph = _cards(protectedCall: !missing, missingKey: missing);
          final names = graph.definitionNames;
          final roots = _roots(graph);
          final origins = graph.originCount;
          final defs = [for (final name in names) graph.definition(name)];
          final params = [for (final d in defs) d.params.toList()];
          final snapshots = [
            IrGraphFingerprint.capture(roots),
            for (final d in defs) IrGraphFingerprint.capture([d.body], subst: d.subst),
          ];
          final violations = graph.emitter.verifyIr().map((v) => v.toString()).toList();
          expect(violations, missing ? isNotEmpty : isEmpty);
          graph.unifyDefs();

          expect(graph.definitionNames, names);
          expect(graph.originCount, origins);
          expect(graph.repeatData.keys, ['_items']);
          expect(graph.tones.keys, ['_theme']);
          expect(graph.animationBodies.keys, ['_Fade']);
          expect(_roots(graph), orderedEquals(roots));
          for (final (i, d) in defs.indexed) {
            final next = graph.definition(d.name);
            expect(next.params, params[i]);
            expect(next.params, same(d.params));
            expect(next.subst, same(d.subst));
            expect(next.body, same(d.body));
          }
          for (final snapshot in snapshots) {
            snapshot.verifyUnchanged();
          }
          expect(graph.emitter.verifyIr().map((v) => v.toString()), violations);
          expect(_textTokenName(graph), 'text');
        },
      );
    }
  });

  group('owner-local state pruning', () {
    for (final reverse in [false, true]) {
      test('only one owner of a shared wrapper reads _hovered (reverse=$reverse)', () {
        final predicate = Lit('true');
        final child = Sel('', predicate, _text(Lit.string('_hovered')), _text(Lit.string('idle')));
        final wrapper = _ref(
          Call(
            'MouseRegion',
            named: {'onEnter': const Lit('(_) => setState(() => _hovered = true)', k: false), 'child': child},
          ),
        );
        final defs = [
          IrDef('_Dead', wrapper),
          IrDef('_Live', wrapper, subst: {predicate: const Param('_hovered')}),
        ];
        final graph =
            PostStateGraphForTest(
                _page,
                _column([Call('_Dead'), Call('_Live')]),
                defs: reverse ? defs.reversed.toList() : defs,
                origins: {wrapper: _page.root},
              )
              ..addHoverState('_Dead')
              ..addHoverState('_Live');
        final snapshot = IrGraphFingerprint.capture([wrapper]);
        graph.prune();
        final dead = graph.definition('_Dead'), live = graph.definition('_Live');
        expect(dead.fields, isEmpty);
        expect((dead.body as Ref).body, same(child.on));
        expect(graph.originOf(dead.body as Ref), same(_page.root));
        expect(live.fields, contains(('_hovered', 'bool')));
        expect(live.body, same(wrapper));
        expect(live.body.render(live.context), contains('onEnter:'));
        expect(live.subst.keys.single, same(predicate));
        snapshot.verifyUnchanged();
        expect(graph.emitter.verifyIr(), isEmpty);
      });
    }

    test('one pure setter does not hide a read in another callback', () {
      final wrapper = Call(
        'MouseRegion',
        named: {
          'onEnter': const Lit('(_) => setState(() => _hovered = true)', k: false),
          'onExit': const Lit('(_) => setState(() => _hovered = !_hovered)', k: false),
          'child': Call('Placeholder'),
        },
      );
      final graph = PostStateGraphForTest(_page, Call('_Card'), defs: [IrDef('_Card', wrapper)])
        ..addHoverState('_Card')
        ..prune();
      expect(graph.definition('_Card').fields, contains(('_hovered', 'bool')));
      expect(graph.definition('_Card').body, same(wrapper));
      expect(graph.emitter.verifyIr(), isEmpty);
    });

    test('identically rendered callbacks with different action IDs do not collapse', () {
      final sel = Sel('', const Param('flag'), const Tap('save', 'action'), const Tap('close', 'action'));
      expect(sel.on.render(), sel.off.render());
      final graph = PostStateGraphForTest(_page, sel)..prune();
      expect(graph.tree, same(sel));
    });

    test('a structurally equal arm can coalesce duplicate reads of the same parameter', () {
      final a = Lit.string('a'), b = Lit.string('b');
      final body = Sel('', const Param('flag'), _text(a), _text(b));
      final graph = _caller(body, {a: const Param('a'), b: const Param('a')}, _label())..prune();
      final owner = graph.definition('_Owner');
      expect(owner.body, same(body.off));
      expect(owner.subst.keys.single, same(b));
      expect(graph.emitter.verifyIr(), isEmpty);
    });
  });

  group('input graph fingerprint', () {
    void detects(String name, X root, void Function() mutate) {
      test(name, () {
        final snapshot = IrGraphFingerprint.capture([root]);
        snapshot.verifyUnchanged();
        mutate();
        expect(snapshot.verifyUnchanged, throwsStateError);
      });
    }

    final ref = _ref(Call('Before'));
    detects('Ref.body', ref, () => ref.body = Call('Before'));
    final use = _ref(Call('Template'), call: Call('_Use'));
    detects('Ref.call', use, () => use.call = Call('_Use'));
    final active = _ref(Call('Template'), call: Call('_Use'));
    detects('dormant body slot of an active Ref', active, () => active.body = Call('Other'));
    final call = Call('Center', named: {'child': Call('Placeholder')});
    detects('Call.setNamed', call, () => call.setNamed('child', Call('Placeholder')));
    final pos = _text(Lit.string('equal'));
    detects('Call.pos', pos, () => pos.pos[0] = Lit.string('equal'));
    final items = ListX([Call('A')]);
    detects('ListX.items', items, () => items.items.add(Call('B')));
    final empty = ListX([]);
    detects('first insertion into an empty list', empty, () => empty.items.add(Call('A')));
    final order = ListX([Call('A')], flexOrder: [(0, 1)]);
    detects('ListX.flexOrder', order, () => order.flexOrder![0] = (1, 0));
    final map = MapX(['a'], [const Lit('1')]);
    detects('MapX keys', map, () => map.keys[0] = 'b');
    final typed = TypedListX('int', [const Lit('1')]);
    detects(
      'TypedListX under ForX, Fn and Cond',
      Fn('f', Cond('f', ForX('i', typed, const Param('i')))),
      () => typed.items.clear(),
    );
    final sel = Sel('', const Param('f'), Call('On'), Call('Off'), renames: {'before': 'first'});
    detects('Sel.renames', sel, () => sel.renames['before'] = 'other');
    final pick = Pick([(0, Call('A'))], Tokens());
    detects('Pick breakpoints', pick, () => pick.runs[0] = (1, pick.runs[0].$2));
    final row = RecordX([('name', Lit.string('name'))]);
    detects('RecordX fields', row, () => row.fields[0] = ('other', row.fields[0].$2));

    test('subst tracks key and value identities even if both keys stay reachable', () {
      final a = Lit.string('same'), b = Lit.string('same');
      final root = ListX([a, b]);
      final subst = <X, X>{a: const Param('value')};
      final snapshot = IrGraphFingerprint.capture([root], subst: subst);
      subst
        ..remove(a)
        ..[b] = const Param('value');
      expect(snapshot.verifyUnchanged, throwsStateError);
      final second = IrGraphFingerprint.capture([root], subst: subst);
      subst[b] = Param('value');
      expect(second.verifyUnchanged, throwsStateError);
    });

    test('persistent rewriteActiveDag leaves the shared input intact', () {
      final leaf = Lit.string('before');
      final ref = _ref(Call('Dormant'), call: _text(leaf));
      final root = ListX([ref, ref], flexOrder: [(0, 0), (1, 1)]);
      final snapshot = IrGraphFingerprint.capture([root, ref]);
      final changed = rewriteActiveDag(root, 0, (x, _, _) => identical(x, leaf) ? Lit.string('after') : null) as ListX;
      expect(changed, isNot(same(root)));
      expect(changed.items.first, same(changed.items.last));
      expect(changed.render(), contains('after'));
      snapshot.verifyUnchanged();
    });
  });
}
