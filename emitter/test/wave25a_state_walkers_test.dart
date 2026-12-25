import 'package:analyzer/dart/analysis/utilities.dart' show parseString;
import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:test/test.dart';

Page _emptyPage([String id = 'w25a']) => Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  'root': {
    'id': 'root',
    'tag': 'body',
    'style': {'display': 'block'},
    'children': const <Object>[],
  },
}, id: id);

Emitter _emitter([Options options = const Options()]) => Emitter(_emptyPage(), Tokens(), options: options);

void main() {
  group('stateful_keys exhaustive walkers', () {
    test('seedExistingSkKeys, hasEmitterSk and walk upgrade _Sk keys across all X subtypes', () {
      final tokens = Tokens();
      final emitter = Emitter(_emptyPage(), tokens, options: const Options());

      // Place existing _Sk(7) inside Tok, RecordX, Pick, Cond, Then, Fn, Named, Ref, and nested ForX(data: ...).
      final skTok = Call('_Sk', pos: [const Lit('7')], ctorConst: true);
      final skRec = Call('_Sk', pos: [const Lit('8')], ctorConst: true);
      final skData = Call('_Sk', pos: [const Lit('9')], ctorConst: true);
      final skPick = Call('_Sk', pos: [const Lit('10')], ctorConst: true);
      final skThen = Call('_Sk', pos: [const Lit('11')], ctorConst: true);

      final insideDataLoop = ForX(
        'item',
        ListX([
          RecordX([
            ('box', Call('Container', named: {'key': skData, 'child': Call('HtmlTextInput')})),
          ]),
        ]),
        Named(
          'row',
          Cond(
            'show',
            Pick(
              [
                (
                  0,
                  Ref(
                    Call(
                      'Column',
                      named: {
                        'children': ListX([
                          Cond('show', Call('SizedBox', named: {'key': skPick, 'child': Call('HtmlTextInput')})),
                          Call('HtmlTextInput'),
                        ]),
                      },
                    ),
                    hint: 'col',
                    forced: false,
                  ),
                ),
                (
                  768,
                  Call(
                    'Builder',
                    named: {
                      'builder': Fn(
                        'context',
                        Call(
                          'Container',
                          named: {
                            'key': skRec,
                            'meta': RecordX([
                              ('tok', Tok(tokens, 'c', Call('Container', named: {'key': skTok}))),
                              ('chained', Then(Call('Container', named: {'key': skThen}), '.toString()')),
                            ]),
                            'child': Call('HtmlTextInput'),
                          },
                        ),
                      ),
                    },
                  ),
                ),
              ],
              tokens,
            ),
          ),
        ),
      );

      final root = ForX.indexed('rowIdx', 'count', insideDataLoop);
      final out = emitter.keyDynamicStatefulBoundariesForTest(root);
      final rendered = out.render(false);

      // Existing _Sk ids (7..11) must be discovered by seedExistingSkKeys and upgraded with enclosing `rowIdx`
      // without colliding with any freshly allocated boundary key (which must start at >= 12).
      expect(rendered, contains('_Sk((7, rowIdx'));
      expect(rendered, contains('_Sk((8, rowIdx'));
      expect(rendered, contains('_Sk((9, rowIdx'));
      expect(rendered, contains('_Sk((10, rowIdx'));
      expect(rendered, contains('_Sk((11, rowIdx'));
      // Fresh boundary key allocated for the unkeyed HtmlTextInput sibling must be >= 12 (never <= 11).
      final freshMatch = RegExp(r'_Sk\(\((\d+),').allMatches(rendered).map((m) => int.parse(m[1]!)).toSet();
      expect(freshMatch.any((id) => id >= 12), isTrue, reason: 'Expected fresh key >= 12, got $freshMatch in:\n$rendered');
    });

    test('renameBinderInX renames shadowed loop binder across RecordX, Pick, ForX.data, Cond, Then, Fn, Tok, Named, Ref', () {
      final tokens = Tokens();
      final emitter = Emitter(_emptyPage(), tokens, options: const Options());

      // Outer loop binds `i`, inner loop ALSO binds `i` -> must alpha-rename inner `i` to `i1`
      // across every nested X subtype!
      final innerBody = Named(
        'slot',
        Cond(
          'i > 0',
          Pick(
            [
              (
                0,
                Ref(
                  Call(
                    'Column',
                    named: {
                      'children': ListX([
                        Cond('flag', Call('SizedBox', named: {'child': Call('HtmlTextInput')})),
                        Call(
                          'Container',
                          named: {
                            'rec': RecordX([
                              ('a', Lit('items[i]', k: false)),
                              ('b', Then(const Param('i'), '.toString()')),
                              ('c', Tok(tokens, 'd', Lit('i + 1', k: false))),
                            ]),
                            'fn': Fn('x', Lit('x + i', k: false)),
                            'map': MapX(['k'], [Lit('mapVal[i]', k: false)]),
                            'typed': TypedListX('int', [Lit('typedVal[i]', k: false)]),
                            'sub': ForX(
                              'v',
                              ListX([Lit('rows[i]', k: false)]),
                              Call('Text', pos: [Lit('v + i', k: false)]),
                            ),
                            'child': Call('HtmlTextInput'),
                          },
                        ),
                      ]),
                    },
                  ),
                  hint: 'inner',
                  forced: false,
                ),
              ),
              (768, Call('Text', pos: [Lit('wide[i]', k: false)])),
            ],
            tokens,
          ),
        ),
      );

      final root = ForX.indexed(
        'i',
        'outerLen',
        Cond(
          'show',
          ForX.indexed('i', 'innerLen', innerBody),
        ),
      );

      final out = emitter.keyDynamicStatefulBoundariesForTest(root);
      final rendered = out.render(false);

      expect(rendered, contains('for (var i1 = 0; i1 < innerLen; i1++)'));
      expect(rendered, contains('if (i1 > 0)'));
      expect(rendered, contains('items[i1]'));
      expect(rendered, contains('i1.toString()'));
      expect(rendered, contains('i1 + 1'));
      expect(rendered, contains('(x) => x + i1'));
      expect(rendered, contains('mapVal[i1]'));
      expect(rendered, contains('typedVal[i1]'));
      expect(rendered, contains('rows[i1]'));
      expect(rendered, contains('v + i1'));
      expect(rendered, contains('wide[i1]'));
    });

    test('hasPersistentState detects controls inside RecordX and ForX.data', () {
      final emitter = _emitter();
      final root = Call(
        'Column',
        named: {
          'children': ListX([
            Cond('show', Call('SizedBox')),
            Call(
              'Container',
              named: {
                'extra': RecordX([
                  ('ctrl', Call('HtmlTextInput')),
                ]),
              },
            ),
            ForX(
              'entry',
              ListX([
                RecordX([('field', Call('HtmlCheckbox'))]),
              ]),
              Call('SizedBox'),
            ),
          ]),
        },
      );

      final rendered = emitter.keyDynamicStatefulBoundariesForTest(root).render(false);
      // Both siblings containing persistent controls inside RecordX / ForX.data must receive _Sk keys.
      expect(RegExp(r'_Sk\(').allMatches(rendered).length, greaterThanOrEqualTo(2), reason: rendered);
    });
  });

  group('post_state exhaustive walkers', () {
    test('inlineAndPruneDefsForTest substitutes params and prunes Sels across RecordX, Pick, Cond, Then, Fn, Tok, Named, Ref', () {
      final tokens = Tokens();
      final emitter = Emitter(_emptyPage(), tokens, options: const Options());

      final titleLeaf = const Lit("'orig'");
      final flagLeaf = const Lit('true');
      final colorTok = Tok(tokens, 'c', Sel('', const Lit('true'), const Lit('Color(0xFF112233)'), const Lit('Color(0xFF445566)')));

      final defBody = Ref(
        Named(
          'card',
          Call(
            'Container',
            named: {
              'color': colorTok,
              'meta': RecordX([
                ('label', titleLeaf),
                ('same', Sel('', const Param('cond'), const Lit('42'), const Lit('42'))),
              ]),
              'pick': Pick(
                [
                  (0, Cond('show', Then(titleLeaf, '.trim()'))),
                  (768, Fn('x', Sel('', flagLeaf, const Lit("'on'"), const Lit("'off'")))),
                ],
                tokens,
              ),
              'child': Call('Text', pos: [titleLeaf]),
            },
          ),
        ),
        hint: 'card',
        forced: false,
      );

      final root = Call(
        '_Card',
        named: {
          'title': const Lit("'hello'"),
          'active': const Lit('true'),
        },
      );

      final res = emitter.inlineAndPruneDefsForTest(
        root: root,
        defs: [
          (
            name: '_Card',
            params: const [('title', 'String'), ('active', 'bool?')],
            recordFields: const {},
            body: defBody,
            subst: Map<X, X>.identity()
              ..[titleLeaf] = const Param('title')
              ..[flagLeaf] = const Param('active'),
          ),
        ],
      );

      // Single-use _Card must be inlined cleanly (defs empty) with all nested subtypes rewritten & pruned.
      expect(res.defs, isEmpty);
      expect(res.root, contains("label: 'hello'"));
      expect(res.root, contains('same: 42'));
      expect(res.root, contains("if (show) 'hello'.trim()"));
      expect(res.root, contains("(x) => 'on'"));
      expect(res.root, contains('Color(0xFF112233)'));
      expect(res.root, isNot(contains('Color(0xFF445566)')));
      expect(res.root, isNot(contains("'orig'")));
    });
  });

  group('scope_states, stateful, and pure_states exhaustive end-to-end lowering', () {
    test('stateful page with hover, toggle, radio group, details, dark scheme, and keyframes emits clean pure Flutter', () {
      final page = Page.fromJson({
        'viewport': {'width': 1100, 'height': 900},
        'keyframes': {
          'rise': [
            {
              'offset': 0,
              'style': {
                'opacity': '0',
                'background-color': 'rgb(255, 255, 255)',
              },
            },
            {
              'offset': 1,
              'style': {
                'opacity': '1',
                'background-color': 'rgb(240, 248, 255)',
              },
            },
          ],
        },
        'stateIndex': {
          'scheme:dark': ['card1', 'card2'],
          'card1:hover': ['card1', 'btn1'],
          'card2:hover': ['card2', 'btn2'],
          'chk1:checked': ['lbl1'],
          'chk2:checked': ['lbl2'],
          'det1:open': ['det1', 'ans1'],
          'det2:open': ['det2', 'ans2'],
        },
        'openers': {
          'chk1:checked': ['lbl1'],
          'chk2:checked': ['lbl2'],
          'det1:open': ['sum1'],
          'det2:open': ['sum2'],
        },
        'closers': {
          'chk1:checked': ['lbl1'],
          'chk2:checked': ['lbl2'],
          'det1:open': ['sum1'],
          'det2:open': ['sum2'],
        },
        'root': {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'flex', 'flex-direction': 'column'},
          'children': [
            for (var i = 1; i <= 2; i++)
              {
                'id': 'card$i',
                'tag': 'div',
                'component': {'name': 'FeatureCard'},
                'style': {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'background-color': 'rgb(255, 255, 255)',
                  'padding-top': '12px',
                  'padding-bottom': '12px',
                  'transition-property': 'background-color',
                  'transition-duration': '0.2s',
                  'transition-timing-function': 'ease',
                  'animation-name': 'rise',
                  'animation-duration': '0.6s',
                  'animation-fill-mode': 'both',
                },
                'states': {
                  'scheme:dark': {
                    'style': {'background-color': 'rgb(20, 20, 20)'},
                  },
                  'card$i:hover': {
                    'style': {'background-color': 'rgb(240, 240, 240)'},
                  },
                },
                'children': [
                  {
                    'id': 'lbl$i',
                    'tag': 'label',
                    'style': {'display': 'block', 'background-color': 'rgb(230, 230, 230)'},
                    'states': {
                      'chk$i:checked': {
                        'style': {'background-color': 'rgb(34, 197, 94)'},
                      },
                    },
                    'children': [
                      {'text': 'Switch $i'},
                    ],
                  },
                  {
                    'id': 'det$i',
                    'tag': 'details',
                    'style': {'display': 'block'},
                    'states': {
                      'det$i:open': {
                        'attrs': {'open': ''},
                      },
                    },
                    'children': [
                      {
                        'id': 'sum$i',
                        'tag': 'summary',
                        'style': {'display': 'block'},
                        'children': [
                          {'text': 'Summary $i'},
                        ],
                      },
                      {
                        'id': 'ans$i',
                        'tag': 'div',
                        'style': {'display': 'none'},
                        'states': {
                          'det$i:open': {
                            'style': {'display': 'block'},
                          },
                        },
                        'children': [
                          {'text': 'Answer $i'},
                        ],
                      },
                    ],
                  },
                  {
                    'id': 'btn$i',
                    'tag': 'button',
                    'style': {'display': 'block', 'background-color': 'rgb(37, 99, 235)'},
                    'states': {
                      'card$i:hover': {
                        'style': {'background-color': 'rgb(29, 78, 216)'},
                      },
                    },
                    'children': [
                      {'text': 'Go $i'},
                    ],
                  },
                ],
              },
          ],
        },
      }, id: 'stateful-cards');

      // 1. Pure-state (default) emission: zero legacy CssStates/StateOwner/StateToggle/context.state, parses cleanly.
      final pureTokens = Tokens();
      final pureEmitter = Emitter(page, pureTokens, options: const Options())..lower();
      pureTokens.frozen = true;
      final pureOut = pureEmitter.render();
      expect(pureOut, isNot(contains('CssStates')));
      expect(pureOut, isNot(contains('StateOwner')));
      expect(pureOut, isNot(contains('StateToggle')));
      expect(pureOut, isNot(contains('context.state')));
      final pureParsed = parseString(content: pureOut, throwIfDiagnostics: false);
      expect(pureParsed.errors, isEmpty, reason: pureParsed.errors.join('\n'));

      // 2. Keyed (`--keys`) emission: retains StateOwner/StateToggle and parses cleanly.
      final keyedTokens = Tokens();
      final keyedEmitter = Emitter(page, keyedTokens, options: const Options(keys: true))..lower();
      keyedTokens.frozen = true;
      final keyedOut = keyedEmitter.render();
      expect(keyedOut, contains('StateOwner'));
      final keyedParsed = parseString(content: keyedOut, throwIfDiagnostics: false);
      expect(keyedParsed.errors, isEmpty, reason: keyedParsed.errors.join('\n'));
    });

    test('lowerLocalStatesForTest lowers anonymous StateOwner with context.state inside RecordX/Pick/Cond/Then/Fn/Tok/Named/Ref', () {
      final tokens = Tokens();
      final emitter = Emitter(_emptyPage(), tokens, options: const Options());

      final stateRead = Call(
        'context.state',
        pos: [
          const Lit('Color(0xFF000000)'),
          MapX([':hover'], [const Lit('Color(0xFFFFFFFF)')]),
        ],
        ctorConst: false,
      );
      final root = Call(
        'StateOwner',
        named: {
          'hover': const Lit('true'),
          'child': Named(
            'wrap',
            Ref(
              Call(
                'Container',
                named: {
                  'color': stateRead,
                  'child': Pick(
                    [
                      (
                        0,
                        Call(
                          'Column',
                          named: {
                            'children': ListX([
                              Cond("context.isOn(':hover')", Call('Text', pos: [const Lit("'hi'")])),
                              Call(
                                'SizedBox',
                                named: {
                                  'meta': RecordX([
                                    ('c', Tok(tokens, 'c', const Lit('Color(0xFF111111)'))),
                                    ('fn', Fn('_', Then(stateRead, '.toString()'))),
                                  ]),
                                },
                              ),
                            ]),
                          },
                        ),
                      ),
                      (768, Call('SizedBox')),
                    ],
                    tokens,
                  ),
                },
              ),
              hint: 'wrap',
              forced: false,
            ),
          ),
        },
        ctorConst: false,
      );

      // Should traverse all subtypes cleanly without crashing or dropping metadata.
      final out = emitter.lowerLocalStatesForTest(root);
      expect(out.render(false), contains('Color(0xFF000000)'));
      expect(out.render(false), contains('Color(0xFFFFFFFF)'));
    });
  });
}
