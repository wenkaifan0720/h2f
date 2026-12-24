import 'dart:io';
import 'dart:isolate';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart' as ast;
import 'package:h2f/src/code.dart';
import 'package:h2f/src/ir_verify.dart';
import 'package:test/test.dart';

ScreenVars palette(String name, int argb) => ScreenVars(
  screenClass: name,
  constColors: {'--base': (field: 'base', argb: argb)},
  constLengths: const {},
  themedColors: {'--ink': (field: 'ink', light: argb, dark: 0)},
  uniqueConstColorByArgb: {argb: '--base'},
  uniqueThemedColorByPair: {(argb, 0): '--ink'},
)..emitInStyles = true;

List<X> children(X x) {
  final result = <X>[];
  x.forEachChild(result.add);
  return result;
}

void main() {
  group('Active X edges and identity', () {
    final a = Lit('1'), b = Lit('2'), c = Lit('3');
    final table = Tokens(), vars = palette('Page', 1);
    final source = Object();
    final host = Call('Host', hostCall: true, ctorConst: false, pos: [a], named: {'x': b})
      ..why = 'why'
      ..sourceNode = source;
    final ref = Ref(
      c,
      hint: 'row',
      name: 'label',
      forced: true,
      id: 'rowId',
      pinned: true,
      paintBoundary: true,
      extractable: false,
    )..call = host;
    final tags = [(Object(), 2)];
    final order = [(1, 0), (0, 1)];
    final cases = <X, List<X>>{
      a: [],
      const Param('active'): [],
      const Tap('x', 'save', explicit: true): [],
      host: [a, b],
      (Sel('on', a, b, c, renames: const {'a': 'b'}, otherOn: true)..sourceNode = source): [a, b, c],
      ListX([a, b], flexOrder: order): [a, b],
      TypedListX('int', [a]): [a],
      MapX(['x'], [b]): [b],
      RecordX([('a', a), ('b', b)]): [a, b],
      Named('label', b): [b],
      Then(b, '.suffix'): [b],
      Fn('v', c): [c],
      Ref(a, hint: 'inline', forced: false): [a],
      ref: [host],
      Cond(const BoolParamTest('flag'), b, disjointTags: tags, emitterOwned: true): [b],
      ForX('value', a, b, indexBinder: 'idx'): [a, b],
      ForX.repeat(3, a): [a],
      ForX.indexed('i', 'max(1, n)', c): [c],
      Pick([(0, a), (400, b)], table): [a, b],
      Tok(table, 'c', a, use: 'accent', cssVar: '--base', screenVars: vars): [a],
    };

    test('each kind visits exactly its direct edges in order and copies only changed paths', () {
      for (final MapEntry(key: node, value: expected) in cases.entries) {
        expect(children(node), expected, reason: node.runtimeType.toString());
        final calls = <X>[];
        expect(
          node.mapChildren((x) {
            calls.add(x);
            return x;
          }),
          same(node),
        );
        expect(calls, expected);
        expect(rewriteTree(node, (_) => null), same(node));
        for (final (i, edge) in expected.indexed) {
          final replacement = edge is Call ? edge.rebuild(ctorConst: true) : Lit('7');
          final next = node.mapChildren((x) => identical(x, edge) ? replacement : x);
          expect(next, isNot(same(node)));
          expect(next.runtimeType, node.runtimeType);
          expect(children(next), List<X>.of(expected)..[i] = replacement);
          expect(children(node), expected);
          expect(children(rewriteTree(node, (x) => identical(x, edge) ? replacement : null)), children(next));
          switch (next) {
            case Sel s:
              expect((s.attr, s.otherOn, s.sourceNode), ('on', true, source));
              expect(s.renames, {'a': 'b'});
            case Call h:
              expect((h.name, h.hostCall, h.ctorConst, h.why, h.sourceNode), ('Host', true, false, 'why', source));
            case TypedListX l:
              expect(l.elementType, 'int');
            case MapX m:
              expect(m.keys, ['x']);
            case ListX l:
              expect(l.flexOrder, same(order));
            case Ref r when r.call != null:
              expect(
                (r.id, r.hint, r.name, r.forced, r.pinned, r.extractable, r.paintBoundary, r.body),
                ('rowId', 'row', 'label', true, true, false, true, c),
              );
            case Cond guard:
              expect(guard.testExpr, same((node as Cond).testExpr));
              expect(guard.emitterOwned, isTrue);
              expect(guard.disjointTags, same(tags));
            case ForX loop:
              final original = node as ForX;
              expect(
                (loop.binder, loop.indexBinder, loop.count, loop.countExpr),
                (original.binder, original.indexBinder, original.count, original.countExpr),
              );
            case Tok t:
              expect(
                (t.tokens, t.kind, t.use, t.cssVar, t.screenVars, t.key),
                (table, 'c', 'accent', '--base', vars, '7'),
              );
            case Pick pick:
              expect(pick.tokens, same(table));
              expect(pick.runs.map((e) => e.$1), [0, 400]);
            default:
          }
        }
      }
    });

    test('shared subgraphs are visited and rewritten once, pruning is local', () {
      final root = ListX([host, host, c]);
      final seen = <X>[];
      walkTree(root, (x) {
        seen.add(x);
        return x != host;
      });
      expect(seen, [root, host, c]);
      seen.clear();
      final next = rewriteTree(root, (x) {
        seen.add(x);
        return x == a ? Lit('4') : null;
      }) as ListX;
      expect(seen, [root, host, a, b, c]);
      expect(next.items.first, same(next.items[1]));
      expect(next.items.last, same(c));
      expect((next.items.first as Call).named['x'], same(b));
      expect(host.pos.first, same(a));
    });

    test('Ref call and dormant body stay distinct in both traversal modes', () {
      final seen = <X>[];
      walkTree(ref, (x) {
        seen.add(x);
        return true;
      });
      expect(seen, [ref, host, a, b]);
      seen.clear();
      walkTree(ref, (x) {
        seen.add(x);
        return true;
      }, followRefCall: false);
      expect(seen, [ref, c]);
      final inline = rewriteTree(ref, (x) => x == c ? b : null, followRefCall: false) as Ref;
      expect(inline.call, same(host));
      expect(inline.body, same(b));
      expect(ref.body, same(c));
    });

    test('repeat folds need a surviving binding of the same parameter by identity', () {
      final wide = Lit('9'), tall = Lit('9'), other = Lit('9');
      final before = ListX([wide, tall]);
      final after = ForX.repeat(2, wide);
      final bindings = {wide: const Param('size'), tall: const Param('size'), other: const Param('other')};
      expect(coalescedKeys(before, after, bindings), {tall});
      expect(coalescedKeys(before, ForX.repeat(2, Lit('9')), bindings), isNull);
      expect(coalescedKeys(before, after, {...bindings, tall: const Param('height')}), isNull);
      expect(coalescedKeys(before, after, {...bindings, tall: Then(const Param('size'), '!')}), isNull);
      final ref = Ref(before, hint: 'dot', forced: false)..call = Call('Dot', named: {'size': wide});
      expect(coalescedKeys(ref, ref, bindings, beforeCalls: false), {tall});
      expect(bindings.keys, [wide, tall, other]);
    });

    test('protection is opaque, remapping includes rebuilt parents and is atomic on failure', () {
      final root = ListX([host, c]);
      const p = Param('value');
      final map = Map<X, X>.identity()..[host] = p;
      expect(
        rewriteTree(root, (x) {
          expect([host, a, b], isNot(contains(x)));
          return null;
        }, protected: map.keys.toSet()),
        same(root),
      );
      final next = rewriteTree(root, (x) => x == b ? c : null, substToRemap: map) as ListX;
      expect(map.keys.single, same(next.items.first));
      expect(map.values.single, same(p));
      expect(next.render(RenderContext(subst: map)), '[value, 3,]');
      final keys = Map<X, X>.identity()
        ..[a] = p
        ..[b] = const Param('other');
      expect(() => rewriteTree(host, (x) => x == a || x == b ? c : null, substToRemap: keys), throwsStateError);
      expect(keys.keys, unorderedEquals([a, b]));
      expect(
        () => rewriteTree(host, (x) {
          if (x == b) throw StateError('abort');
          return x == a ? c : null;
        }, substToRemap: keys),
        throwsStateError,
      );
      expect(keys.keys, unorderedEquals([a, b]));
      expect(() => rewriteTree(root, (x) => x == host ? c : null, protected: {a}), throwsStateError);
      expect(() => rewriteTree(root, (x) => x == host ? c : null, substToRemap: keys), throwsStateError);
      expect(keys.keys, unorderedEquals([a, b]));
      // Other roots may share a substitution table.
      expect(rewriteTree(c, (_) => b, substToRemap: keys), same(b));
    });
  });

  group('Typed condition tests', () {
    test('parses boolean precedence, null guards, negations and exact equality literals', () {
      const text = "admin && (badge != null || !detailed) && variant == 'admin || badge'";
      final parsed = CondTest.parse(text);
      final expected = AndTest([
        const BoolParamTest('admin'),
        OrTest([const NotNullTest('badge'), const NotTest(BoolParamTest('detailed'))]),
        const EqTest('variant', "'admin || badge'"),
      ]);
      expect(parsed, expected);
      expect({expected, parsed}, hasLength(1));
      expect(parsed.render(), text);
      expect(parsed.referencedParams, {'admin', 'badge', 'detailed', 'variant'});
      final renamed = parsed.renameParams({for (final name in parsed.referencedParams) name: 'widget.$name'});
      expect(
        renamed.render(),
        "widget.admin && (widget.badge != null || !widget.detailed) && widget.variant == 'admin || badge'",
      );
      expect(renamed.referencedParams, parsed.referencedParams);
      expect(
        parsed.renameParams({'admin': 'badge', 'badge': 'admin'}).render(),
        "badge && (admin != null || !detailed) && variant == 'admin || badge'",
      );
      expect(CondTest.parse('footer == null').negate(), const NotNullTest('footer'));
      expect(const NotNullTest('x').negate(), const IsNullTest('x'));
      expect(parsed.negate().negate(), same(parsed));
      expect(const BoolParamTest('x'), isNot(const RawTest('x')));
      expect(AndTest([const BoolParamTest('x')]), isNot(OrTest([const BoolParamTest('x')])));
    });

    test('compound value reads respect lexical scopes, record members, strings and operator trivia', () {
      final test = CondTest.parse("rows.any((row) => row.visible && row.tag == 'rows') && count > 0");
      expect(test.referencedParams, {'rows', 'count'});
      final widget = test.renameParams({'rows': 'widget.rows', 'count': 'widget.count', 'visible': 'ignored'});
      expect(widget.referencedParams, {'rows', 'count'});
      expect(widget.render(), "widget.rows.any((row) => row.visible && row.tag == 'rows') && widget.count > 0");
      expect(widget.renameParams({'rows': 'list'}).render(), contains('widget.list.any('));
      expect(CondTest.parse('flag||other').renameParams({'flag': 'ok'}).render(), 'ok||other');
      expect(CondTest.parse('flag // ends here\n'), const BoolParamTest('flag'));
      expect(CondTest.parse('!(row == 0)').render(), '!(row == 0)');
      expect(CondTest.parse("label == 'admin'").renameParams({'admin': 'manager'}).render(), "label == 'admin'");
      expect(
        CondTest.parse(r"'$label' == 'text'").renameParams({'label': 'widget.label'}).render(),
        r"'${widget.label}' == 'text'",
      );
    });

    test('reparsed widget expressions and media comparisons retain parameter bindings', () {
      final guard = CondTest.parse('widget.rows.any((x) => x.id == widget.id) && width>=minWidth');
      expect(guard.referencedParams, {'rows', 'id', 'minWidth'});
      final renamed = guard.renameParams({'rows': 'items', 'id': 'keyId', 'minWidth': 'widget.limit'});
      expect(renamed.render(), 'widget.items.any((x) => x.id == widget.keyId) && width>=widget.limit');
      expect(CondTest.parse(renamed.render()).referencedParams, {'items', 'keyId', 'limit'});
      expect(CondTest.parse('width>=768'), isA<MediaTest>());
      expect(CondTest.parse('MediaQuery.sizeOf(context).width >= minimum').referencedParams, {'minimum'});
    });

    test('lowered owner guards distinguish forwarded parameters from state fields', () {
      const params = {'focusVisible', 'checked'};
      final focus = CondTest.loweredState('focusVisible', params);
      expect(focus, const BoolParamTest('focusVisible'));
      expect(focus.renameParams({'focusVisible': 'widget.focusVisible'}).render(), 'widget.focusVisible');
      expect(CondTest.loweredState('_hovered', params), const StateExprTest('_hovered'));
      expect(CondTest.loweredState('widget.checked && !widget.focusVisible', params).referencedParams, params);
      expect(CondTest.loweredState("context.isOn('checked')", params).referencedParams, isEmpty);
    });

    test('state and media expressions do not invent free parameters or rename string literals', () {
      expect(CondTest.parse('width >= 768.5'), isA<MediaTest>());
      expect(CondTest.parse("context.isOn('card:hover')"), isA<StateExprTest>());
      final mixed = CondTest.parse("show && context.isOn('show:hover') && width >= 768.5");
      expect(mixed.referencedParams, {'show'});
      expect(
        mixed.renameParams({'show': 'visible'}).render(),
        "visible && context.isOn('show:hover') && width >= 768.5",
      );
      final ctx = const RenderContext(owners: {'show': 'widget.owner'});
      expect(
        Cond(mixed, const Param('item')).render(ctx),
        'if (show && context.isOn(WidgetState.hovered, widget.owner) && width >= 768.5) item',
      );
      expect(Cond(const EqTest('name', "'show'"), const Param('item')).render(ctx), "if (name == 'show') item");
    });

    test('I2 verifies substituted guards under each lexical scope, even with no source files', () {
      final guard = Cond(AndTest([const BoolParamTest('admin'), const IsNullTest('badge')]), const Lit('0'));
      final loop = ForX('admin', const Param('data'), guard, indexBinder: 'idx');
      final fn = Fn('bool admin', guard);
      final key = Lit('1');
      List<IrViolation> verify(X body, {Map<X, X> subst = const {}}) => verifyIrInvariants(
        tree: Call('UserRow'),
        sources: const {},
        defs: [
          IrDef('UserRow', body, subst: subst, params: const [('badge', 'String?')]),
        ],
      );
      expect(verify(ListX([loop, fn])), isEmpty);
      final violation = verify(ListX([loop, fn, key]), subst: {key: guard}).single;
      expect(violation.invariant, 'I2');
      expect(violation.message, contains('admin'));
      expect(verify(ForX('admin', guard, const Lit('1'))).single.invariant, 'I2');
      expect(verify(guard, subst: {guard: key}), isEmpty);
    });

    test('I2 binds state fields only in the definition that declares them', () {
      final guard = Cond('!_hovered && show', const Lit('0'));
      final errors = verifyIrInvariants(
        tree: const Lit('0'),
        sources: const {},
        defs: [
          IrDef('Tile', guard, params: const [('show', 'bool')], fields: const [('_hovered', 'bool')]),
          IrDef('Other', guard, params: const [('show', 'bool')]),
        ],
      );
      expect(errors.single.invariant, 'I2');
      expect(errors.single.where, 'Other');
      expect(errors.single.message, contains('_hovered'));
    });

    test('I5 requires identity even for a numeric leaf or a dormant Ref body', () {
      final key = Lit('7');
      final ref = Ref(key, hint: 'x', forced: false)..call = Call('Item', pos: [Lit('7')]);
      final errors = verifyIrInvariants(
        tree: Call('Row'),
        sources: const {},
        defs: [
          IrDef('Row', ref, subst: {key: const Param('id')}, params: const [('id', 'int')]),
        ],
      );
      expect(errors.single.invariant, 'I5');
      final missing = verifyIrInvariants(
        tree: const Lit('0'),
        sources: const {},
        defs: [
          IrDef('Row', const Lit('9'), subst: {key: const Param('id')}, params: const [('id', 'int')]),
        ],
      );
      expect(missing.single.invariant, 'I5');
      expect(missing.single.message, contains('missing from its body'));
    });
  });

  group('Scoped render', () {
    test('interleaving palette, width, const and substitution scopes leaves no residue', () {
      final table = Tokens()..frozen = true;
      final a = palette('A', 1), b = palette('B', 2);
      final leaf = Lit('12');
      final color = Tok(table, 'c', const Lit('Color(0xFF001122)'), screenVars: a, cssVar: '--base');
      final pick = Pick([(0, leaf), (768, color)], table);
      final tree = Call('Box', pos: [pick]);
      final narrow = RenderContext(subst: {leaf: const Param('v')}, screenVars: a).withBounds(0, 768);
      final wide = RenderContext(screenVars: b).withBounds(768, null);
      expect(tree.render(narrow), 'Box(v)');
      expect(tree.render(wide), 'const Box(styles.BTokens.base)');
      expect(tree.render(wide.copyWith(inStylesFile: true)), 'const Box(BTokens.base)');
      expect(tree.render(narrow), 'Box(v)');
      expect(tree.render(), contains('>= md'));
      expect(tree.render(), contains('styles.ATokens.base'));
      expect(table.used, isEmpty);
      expect(table.declaredNames, isEmpty);
      expect(a.hasUsed || b.hasUsed, isFalse);
      expect(leaf.render(), '12');
    });

    test('nested owner renames and exceptions cannot leak into the next render', () {
      final flag = Lit('true');
      final branch = Sel(
        'state',
        flag,
        Lit.string('other:hover'),
        Lit.string('mine:hover'),
        renames: const {'other': 'mine'},
        otherOn: true,
      );
      const outer = RenderContext(owners: {'mine': 'id'});
      expect(branch.render(outer), r"'$id:hover'");
      expect(branch.render(), "'mine:hover'");
      final bad = Pick([(0, branch), (768, Call(darkScheme))], Tokens());
      expect(() => bad.render(outer), throwsRangeError);
      expect(branch.render(outer.withOwners({'mine': 'widget.id'})), r"'${widget.id}:hover'");
      expect(branch.render(), "'mine:hover'");
      expect(Lit.string('other:hover').render(), "'other:hover'");
      final vars = palette('Nested', 2);
      final tok = Tok(Tokens()..frozen = true, 'c', const Lit('0'), screenVars: vars, cssVar: '--base');
      expect(
        tok.emit(
          outer,
          onLocalRef: () {
            expect(branch.render(), "'mine:hover'");
            expect(branch.render(outer), r"'$id:hover'");
          },
        ),
        'styles.NestedTokens.base',
      );
    });

    test('token counting is opt-in and preview names are private', () {
      final tokens = Tokens();
      final value = Tok(tokens, 'c', const Lit('Color(0xFF001122)'), use: 'ink');
      final votes = <Tok>[];
      final ctx = RenderContext(activeTokens: votes);
      value.render(ctx);
      expect(votes, isEmpty);
      value.emit(ctx);
      expect(votes, [value]);
      tokens.frozen = true;
      expect(value.render(), 'ink');
      expect(tokens.declaredNames, isEmpty);
      expect(tokens.used, isEmpty);
      expect(value.emit(ctx), 'ink');
      expect(tokens.used, {'ink'});
    });

    test('code.dart has no mutable static or top-level render state', () async {
      final uri = await Isolate.resolvePackageUri(Uri.parse('package:h2f/src/code.dart'));
      final unit = parseString(content: await File.fromUri(uri!).readAsString()).unit;
      for (final d in unit.declarations) {
        if (d is ast.TopLevelVariableDeclaration) {
          expect(d.variables.isFinal || d.variables.isConst, isTrue, reason: d.toSource());
        } else if (d is ast.ClassDeclaration) {
          for (final field in d.body.members.whereType<ast.FieldDeclaration>().where((m) => m.isStatic)) {
            expect(field.fields.isFinal || field.fields.isConst, isTrue, reason: field.toSource());
          }
        }
      }
    });
  });
}
