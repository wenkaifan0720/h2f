import 'dart:io';

import 'package:h2f/src/code.dart';
import 'package:h2f/src/emitter.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:h2f/src/page.dart';
import 'package:test/test.dart';

import '../tool/source_lint.dart' as lint;

final _page = Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'root': {
    'id': 'root',
    'tag': 'body',
    'style': {'display': 'block'},
    'children': [],
  },
}, id: 'dag');

Ref _ref(X body) => Ref(body, hint: 'child', forced: false);
Call _text(X value) => Call('Text', pos: [value]);
Call _column(List<X> items) => Call('Column', named: {'children': ListX(items)});

class _CountingLeaf extends Lit {
  _CountingLeaf() : super('leaf');
  int scans = 0, visits = 0;

  @override
  void forEachChild(void Function(X) visit) {
    if (++scans > 1) fail('Factoring scanned one leaf more than once');
  }

  @override
  X mapChildren(X Function(X) fn) {
    if (++visits > 2) fail('Factoring revisited one leaf more than twice');
    return this;
  }
}

void main() {
  group('resolved IR mutation lint', () {
    late List<String> errors;
    setUpAll(() async {
      final dir = Directory.systemTemp.createTempSync('h2f_dag_lint_');
      try {
        final fixture = File('${dir.path}/fixture.dart')
          ..writeAsStringSync(r'''
class Ref {
  int body = 0;
  int? call;
}
class Other {
  int body = 0;
  int? call;
}
class Call {
  void setNamed(String key, int value) {}
}
void _updateUse(Ref ref) {}

/// [Call.setNamed] and [_updateUse] are references in documentation.
void clean(Ref r, Other other) {
  // r.body = 1; _updateUse(r);
  /* r..call ??= 2; */
  print('r.body = 0; c.setNamed("id", 1);');
  other.body = r.body;
  other..call ??= r.call;
}
void untyped(dynamic x) {
  x..body = 1..call ??= 2;
}
void dirty(Ref r, Call c, Object x) {
  final alias = r;
  alias
      .body
      = 1;
  r
    ..body += 2
    ..call ??= 3;
  ++r.body;
  alias.body++;
  if (x is Ref) x.call = null;
  _updateUse(r);
  final update = _updateUse;
  c..setNamed('key', 1);
  final write = c.setNamed;
  update(r);
  write('key', 2);
}
class Legacy {
  void allowed(Ref r) {
    r.body = 0;
    r.body = 1;
    void nested() { r.body = 2; }
    nested();
  }
}
''');
        errors = await lint.lintIrMutations(
          dir,
          [fixture],
          allowed: const {
            ('fixture.dart', 'Legacy.allowed', 'Ref.body'): 1,
            ('fixture.dart', 'removed', 'Ref.call'): 1,
          },
        );
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    test('finds multiline, promoted, compound, cascade and increment writes', () {
      expect(errors.where((s) => s.contains('dirty Ref.body')), hasLength(4));
      expect(errors.where((s) => s.contains('dirty Ref.call')), hasLength(2));
    });

    test('finds direct invocations and tear-offs of both mutation helpers', () {
      expect(errors.where((s) => s.contains('dirty _updateUse')), hasLength(2));
      expect(errors.where((s) => s.contains('dirty setNamed')), hasLength(2));
    });

    test('cannot bypass resolved setter checks with a dynamic target', () {
      expect(errors, contains(contains('untyped unresolved.body')));
      expect(errors, contains(contains('untyped unresolved.call')));
    });

    test('ignores unrelated setters, reads, comments, strings and declarations', () {
      expect(errors.where((s) => s.contains('clean')), isEmpty);
      expect(errors, hasLength(15));
    });

    test('allowances cannot be shared across members or retained after deletion', () {
      expect(errors, contains(contains('Legacy.allowed Ref.body #2')));
      expect(errors, contains(contains('Legacy.allowed.nested Ref.body #1')));
      expect(errors, contains(contains('shrink legacy allowance from 1 to 0')));
    });
  });

  test('active rewrite shares equal contexts, preserves dormant bodies and reports only actual copies', () {
    final dormant = _CountingLeaf();
    final key = Lit('1');
    final call = Call('Use', named: {'value': key});
    final shared = Ref(dormant, hint: 'use', forced: true, id: 'origin', paintBoundary: true, call: call);
    final branch = _ref(ListX([shared, shared]));
    final tree = ListX([branch, branch, shared]);
    final copied = <(Ref, Ref)>[];
    final out = rewriteActiveDag(tree, false, (x, replace, visit) {
      if (identical(x, tree)) return ListX([visit(branch, true), visit(branch, true), visit(shared, false)]);
      if (identical(x, key) && replace) return const Lit('2');
      return null;
    }, onCopyRef: (oldRef, newRef) => copied.add((oldRef, newRef))) as ListX;
    expect(out.items.first, same(out.items[1]));
    expect(out.items.last, same(shared));
    final outer = out.items.first as Ref;
    final inner = (outer.body as ListX).items;
    final use = inner.first as Ref;
    expect(use, same(inner.last));
    expect(use.body, same(dormant));
    expect(dormant.visits, 0);
    expect(use.call!.named['value']!.render(), '2');
    expect((use.forced, use.id, use.paintBoundary), (true, 'origin', true));
    expect(shared.call, same(call));
    expect(call.named['value'], same(key));
    expect(copied, [(shared, use), (branch, outer)]);
    expect(rewriteActiveDag(tree, 0, (_, _, _) => null), same(tree));
    // Explicitly replacing a call with a non-call must never revive its body
    // or register the replacement as a copy of the old Ref.
    final replacement = _ref(const Lit('3'));
    expect(shared.mapActive((_) => replacement, onCopyRef: (_, _) => fail('unrelated ref')), same(replacement));
  });

  test('pruning specializes a shared ancestor by predicate, closure and loop scope', () {
    const flag = Param('enabled');
    final yes = Call('On'), no = Call('Off');
    final original = Sel('', flag, yes, no);
    final shared = _ref(original);
    final parent = ListX([shared, Fn('enabled', shared), ForX('enabled', const Param('rows'), shared)]);
    final tree = Sel('', flag, Call('Left', pos: [parent]), Call('Right', pos: [parent]));
    final graph = PostStateGraphForTest(_page, tree, origins: {shared: _page.root})..prune();
    final result = graph.tree as Sel;
    for (final (arm, selected) in [(result.on, yes), (result.off, no)]) {
      final items = ((arm as Call).pos.single as ListX).items;
      final ref = items.first as Ref;
      expect(ref.body, same(selected));
      expect(graph.originOf(ref), same(_page.root));
      expect((items[1] as Fn).body, same(shared));
      expect((items[2] as ForX).body, same(shared));
    }
    expect(shared.body, same(original));
    expect(parent.items.first, same(shared));
  });

  test('pruning avoids splitting identical diamonds into exponentially many contexts', () {
    final leaf = _CountingLeaf();
    X tree = leaf;
    for (var i = 0; i < 32; i++) {
      tree = Sel('', Param('flag$i'), tree, tree);
    }
    final graph = PostStateGraphForTest(_page, tree)..prune();
    expect(graph.tree, same(leaf));
    expect(leaf.visits, 1);
  });

  test('a failed outer match reuses transformed inner arms and the original unchanged suffix', () {
    final tail = Sel('', const Param('other'), const Lit('3'), const Lit('4'));
    final paired = Sel(
      '',
      const Param('context.isDark && p'),
      const Lit('2'),
      Sel('', const Param('p'), const Lit('1'), const Lit('0')),
    );
    final outer = Sel('', const Param('context.isDark && unmatched'), paired, tail)..why = 'keep';
    final graph = PostStateGraphForTest(_page, outer)..factorDark();
    final result = graph.tree as Sel;
    expect(result.why, 'keep');
    expect(result.off, same(tail));
    expect(result.on.render(), '(p ? (context.isDark ? 2 : 1) : 0)');
    expect(outer.on, same(paired));
    graph.factorDark();
    expect(graph.tree, same(result));
  });

  test('dark factoring preserves a bound value that looks like its light counterpart', () {
    final key = Lit.string('same');
    final dark = Call('Text', pos: [key], named: {'maxLines': const Lit('2')});
    final light = Call('Text', pos: [Lit.string('same')], named: {'maxLines': const Lit('1')});
    final sel = Sel('', const Param(darkScheme), dark, light);
    final graph = PostStateGraphForTest(
      _page,
      Call('_A', named: {'label': Lit.string('new')}),
      defs: [
        IrDef('_A', sel, params: const [('label', 'String')], subst: {key: const Param('label')}),
      ],
    )..factorDark();
    final a = graph.definition('_A');
    expect(a.body.render(a.context), contains('context.isDark ? Text(label,'));
    expect(a.body.render(a.context), contains("const Text('same',"));
    expect(a.subst.keys.single, same(key));
    expect(graph.emitter.verifyIr(), isEmpty);
  });

  test('a shared active call and its argument are copied for a screen-only loop fold', () {
    final key = Lit.string('b');
    final loop = ForX('entry', TypedListX('String', [Lit.string('a'), key]), Call('Const'));
    final template = _CountingLeaf();
    final call = _column([loop]);
    final shared = Ref(template, hint: 'call', forced: false, call: call);
    final graph = PostStateGraphForTest(
      _page,
      shared,
      defs: [
        IrDef('_B', shared, params: const [('label', 'String')], subst: {key: const Param('label')}),
      ],
      origins: {shared: _page.root},
    )..simplifyDeadLoops();
    final folded = graph.tree as Ref;
    expect(folded.call, isNot(same(call)));
    expect(folded.body, same(template));
    expect(folded.render(), contains('i < 2'));
    expect(graph.originOf(folded), same(_page.root));
    expect(graph.definition('_B').body, same(shared));
    expect(shared.call, same(call));
    expect((call.named['children'] as ListX).items.single, same(loop));
    expect(template.visits + template.scans, 0);
  });

  for (final reversed in [false, true]) {
    List<IrDef> ordered(IrDef a, IrDef b) => reversed ? [b, a] : [a, b];
    group(reversed ? 'B before A' : 'A before B', () {
      for (final dark in [false, true]) {
        test(dark ? 'B keeps both label reads including the dark arm' : 'A cannot erase B’s flag binding', () {
          final key = dark ? Lit.string('same') : Lit('true');
          final sel = dark
              ? Sel('', const Param(darkScheme), _text(key), _text(Lit.string('same')))
              : Sel('', key, _text(Lit.string('on')), _text(Lit.string('off')));
          final shared = _ref(sel);
          final name = dark ? 'label' : 'flag';
          final defs = ordered(
            IrDef('_A', shared),
            IrDef(
              '_B',
              dark ? _column([shared, _text(key)]) : shared,
              params: [(name, dark ? 'String' : 'bool')],
              subst: {key: Param(name)},
            ),
          );
          final tree = _column([
            Call('_A'),
            Call('_A'),
            Call('_B', named: {name: dark ? Lit.string('new') : const Lit('false')}),
            Call('_B', named: {name: dark ? Lit.string('other') : const Lit('true')}),
          ]);
          final graph = PostStateGraphForTest(_page, tree, defs: defs, origins: {shared: _page.root})..prune();
          final a = graph.definition('_A'), b = graph.definition('_B');
          final expected = dark
              ? "Column(children: [(context.isDark ? Text(label) : const Text('same')), Text(label),],)"
              : "(flag ? const Text('on') : const Text('off'))";
          expect(b.body.render(b.context), expected);
          expect(a.body.render(a.context), dark ? "const Text('same')" : "const Text('on')");
          expect(graph.emitter.verifyIr(), isEmpty);
          expect(b.subst.keys.single, same(key));
          expect(unreachableKeys(b.body, b.subst.keys), isEmpty);
          expect(graph.originOf(a.body as Ref), same(_page.root));
          expect(shared.body, same(sel));
          expect(shared.call, isNull);

          final output = Emitter(_page, Tokens()).inlineAndPruneDefsForTest(
            root: tree,
            defs: [
              for (final d in defs)
                (name: d.name, params: d.params, recordFields: const {}, body: d.body, subst: d.subst),
            ],
          );
          expect(output.defs['_B'], contains(expected));
          expect(output.defs['_A'], contains(a.body.render(a.context)));
          expect(shared.body, same(sel));
        });
      }

      test('stripping a dead hover wrapper in A preserves B’s live handler', () {
        final wrapper = Call(
          'MouseRegion',
          named: {
            'onEnter': const Lit('(_) => setState(() => _hovered = true)', k: false),
            'child': _text(Lit.string('child')),
          },
        );
        final shared = _ref(wrapper);
        final hover = Lit('true');
        final defs = ordered(
          IrDef('_A', shared),
          IrDef(
            '_B',
            _column([shared, Sel('', hover, Call('On'), Call('Off'))]),
            subst: {hover: const Param('_hovered')},
          ),
        );
        final graph =
            PostStateGraphForTest(_page, _column([Call('_A'), Call('_B')]), defs: defs, origins: {shared: _page.root})
              ..addHoverState('_A')
              ..addHoverState('_B')
              ..prune();
        final a = graph.definition('_A'), b = graph.definition('_B');
        expect(a.fields, isEmpty);
        expect((a.body as Ref).body, same(wrapper.named['child']));
        expect(graph.originOf(a.body as Ref), same(_page.root));
        expect(b.fields, contains(('_hovered', 'bool')));
        expect(b.body.render(b.context), contains('onEnter:'));
        expect(shared.body, same(wrapper));
      });

      test('D folds screen and A loops without dropping the data bound in B', () {
        final key = Lit.string('b');
        final data = TypedListX('String', [Lit.string('a'), key]);
        final loop = ForX('entry', data, _text(Lit.string('const')));
        final shared = _ref(loop);
        final defs = ordered(
          IrDef('_A', shared),
          IrDef('_B', shared, params: const [('label', 'String')], subst: {key: const Param('label')}),
        );
        final graph = PostStateGraphForTest(_page, shared, defs: defs, origins: {shared: _page.root})
          ..simplifyDeadLoops();
        final b = graph.definition('_B');
        for (final folded in [graph.tree, graph.definition('_A').body]) {
          expect(((folded as Ref).body as ForX).count, 2);
          expect(graph.originOf(folded), same(_page.root));
        }
        expect(b.body, same(shared));
        expect(shared.body, same(loop));
        expect(b.subst.keys.single, same(key));
        expect(unreachableKeys(b.body, b.subst.keys), isEmpty);
        expect(b.body.render(b.context), contains("['a', label"));
        expect(graph.emitter.verifyIr(), isEmpty);
      });

      test('dark factoring uses each owner’s substituted guard and keeps the input', () {
        final key = Lit(darkScheme, k: false);
        final sel = Sel('', key, Lit.string('dark'), Lit.string('light'));
        final shared = _ref(sel);
        final defs = ordered(
          IrDef('_A', shared),
          IrDef('_B', shared, params: const [('alt', 'bool')], subst: {key: const Param('alt')}),
        );
        final graph = PostStateGraphForTest(_page, Call('Root'), defs: defs, origins: {shared: _page.root})
          ..factorDark();
        final a = graph.definition('_A'), b = graph.definition('_B');
        expect(((a.body as Ref).body as Call).name, darkScheme);
        expect(graph.originOf(a.body as Ref), same(_page.root));
        expect(b.body, same(shared));
        expect(b.body.render(b.context), "(alt ? 'dark' : 'light')");
        expect(shared.body, same(sel));
        expect(unreachableKeys(b.body, b.subst.keys), isEmpty);
      });
    });
  }

  for (final depth in [8, 16, 32]) {
    for (final shape in ['on', 'off', 'diamond']) {
      test('dark factoring maps every leaf once (shape $shape, depth $depth)', () {
        final leaves = [_CountingLeaf()];
        X tree = leaves.single;
        for (var i = 0; i < depth; i++) {
          if (shape != 'diamond') leaves.add(_CountingLeaf());
          final other = leaves.last;
          tree = Sel('', Param('f$i'), shape == 'off' ? other : tree, shape == 'on' ? other : tree);
        }
        final graph = PostStateGraphForTest(_page, tree)..factorDark();
        for (final leaf in leaves) {
          expect(leaf.visits, 1);
          expect(leaf.scans + leaf.visits, lessThanOrEqualTo(2));
        }
        expect(graph.tree, same(tree));
      });
    }
  }
}
