/// Regression tests for Wave 3 idiomatic responsive merging:
/// 1. Band-consistent container lowering (`FlexLine` and `Tracks` consensus across
///    viewport bands, while keeping pure-native `Row` <-> `Column` as `Flex`).
/// 2. Neutral wrapper unification (`ClipRect(clipBehavior: .none)`,
///    `LineBox(keepWords: false)` with `softWrap`/assertion guards, and
///    `StickyBlock` when non-wrapped arms hold no `Sticky`).
/// 3. Idiomatic 2-arm boolean `Pick` simplification (`(width >= bp)` / `(width < bp)`).
/// 4. Partial contiguous-arm merging in 3+ band `Pick` while preserving
///    `_bandCaches`/`_sameId` integrity across state variants (`StateOwner`).
/// 5. Live `flutter analyze --fatal-infos --fatal-warnings` + `flutter test`
///    rendering at narrow, mid, and wide viewports.
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

Map<String, dynamic> _el(
  String tag, {
  required String id,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? text,
  List<Map<String, dynamic>>? ranges,
  Map<String, dynamic>? states,
  List<dynamic>? kids,
}) => {
  'id': id,
  'tag': tag,
  if (attrs != null) 'attrs': attrs,
  'style': style ?? const {'display': 'block'},
  if (text != null) 'text': text,
  if (ranges != null) 'ranges': ranges,
  if (states != null) 'states': states,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

Page _makePage(
  Map<String, dynamic> body, {
  String id = 'wave3_demo',
  int width = 1280,
  int height = 900,
  Map<String, List<String>>? stateIndex,
}) => Page.fromJson(
  {
    'viewport': {'width': width, 'height': height},
    'fonts': const [],
    if (stateIndex != null) 'stateIndex': stateIndex,
    'root': {
      'id': 'html_root',
      'tag': 'html',
      'style': const {'display': 'block'},
      'children': [body],
    },
  },
  id: id,
);

String _emit(
  Page page, {
  Options options = const Options(plain: true, states: true, foldRepeats: true),
}) {
  final tokens = Tokens();
  final em = Emitter(page, tokens, options: options);
  em.lower();
  em.render();
  tokens.frozen = true;
  return em.render();
}

int _occurrences(String haystack, String needle) => needle.allMatches(haystack).length;

void main() {
  group('Wave 3 idiomatic responsive merging', () {
    test('band-consistent FlexLine unifies wrapping FlexLine and nowrap Row without duplicating children', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'toolbar',
            style: const {
              'display': 'flex',
              'flex-direction': 'row',
              'flex-wrap': 'nowrap',
              'align-items': 'center',
              'justify-content': 'space-between',
              'column-gap': '16px',
              'padding-top': '12px',
              'padding-bottom': '12px',
            },
            ranges: const [
              {
                'min': 0,
                'max': 767,
                'style': {
                  'flex-wrap': 'wrap',
                  'row-gap': '8px',
                  'column-gap': '8px',
                  'justify-content': 'space-between',
                },
              },
              {
                'min': 768,
                'max': null,
                'style': {
                  'flex-wrap': 'nowrap',
                  'row-gap': '0px',
                  'column-gap': '16px',
                  'justify-content': 'space-between',
                },
              },
            ],
            kids: [
              _el('div', id: 'c1', style: const {'display': 'block', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%', 'padding-left': '8px', 'padding-right': '8px'}, kids: ['Toolbar Alpha']),
              _el('div', id: 'c2', style: const {'display': 'block', 'padding-left': '8px', 'padding-right': '8px'}, kids: ['Toolbar Beta']),
              _el('div', id: 'c3', style: const {'display': 'block', 'padding-left': '8px', 'padding-right': '8px'}, kids: ['Toolbar Gamma']),
            ],
          ),
        ],
      );

      final page = _makePage(body, id: 'flex_consensus');
      final tokens = Tokens();
      final em = Emitter(page, tokens, options: const Options(plain: true, states: true, foldRepeats: true));
      em.lower();
      em.render();
      tokens.frozen = true;
      final code = em.render();
      expect(_occurrences(code, 'FlexLine('), 1, reason: 'Toolbar should unify into a single FlexLine across bands');
      expect(em.stats.flexLines, greaterThanOrEqualTo(1), reason: 'Re-lowered base band must refresh stats.flexLines');
      expect(em.stats.plainFlex, 0, reason: 'Re-lowered base band must not report stale stats.plainFlex');
      expect(_occurrences(code, 'Toolbar Alpha'), 1, reason: 'FlexLine children must not be duplicated across bands');
      expect(_occurrences(code, 'Toolbar Beta'), 1);
      expect(_occurrences(code, 'Toolbar Gamma'), 1);
      expect(code, contains('wrap: ('), reason: 'wrap should be simplified to a clean boolean expression');
      expect(code, isNot(contains('? true : false')));
      expect(code, isNot(contains('? false : true')));
    });

    test('pure native Row <-> Column responsive flex stays native Flex without forcing FlexLine', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'stack_row',
            style: const {
              'display': 'flex',
              'flex-direction': 'row',
              'align-items': 'center',
              'column-gap': '12px',
              'row-gap': '12px',
            },
            ranges: const [
              {
                'min': 0,
                'max': 767,
                'style': {'flex-direction': 'column', 'align-items': 'flex-start'},
              },
              {
                'min': 768,
                'max': null,
                'style': {'flex-direction': 'row', 'align-items': 'center'},
              },
            ],
            kids: [
              _el('div', id: 'n1', style: const {'display': 'block'}, kids: ['Native One']),
              _el('div', id: 'n2', style: const {'display': 'block'}, kids: ['Native Two']),
            ],
          ),
        ],
      );

      final code = _emit(_makePage(body, id: 'native_flex'));
      expect(code, contains('Flex('));
      expect(code, isNot(contains('FlexLine(')));
      expect(_occurrences(code, 'Native One'), 1);
      expect(_occurrences(code, 'Native Two'), 1);
    });

    test('a grid of one column, or of several with a wide cell, is a Column or a Row of the same children', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'grid_box',
            style: const {
              'display': 'grid',
              'grid-template-columns': '1fr 1fr 1fr',
              'column-gap': '16px',
              'row-gap': '16px',
            },
            ranges: const [
              {
                'min': 0,
                'max': 767,
                'style': {'grid-template-columns': '1fr'},
              },
              {
                'min': 768,
                'max': null,
                'style': {'grid-template-columns': '1fr 1fr 1fr'},
              },
            ],
            kids: [
              _el(
                'div',
                id: 'g1',
                style: const {'display': 'block', 'grid-column-start': 'span 2', 'padding-top': '10px'},
                ranges: const [
                  {'min': 0, 'max': 767, 'style': {'grid-column-start': 'auto'}},
                  {'min': 768, 'max': null, 'style': {'grid-column-start': 'span 2'}},
                ],
                kids: ['Grid Feature Card'],
              ),
              _el('div', id: 'g2', style: const {'display': 'block', 'padding-top': '10px'}, kids: ['Grid Side Card']),
            ],
          ),
        ],
      );

      final code = _emit(_makePage(body, id: 'grid_consensus'));
      expect(_occurrences(code, 'Tracks('), 0, reason: 'Both bands are stock widgets');
      expect(_occurrences(code, 'IntrinsicHeight(child: Row('), 1);
      expect(_occurrences(code, 'Expanded(flex: 2'), 1);
      expect(_occurrences(code, 'Grid Feature Card'), 1, reason: 'Grid children must not be duplicated across bands');
      expect(_occurrences(code, 'Grid Side Card'), 1);
    });

    test('LineBox neutral wrapper unifies wrapping text with clean boolean props and skips softWrap: false', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          // 1. Wrapping text: LineBox (lineHeight 22.5px + keepWords true) at <768, plain Text (break-word) at >=768
          _el(
            'p',
            id: 'p_wrap',
            style: const {
              'display': 'block',
              'width': '240px',
            },
            text: const {
              'font-size': '15px',
              'color': 'rgb(15, 23, 42)',
              'overflow-wrap': 'break-word',
              'line-height': 'normal',
            },
            ranges: const [
              {
                'min': 0,
                'max': 767,
                'text': {'overflow-wrap': 'normal', 'line-height': '22.5px'},
              },
              {
                'min': 768,
                'max': null,
                'text': {'overflow-wrap': 'break-word', 'line-height': 'normal'},
              },
            ],
            kids: ['Unified wrapping paragraph text'],
          ),
          // 2. overflow-wrap: anywhere at <768 vs break-word at >=768 inside flex
          //    -> LineBox(keepWords: false, anywhere: (width < 768))
          _el(
            'div',
            id: 'any_flex',
            style: const {'display': 'flex', 'flex-direction': 'row', 'width': '240px'},
            kids: [
              _el(
                'p',
                id: 'p_any',
                style: const {
                  'display': 'block',
                  'flex-grow': '1',
                  'flex-shrink': '1',
                  'flex-basis': '0%',
                },
                text: const {
                  'font-size': '14px',
                  'color': 'rgb(15, 23, 42)',
                  'overflow-wrap': 'break-word',
                  'line-height': 'normal',
                },
                ranges: const [
                  {
                    'min': 0,
                    'max': 767,
                    'text': {'overflow-wrap': 'anywhere'},
                  },
                  {
                    'min': 768,
                    'max': null,
                    'text': {'overflow-wrap': 'break-word'},
                  },
                ],
                kids: ['supercalifragilistic_unbreakable_identifier'],
              ),
            ],
          ),
          // 3. Negative guard: softWrap: false (white-space: nowrap) at >=768 vs wrapping LineBox at <768
          _el(
            'p',
            id: 'p_nowrap',
            style: const {
              'display': 'block',
              'width': '240px',
            },
            text: const {
              'font-size': '14px',
              'color': 'rgb(15, 23, 42)',
              'white-space': 'nowrap',
              'overflow-wrap': 'normal',
            },
            ranges: const [
              {
                'min': 0,
                'max': 767,
                'text': {'white-space': 'normal', 'line-height': '22.5px'},
              },
              {
                'min': 768,
                'max': null,
                'text': {'white-space': 'nowrap', 'line-height': 'normal'},
              },
            ],
            kids: ['Nowrap guarded heading that wraps onto two lines on narrow viewports'],
          ),
        ],
      );

      final code = _emit(_makePage(body, id: 'linebox_neutral'));
      expect(_occurrences(code, 'Unified wrapping paragraph text'), 1);
      expect(_occurrences(code, 'supercalifragilistic_unbreakable_identifier'), 1);
      expect(code, contains('keepWords: false'));
      expect(code, contains('anywhere: ('));
      expect(code, isNot(contains('? true : false')));
      expect(code, isNot(contains('? false : true')));
      // `p_nowrap` has `softWrap: false` in the wide band, so it must NOT wrap
      // `softWrap: false` inside a neutral `LineBox`.
      expect(_occurrences(code, 'Nowrap guarded heading that wraps onto two lines on narrow viewports'), 2);
    });

    test('ClipRect neutral wrapper merges overflow: hidden and overflow: visible via Clip.none', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'clip_box',
            style: const {
              'display': 'block',
              'overflow-x': 'visible',
              'overflow-y': 'visible',
              'padding-top': '12px',
              'padding-bottom': '12px',
            },
            ranges: const [
              {
                'min': 0,
                'max': 767,
                'style': {'overflow-x': 'hidden', 'overflow-y': 'hidden'},
              },
              {
                'min': 768,
                'max': null,
                'style': {'overflow-x': 'visible', 'overflow-y': 'visible'},
              },
            ],
            kids: [
              _el('div', id: 'clip_child', style: const {'display': 'block'}, kids: ['Single Clipped Content']),
            ],
          ),
        ],
      );

      final code = _emit(_makePage(body, id: 'cliprect_neutral'));
      expect(code, contains('ClipRect('));
      expect(code, contains('clipBehavior:'));
      expect(code, contains('.none'));
      expect(_occurrences(code, 'Single Clipped Content'), 1);
    });

    test('StickyBlock neutral wrapper merges responsive sticky container without duplicating subtree', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'sticky_parent',
            style: const {'display': 'block', 'padding-top': '12px', 'padding-bottom': '12px'},
            kids: [
              _el(
                'div',
                id: 'sticky_rail',
                style: const {'display': 'block', 'position': 'sticky', 'top': '16px'},
                ranges: const [
                  {'min': 0, 'max': 767, 'style': {'position': 'static', 'top': 'auto'}},
                  {'min': 768, 'max': null, 'style': {'position': 'sticky', 'top': '16px'}},
                ],
                kids: [
                  _el('div', id: 'rail_body', style: const {'display': 'block'}, kids: ['Sticky Rail Item']),
                ],
              ),
              _el('div', id: 'main_copy', style: const {'display': 'block'}, kids: ['Main Body Copy']),
            ],
          ),
        ],
      );

      final code = _emit(_makePage(body, id: 'sticky_neutral'));
      expect(code, contains('StickyBlock('));
      expect(_occurrences(code, 'Main Body Copy'), 1);
    });

    test('3+ band partial contiguous merge preserves _bandCaches/_sameId and StateOwner focus states', () {
      // Exact regression shape for dev_08 / held_02:
      // 3 bands [0, 600, 960] where band 0 has a distinct outer widget while
      // bands 600 and 960 share a mergeable container with a `:focus-visible`
      // interactive button inside.
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'panel',
            style: const {
              'display': 'flex',
              'flex-direction': 'row',
              'column-gap': '20px',
              'padding-top': '16px',
              'padding-bottom': '16px',
            },
            ranges: const [
              {
                'min': 0,
                'max': 599,
                'style': {
                  'display': 'grid',
                  'grid-template-columns': 'repeat(auto-fit, minmax(90px, 1fr))',
                  'column-gap': '8px',
                  'padding-top': '8px',
                  'padding-bottom': '8px',
                },
              },
              {
                'min': 600,
                'max': 959,
                'style': {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'column-gap': '12px',
                  'padding-top': '12px',
                  'padding-bottom': '12px',
                },
              },
              {
                'min': 960,
                'max': null,
                'style': {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'column-gap': '20px',
                  'padding-top': '16px',
                  'padding-bottom': '16px',
                },
              },
            ],
            kids: [
              _el(
                'button',
                id: 'action_btn',
                style: const {
                  'display': 'flex',
                  'align-items': 'center',
                  'cursor': 'pointer',
                  'padding-left': '14px',
                  'padding-right': '14px',
                  'padding-top': '8px',
                  'padding-bottom': '8px',
                  'background-color': 'rgb(37, 99, 235)',
                },
                ranges: const [
                  {'min': 0, 'max': 599, 'style': {'padding-left': '8px', 'padding-right': '8px'}},
                  {'min': 600, 'max': 959, 'style': {'padding-left': '10px', 'padding-right': '10px'}},
                  {'min': 960, 'max': null, 'style': {'padding-left': '14px', 'padding-right': '14px'}},
                ],
                states: const {
                  'action_btn:focus-visible': {
                    'style': {'outline-color': 'rgb(59, 130, 246)', 'outline-style': 'solid', 'outline-width': '2px'},
                  },
                },
                text: const {'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                kids: ['Resolve Thread'],
              ),
              _el('div', id: 'meta_lbl', style: const {'display': 'block'}, kids: ['Panel Meta']),
            ],
          ),
        ],
      );

      final page = _makePage(
        body,
        id: 'partial_band_state',
        stateIndex: const {'action_btn:focus-visible': ['action_btn']},
      );
      final code = _emit(page);
      expect(code, contains('Resolve Thread'));
      // Must never emit degenerate self-equal Pick arms from corrupted `_sameId`.
      expect(code, isNot(contains('? () {} : () {}')));
      // Bands 600 and 960 must merge their Row into one arm with spacing ternary.
      expect(code, contains('spacing: ('));
    });

    test('P1 #1: responsive slotLoop children merge under one for-loop without invalid ternary for-elements', () {
      // Exact Astra repro: Wrap | Row | Row at 0/600/960 with slotLoop count 3
      // and responsive widths 34/38/48, plus a 2-band forced FlexLine slotLoop.
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'loop_wrap_row',
            style: const {
              'display': 'flex',
              'flex-direction': 'row',
              'flex-wrap': 'nowrap',
              'column-gap': '8px',
            },
            ranges: const [
              {'min': 0, 'max': 599, 'style': {'flex-wrap': 'wrap', 'row-gap': '6px', 'column-gap': '6px'}},
              {'min': 600, 'max': 959, 'style': {'flex-wrap': 'nowrap', 'row-gap': '0px', 'column-gap': '8px'}},
              {'min': 960, 'max': null, 'style': {'flex-wrap': 'nowrap', 'row-gap': '0px', 'column-gap': '12px'}},
            ],
            kids: [
              {
                'id': 'loop_tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '48px', 'height': '20px', 'background-color': 'rgb(59, 130, 246)'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'width': '34px'}},
                  {'min': 600, 'max': 959, 'style': {'width': '38px'}},
                  {'min': 960, 'max': null, 'style': {'width': '48px'}},
                ],
              },
            ],
          ),
          _el(
            'div',
            id: 'loop_flexline',
            style: const {
              'display': 'flex',
              'flex-direction': 'row',
              'flex-wrap': 'nowrap',
              'column-gap': '8px',
            },
            ranges: const [
              {'min': 0, 'max': 599, 'style': {'flex-wrap': 'wrap', 'row-gap': '6px'}},
              {'min': 600, 'max': null, 'style': {'flex-wrap': 'nowrap', 'row-gap': '0px'}},
            ],
            kids: [
              {
                'id': 'loop_fl_item',
                'tag': 'div',
                'slotLoop': const {'var': 'j', 'count': '3'},
                'style': const {'display': 'block', 'flex-grow': '1', 'flex-basis': '0%', 'height': '18px', 'width': '48px'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'width': '34px'}},
                  {'min': 600, 'max': null, 'style': {'width': '48px'}},
                ],
              },
            ],
          ),
        ],
      );

      final code = _emit(_makePage(body, id: 'slot_loop_merge'));
      expect(code, contains('for (var i = 0; i < 3; i++)'));
      expect(code, contains('for (var j = 0; j < 3; j++)'));
      expect(RegExp(r'\?\s*for\s*\(').hasMatch(code), isFalse, reason: 'Must never emit invalid ternary around collection-for');
      expect(RegExp(r':\s*for\s*\(').hasMatch(code), isFalse, reason: 'Must never emit invalid ternary around collection-for');
    });

    test('P1 #2: LineBox state-variant merge never combines independent keepWords and anywhere flags', () {
      // Exact Astra repro: 220px flex paragraph with break-word + 21.5px below 600,
      // normal above, :hover normal wrapping at 22.5px, and :focus-visible anywhere.
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'p_host',
            style: const {'display': 'flex', 'flex-direction': 'row', 'width': '220px'},
            kids: [
              _el(
                'p',
                id: 'p_dual',
                style: const {'display': 'block', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%'},
                text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)', 'overflow-wrap': 'break-word', 'line-height': 'normal'},
                ranges: const [
                  {'min': 0, 'max': 599, 'text': {'overflow-wrap': 'break-word', 'line-height': '21.5px'}},
                  {'min': 600, 'max': null, 'text': {'overflow-wrap': 'break-word', 'line-height': 'normal'}},
                ],
                states: const {
                  'p_dual:hover': {
                    'text': {'overflow-wrap': 'normal', 'line-height': '22.5px'},
                  },
                  'p_dual:focus-visible': {
                    'text': {'overflow-wrap': 'anywhere', 'line-height': 'normal'},
                  },
                },
                kids: ['supercalifragilistic_hover_focus_token'],
              ),
            ],
          ),
        ],
      );

      final page = _makePage(
        body,
        id: 'linebox_dual_state',
        stateIndex: const {
          'p_dual:hover': ['p_dual'],
          'p_dual:focus-visible': ['p_dual'],
        },
      );
      final code = _emit(page);
      // Must never emit a single LineBox that takes both dynamic keepWords and
      // dynamic anywhere from independent states.
      expect(
        RegExp(r'LineBox\([^)]*keepWords:[^,)]*Hover[^)]*anywhere:[^,)]*Focus', dotAll: true).hasMatch(code),
        isFalse,
      );
      expect(
        RegExp(r'LineBox\([^)]*keepWords:[^,)]*hover[^)]*anywhere:[^,)]*focus', dotAll: true).hasMatch(code),
        isFalse,
      );
    });

    test('P1 #3: gradient Container fusion preserves responsive ClipRect clipBehavior instead of hardcoding hardEdge', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'grad_card',
            style: const {
              'display': 'block',
              'width': '120px',
              'height': '30px',
              'background-image': 'linear-gradient(90deg, rgb(37, 99, 235), rgb(16, 185, 129))',
              'overflow-x': 'visible',
              'overflow-y': 'visible',
            },
            ranges: const [
              {'min': 0, 'max': 599, 'style': {'overflow-x': 'hidden', 'overflow-y': 'hidden'}},
              {'min': 600, 'max': null, 'style': {'overflow-x': 'visible', 'overflow-y': 'visible'}},
            ],
            kids: [
              _el(
                'div',
                id: 'big_child',
                style: const {'display': 'block', 'width': '210px', 'height': '60px', 'background-color': 'rgb(245, 158, 11)'},
              ),
            ],
          ),
        ],
      );

      final code = _emit(_makePage(body, id: 'grad_clip'));
      expect(code, contains('clipBehavior: ('));
      expect(code, contains('.none'));
      expect(code, contains('.hardEdge'));
      expect(code, isNot(contains('clipBehavior: .hardEdge,')));
    });

    test('P1 #4: _mergeList validates order for keys absent at base band (50px 1fr | 1fr 80px | 1fr and hidden-at-base flex order)', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'grid_order',
            style: const {'display': 'grid', 'grid-template-columns': '1fr', 'grid-template-rows': 'auto'},
            ranges: const [
              {'min': 0, 'max': 599, 'style': {'grid-template-columns': '50px 1fr', 'grid-template-rows': '75px'}},
              {'min': 600, 'max': 959, 'style': {'grid-template-columns': '1fr 80px', 'grid-template-rows': '75px'}},
              {'min': 960, 'max': null, 'style': {'grid-template-columns': '1fr', 'grid-template-rows': 'auto'}},
            ],
            kids: [
              _el('div', id: 'cell_a', style: const {'display': 'block'}, kids: ['Cell A']),
              _el('div', id: 'cell_b', style: const {'display': 'block'}, kids: ['Cell B']),
            ],
          ),
          _el(
            'div',
            id: 'flex_order',
            style: const {'display': 'flex', 'flex-direction': 'row'},
            kids: [
              _el(
                'div',
                id: 'fa',
                style: const {'display': 'none', 'order': '0'},
                ranges: const [
                  {'min': 0, 'max': 599, 'style': {'display': 'block', 'order': '0'}},
                  {'min': 600, 'max': 959, 'style': {'display': 'block', 'order': '2'}},
                  {'min': 960, 'max': null, 'style': {'display': 'none', 'order': '0'}},
                ],
                kids: ['Flex HiddenAtBase'],
              ),
              _el('div', id: 'fb', style: const {'display': 'block', 'order': '1'}, kids: ['Flex Anchor']),
            ],
          ),
        ],
      );

      final code = _emit(_makePage(body, id: 'order_absent_base'));
      // Middle band (600..959) MUST have TrackSize.flex(1) before TrackSize.fixed(80), NOT fixed first!
      expect(code, matches(RegExp(r'\[TrackSize\.flex\(1\),\s*TrackSize\.fixed\(80\),?\s*\]')));
      expect(code, matches(RegExp(r'\[TrackSize\.fixed\(50\),\s*TrackSize\.flex\(1\),?\s*\]')));
      // Hidden-at-base flex child must not lose its order inversion between <600 and 600..959.
      expect(code, contains('Flex HiddenAtBase'));
      expect(code, contains('Flex Anchor'));
      expect(code, contains('[textAlt, text'));
    });

    test('P2 #2: state-only layout change across bands triggers consensus instead of stale patched fork', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'state_bar',
            style: const {
              'display': 'flex',
              'flex-direction': 'row',
              'flex-wrap': 'nowrap',
              'column-gap': '12px',
            },
            ranges: const [
              {
                'min': 0,
                'max': 767,
                'style': {'flex-wrap': 'nowrap', 'column-gap': '8px'},
                'states': {
                  'state_bar:hover': {
                    'style': {'flex-wrap': 'wrap', 'row-gap': '6px'},
                  },
                },
              },
              {
                'min': 768,
                'max': null,
                'style': {'flex-wrap': 'nowrap', 'column-gap': '12px'},
              },
            ],
            kids: [
              _el('div', id: 'sb1', style: const {'display': 'block', 'flex-grow': '1', 'flex-basis': '0%'}, kids: ['State Alpha']),
              _el('div', id: 'sb2', style: const {'display': 'block'}, kids: ['State Beta']),
            ],
          ),
        ],
      );

      final page = _makePage(
        body,
        id: 'state_consensus',
        stateIndex: const {'state_bar:hover': ['state_bar']},
      );
      final code = _emit(page);
      expect(code, contains('FlexLine('));
      // Patched-band consensus must unify :hover across <768 and >=768 into a
      // single FlexLine rather than emitting a separate Row/FlexLine width fork.
      expect(_occurrences(code, 'FlexLine('), 1);
      expect(_occurrences(code, 'State Alpha'), lessThanOrEqualTo(2));
    });

    test('live Flutter analyze + widget test at 400, 700, and 1024 widths (focus, hover, clip, and grid geometry)', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          // 1. FlexLine consensus
          _el(
            'div',
            id: 'bar',
            style: const {
              'display': 'flex',
              'flex-direction': 'row',
              'flex-wrap': 'nowrap',
              'justify-content': 'space-between',
              'column-gap': '16px',
            },
            ranges: const [
              {'min': 0, 'max': 767, 'style': {'flex-wrap': 'wrap', 'row-gap': '8px', 'column-gap': '8px'}},
              {'min': 768, 'max': null, 'style': {'flex-wrap': 'nowrap', 'row-gap': '0px', 'column-gap': '16px'}},
            ],
            kids: [
              _el('div', id: 'b1', style: const {'display': 'block', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%'}, kids: ['Item A']),
              _el('div', id: 'b2', style: const {'display': 'block'}, kids: ['Item B']),
            ],
          ),
          // 2. Tracks consensus + P1 #4 non-base track order inversion (50px 1fr | 1fr 80px | 1fr)
          _el(
            'div',
            id: 'grid_ord',
            style: const {'display': 'grid', 'grid-template-columns': '1fr', 'grid-template-rows': 'auto'},
            ranges: const [
              {'min': 0, 'max': 599, 'style': {'grid-template-columns': '50px 1fr', 'grid-template-rows': '75px'}},
              {'min': 600, 'max': 959, 'style': {'grid-template-columns': '1fr 80px', 'grid-template-rows': '75px'}},
              {'min': 960, 'max': null, 'style': {'grid-template-columns': '1fr', 'grid-template-rows': 'auto'}},
            ],
            kids: [
              _el('div', id: 'gc1', style: const {'display': 'block'}, kids: ['Grid Cell One']),
              _el('div', id: 'gc2', style: const {'display': 'block'}, kids: ['Grid Cell Two']),
            ],
          ),
          // 3. P1 #3 gradient card with responsive ClipRect -> Container fusion
          _el(
            'div',
            id: 'grad_card',
            style: const {
              'display': 'block',
              'width': '120px',
              'height': '30px',
              'background-image': 'linear-gradient(90deg, rgb(37, 99, 235), rgb(16, 185, 129))',
              'overflow-x': 'visible',
              'overflow-y': 'visible',
            },
            ranges: const [
              {'min': 0, 'max': 599, 'style': {'overflow-x': 'hidden', 'overflow-y': 'hidden'}},
              {'min': 600, 'max': null, 'style': {'overflow-x': 'visible', 'overflow-y': 'visible'}},
            ],
            kids: [
              _el('div', id: 'grad_child', style: const {'display': 'block', 'width': '210px', 'height': '60px'}, kids: ['Grad Child']),
            ],
          ),
          // 4. P1 #2 LineBox hover + focus-visible dual state (must never trigger assert(!anywhere || !keepWords))
          _el(
            'div',
            id: 'dual_row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'width': '220px'},
            kids: [
              _el(
                'p',
                id: 'dual_p',
                style: const {'display': 'block', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%', 'min-width': '0px'},
                text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)', 'overflow-wrap': 'break-word', 'line-height': 'normal'},
                ranges: const [
                  {'min': 0, 'max': 599, 'text': {'overflow-wrap': 'break-word', 'line-height': '21.5px'}},
                  {'min': 600, 'max': null, 'text': {'overflow-wrap': 'break-word', 'line-height': 'normal'}},
                ],
                states: const {
                  'dual_p:hover': {
                    'text': {'overflow-wrap': 'normal', 'line-height': '22.5px'},
                  },
                  'dual_p:focus-visible': {
                    'text': {'overflow-wrap': 'anywhere', 'line-height': 'normal'},
                  },
                },
                kids: ['supercalifragilistic_dual_live_token'],
              ),
            ],
          ),
          // 5. P1 #1 responsive slotLoop inside Wrap | Row | Row
          _el(
            'div',
            id: 'slot_box',
            style: const {'display': 'flex', 'flex-direction': 'row', 'flex-wrap': 'nowrap', 'column-gap': '8px'},
            ranges: const [
              {'min': 0, 'max': 599, 'style': {'flex-wrap': 'wrap', 'row-gap': '6px', 'column-gap': '6px'}},
              {'min': 600, 'max': 959, 'style': {'flex-wrap': 'nowrap', 'row-gap': '0px', 'column-gap': '8px'}},
              {'min': 960, 'max': null, 'style': {'flex-wrap': 'nowrap', 'row-gap': '0px', 'column-gap': '12px'}},
            ],
            kids: [
              {
                'id': 'slot_tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '48px', 'height': '20px', 'background-color': 'rgb(59, 130, 246)'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'width': '34px'}},
                  {'min': 600, 'max': 959, 'style': {'width': '38px'}},
                  {'min': 960, 'max': null, 'style': {'width': '48px'}},
                ],
                'children': const [
                  {'text': 'Tile'},
                ],
              },
            ],
          ),
          // 6. 3-band partial merge with :focus-visible StateOwner
          _el(
            'div',
            id: 'tri',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '18px'},
            ranges: const [
              {'min': 0, 'max': 599, 'style': {'display': 'grid', 'grid-template-columns': '1fr 1fr', 'column-gap': '6px'}},
              {'min': 600, 'max': 959, 'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '10px'}},
              {'min': 960, 'max': null, 'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '18px'}},
            ],
            kids: [
              _el(
                'button',
                id: 'tri_btn',
                style: const {'display': 'flex', 'cursor': 'pointer', 'background-color': 'rgb(15, 23, 42)'},
                states: const {
                  'tri_btn:focus-visible': {
                    'style': {'outline-color': 'rgb(59, 130, 246)', 'outline-style': 'solid', 'outline-width': '2px'},
                  },
                },
                text: const {'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
                kids: ['Submit'],
              ),
              _el('div', id: 'tri_note', style: const {'display': 'block'}, kids: ['Note']),
            ],
          ),
        ],
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_wave3_live_');
      try {
        final page = _makePage(
          body,
          id: 'wave3_live',
          stateIndex: const {
            'dual_p:hover': ['dual_p'],
            'dual_p:focus-visible': ['dual_p'],
            'tri_btn:focus-visible': ['tri_btn'],
          },
        );
        writePackage(
          [page],
          tmp.path,
          name: 'h2f_wave3_live',
          options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
        );

        final getRes = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
        expect(getRes.exitCode, 0, reason: 'flutter pub get failed:\n${getRes.stdout}\n${getRes.stderr}');

        final analyzeRes = Process.runSync(
          'flutter',
          ['analyze', '--fatal-infos', '--fatal-warnings'],
          workingDirectory: tmp.path,
        );
        expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

        File('${tmp.path}/test/wave3_runtime_test.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync('''
import 'dart:ui' show PointerDeviceKind;
import 'package:css_box/css_box.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_live/h2f_wave3_live.dart';

void main() {
  for (final w in const [400.0, 700.0, 1024.0]) {
    testWidgets('renders, exercises hover+focus, clip, and grid geometry at width \$w', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = Size(w, 900);
      addTearDown(tester.view.reset);
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);

      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: FocusScope(
            autofocus: true,
            child: Wave3Live(),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Item A'), findsOneWidget);
      expect(find.text('Tile'), findsNWidgets(3));
      expect(find.text('Submit'), findsOneWidget);

      // Verify P1 #4 grid track geometry:
      // 400px -> [50, 350], 700px -> [620, 80], 1024px -> stacked [1024, 1024].
      final r1 = tester.getRect(find.text('Grid Cell One'));
      final r2 = tester.getRect(find.text('Grid Cell Two'));
      if (w == 400.0) {
        expect(r1.left, closeTo(0, 0.5));
        expect(r2.left, closeTo(50, 0.5));
      } else if (w == 700.0) {
        expect(r1.left, closeTo(0, 0.5));
        expect(r2.left, closeTo(620, 0.5));
      } else {
        expect(r1.left, closeTo(0, 0.5));
        expect(r2.left, closeTo(0, 0.5));
        expect(r2.top, greaterThan(r1.top));
      }

      // Verify P1 #3 responsive gradient Container clipBehavior.
      final gradContainer = tester.widget<Container>(
        find.ancestor(of: find.text('Grad Child'), matching: find.byType(Container)).first,
      );
      expect(gradContainer.clipBehavior, w < 600 ? Clip.hardEdge : Clip.none);

      // Verify P1 #2 hover alone AND simultaneous hover + keyboard focus-visible
      // on dual_p both transition LineBox cleanly without violating
      // assert(!anywhere || !keepWords).
      final dualFinder = find.text('supercalifragilistic_dual_live_token');
      expect(dualFinder, findsOneWidget);
      LineBox dualLineBox() => tester.widget<LineBox>(
        find.ancestor(of: dualFinder, matching: find.byType(LineBox)).first,
      );
      expect(dualLineBox().keepWords, isFalse);
      expect(dualLineBox().anywhere, isFalse);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(dualFinder));
      await tester.pump();
      expect(dualLineBox().keepWords, isTrue);
      expect(dualLineBox().anywhere, isFalse);
      expect(dualLineBox().lineHeight, closeTo(22.5, 0.01));
      final dualFocusNode = Focus.of(tester.element(dualFinder));
      dualFocusNode.requestFocus();
      await tester.pumpAndSettle();
      expect(dualFocusNode.hasPrimaryFocus, isTrue);
      expect(dualLineBox().keepWords, isFalse);
      expect(dualLineBox().anywhere, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
''');

        final testRes = Process.runSync('flutter', ['test', 'test/wave3_runtime_test.dart'], workingDirectory: tmp.path);
        expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('Audit #2 P1 #1: state merge preserves both responsive-order Cond(ForX) positions for revealed slotLoop', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              _el('div', id: 'a', style: const {'display': 'block', 'width': '50px', 'height': '20px', 'order': '1'}, kids: ['A']),
              _el('div', id: 'bb', style: const {'display': 'block', 'width': '50px', 'height': '20px', 'order': '1'}, kids: ['B']),
              {
                'id': 'c',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'none', 'width': '60px', 'height': '20px', 'order': '2'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'order': '0'}},
                  {'min': 600, 'max': null, 'style': {'order': '2'}},
                ],
                'states': const {
                  'row:hover': {
                    'style': {'display': 'block'},
                  },
                },
                'children': const [
                  {'text': 'C'},
                ],
              },
            ],
          ),
        ],
      );

      final page = _makePage(
        body,
        id: 'cond_forx_dup',
        stateIndex: const {'row:hover': ['c']},
      );
      final code = _emit(page);
      expect(_occurrences(code, 'for (var i = 0; i < 3; i++)'), 2, reason: 'Both <600 and >=600 hover positions must survive state merge');
      expect(code, contains('width < 600'));
      expect(code, contains('width >= 600'));
    });

    test('Audit #2 P1 #2: merged ForX preserves hover state reads through _scopeStates and stateful promotion', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'flex-wrap': 'nowrap', 'column-gap': '8px'},
            ranges: const [
              {'min': 0, 'max': 599, 'style': {'flex-wrap': 'wrap', 'row-gap': '6px'}},
              {'min': 600, 'max': null, 'style': {'flex-wrap': 'nowrap', 'row-gap': '0px'}},
            ],
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '90px', 'height': '20px', 'background-color': 'rgb(1, 2, 3)'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'width': '60px'}},
                  {'min': 600, 'max': null, 'style': {'width': '90px'}},
                ],
                'states': const {
                  'row:hover': {
                    'style': {'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'Hover Tile'},
                ],
              },
            ],
          ),
        ],
      );

      final page = _makePage(
        body,
        id: 'forx_hover_read',
        stateIndex: const {'row:hover': ['tile']},
      );
      final code = _emit(page);
      expect(code, contains('MouseRegion('), reason: 'StateOwner hover listener must not be pruned when read inside merged ForX');
      expect(code, contains('0xFF010203'));
      expect(code, contains('0xFF0A0B0C'));
      expect(code, contains('for (var i = 0; i < 3; i++)'));
    });

    test('Audit #2 P2 #2: re-lowering base band refreshes stats._locations for manifest emitter_gap diagnostics', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'fit_grid',
            style: const {
              'display': 'grid',
              'grid-template-columns': '1fr',
              'grid-auto-columns': 'fit-content(calc(20% + 2px))',
            },
            ranges: const [
              {'min': 0, 'max': 599, 'style': {'grid-template-columns': '50px 1fr', 'grid-template-rows': '75px'}},
              {'min': 600, 'max': null, 'style': {'grid-template-columns': '1fr', 'grid-template-rows': 'auto'}},
            ],
            kids: [
              _el('div', id: 'fg1', style: const {'display': 'block'}, kids: ['One']),
              _el('div', id: 'fg2', style: const {'display': 'block'}, kids: ['Two']),
            ],
          ),
        ],
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_wave3_diag_');
      try {
        final emitted = emitPagesDetailed(
          [_makePage(body, id: 'fit_grid_diag')],
          tmp.path,
          const Options(plain: true, states: false, foldRepeats: true),
        );
        final gapDiags = emitted.manifest.diagnostics.where((d) => d.category == 'emitter_gap').toList();
        expect(gapDiags, isNotEmpty, reason: 'Re-lowered base band must preserve stats._locations for manifest diagnostics');
        expect(gapDiags.any((d) => d.message.contains('fit-content')), isTrue);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('Audit #3 P1 #1: _variantTest negates compound hover+focus on hover-only split Cond(ForX)', () {
      final body = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              _el('div', id: 'a', style: const {'display': 'block', 'width': '50px', 'height': '20px', 'order': '1'}, kids: ['A']),
              _el('div', id: 'bb', style: const {'display': 'block', 'width': '50px', 'height': '20px', 'order': '1'}, kids: ['B']),
              {
                'id': 'c',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'none', 'width': '60px', 'height': '20px', 'order': '2'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'order': '0'}},
                  {'min': 600, 'max': null, 'style': {'order': '2'}},
                ],
                'states': const {
                  'row:hover': {
                    'style': {'display': 'block'},
                  },
                  'row:focus-visible': {
                    'style': {'display': 'block', 'order': '2'},
                    'ranges': [
                      {'min': 0, 'max': 599, 'style': {'display': 'block', 'order': '2'}},
                      {'min': 600, 'max': null, 'style': {'display': 'block', 'order': '2'}},
                    ],
                  },
                  'row:hover row:focus-visible': {
                    'style': {'display': 'block', 'order': '2'},
                    'ranges': [
                      {'min': 0, 'max': 599, 'style': {'display': 'block', 'order': '2'}},
                      {'min': 600, 'max': null, 'style': {'display': 'block', 'order': '2'}},
                    ],
                  },
                },
                'children': const [
                  {'text': 'C'},
                ],
              },
            ],
          ),
        ],
      );

      final page = _makePage(
        body,
        id: 'compound_cond_forx',
        stateIndex: const {
          'row:hover': ['c'],
          'row:focus-visible': ['c'],
          'row:hover row:focus-visible': ['c'],
        },
      );
      final code = _emit(page);
      expect(_occurrences(code, 'for (var i = 0; i < 3; i++)'), 2);
      expect(code, contains('width < 600'));
      expect(code, contains('width >= 600'));
      // Hover-only split positions must exclude simultaneous hover+focus-visible.
      expect(
        code,
        contains('!_el1FocusVisible.value && _el1Hovered.value'),
        reason: 'Hover-only split loops must guard against compound hover+focus-visible',
      );
    });

    test('Audit #3 P1 #2: loop-owned tile:hover isolates per iteration in slotLoop, hostRepeat, and FlexCell width', () {
      // 1. slotLoop tile:hover inside unified 1%-gap wrapping FlexLine.
      final slotLoopBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'flex-wrap': 'nowrap', 'column-gap': '1%'},
            ranges: const [
              {'min': 0, 'max': 599, 'style': {'flex-wrap': 'wrap', 'row-gap': '6px'}},
              {'min': 600, 'max': null, 'style': {'flex-wrap': 'nowrap', 'row-gap': '0px'}},
            ],
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '90px', 'height': '20px', 'background-color': 'rgb(1, 2, 3)'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'width': '60px'}},
                  {'min': 600, 'max': null, 'style': {'width': '90px'}},
                ],
                'states': const {
                  'tile:hover': {
                    'style': {'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'Tile'},
                ],
              },
            ],
          ),
        ],
      );
      final slotCode = _emit(
        _makePage(
          slotLoopBody,
          id: 'tile_hover_slot_loop',
          stateIndex: const {'tile:hover': ['tile']},
        ),
      );
      expect(slotCode, contains('_LocalNotifier<bool>('), reason: 'Loop-owned tile:hover must isolate state per iteration');
      expect(slotCode, isNot(contains('_el1Hovered')), reason: 'Must not allocate a single shared screen-level ValueNotifier');
      expect(slotCode, contains('FlexLine('));
      expect(slotCode, contains('for (var i = 0; i < 3; i++)'));

      // 2. hostRepeat tile:hover.
      final hostRepeatBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'hostRepeat': const {'collection': 'items', 'itemVar': 'i', 'countExpr': '3'},
                'style': const {'display': 'block', 'width': '60px', 'height': '20px', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:hover': {
                    'style': {'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'HostTile'},
                ],
              },
            ],
          ),
        ],
      );
      final hostCode = _emit(
        _makePage(
          hostRepeatBody,
          id: 'tile_hover_host_repeat',
          stateIndex: const {'tile:hover': ['tile']},
        ),
      );
      expect(hostCode, contains('_LocalNotifier<bool>('), reason: 'hostRepeat tile:hover must also isolate state per iteration');
      expect(hostCode, isNot(contains('_el1Hovered')));

      // 3. FlexCell-read tile:hover (width changes on hover inside 1%-gap FlexLine -> ValueNotifier<Set<int>>).
      final flexCellHoverBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '60px', 'height': '20px', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:hover': {
                    'style': {'width': '90px', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'GrowTile'},
                ],
              },
            ],
          ),
        ],
      );
      final flexCellCode = _emit(
        _makePage(
          flexCellHoverBody,
          id: 'tile_hover_flexcell_width',
          stateIndex: const {'tile:hover': ['tile']},
        ),
      );
      expect(flexCellCode, contains('ValueNotifier<Set<int>>(<int>{})'));
      expect(flexCellCode, contains('.value.contains(i)'));
    });

    test('Audit #3 P1 #1 & #2 live Flutter test: compound hover+focus loop count & per-iteration tile:hover isolation', () {
      // Screen 1: Audit #3 P1 #1 repro (hover split <600/>=600 + focus-visible + hover+focus-visible).
      final compoundBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              _el('div', id: 'a', style: const {'display': 'block', 'width': '50px', 'height': '20px', 'order': '1'}, kids: ['A']),
              _el('div', id: 'bb', style: const {'display': 'block', 'width': '50px', 'height': '20px', 'order': '1'}, kids: ['B']),
              {
                'id': 'c',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'none', 'width': '60px', 'height': '20px', 'order': '2'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'order': '0'}},
                  {'min': 600, 'max': null, 'style': {'order': '2'}},
                ],
                'states': const {
                  'row:hover': {
                    'style': {'display': 'block'},
                  },
                  'row:focus-visible': {
                    'style': {'display': 'block', 'order': '2'},
                    'ranges': [
                      {'min': 0, 'max': 599, 'style': {'display': 'block', 'order': '2'}},
                      {'min': 600, 'max': null, 'style': {'display': 'block', 'order': '2'}},
                    ],
                  },
                  'row:hover row:focus-visible': {
                    'style': {'display': 'block', 'order': '2'},
                    'ranges': [
                      {'min': 0, 'max': 599, 'style': {'display': 'block', 'order': '2'}},
                      {'min': 600, 'max': null, 'style': {'display': 'block', 'order': '2'}},
                    ],
                  },
                },
                'children': const [
                  {'text': 'C'},
                ],
              },
            ],
          ),
        ],
      );

      // Screen 2: Audit #3 P1 #2 repro (tile:hover inside 1%-gap unified FlexLine slotLoop).
      final isolatedBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'flex-wrap': 'nowrap', 'column-gap': '1%'},
            ranges: const [
              {'min': 0, 'max': 599, 'style': {'flex-wrap': 'wrap', 'row-gap': '6px'}},
              {'min': 600, 'max': null, 'style': {'flex-wrap': 'nowrap', 'row-gap': '0px'}},
            ],
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '90px', 'height': '20px', 'background-color': 'rgb(1, 2, 3)'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'width': '60px'}},
                  {'min': 600, 'max': null, 'style': {'width': '90px'}},
                ],
                'states': const {
                  'tile:hover': {
                    'style': {'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'IsoTile'},
                ],
              },
            ],
          ),
        ],
      );

      // Screen 3: Combined ancestor row:hover (shared across all 3 tiles) + per-tile tile:hover (isolated).
      final combinedBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {
                  'display': 'block',
                  'width': '80px',
                  'height': '24px',
                  'background-color': 'rgb(1, 2, 3)',
                  'border-top-width': '2px',
                  'border-top-style': 'solid',
                  'border-top-color': 'rgb(20, 21, 22)',
                },
                'states': const {
                  'row:hover': {
                    'style': {'background-color': 'rgb(10, 11, 12)'},
                  },
                  'tile:hover': {
                    'style': {'border-top-color': 'rgb(30, 31, 32)'},
                  },
                  'row:hover tile:hover': {
                    'style': {'background-color': 'rgb(10, 11, 12)', 'border-top-color': 'rgb(30, 31, 32)'},
                  },
                },
                'children': const [
                  {'text': 'ComboTile'},
                ],
              },
            ],
          ),
        ],
      );

      // Screen 4: FlexCell-read tile:hover changing width per iteration via ValueNotifier<Set<int>>.
      final widthBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '60px', 'height': '20px', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:hover': {
                    'style': {'width': '90px', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'GrowTile'},
                ],
              },
            ],
          ),
        ],
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit3_');
      try {
        writePackage(
          [
            _makePage(
              compoundBody,
              id: 'compound_loop',
              stateIndex: const {
                'row:hover': ['c'],
                'row:focus-visible': ['c'],
                'row:hover row:focus-visible': ['c'],
              },
            ),
            _makePage(
              isolatedBody,
              id: 'isolated_loop',
              stateIndex: const {'tile:hover': ['tile']},
            ),
            _makePage(
              combinedBody,
              id: 'combined_loop',
              stateIndex: const {
                'row:hover': ['tile'],
                'tile:hover': ['tile'],
                'row:hover tile:hover': ['tile'],
              },
            ),
            _makePage(
              widthBody,
              id: 'width_loop',
              stateIndex: const {'tile:hover': ['tile']},
            ),
          ],
          tmp.path,
          name: 'h2f_wave3_audit3',
          options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
        );

        final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
        expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

        final analyzeRes = Process.runSync(
          'flutter',
          ['analyze', '--fatal-infos', '--fatal-warnings'],
          workingDirectory: tmp.path,
        );
        expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

        final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
        File('${testDir.path}/audit3_runtime_test.dart').writeAsStringSync('''
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit3/h2f_wave3_audit3.dart';

void main() {
  for (final width in [400.0, 700.0]) {
    testWidgets('P1 #1 compound hover+focus renders exactly 3 Cs at \${width.toInt()}px', (tester) async {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
      tester.view.physicalSize = Size(width, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FocusScope(autofocus: true, child: CompoundLoop()),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('C'), findsNothing);

      // Hover only: 3 Cs (left of A at 400px, right of B at 700px).
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.text('A')));
      await tester.pump();
      expect(find.text('C'), findsNWidgets(3));
      final cDxHover = tester.getTopLeft(find.text('C').first).dx;
      final aDxHover = tester.getTopLeft(find.text('A')).dx;
      if (width < 600) {
        expect(cDxHover, lessThan(aDxHover));
      } else {
        expect(cDxHover, greaterThan(aDxHover));
      }

      // Simultaneous hover + focus-visible: MUST still be 3 Cs (never 6!) and right of B.
      final rowFocus = Focus.of(tester.element(find.text('A')));
      rowFocus.requestFocus();
      await tester.pumpAndSettle();
      expect(rowFocus.hasPrimaryFocus, isTrue);
      expect(find.text('C'), findsNWidgets(3));
      final cDxBoth = tester.getTopLeft(find.text('C').first).dx;
      final bDxBoth = tester.getTopLeft(find.text('B')).dx;
      expect(cDxBoth, greaterThan(bDxBoth));

      // Focus only (unhover): still 3 Cs right of B.
      await gesture.moveTo(const Offset(390, 390));
      await tester.pump();
      expect(find.text('C'), findsNWidgets(3));
      expect(tester.getTopLeft(find.text('C').first).dx, greaterThan(tester.getTopLeft(find.text('B')).dx));
      expect(tester.takeException(), isNull);
    });

    testWidgets('P1 #2 tile:hover isolates per iteration at \${width.toInt()}px', (tester) async {
      tester.view.physicalSize = Size(width, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: IsolatedLoop())));
      await tester.pump();

      Color bgOf(int idx) {
        final f = find.text('IsoTile').at(idx);
        final cb = tester.widget<ColoredBox>(find.ancestor(of: f, matching: find.byType(ColoredBox)).first);
        return cb.color;
      }

      expect(find.text('IsoTile'), findsNWidgets(3));
      expect([bgOf(0), bgOf(1), bgOf(2)], const [Color(0xFF010203), Color(0xFF010203), Color(0xFF010203)]);

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      // Hover tile 0 only -> only tile 0 turns 0xFF0A0B0C.
      await gesture.moveTo(tester.getCenter(find.text('IsoTile').at(0)));
      await tester.pump();
      expect([bgOf(0), bgOf(1), bgOf(2)], const [Color(0xFF0A0B0C), Color(0xFF010203), Color(0xFF010203)]);

      // Move hover to tile 2 -> tile 0 resets, only tile 2 turns 0xFF0A0B0C.
      await gesture.moveTo(tester.getCenter(find.text('IsoTile').at(2)));
      await tester.pump();
      expect([bgOf(0), bgOf(1), bgOf(2)], const [Color(0xFF010203), Color(0xFF010203), Color(0xFF0A0B0C)]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('P1 #2 ancestor row:hover stays shared while tile:hover stays isolated per iteration', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: CombinedLoop())));
    await tester.pump();

    (Color, Color) colorsOf(int idx) {
      final f = find.text('ComboTile').at(idx);
      final dec = tester.widget<DecoratedBox>(find.ancestor(of: f, matching: find.byType(DecoratedBox)).first);
      final bd = dec.decoration as BoxDecoration;
      return (bd.color!, (bd.border! as Border).top.color);
    }

    expect(colorsOf(0), const (Color(0xFF010203), Color(0xFF141516)));
    expect(colorsOf(1), const (Color(0xFF010203), Color(0xFF141516)));
    expect(colorsOf(2), const (Color(0xFF010203), Color(0xFF141516)));

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    // Hover tile 0: row:hover updates ALL 3 backgrounds, tile:hover updates ONLY tile 0 border!
    await gesture.moveTo(tester.getCenter(find.text('ComboTile').at(0)));
    await tester.pump();
    expect(colorsOf(0), const (Color(0xFF0A0B0C), Color(0xFF1E1F20)));
    expect(colorsOf(1), const (Color(0xFF0A0B0C), Color(0xFF141516)));
    expect(colorsOf(2), const (Color(0xFF0A0B0C), Color(0xFF141516)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('P1 #2 FlexCell-read tile:hover width isolates per iteration via Set<int>', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: WidthLoop())));
    await tester.pump();

    double widthOf(int idx) {
      final f = find.text('GrowTile').at(idx);
      final cb = find.ancestor(of: f, matching: find.byType(ColoredBox)).first;
      return tester.getSize(cb).width;
    }

    expect([widthOf(0), widthOf(1), widthOf(2)], [60.0, 60.0, 60.0]);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    await gesture.moveTo(tester.getCenter(find.text('GrowTile').at(1)));
    await tester.pump();
    expect([widthOf(0), widthOf(1), widthOf(2)], [60.0, 90.0, 60.0]);
    expect(tester.takeException(), isNull);
  });
}
''');

        final testRes = Process.runSync('flutter', ['test', 'test/audit3_runtime_test.dart'], workingDirectory: tmp.path);
        expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('Audit #4 P1s & P2 live Flutter test: base-equal compound hide, nested loop path Set<(int,int)>, hover order -1 inside loop, and hasFocus binder', () {
      // Screen 1: Audit #4 P1 #1 — hidden slotLoop tiles ordered -1 (<600) / 1 (>=600),
      // shown individually by row:hover or row:focus-visible, explicitly hidden by row:hover row:focus-visible.
      final compoundHideBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              _el('div', id: 'a', style: const {'display': 'block', 'width': '50px', 'height': '20px', 'order': '0'}, kids: ['Anchor']),
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'none', 'width': '60px', 'height': '20px', 'order': '1'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'order': '-1'}},
                  {'min': 600, 'max': null, 'style': {'order': '1'}},
                ],
                'states': const {
                  'row:hover': {
                    'style': {'display': 'block'},
                  },
                  'row:focus-visible': {
                    'style': {'display': 'block'},
                  },
                  'row:hover row:focus-visible': {
                    'style': {'display': 'none'},
                  },
                },
                'children': const [
                  {'text': 'HiddenC'},
                ],
              },
            ],
          ),
        ],
      );

      // Screen 2: Audit #4 P1 #2 — two repeated flex rows each containing 3 tiles
      // with tile:hover changing width 60 -> 90 and background color.
      final nestedLoopBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'stack',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '4px'},
            kids: [
              {
                'id': 'row',
                'tag': 'div',
                'slotLoop': const {'var': 'r', 'count': '2'},
                'style': const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
                'children': [
                  {
                    'id': 'tile',
                    'tag': 'div',
                    'slotLoop': const {'var': 'i', 'count': '3'},
                    'style': const {'display': 'block', 'width': '60px', 'height': '20px', 'background-color': 'rgb(1, 2, 3)'},
                    'states': const {
                      'tile:hover': {
                        'style': {'width': '90px', 'background-color': 'rgb(10, 11, 12)'},
                      },
                    },
                    'children': const [
                      {'text': 'NestedTile'},
                    ],
                  },
                ],
              },
            ],
          ),
        ],
      );

      // Screen 3: Audit #4 P1 #3 — static sibling + slotLoop where tile:hover sets order: -1 + color.
      final hoverOrderBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              _el('div', id: 'a', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:hover': {
                    'style': {'order': '-1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'OrderTile'},
                ],
              },
            ],
          ),
        ],
      );

      // Screen 4: Audit #4 P2 — slotLoop var literally named `hasFocus` with tile:focus-visible changing FlexCell width.
      final hasFocusBinderBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'hasFocus', 'count': '3'},
                'style': const {'display': 'block', 'width': '60px', 'height': '20px', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:focus-visible': {
                    'style': {'width': '90px', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'FocusTile'},
                ],
              },
            ],
          ),
        ],
      );

      // Quick codegen assertions before pumping live Flutter tests.
      final nestedCode = _emit(
        _makePage(nestedLoopBody, id: 'nested_check', stateIndex: const {'tile:hover': ['tile']}),
      );
      expect(nestedCode, contains('ValueNotifier<Set<(int, int)>>(<(int, int)>{})'));
      expect(nestedCode, contains('.value.contains((r, i))'));

      final orderCode = _emit(
        _makePage(hoverOrderBody, id: 'order_check', stateIndex: const {'tile:hover': ['tile']}),
      );
      expect(orderCode, contains('ValueNotifier<Set<int>>(<int>{})'));
      expect(orderCode, contains('for (var i = 0; i < 3; i++) if ('));

      final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit4_');
      try {
        writePackage(
          [
            _makePage(
              compoundHideBody,
              id: 'compound_hide',
              stateIndex: const {
                'row:hover': ['tile'],
                'row:focus-visible': ['tile'],
                'row:hover row:focus-visible': ['tile'],
              },
            ),
            _makePage(
              nestedLoopBody,
              id: 'nested_loop_width',
              stateIndex: const {'tile:hover': ['tile']},
            ),
            _makePage(
              hoverOrderBody,
              id: 'hover_order_loop',
              stateIndex: const {'tile:hover': ['tile']},
            ),
            _makePage(
              hasFocusBinderBody,
              id: 'has_focus_binder',
              stateIndex: const {'tile:focus-visible': ['tile']},
            ),
          ],
          tmp.path,
          name: 'h2f_wave3_audit4',
          options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
        );

        final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
        expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

        final analyzeRes = Process.runSync(
          'flutter',
          ['analyze', '--fatal-infos', '--fatal-warnings'],
          workingDirectory: tmp.path,
        );
        expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

        final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
        File('${testDir.path}/audit4_runtime_test.dart').writeAsStringSync('''
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit4/h2f_wave3_audit4.dart';

void main() {
  for (final width in [400.0, 700.0]) {
    testWidgets('Audit #4 P1 #1 base-equal compound hover+focus hides all 3 tiles at \${width.toInt()}px', (tester) async {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
      tester.view.physicalSize = Size(width, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FocusScope(autofocus: true, child: CompoundHide()),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('HiddenC'), findsNothing);

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      // Hover only -> 3 tiles (left of Anchor at 400px, right at 700px).
      await gesture.moveTo(tester.getCenter(find.text('Anchor')));
      await tester.pump();
      expect(find.text('HiddenC'), findsNWidgets(3));
      if (width < 600) {
        expect(tester.getTopLeft(find.text('HiddenC').first).dx, lessThan(tester.getTopLeft(find.text('Anchor')).dx));
      } else {
        expect(tester.getTopLeft(find.text('HiddenC').first).dx, greaterThan(tester.getTopLeft(find.text('Anchor')).dx));
      }

      // Hover + focus-visible -> explicitly hidden (0 tiles!).
      final rowFocus = Focus.of(tester.element(find.text('Anchor')));
      rowFocus.requestFocus();
      await tester.pumpAndSettle();
      expect(rowFocus.hasPrimaryFocus, isTrue);
      expect(find.text('HiddenC'), findsNothing);

      // Focus only (move mouse away) -> 3 tiles appear again.
      await gesture.moveTo(const Offset(390, 390));
      await tester.pump();
      expect(find.text('HiddenC'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Audit #4 P1 #2 nested 2x3 flex rows isolate tile:hover width+color per (r, i)', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: NestedLoopWidth())));
    await tester.pump();
    expect(find.text('NestedTile'), findsNWidgets(6));

    (double, Color) tileState(int idx) {
      final f = find.text('NestedTile').at(idx);
      final cbFinder = find.ancestor(of: f, matching: find.byType(ColoredBox)).first;
      return (tester.getSize(cbFinder).width, tester.widget<ColoredBox>(cbFinder).color);
    }

    for (var k = 0; k < 6; k++) {
      expect(tileState(k), const (60.0, Color(0xFF010203)));
    }

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    // Hover row 0, tile 1 -> ONLY index 1 highlights & widens to 90px.
    await gesture.moveTo(tester.getCenter(find.text('NestedTile').at(1)));
    await tester.pump();
    for (var k = 0; k < 6; k++) {
      expect(tileState(k), k == 1 ? const (90.0, Color(0xFF0A0B0C)) : const (60.0, Color(0xFF010203)));
    }

    // Move hover to row 1, tile 2 (index 5) -> ONLY index 5 highlights & widens.
    await gesture.moveTo(tester.getCenter(find.text('NestedTile').at(5)));
    await tester.pump();
    for (var k = 0; k < 6; k++) {
      expect(tileState(k), k == 5 ? const (90.0, Color(0xFF0A0B0C)) : const (60.0, Color(0xFF010203)));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audit #4 P1 #3 hover order -1 moves and highlights ONLY hovered loop tile', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: HoverOrderLoop())));
    await tester.pump();
    expect(find.text('OrderTile'), findsNWidgets(3));

    final sBefore = tester.getTopLeft(find.text('S')).dx;
    for (var k = 0; k < 3; k++) {
      final f = find.text('OrderTile').at(k);
      expect(tester.getTopLeft(f).dx, greaterThan(sBefore));
      final cb = tester.widget<ColoredBox>(find.ancestor(of: f, matching: find.byType(ColoredBox)).first);
      expect(cb.color, const Color(0xFF010203));
    }

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    // Hover tile 0 at x=60 (stays inside tile 0 both before [20..120] and after [0..100] order:-1 move).
    final tile0TopLeft = tester.getTopLeft(find.text('OrderTile').at(0));
    await gesture.moveTo(Offset(tile0TopLeft.dx + 30, tile0TopLeft.dy + 10));
    await tester.pumpAndSettle();

    final sAfter = tester.getTopLeft(find.text('S')).dx;
    var highlighted = 0;
    var beforeS = 0;
    for (var k = 0; k < 3; k++) {
      final f = find.text('OrderTile').at(k);
      final cb = tester.widget<ColoredBox>(find.ancestor(of: f, matching: find.byType(ColoredBox)).first);
      if (cb.color == const Color(0xFF0A0B0C)) highlighted++;
      if (tester.getTopLeft(f).dx < sAfter) beforeS++;
    }
    expect(highlighted, 1, reason: 'Only the 1 hovered tile must highlight, not all 3');
    expect(beforeS, 1, reason: 'Only the 1 hovered tile must move before static sibling S');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audit #4 P2 slotLoop binder named hasFocus works with tile:focus-visible FlexCell width', (tester) async {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FocusScope(autofocus: true, child: HasFocusBinder()),
        ),
      ),
    );
    await tester.pump();

    (double, Color) tileState(int idx) {
      final f = find.text('FocusTile').at(idx);
      final cbFinder = find.ancestor(of: f, matching: find.byType(ColoredBox)).first;
      return (tester.getSize(cbFinder).width, tester.widget<ColoredBox>(cbFinder).color);
    }

    expect([tileState(0), tileState(1), tileState(2)], const [
      (60.0, Color(0xFF010203)),
      (60.0, Color(0xFF010203)),
      (60.0, Color(0xFF010203)),
    ]);

    Focus.of(tester.element(find.text('FocusTile').at(1))).requestFocus();
    await tester.pumpAndSettle();

    expect([tileState(0), tileState(1), tileState(2)], const [
      (60.0, Color(0xFF010203)),
      (90.0, Color(0xFF0A0B0C)),
      (60.0, Color(0xFF010203)),
    ]);
    expect(tester.takeException(), isNull);
  });
}
''');

        final testRes = Process.runSync('flutter', ['test', 'test/audit4_runtime_test.dart'], workingDirectory: tmp.path);
        expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('Audit #5 P1s live Flutter test: multi-reveal _revealStripKey, reversed order:+1 loop, writer-path descendant row:hover, and shadowed hostRepeat itemVar', () {
      // Screen 1: Audit #5 P1 #1 — panel > flex row [static, hidden tile] (1% gaps),
      // reveal tile on row:hover OR panel:focus-visible OR both; hide 3rd child ONLY on row:hover panel:focus-visible.
      final multiRevealBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'panel',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'row',
                style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
                kids: [
                  _el('div', id: 'anchor', style: const {'display': 'block', 'width': '60px', 'height': '24px'}, kids: ['Anchor']),
                  _el(
                    'div',
                    id: 'tile',
                    style: const {'display': 'none', 'flex-direction': 'row', 'column-gap': '1%'},
                    states: const {
                      'row:hover': {
                        'style': {'display': 'flex'},
                      },
                      'panel:focus-visible': {
                        'style': {'display': 'flex'},
                      },
                      'row:hover panel:focus-visible': {
                        'style': {'display': 'flex'},
                      },
                    },
                    kids: [
                      _el('div', id: 'k1', style: const {'display': 'block', 'width': '40px', 'height': '20px'}, kids: ['K1']),
                      _el('div', id: 'k2', style: const {'display': 'block', 'width': '40px', 'height': '20px'}, kids: ['K2']),
                      _el(
                        'div',
                        id: 'k3',
                        style: const {'display': 'block', 'width': '40px', 'height': '20px'},
                        states: const {
                          'row:hover panel:focus-visible': {
                            'style': {'display': 'none'},
                          },
                        },
                        kids: ['Third'],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      );

      // Screen 2: Audit #5 P1 #2 — reversed [three loop tiles, S] with tile:hover setting order: +1 and color.
      final hoverOrderPlusOneBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:hover': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'RevTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 3: Audit #5 P1 #3 — row-gap 1% outer flex column with 2 loop rows,
      // row:hover widens row 250 -> 300 AND descendant loop tiles 60 -> 90.
      final rowHoverDescendantBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'stack',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '1%'},
            kids: [
              {
                'id': 'row',
                'tag': 'div',
                'slotLoop': const {'var': 'r', 'count': '2'},
                'style': const {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'column-gap': '1%',
                  'width': '250px',
                  'background-color': 'rgb(20, 21, 22)',
                },
                'states': const {
                  'row:hover': {
                    'style': {'width': '300px'},
                  },
                },
                'children': [
                  {
                    'id': 'tile',
                    'tag': 'div',
                    'slotLoop': const {'var': 'i', 'count': '3'},
                    'style': const {'display': 'block', 'width': '60px', 'height': '20px', 'background-color': 'rgb(1, 2, 3)'},
                    'states': const {
                      'row:hover': {
                        'style': {'width': '90px', 'background-color': 'rgb(10, 11, 12)'},
                      },
                    },
                    'children': const [
                      {'text': 'RowTile'},
                    ],
                  },
                ],
              },
            ],
          ),
        ],
      );

      // Screen 4: Audit #5 P1 #4 — nested hostRepeat collections with omitted itemVar (both default to `i`).
      final hostRepeatShadowBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'stack',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '4px'},
            kids: [
              {
                'id': 'row',
                'tag': 'div',
                'hostRepeat': const {'collection': 'rows', 'countExpr': '2'},
                'style': const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
                'children': [
                  {
                    'id': 'tile',
                    'tag': 'div',
                    'hostRepeat': const {'collection': 'tiles', 'countExpr': '3'},
                    'style': const {'display': 'block', 'width': '60px', 'height': '20px', 'background-color': 'rgb(1, 2, 3)'},
                    'states': const {
                      'tile:hover': {
                        'style': {'width': '90px', 'background-color': 'rgb(10, 11, 12)'},
                      },
                    },
                    'children': const [
                      {'text': 'HostNested'},
                    ],
                  },
                ],
              },
            ],
          ),
        ],
      );

      // Quick codegen sanity assertions before live Flutter runtime checks.
      final revOrderCode = _emit(
        _makePage(hoverOrderPlusOneBody, id: 'rev_order_check', stateIndex: const {'tile:hover': ['tile']}),
      );
      expect(revOrderCode, contains('ValueNotifier<Set<int>>(<int>{})'));
      expect(revOrderCode, contains('for (var i = 0; i < 3; i++) if ('));

      final rowDescCode = _emit(
        _makePage(rowHoverDescendantBody, id: 'row_desc_check', stateIndex: const {'row:hover': ['row', 'tile']}),
      );
      expect(rowDescCode, contains('ValueNotifier<Set<int>>(<int>{})'));
      expect(rowDescCode, contains('.value.contains(r)'));

      final hostShadowCode = _emit(
        _makePage(hostRepeatShadowBody, id: 'host_shadow_check', stateIndex: const {'tile:hover': ['tile']}),
      );
      expect(hostShadowCode, contains('ValueNotifier<Set<(int, int)>>(<(int, int)>{})'));
      expect(hostShadowCode, contains('for (var i2 = 0; i2 < 3; i2++)'));
      expect(hostShadowCode, contains('.value.contains((i, i2))'));

      final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit5_');
      try {
        writePackage(
          [
            _makePage(
              multiRevealBody,
              id: 'multi_reveal_hide',
              stateIndex: const {
                'row:hover': ['tile'],
                'panel:focus-visible': ['tile'],
                'row:hover panel:focus-visible': ['tile', 'k3'],
              },
            ),
            _makePage(
              hoverOrderPlusOneBody,
              id: 'hover_order_plus_one',
              stateIndex: const {'tile:hover': ['tile']},
            ),
            _makePage(
              rowHoverDescendantBody,
              id: 'row_hover_descendant',
              stateIndex: const {'row:hover': ['row', 'tile']},
            ),
            _makePage(
              hostRepeatShadowBody,
              id: 'host_repeat_shadow',
              stateIndex: const {'tile:hover': ['tile']},
            ),
          ],
          tmp.path,
          name: 'h2f_wave3_audit5',
          options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
        );

        final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
        expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

        final analyzeRes = Process.runSync(
          'flutter',
          ['analyze', '--fatal-infos', '--fatal-warnings'],
          workingDirectory: tmp.path,
        );
        expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

        final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
        File('${testDir.path}/audit5_runtime_test.dart').writeAsStringSync('''
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit5/h2f_wave3_audit5.dart';

void main() {
  testWidgets('Audit #5 P1 #1 multi-key reveal keeps Third on focus-only and hides it only on hover+focus', (tester) async {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FocusScope(autofocus: true, child: MultiRevealHide()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('K1'), findsNothing);
    expect(find.text('Third'), findsNothing);

    // Focus panel alone -> tile revealed AND Third MUST be visible!
    final panelFocus = Focus.of(tester.element(find.text('Anchor')));
    panelFocus.requestFocus();
    await tester.pumpAndSettle();
    expect(panelFocus.hasPrimaryFocus, isTrue);
    expect(find.text('K1'), findsOneWidget);
    expect(find.text('Third'), findsOneWidget);

    // Add row:hover while focused -> tile stays revealed, Third MUST now hide!
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.text('Anchor')));
    await tester.pump();
    expect(find.text('K1'), findsOneWidget);
    expect(find.text('Third'), findsNothing);

    // Unfocus while still hovering -> hover alone keeps Third visible!
    panelFocus.unfocus();
    await tester.pumpAndSettle();
    expect(find.text('K1'), findsOneWidget);
    expect(find.text('Third'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audit #5 P1 #2 reversed [3 loop tiles, S] hover order:+1 moves and highlights ONLY hovered tile', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: HoverOrderPlusOne())));
    await tester.pump();
    expect(find.text('RevTile'), findsNWidgets(3));

    final sBefore = tester.getTopLeft(find.text('S')).dx;
    for (var k = 0; k < 3; k++) {
      expect(tester.getTopLeft(find.text('RevTile').at(k)).dx, lessThan(sBefore));
    }

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    // Hover tile 2 near its right side so pointer remains inside tile 2 after it moves right of narrow S.
    final tile2Rect = tester.getRect(find.ancestor(of: find.text('RevTile').at(2), matching: find.byType(ColoredBox)).first);
    await gesture.moveTo(Offset(tile2Rect.right - 20, tile2Rect.center.dy));
    await tester.pumpAndSettle();

    final sAfter = tester.getTopLeft(find.text('S')).dx;
    var highlighted = 0;
    var afterS = 0;
    for (var k = 0; k < 3; k++) {
      final f = find.text('RevTile').at(k);
      final cb = tester.widget<ColoredBox>(find.ancestor(of: f, matching: find.byType(ColoredBox)).first);
      if (cb.color == const Color(0xFF0A0B0C)) highlighted++;
      if (tester.getTopLeft(f).dx > sAfter) afterS++;
    }
    expect(highlighted, 1, reason: 'Only the 1 hovered tile must highlight, not all 3');
    expect(afterS, 1, reason: 'Only the 1 hovered tile must move after static sibling S');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audit #5 P1 #3 row:hover widens only hovered loop row (250->300) and its 3 tiles (60->90)', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: RowHoverDescendant())));
    await tester.pump();
    expect(find.text('RowTile'), findsNWidgets(6));

    double tileWidth(int idx) {
      final f = find.text('RowTile').at(idx);
      return tester.getSize(find.ancestor(of: f, matching: find.byType(ColoredBox)).first).width;
    }

    double rowWidth(int rowIdx) {
      final tileInRow = find.text('RowTile').at(rowIdx * 3);
      final rowBox = find.ancestor(of: tileInRow, matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color == const Color(0xFF141516))).first;
      return tester.getSize(rowBox).width;
    }

    expect([rowWidth(0), rowWidth(1)], [250.0, 250.0]);
    expect([for (var k = 0; k < 6; k++) tileWidth(k)], [60.0, 60.0, 60.0, 60.0, 60.0, 60.0]);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    // Hover row 0 -> ONLY row 0 widens to 300 and ONLY row 0's 3 tiles widen to 90.
    await gesture.moveTo(tester.getCenter(find.text('RowTile').at(0)));
    await tester.pump();
    expect([rowWidth(0), rowWidth(1)], [300.0, 250.0]);
    expect([for (var k = 0; k < 6; k++) tileWidth(k)], [90.0, 90.0, 90.0, 60.0, 60.0, 60.0]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audit #5 P1 #4 nested hostRepeat with omitted itemVar disambiguates (i, i2) and isolates hover per tile', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: HostRepeatShadow())));
    await tester.pump();
    expect(find.text('HostNested'), findsNWidgets(6));

    (double, Color) tileState(int idx) {
      final f = find.text('HostNested').at(idx);
      final cbFinder = find.ancestor(of: f, matching: find.byType(ColoredBox)).first;
      return (tester.getSize(cbFinder).width, tester.widget<ColoredBox>(cbFinder).color);
    }

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    // Hover row 1, tile 1 (index 4) -> ONLY index 4 widens to 90 and highlights.
    await gesture.moveTo(tester.getCenter(find.text('HostNested').at(4)));
    await tester.pump();
    for (var k = 0; k < 6; k++) {
      expect(tileState(k), k == 4 ? const (90.0, Color(0xFF0A0B0C)) : const (60.0, Color(0xFF010203)));
    }
    expect(tester.takeException(), isNull);
  });
}
''');

        final testRes = Process.runSync('flutter', ['test', 'test/audit5_runtime_test.dart'], workingDirectory: tmp.path);
        expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('Audit #6 P1s & P2 live Flutter test: responsive+hover order split, hover-reorder exit lifecycle, and indexed hostSlot receiver rename', () {
      // Screen 1: Audit #6 P1 #1 — hoverOrderPlusOneBody + responsive tile order (1 below 600, 0 above).
      final responsiveHoverOrderBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'order': '1'}},
                  {'min': 600, 'max': null, 'style': {'order': '0'}},
                ],
                'states': const {
                  'tile:hover': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'RespTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 2: Audit #6 P1 #2 — original hoverOrderPlusOneBody for hover tile 0 right-edge + exit to (555, 333).
      final hoverExitBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:hover': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'ExitTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Case 3: Audit #6 P2 — nested hostRepeat with omitted itemVar and indexed hostSlot receiver `builders[i].tile(context, x: i)`.
      final indexedReceiverBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'stack',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '4px'},
            kids: [
              {
                'id': 'row',
                'tag': 'div',
                'hostRepeat': const {'collection': 'rows', 'countExpr': '2'},
                'style': const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
                'children': [
                  {
                    'id': 'tile',
                    'tag': 'div',
                    'hostRepeat': const {'collection': 'tiles', 'countExpr': '3'},
                    'style': const {'display': 'block', 'width': '60px', 'height': '20px', 'background-color': 'rgb(1, 2, 3)'},
                    'states': const {
                      'tile:hover': {
                        'style': {'width': '90px', 'background-color': 'rgb(10, 11, 12)'},
                      },
                    },
                    'children': [
                      {
                        'id': 'slot',
                        'tag': 'div',
                        'hostSlot': const {
                          'owner': 'builders[i]',
                          'role': 'tile',
                          'params': {
                            'x': {'ref': 'i'},
                          },
                        },
                        'style': const {'display': 'block'},
                      },
                    ],
                  },
                ],
              },
            ],
          ),
        ],
      );

      final respOrderCode = _emit(
        _makePage(responsiveHoverOrderBody, id: 'resp_order_check', stateIndex: const {'tile:hover': ['tile']}),
      );
      expect(respOrderCode, contains('ValueNotifier<Set<int>>(<int>{})'));
      expect(respOrderCode, contains('for (var i = 0; i < 3; i++) if ('));

      final receiverCode = _emit(
        _makePage(indexedReceiverBody, id: 'receiver_check', stateIndex: const {'tile:hover': ['tile']}),
      );
      expect(receiverCode, contains('for (var i2 = 0; i2 < 3; i2++)'));
      expect(receiverCode, contains('builders[i2].tile('));
      expect(receiverCode, contains('x: i2'));
      expect(receiverCode, isNot(contains('builders[i].tile(')));

      final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit6_');
      try {
        writePackage(
          [
            _makePage(
              responsiveHoverOrderBody,
              id: 'resp_hover_order',
              stateIndex: const {'tile:hover': ['tile']},
            ),
            _makePage(
              hoverExitBody,
              id: 'hover_order_exit',
              stateIndex: const {'tile:hover': ['tile']},
            ),
          ],
          tmp.path,
          name: 'h2f_wave3_audit6',
          options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
        );

        final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
        expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

        final analyzeRes = Process.runSync(
          'flutter',
          ['analyze', '--fatal-infos', '--fatal-warnings'],
          workingDirectory: tmp.path,
        );
        expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

        final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
        File('${testDir.path}/audit6_runtime_test.dart').writeAsStringSync('''
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit6/h2f_wave3_audit6.dart';

void main() {
  testWidgets('Audit #6 P1 #1 responsive+hover order moves and highlights only 1 tile at 700px and clears cleanly on exit', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: RespHoverOrder())));
    await tester.pump();
    expect(find.text('RespTile'), findsNWidgets(3));

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    // Hover tile 2 near right edge at 700px -> only 1 tile highlights and moves after S.
    final tile2Rect = tester.getRect(find.ancestor(of: find.text('RespTile').at(2), matching: find.byType(ColoredBox)).first);
    await gesture.moveTo(Offset(tile2Rect.right - 20, tile2Rect.center.dy));
    await tester.pumpAndSettle();

    final sAfter = tester.getTopLeft(find.text('S')).dx;
    var highlighted = 0;
    var afterS = 0;
    for (var k = 0; k < 3; k++) {
      final f = find.text('RespTile').at(k);
      final cb = tester.widget<ColoredBox>(find.ancestor(of: f, matching: find.byType(ColoredBox)).first);
      if (cb.color == const Color(0xFF0A0B0C)) highlighted++;
      if (tester.getTopLeft(f).dx > sAfter) afterS++;
    }
    expect(highlighted, 1);
    expect(afterS, 1);

    // Move away -> 0 tiles highlighted and 0 after S.
    await gesture.moveTo(const Offset(555, 333));
    await tester.pumpAndSettle();
    final sReset = tester.getTopLeft(find.text('S')).dx;
    for (var k = 0; k < 3; k++) {
      final f = find.text('RespTile').at(k);
      final cb = tester.widget<ColoredBox>(find.ancestor(of: f, matching: find.byType(ColoredBox)).first);
      expect(cb.color, const Color(0xFF010203));
      expect(tester.getTopLeft(f).dx, lessThan(sReset));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audit #6 P1 #2 hover tile 0 right edge and tile 2 left edge settle without oscillation and clear on exit to (555, 333)', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: HoverOrderExit())));
    await tester.pump();

    (int, int) stats() {
      final sX = tester.getTopLeft(find.text('S')).dx;
      var hi = 0;
      var afterS = 0;
      for (var k = 0; k < 3; k++) {
        final f = find.text('ExitTile').at(k);
        final cb = tester.widget<ColoredBox>(find.ancestor(of: f, matching: find.byType(ColoredBox)).first);
        if (cb.color == const Color(0xFF0A0B0C)) hi++;
        if (tester.getTopLeft(f).dx > sX) afterS++;
      }
      return (hi, afterS);
    }

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    // Case A (exact Astra repro): hover tile 0 near right edge -> settle -> move to (555, 333) -> settle.
    final tile0Rect = tester.getRect(find.ancestor(of: find.text('ExitTile').at(0), matching: find.byType(ColoredBox)).first);
    await gesture.moveTo(Offset(tile0Rect.right - 10, tile0Rect.center.dy));
    await tester.pumpAndSettle();
    expect(stats(), const (1, 1));

    await gesture.moveTo(const Offset(555, 333));
    await tester.pumpAndSettle();
    expect(stats(), const (0, 0));

    // Case B (disposed-slot edge case): hover tile 2 near left edge (S slides under cursor) -> settle -> move to (555, 333) -> settle.
    final tile2Rect = tester.getRect(find.ancestor(of: find.text('ExitTile').at(2), matching: find.byType(ColoredBox)).first);
    await gesture.moveTo(Offset(tile2Rect.left + 6, tile2Rect.center.dy));
    await tester.pumpAndSettle();
    expect(stats(), const (1, 1));

    await gesture.moveTo(const Offset(555, 333));
    await tester.pumpAndSettle();
    expect(stats(), const (0, 0));

    // Case C (screen unmount while pending pointer route active): hover tile 2 left edge, unmount screen, then move mouse.
    final tile2RectAgain = tester.getRect(find.ancestor(of: find.text('ExitTile').at(2), matching: find.byType(ColoredBox)).first);
    await gesture.moveTo(Offset(tile2RectAgain.left + 6, tile2RectAgain.center.dy));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.shrink())));
    await tester.pumpAndSettle();
    await gesture.moveTo(const Offset(555, 333));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
''');

        final testRes = Process.runSync('flutter', ['test', 'test/audit6_runtime_test.dart'], workingDirectory: tmp.path);
        expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('Audit #7 P1s & P2 live Flutter test: cross-loop hover reuse, press/focus reorder lifecycle, and 500px equal-order preservation', () {
      // Screen 1: Audit #7 P1 #1 — adjacent 3-item 100px slotLoops A and B in 800px 1%-gap row;
      // A:hover sets order: 1 + highlight, B:hover sets width: 90px + highlight.
      final adjacentLoopsBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'loop_a',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'loop_a:hover': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'ATile'},
                ],
              },
              {
                'id': 'loop_b',
                'tag': 'div',
                'slotLoop': const {'var': 'j', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(17, 18, 19)'},
                'states': const {
                  'loop_b:hover': {
                    'style': {'width': '90px', 'background-color': 'rgb(26, 27, 28)'},
                  },
                },
                'children': const [
                  {'text': 'BTile'},
                ],
              },
            ],
          ),
        ],
      );

      // Screen 2: Audit #7 P1 #2 — [three 100px loop tiles, S] with tile:active setting order: 1 + highlight.
      final activeOrderBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:active': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'PressTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 3: Proactive _SetFocusRegion — [three 100px loop tiles, S] with tile:focus-visible setting order: 1 + highlight.
      final focusOrderBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:focus-visible': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'FocusOrderTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 4: Audit #7 P2 — responsiveHoverOrderBody (order: 1 below 600, order: 0 above 600; tile:hover order: 1).
      final responsiveHoverOrderBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'order': '1'}},
                  {'min': 600, 'max': null, 'style': {'order': '0'}},
                ],
                'states': const {
                  'tile:hover': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'RespOrderTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Codegen check for Audit #7 P2: post-S loops merge into ONE loop (2 loops total, not 3).
      final respOrderCode = _emit(
        _makePage(responsiveHoverOrderBody, id: 'resp_order_500_check', stateIndex: const {'tile:hover': ['tile']}),
      );
      expect(_occurrences(respOrderCode, 'for (var i = 0; i < 3; i++)'), 2);

      // Codegen check for Audit #7 P1 #2: _SetPressRegion and _SetFocusRegion emitted for boolSetSlots.
      final pressCode = _emit(
        _makePage(activeOrderBody, id: 'press_order_check', stateIndex: const {'tile:active': ['tile']}),
      );
      expect(pressCode, contains('_SetPressRegion<int>'));
      final focusCode = _emit(
        _makePage(focusOrderBody, id: 'focus_order_check', stateIndex: const {'tile:focus-visible': ['tile']}),
      );
      expect(focusCode, contains('_SetFocusRegion<int>'));

      final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit7_');
      try {
        writePackage(
          [
            _makePage(
              adjacentLoopsBody,
              id: 'adjacent_loops_hover',
              stateIndex: const {
                'loop_a:hover': ['loop_a'],
                'loop_b:hover': ['loop_b'],
              },
            ),
            _makePage(
              activeOrderBody,
              id: 'active_order_loop',
              stateIndex: const {'tile:active': ['tile']},
            ),
            _makePage(
              focusOrderBody,
              id: 'focus_order_loop',
              stateIndex: const {'tile:focus-visible': ['tile']},
            ),
            _makePage(
              responsiveHoverOrderBody,
              id: 'resp_order_500',
              stateIndex: const {'tile:hover': ['tile']},
            ),
          ],
          tmp.path,
          name: 'h2f_wave3_audit7',
          options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
        );

        final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
        expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

        final analyzeRes = Process.runSync(
          'flutter',
          ['analyze', '--fatal-infos', '--fatal-warnings'],
          workingDirectory: tmp.path,
        );
        expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

        final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
        File('${testDir.path}/audit7_runtime_test.dart').writeAsStringSync('''
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit7/h2f_wave3_audit7.dart';

void main() {
  testWidgets('Audit #7 P1 #1 adjacent loops A and B clear A hover cleanly when B reuses A State', (tester) async {
    tester.view.physicalSize = const Size(800, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox(width: 800, child: AdjacentLoopsHover()))));
    await tester.pump();

    void expectSnap(int expAHi, int expAAfterB, List<double> expBWidths, List<Color> expBColors) {
      final bLefts = <double>[];
      final bWidths = <double>[];
      final bColors = <Color>[];
      for (var k = 0; k < 3; k++) {
        final f = find.text('BTile').at(k);
        final cbFinder = find.ancestor(of: f, matching: find.byType(ColoredBox)).first;
        bLefts.add(tester.getTopLeft(cbFinder).dx);
        bWidths.add(tester.getSize(cbFinder).width);
        bColors.add(tester.widget<ColoredBox>(cbFinder).color);
      }
      final maxBLeft = bLefts.reduce((a, b) => a > b ? a : b);
      var aHi = 0;
      var aAfterB = 0;
      for (var k = 0; k < 3; k++) {
        final f = find.text('ATile').at(k);
        final cbFinder = find.ancestor(of: f, matching: find.byType(ColoredBox)).first;
        if (tester.widget<ColoredBox>(cbFinder).color == const Color(0xFF0A0B0C)) aHi++;
        if (tester.getTopLeft(cbFinder).dx > maxBLeft) aAfterB++;
      }
      expect(aHi, expAHi);
      expect(aAfterB, expAAfterB);
      expect(bWidths, expBWidths);
      expect(bColors, expBColors);
    }

    expectSnap(0, 0, const [100.0, 100.0, 100.0], const [Color(0xFF111213), Color(0xFF111213), Color(0xFF111213)]);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    // Hover A[2] -> A[2] moves after B and B[0] reuses A[2]'s unkeyed _SetHoverRegionState.
    final a2Rect = tester.getRect(find.ancestor(of: find.text('ATile').at(2), matching: find.byType(ColoredBox)).first);
    await gesture.moveTo(a2Rect.center);
    await tester.pumpAndSettle();
    expectSnap(1, 1, const [100.0, 100.0, 100.0], const [Color(0xFF111213), Color(0xFF111213), Color(0xFF111213)]);

    // Move away to (450, 300) -> MUST clear A's notifier, not B's!
    await gesture.moveTo(const Offset(450, 300));
    await tester.pumpAndSettle();
    expectSnap(0, 0, const [100.0, 100.0, 100.0], const [Color(0xFF111213), Color(0xFF111213), Color(0xFF111213)]);

    // Hover B[0] -> only B[0] shrinks to 90px and highlights, then clears cleanly on exit.
    final b0Rect = tester.getRect(find.ancestor(of: find.text('BTile').at(0), matching: find.byType(ColoredBox)).first);
    await gesture.moveTo(b0Rect.center);
    await tester.pumpAndSettle();
    expectSnap(0, 0, const [90.0, 100.0, 100.0], const [Color(0xFF1A1B1C), Color(0xFF111213), Color(0xFF111213)]);
    await gesture.moveTo(const Offset(450, 300));
    await tester.pumpAndSettle();
    expectSnap(0, 0, const [100.0, 100.0, 100.0], const [Color(0xFF111213), Color(0xFF111213), Color(0xFF111213)]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audit #7 P1 #2 tile:active press reorder clears on release for both reused and disposed slots', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ActiveOrderLoop())));
    await tester.pump();

    (int, int) stats() {
      final sX = tester.getTopLeft(find.text('S')).dx;
      var hi = 0;
      var afterS = 0;
      for (var k = 0; k < 3; k++) {
        final f = find.text('PressTile').at(k);
        final cb = tester.widget<ColoredBox>(find.ancestor(of: f, matching: find.byType(ColoredBox)).first);
        if (cb.color == const Color(0xFF0A0B0C)) hi++;
        if (tester.getTopLeft(f).dx > sX) afterS++;
      }
      return (hi, afterS);
    }

    expect(stats(), const (0, 0));

    // Case A (reused slot): press tile 0, settle, release, settle -> 0 pressed, 0 after S.
    final tile0Rect = tester.getRect(find.ancestor(of: find.text('PressTile').at(0), matching: find.byType(ColoredBox)).first);
    final g1 = await tester.startGesture(tile0Rect.center);
    await tester.pumpAndSettle();
    expect(stats(), const (1, 1));
    await g1.up();
    await tester.pumpAndSettle();
    expect(stats(), const (0, 0));

    // Case B (disposed slot): press tile 2 near left edge, hover another mouse while held -> stays pressed, release -> clears cleanly.
    final tile2Rect = tester.getRect(find.ancestor(of: find.text('PressTile').at(2), matching: find.byType(ColoredBox)).first);
    final g2 = await tester.startGesture(Offset(tile2Rect.left + 6, tile2Rect.center.dy));
    await tester.pumpAndSettle();
    expect(stats(), const (1, 1));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(500, 300));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(const Offset(550, 320));
    await tester.pumpAndSettle();
    expect(stats(), const (1, 1), reason: 'Unrelated pointer hover must not cancel held press');

    await g2.up();
    await tester.pumpAndSettle();
    expect(stats(), const (0, 0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audit #7 proactive _SetFocusRegion clears tile:focus-visible reorder cleanly on blur', (tester) async {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FocusScope(autofocus: true, child: FocusOrderLoop()),
        ),
      ),
    );
    await tester.pump();

    (int, int) stats() {
      final sX = tester.getTopLeft(find.text('S')).dx;
      var hi = 0;
      var afterS = 0;
      for (var k = 0; k < 3; k++) {
        final f = find.text('FocusOrderTile').at(k);
        final cb = tester.widget<ColoredBox>(find.ancestor(of: f, matching: find.byType(ColoredBox)).first);
        if (cb.color == const Color(0xFF0A0B0C)) hi++;
        if (tester.getTopLeft(f).dx > sX) afterS++;
      }
      return (hi, afterS);
    }

    expect(stats(), const (0, 0));

    // Focus tile 0 -> reorders after S (slot 0 reused by tile 1).
    Focus.of(tester.element(find.text('FocusOrderTile').at(0))).requestFocus();
    await tester.pumpAndSettle();
    expect(stats(), const (1, 1));

    // Unfocus -> must clear tile 0 cleanly despite slot reuse!
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(stats(), const (0, 0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audit #7 P2 500px equal-order hover keeps hovered tile 2 in rightmost position instead of jumping to position 0', (tester) async {
    tester.view.physicalSize = const Size(500, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: RespOrder500())));
    await tester.pump();

    List<(double dx, Color color, Rect rect)> sortedTiles() {
      final out = <(double, Color, Rect)>[];
      for (var k = 0; k < 3; k++) {
        final f = find.text('RespOrderTile').at(k);
        final cbFinder = find.ancestor(of: f, matching: find.byType(ColoredBox)).first;
        final rect = tester.getRect(cbFinder);
        out.add((rect.left, tester.widget<ColoredBox>(cbFinder).color, rect));
      }
      out.sort((a, b) => a.\$1.compareTo(b.\$1));
      return out;
    }

    final sX = tester.getTopLeft(find.text('S')).dx;
    final initial = sortedTiles();
    expect(initial.every((t) => t.\$1 > sX), isTrue);
    expect([for (final t in initial) t.\$2], const [Color(0xFF010203), Color(0xFF010203), Color(0xFF010203)]);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    // Hover the 3rd (rightmost) tile at 500px -> MUST stay at position 2 (rightmost), NOT jump to position 0!
    await gesture.moveTo(initial[2].\$3.center);
    await tester.pumpAndSettle();
    final afterTile2 = sortedTiles();
    expect(tester.getTopLeft(find.text('S')).dx, sX);
    expect([for (final t in afterTile2) t.\$2], const [Color(0xFF010203), Color(0xFF010203), Color(0xFF0A0B0C)]);

    // Hover the middle (2nd) tile -> stays at position 1!
    await gesture.moveTo(initial[1].\$3.center);
    await tester.pumpAndSettle();
    final afterTile1 = sortedTiles();
    expect([for (final t in afterTile1) t.\$2], const [Color(0xFF010203), Color(0xFF0A0B0C), Color(0xFF010203)]);

    // Move away -> all rest color.
    await gesture.moveTo(const Offset(450, 350));
    await tester.pumpAndSettle();
    expect([for (final t in sortedTiles()) t.\$2], const [Color(0xFF010203), Color(0xFF010203), Color(0xFF010203)]);
    expect(tester.takeException(), isNull);
  });
}
''');

        final testRes = Process.runSync('flutter', ['test', 'test/audit7_runtime_test.dart'], workingDirectory: tmp.path);
        expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('Audit #8 P1s & P2s live Flutter test: adjacent responsive loops, logical focus transfer, multi-touch press, multi-mouse hover, and mixed focus atoms', () {
      // Screen 1: Audit #8 P1 #1 — TwoResp: adjacent loops A (ranges order 1/<600, 0/>=600 + A:hover order 1)
      // and B (B:hover width 90px, no order change). B must stay stationary and A must stay ValueNotifier<Set<int>>.
      final twoRespBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'loop_a',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'order': '1'}},
                  {'min': 600, 'max': null, 'style': {'order': '0'}},
                ],
                'states': const {
                  'loop_a:hover': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'ATile'},
                ],
              },
              {
                'id': 'loop_b',
                'tag': 'div',
                'slotLoop': const {'var': 'j', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(17, 18, 19)'},
                'states': const {
                  'loop_b:hover': {
                    'style': {'width': '90px', 'background-color': 'rgb(26, 27, 28)'},
                  },
                },
                'children': const [
                  {'text': 'BTile'},
                ],
              },
            ],
          ),
        ],
      );

      // Screen 2: Audit #8 P1 #2 — FocusOrderLoop for primary focus transfer on tile 0 and tile 2 + blur.
      final focusOrderBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:focus-visible': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'FocusOrderTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 3: Audit #8 P2 #1 — ActiveOrderLoop for multi-finger press & disposed press route teardown.
      final activeOrderBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:active': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'PressTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 4: Audit #8 P2 #2 — RespOrder500 for multi-device mouse hover + disposed-slot device filtering.
      final respHoverOrderBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'order': '1'}},
                  {'min': 600, 'max': null, 'style': {'order': '0'}},
                ],
                'states': const {
                  'tile:hover': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'RespOrderTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 5: Mixed focus + focus-visible + focus-within (including a withinOnly owner) to verify strict analyzer cleanliness.
      final mixedFocusBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'card',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '2'},
                'style': const {'display': 'block', 'width': '100px', 'height': '30px', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'card:focus-within': {
                    'style': {'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': [
                  {
                    'id': 'btn',
                    'tag': 'button',
                    'style': const {'display': 'block', 'width': '80px', 'height': '20px', 'background-color': 'rgb(20, 21, 22)'},
                    'states': const {
                      'btn:focus': {
                        'style': {'background-color': 'rgb(30, 31, 32)'},
                      },
                      'btn:focus-visible': {
                        'style': {'width': '90px'},
                      },
                    },
                    'children': const [
                      {'text': 'MixBtn'},
                    ],
                  },
                ],
              },
            ],
          ),
        ],
      );

      // Screen 6: Pure focus-within-only boolSetSlot (exercises canFocus == false branch under strict analyzer).
      final withinOnlyBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'card',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '2'},
                'style': const {'display': 'block', 'width': '100px', 'height': '30px', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'card:focus-within': {
                    'style': {'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'WithinOnlyCard'},
                ],
              },
            ],
          ),
        ],
      );

      // Codegen check for Audit #8 P1 #1: TwoResp must keep BOTH A and B as per-iteration Set<int>,
      // and keep B as ONE unguarded loop completely independent of A's hover.
      final twoRespCode = _emit(
        _makePage(
          twoRespBody,
          id: 'two_resp_check',
          stateIndex: const {
            'loop_a:hover': ['loop_a'],
            'loop_b:hover': ['loop_b'],
          },
        ),
      );
      expect(_occurrences(twoRespCode, 'ValueNotifier<Set<int>>(<int>{})'), 2);
      expect(twoRespCode, isNot(contains('ValueNotifier<bool>')));
      expect(_occurrences(twoRespCode, 'for (var j = 0; j < 3; j++)'), 1);
      expect(_occurrences(twoRespCode, 'for (var i = 0; i < 3; i++)'), 2);

      final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit8_');
      try {
        writePackage(
          [
            _makePage(
              twoRespBody,
              id: 'two_resp',
              stateIndex: const {
                'loop_a:hover': ['loop_a'],
                'loop_b:hover': ['loop_b'],
              },
            ),
            _makePage(
              focusOrderBody,
              id: 'focus_order_loop',
              stateIndex: const {'tile:focus-visible': ['tile']},
            ),
            _makePage(
              activeOrderBody,
              id: 'active_order_loop',
              stateIndex: const {'tile:active': ['tile']},
            ),
            _makePage(
              respHoverOrderBody,
              id: 'resp_order_500',
              stateIndex: const {'tile:hover': ['tile']},
            ),
            _makePage(
              mixedFocusBody,
              id: 'mixed_focus_atoms',
              stateIndex: const {
                'card:focus-within': ['card'],
                'btn:focus': ['btn'],
                'btn:focus-visible': ['btn'],
              },
            ),
            _makePage(
              withinOnlyBody,
              id: 'within_only_loop',
              stateIndex: const {
                'card:focus-within': ['card'],
              },
            ),
          ],
          tmp.path,
          name: 'h2f_wave3_audit8',
          options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
        );

        final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
        expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

        final analyzeRes = Process.runSync(
          'flutter',
          ['analyze', '--fatal-infos', '--fatal-warnings'],
          workingDirectory: tmp.path,
        );
        expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

        final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
        File('${testDir.path}/audit8_runtime_test.dart').writeAsStringSync('''
import 'dart:ui';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit8/h2f_wave3_audit8.dart';

void main() {
  for (final width in [580.0, 800.0]) {
    testWidgets('Audit #8 P1 #1 TwoResp isolates A hover per tile at \${width.toInt()}px', (tester) async {
      tester.view.physicalSize = Size(width, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: width, child: const TwoResp()))));
      await tester.pump();

      Finder aBox(int idx) => find.ancestor(of: find.text('ATile').at(idx), matching: find.byType(ColoredBox)).first;
      Finder bBox(int idx) => find.ancestor(of: find.text('BTile').at(idx), matching: find.byType(ColoredBox)).first;

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(500, 300));
      addTearDown(mouse.removePointer);

      // Hover A[0] -> ONLY 1 A tile highlights! At 800px only 1 A tile moves after B; at 580px order is unchanged.
      await mouse.moveTo(tester.getCenter(aBox(0)));
      await tester.pumpAndSettle();

      final maxBLeft = [for (var k = 0; k < 3; k++) tester.getTopLeft(bBox(k)).dx].reduce((a, b) => a > b ? a : b);
      final highlighted = [
        for (var k = 0; k < 3; k++)
          if (tester.widget<ColoredBox>(aBox(k)).color == const Color(0xFF0A0B0C)) k,
      ];
      final afterB = [
        for (var k = 0; k < 3; k++)
          if (tester.getTopLeft(aBox(k)).dx > maxBLeft) k,
      ];
      expect(highlighted.length, 1);
      if (width < 600) {
        expect(highlighted, [0]);
        expect(afterB.length, 3);
      } else {
        expect(afterB.length, 1);
      }

      // Move away -> 0 highlighted and 800px returns all A before B.
      await mouse.moveTo(const Offset(500, 300));
      await tester.pumpAndSettle();
      for (var k = 0; k < 3; k++) {
        expect(tester.widget<ColoredBox>(aBox(k)).color, const Color(0xFF010203));
      }
      if (width >= 600) {
        final maxBReset = [for (var k = 0; k < 3; k++) tester.getTopLeft(bBox(k)).dx].reduce((a, b) => a > b ? a : b);
        for (var k = 0; k < 3; k++) {
          expect(tester.getTopLeft(aBox(k)).dx, lessThan(maxBReset));
        }
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final targetIdx in [0, 2]) {
    testWidgets('Audit #8 P1 #2 primary focus travels with reordered tile \$targetIdx and blurs cleanly', (tester) async {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
      tester.view.physicalSize = const Size(700, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FocusScope(autofocus: true, child: FocusOrderLoop()),
          ),
        ),
      );
      await tester.pump();

      FocusNode node(int i) => Focus.of(tester.element(find.text('FocusOrderTile').at(i)));
      Color bg(int i) => tester
          .widget<ColoredBox>(find.ancestor(of: find.text('FocusOrderTile').at(i), matching: find.byType(ColoredBox)).first)
          .color;

      node(targetIdx).requestFocus();
      await tester.pumpAndSettle();

      final sX = tester.getTopLeft(find.text('S')).dx;
      final focused = [for (var i = 0; i < 3; i++) if (node(i).hasPrimaryFocus) i];
      final highlighted = [for (var i = 0; i < 3; i++) if (bg(i) == const Color(0xFF0A0B0C)) i];
      final afterS = [for (var i = 0; i < 3; i++) if (tester.getTopLeft(find.text('FocusOrderTile').at(i)).dx > sX) i];
      expect(highlighted, [2]);
      expect(focused, [2]);
      expect(afterS, [2]);

      // Blur -> returns all 3 tiles left of S with 0 highlighted and 0 focused.
      node(2).unfocus();
      await tester.pumpAndSettle();
      expect([for (var i = 0; i < 3; i++) if (node(i).hasPrimaryFocus) i], isEmpty);
      expect([for (var i = 0; i < 3; i++) if (bg(i) == const Color(0xFF0A0B0C)) i], isEmpty);
      final sReset = tester.getTopLeft(find.text('S')).dx;
      for (var i = 0; i < 3; i++) {
        expect(tester.getTopLeft(find.text('FocusOrderTile').at(i)).dx, lessThan(sReset));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Audit #8 P2 #1 two fingers holding different tiles via same slot release independently', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ActiveOrderLoop())));
    await tester.pump();

    (int, int) stats() {
      final sX = tester.getTopLeft(find.text('S')).dx;
      var hi = 0;
      var afterS = 0;
      for (var k = 0; k < 3; k++) {
        final f = find.text('PressTile').at(k);
        final cb = tester.widget<ColoredBox>(find.ancestor(of: f, matching: find.byType(ColoredBox)).first);
        if (cb.color == const Color(0xFF0A0B0C)) hi++;
        if (tester.getTopLeft(f).dx > sX) afterS++;
      }
      return (hi, afterS);
    }

    final tile0Center = tester.getCenter(find.ancestor(of: find.text('PressTile').at(0), matching: find.byType(ColoredBox)).first);
    final g1 = await tester.startGesture(tile0Center);
    await tester.pumpAndSettle();
    expect(stats(), const (1, 1));

    final g2 = await tester.startGesture(tile0Center);
    await tester.pumpAndSettle();
    final both = stats();

    await g2.up();
    await tester.pumpAndSettle();
    final afterSecondUp = stats();

    await g1.up();
    await tester.pumpAndSettle();
    expect([both, afterSecondUp, stats()], const [(2, 2), (1, 1), (0, 0)]);
    expect(tester.takeException(), isNull);
  });

  for (final unmount in [false, true]) {
    testWidgets('Audit #8 P2 #1 disposed press cancel restores pointerRouter routes (unmount=\$unmount)', (tester) async {
      tester.view.physicalSize = const Size(700, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ActiveOrderLoop())));
      await tester.pumpAndSettle();
      final router = WidgetsBinding.instance.pointerRouter;
      final before = router.debugGlobalRouteCount;

      final g = await tester.startGesture(
        tester.getCenter(find.ancestor(of: find.text('PressTile').at(2), matching: find.byType(ColoredBox)).first),
      );
      await tester.pumpAndSettle();
      // Keyed non-hover reordering preserves tile 2 in place without disposing it (no leaked routes).
      expect(router.debugGlobalRouteCount, before);

      if (unmount) {
        await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
        await tester.pumpAndSettle();
        expect(router.debugGlobalRouteCount, before);
      }
      await g.cancel();
      await tester.pumpAndSettle();
      expect(router.debugGlobalRouteCount, before);
      if (!unmount) {
        expect(tester.getTopLeft(find.text('PressTile').at(2)).dx, lessThan(tester.getTopLeft(find.text('S')).dx));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Audit #8 P2 #2 two hover devices leave separately on RespOrder500 and disposed slot', (tester) async {
    tester.view.physicalSize = const Size(500, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: RespOrder500())));
    await tester.pumpAndSettle();

    final mid = find.ancestor(of: find.text('RespOrderTile').at(1), matching: find.byType(ColoredBox)).first;
    final center = tester.getCenter(mid);
    const outside = Offset(400, 300);

    for (final device in [101, 102]) {
      await tester.sendEventToBinding(PointerAddedEvent(device: device, kind: PointerDeviceKind.mouse, position: outside));
      await tester.sendEventToBinding(PointerHoverEvent(device: device, kind: PointerDeviceKind.mouse, position: center));
      await tester.pumpAndSettle();
      expect(tester.widget<ColoredBox>(mid).color, const Color(0xFF0A0B0C));
    }

    // Device 101 exits -> device 102 is STILL over middle tile, so highlight MUST remain!
    await tester.sendEventToBinding(const PointerHoverEvent(device: 101, kind: PointerDeviceKind.mouse, position: outside));
    await tester.pumpAndSettle();
    expect(tester.widget<ColoredBox>(mid).color, const Color(0xFF0A0B0C));

    // Device 102 exits -> now middle tile MUST return to rest color!
    await tester.sendEventToBinding(const PointerHoverEvent(device: 102, kind: PointerDeviceKind.mouse, position: outside));
    await tester.pumpAndSettle();
    expect(tester.widget<ColoredBox>(mid).color, const Color(0xFF010203));

    // Also test disposed slot at 700px: device 101 hovers tile 2 left edge (disposes slot 2),
    // device 102 moving elsewhere must NOT clear device 101's pending hover!
    tester.view.physicalSize = const Size(700, 400);
    await tester.pumpAndSettle();
    final router = WidgetsBinding.instance.pointerRouter;
    final beforeRoutes = router.debugGlobalRouteCount;

    final tile2Rect = tester.getRect(find.ancestor(of: find.text('RespOrderTile').at(2), matching: find.byType(ColoredBox)).first);
    await tester.sendEventToBinding(
      PointerHoverEvent(device: 101, kind: PointerDeviceKind.mouse, position: Offset(tile2Rect.left + 6, tile2Rect.center.dy)),
    );
    await tester.pumpAndSettle();
    expect(router.debugGlobalRouteCount, beforeRoutes + 1);

    // Move unrelated device 102 -> device 101's tile 2 must STAY highlighted and route stays registered!
    await tester.sendEventToBinding(const PointerHoverEvent(device: 102, kind: PointerDeviceKind.mouse, position: Offset(600, 350)));
    await tester.pumpAndSettle();
    final hiWhile101 = [
      for (var k = 0; k < 3; k++)
        if (tester.widget<ColoredBox>(find.ancestor(of: find.text('RespOrderTile').at(k), matching: find.byType(ColoredBox)).first).color ==
            const Color(0xFF0A0B0C))
          k,
    ];
    expect(hiWhile101.length, 1);

    // Now move device 101 away -> clears cleanly and restores route count!
    await tester.sendEventToBinding(const PointerHoverEvent(device: 101, kind: PointerDeviceKind.mouse, position: Offset(600, 350)));
    await tester.pumpAndSettle();
    expect(router.debugGlobalRouteCount, beforeRoutes);
    for (var k = 0; k < 3; k++) {
      expect(
        tester.widget<ColoredBox>(find.ancestor(of: find.text('RespOrderTile').at(k), matching: find.byType(ColoredBox)).first).color,
        const Color(0xFF010203),
      );
    }

    for (final device in [101, 102]) {
      await tester.sendEventToBinding(PointerRemovedEvent(device: device, kind: PointerDeviceKind.mouse));
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
''');

        final testRes = Process.runSync('flutter', ['test', 'test/audit8_runtime_test.dart'], workingDirectory: tmp.path);
        expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('Audit #9 P1s & P2s live Flutter test: mutually reordering loops, descendant focus-within transfer, local press unmount/multi-touch, local hover multi-mouse, and reserved hostRepeat binders', () {
      Map<String, dynamic> bothLoopsBody(String bHoverOrder) => _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'loop_a',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'order': '1'}},
                  {'min': 600, 'max': null, 'style': {'order': '0'}},
                ],
                'states': const {
                  'loop_a:hover': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'ATile'},
                ],
              },
              {
                'id': 'loop_b',
                'tag': 'div',
                'slotLoop': const {'var': 'j', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(17, 18, 19)'},
                'states': {
                  'loop_b:hover': {
                    'style': {'order': bHoverOrder, 'width': '90px', 'background-color': 'rgb(26, 27, 28)'},
                  },
                },
                'children': const [
                  {'text': 'BTile'},
                ],
              },
            ],
          ),
        ],
      );

      final bothBody = bothLoopsBody('2');
      final mutualBody = bothLoopsBody('-1');

      // Screen 3: Audit #9 P1 #2 — card:focus-within sets order: 1 + width + color, with child MixBtn and sibling S.
      final mixedFocusOrderBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'card',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '2'},
                'style': const {'display': 'block', 'width': '100px', 'height': '30px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'card:focus-within': {
                    'style': {'order': '1', 'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': [
                  {
                    'id': 'btn',
                    'tag': 'button',
                    'style': const {'display': 'block', 'width': '80px', 'height': '20px', 'background-color': 'rgb(20, 21, 22)'},
                    'states': const {
                      'btn:focus': {
                        'style': {'background-color': 'rgb(30, 31, 32)'},
                      },
                      'btn:focus-visible': {
                        'style': {'width': '90px'},
                      },
                    },
                    'children': const [
                      {'text': 'MixBtn'},
                    ],
                  },
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 4: Audit #9 P1 #3 & P2 #1a — color-only local active loop (no order change).
      final activeLocalBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:active': {
                    'style': {'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'PressTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 5: Audit #9 P2 #1b — color-only local hover loop (no ranges, no order change).
      final hoverLocalBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:hover': {
                    'style': {'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'HoverTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screens 6 & 7: Audit #9 P2 #2 — hostRepeat itemVar colliding with Dart type `int` or generated notifier `_div2Hovered`.
      Map<String, dynamic> hostBinderBody(String itemVar) => _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'hostRepeat': {'collection': 'items', 'itemVar': itemVar, 'countExpr': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'ranges': const [
                  {'min': 0, 'max': 599, 'style': {'order': '1'}},
                  {'min': 600, 'max': null, 'style': {'order': '0'}},
                ],
                'states': const {
                  'tile:hover': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'BinderTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Codegen assertions for P1 #1: Both & Mutual keep BOTH A and B as per-iteration ValueNotifier<Set<int>>.
      for (final (name, body) in [('both_check', bothBody), ('mutual_check', mutualBody)]) {
        final code = _emit(
          _makePage(
            body,
            id: name,
            stateIndex: const {
              'loop_a:hover': ['loop_a'],
              'loop_b:hover': ['loop_b'],
            },
          ),
        );
        expect(_occurrences(code, 'ValueNotifier<Set<int>>(<int>{})'), 2, reason: '$name must isolate both loops');
        expect(code, isNot(contains('ValueNotifier<bool>')), reason: '$name must not collapse either loop to shared bool');
      }

      final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit9_');
      try {
        writePackage(
          [
            _makePage(
              bothBody,
              id: 'both_loops',
              stateIndex: const {
                'loop_a:hover': ['loop_a'],
                'loop_b:hover': ['loop_b'],
              },
            ),
            _makePage(
              mutualBody,
              id: 'mutual_loops',
              stateIndex: const {
                'loop_a:hover': ['loop_a'],
                'loop_b:hover': ['loop_b'],
              },
            ),
            _makePage(
              mixedFocusOrderBody,
              id: 'mixed_focus_order',
              stateIndex: const {
                'card:focus-within': ['card'],
                'btn:focus': ['btn'],
                'btn:focus-visible': ['btn'],
              },
            ),
            _makePage(
              activeLocalBody,
              id: 'active_local',
              stateIndex: const {'tile:active': ['tile']},
            ),
            _makePage(
              hoverLocalBody,
              id: 'hover_local',
              stateIndex: const {'tile:hover': ['tile']},
            ),
            _makePage(
              hostBinderBody('int'),
              id: 'binder_int',
              stateIndex: const {'tile:hover': ['tile']},
            ),
            _makePage(
              hostBinderBody('_div2Hovered'),
              id: 'binder_field',
              stateIndex: const {'tile:hover': ['tile']},
            ),
          ],
          tmp.path,
          name: 'h2f_wave3_audit9',
          options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
        );

        final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
        expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

        final analyzeRes = Process.runSync(
          'flutter',
          ['analyze', '--fatal-infos', '--fatal-warnings'],
          workingDirectory: tmp.path,
        );
        expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

        final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
        File('${testDir.path}/audit9_runtime_test.dart').writeAsStringSync('''
import 'dart:ui';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit9/h2f_wave3_audit9.dart';

void main() {
  for (final (label, widget, bMovesAfterA) in [
    ('Both (B hover order 2)', const BothLoops(), true),
    ('Mutual (B hover order -1)', const MutualLoops(), false),
  ]) {
    for (final width in [580.0, 800.0]) {
      testWidgets('Audit #9 P1 #1 \$label isolates both A and B hover independently at \${width.toInt()}px', (tester) async {
        tester.view.physicalSize = Size(width, 400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: width, child: widget))));
        await tester.pump();

        Finder aBox(int idx) => find.ancestor(of: find.text('ATile').at(idx), matching: find.byType(ColoredBox)).first;
        Finder bBox(int idx) => find.ancestor(of: find.text('BTile').at(idx), matching: find.byType(ColoredBox)).first;

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(500, 300));
        addTearDown(mouse.removePointer);

        // Hover A[0] -> ONLY 1 A tile highlights (not all 3!).
        await mouse.moveTo(tester.getCenter(aBox(0)));
        await tester.pumpAndSettle();
        final aHi = [for (var k = 0; k < 3; k++) if (tester.widget<ColoredBox>(aBox(k)).color == const Color(0xFF0A0B0C)) k];
        expect(aHi.length, 1);

        // Move away -> 0 A tiles highlighted.
        await mouse.moveTo(const Offset(500, 300));
        await tester.pumpAndSettle();
        expect([for (var k = 0; k < 3; k++) if (tester.widget<ColoredBox>(aBox(k)).color == const Color(0xFF0A0B0C)) k], isEmpty);

        // Hover B[0] -> ONLY 1 B tile highlights and moves to its hover order bucket!
        await mouse.moveTo(tester.getCenter(bBox(0)));
        await tester.pumpAndSettle();
        final bHi = [for (var k = 0; k < 3; k++) if (tester.widget<ColoredBox>(bBox(k)).color == const Color(0xFF1A1B1C)) k];
        expect(bHi.length, 1);
        final aLefts = [for (var k = 0; k < 3; k++) tester.getTopLeft(aBox(k)).dx];
        final hoveredBLeft = tester.getTopLeft(bBox(bHi.single)).dx;
        if (bMovesAfterA) {
          expect(hoveredBLeft, greaterThan(aLefts.reduce((a, b) => a > b ? a : b)));
        } else {
          expect(hoveredBLeft, lessThan(aLefts.reduce((a, b) => a < b ? a : b)));
        }

        // Move away -> 0 B tiles highlighted.
        await mouse.moveTo(const Offset(500, 300));
        await tester.pumpAndSettle();
        expect([for (var k = 0; k < 3; k++) if (tester.widget<ColoredBox>(bBox(k)).color == const Color(0xFF1A1B1C)) k], isEmpty);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final idx in [0, 1]) {
    testWidgets('Audit #9 P1 #2 card focus-within order:1 keeps child MixBtn \$idx focused after S and blurs cleanly', (tester) async {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
      tester.view.physicalSize = const Size(700, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FocusScope(autofocus: true, child: MixedFocusOrder()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      FocusNode node(int i) => Focus.of(tester.element(find.text('MixBtn').at(i)));
      node(idx).requestFocus();
      await tester.pumpAndSettle();

      final sX = tester.getTopLeft(find.text('S')).dx;
      final after = [for (var i = 0; i < 2; i++) if (tester.getTopLeft(find.text('MixBtn').at(i)).dx > sX) i];
      final focused = [for (var i = 0; i < 2; i++) if (node(i).hasPrimaryFocus) i];
      expect(after, [1]);
      expect(focused, [1]);

      // Switch focus to the other card's button (now visual index 0) -> moves after S with primary focus!
      node(0).requestFocus();
      await tester.pumpAndSettle();
      final sX2 = tester.getTopLeft(find.text('S')).dx;
      expect([for (var i = 0; i < 2; i++) if (tester.getTopLeft(find.text('MixBtn').at(i)).dx > sX2) i], [1]);
      expect([for (var i = 0; i < 2; i++) if (node(i).hasPrimaryFocus) i], [1]);

      // Blur -> both cards return left of S with 0 focused.
      node(1).unfocus();
      await tester.pumpAndSettle();
      final sReset = tester.getTopLeft(find.text('S')).dx;
      expect([for (var i = 0; i < 2; i++) if (tester.getTopLeft(find.text('MixBtn').at(i)).dx > sReset) i], isEmpty);
      expect([for (var i = 0; i < 2; i++) if (node(i).hasPrimaryFocus) i], isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  for (final cancel in [false, true]) {
    testWidgets('Audit #9 P1 #3 ActiveLocal press release after unmount (cancel=\$cancel) never writes disposed notifier', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ActiveLocal())));
      await tester.pumpAndSettle();

      final tile = find.ancestor(of: find.text('PressTile').at(0), matching: find.byType(ColoredBox)).first;
      final g1 = await tester.startGesture(tester.getCenter(tile));
      await tester.pumpAndSettle();
      expect(tester.widget<ColoredBox>(tile).color, const Color(0xFF0A0B0C));

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      if (cancel) {
        await g1.cancel();
      } else {
        await g1.up();
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Audit #9 P2 #1a ActiveLocal two fingers on same tile keep active until last release', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ActiveLocal())));
    await tester.pumpAndSettle();

    final tile = find.ancestor(of: find.text('PressTile').at(0), matching: find.byType(ColoredBox)).first;
    final pt = tester.getCenter(tile);
    final g1 = await tester.startGesture(pt);
    await tester.pumpAndSettle();
    expect(tester.widget<ColoredBox>(tile).color, const Color(0xFF0A0B0C));

    final g2 = await tester.startGesture(pt);
    await tester.pumpAndSettle();
    await g2.up();
    await tester.pumpAndSettle();
    expect(tester.widget<ColoredBox>(tile).color, const Color(0xFF0A0B0C));

    await g1.up();
    await tester.pumpAndSettle();
    expect(tester.widget<ColoredBox>(tile).color, const Color(0xFF010203));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audit #9 P2 #1b HoverLocal two hover devices keep hovered until last device exits', (tester) async {
    tester.view.physicalSize = const Size(500, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: HoverLocal())));
    await tester.pumpAndSettle();

    final mid = find.ancestor(of: find.text('HoverTile').at(1), matching: find.byType(ColoredBox)).first;
    final center = tester.getCenter(mid);
    const outside = Offset(400, 300);

    for (final device in [101, 102]) {
      await tester.sendEventToBinding(PointerAddedEvent(device: device, kind: PointerDeviceKind.mouse, position: outside));
      await tester.sendEventToBinding(PointerHoverEvent(device: device, kind: PointerDeviceKind.mouse, position: center));
      await tester.pumpAndSettle();
      expect(tester.widget<ColoredBox>(mid).color, const Color(0xFF0A0B0C));
    }

    await tester.sendEventToBinding(const PointerHoverEvent(device: 101, kind: PointerDeviceKind.mouse, position: outside));
    await tester.pumpAndSettle();
    expect(tester.widget<ColoredBox>(mid).color, const Color(0xFF0A0B0C));

    await tester.sendEventToBinding(const PointerHoverEvent(device: 102, kind: PointerDeviceKind.mouse, position: outside));
    await tester.pumpAndSettle();
    expect(tester.widget<ColoredBox>(mid).color, const Color(0xFF010203));

    for (final device in [101, 102]) {
      await tester.sendEventToBinding(PointerRemovedEvent(device: device, kind: PointerDeviceKind.mouse));
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
''');

        final testRes = Process.runSync('flutter', ['test', 'test/audit9_runtime_test.dart'], workingDirectory: tmp.path);
        expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test('Audit #10 P1s & P2 live Flutter test: exclusive multi-state order guards, descendant reorder focus, press-moved card focus, and extracted StatefulWidget pointer/device lifecycle', () {
      // Screen 1: Audit #10 P1 #1a — plain single button with separate :active (order:1) and :focus (order:2) states, no combined key.
      final realBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              _el(
                'button',
                id: 'btn',
                style: const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                states: const {
                  'btn:active': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                  'btn:focus': {
                    'style': {'order': '2', 'background-color': 'rgb(31, 32, 33)'},
                  },
                },
                kids: ['PressTile'],
              ),
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '3'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 2: Audit #10 P1 #1b — 3-item loop version with separate :active (order:1) and :focus (order:2) states.
      final dualLoopBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'button',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:active': {
                    'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                  },
                  'tile:focus': {
                    'style': {'order': '2', 'background-color': 'rgb(31, 32, 33)'},
                  },
                },
                'children': const [
                  {'text': 'DualTile'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '3'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 3: Audit #10 P1 #2, P1 #4 & P2 #1 — 60px flex-column card with AuxBtn (order:1 under card:focus-within,
      // plus its own active bg + hover width so AuxBtn extracts to StatefulWidget) before MixBtn, plus sibling S.
      final swappedAndExtractedBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'card',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '2'},
                'style': const {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'width': '100px',
                  'height': '60px',
                  'order': '0',
                  'background-color': 'rgb(1, 2, 3)',
                },
                'states': const {
                  'card:focus-within': {
                    'style': {'order': '1', 'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': [
                  {
                    'id': 'aux',
                    'tag': 'button',
                    'style': const {
                      'display': 'block',
                      'width': '80px',
                      'height': '20px',
                      'order': '0',
                      'background-color': 'rgb(20, 21, 22)',
                    },
                    'states': const {
                      'card:focus-within': {
                        'style': {'order': '1'},
                      },
                      'aux:active': {
                        'style': {'background-color': 'rgb(30, 31, 32)'},
                      },
                      'aux:hover': {
                        'style': {'width': '90px'},
                      },
                    },
                    'children': const [
                      {'text': 'AuxBtn'},
                    ],
                  },
                  {
                    'id': 'btn',
                    'tag': 'button',
                    'style': const {
                      'display': 'block',
                      'width': '80px',
                      'height': '20px',
                      'order': '0',
                      'background-color': 'rgb(20, 21, 22)',
                    },
                    'states': const {
                      'btn:focus': {
                        'style': {'background-color': 'rgb(30, 31, 32)'},
                      },
                      'btn:focus-visible': {
                        'style': {'width': '90px'},
                      },
                    },
                    'children': const [
                      {'text': 'MixBtn'},
                    ],
                  },
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 4: Audit #10 P1 #3 — card moves past S on card:active while child MixBtn holds primary focus.
      final heldCardBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'card',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '2'},
                'style': const {'display': 'block', 'width': '100px', 'height': '30px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'card:active': {
                    'style': {'order': '1', 'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': [
                  {
                    'id': 'btn',
                    'tag': 'button',
                    'style': const {'display': 'block', 'width': '80px', 'height': '20px', 'background-color': 'rgb(20, 21, 22)'},
                    'states': const {
                      'btn:focus': {
                        'style': {'background-color': 'rgb(30, 31, 32)'},
                      },
                      'btn:focus-visible': {
                        'style': {'width': '90px'},
                      },
                    },
                    'children': const [
                      {'text': 'HeldBtn'},
                    ],
                  },
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      // Screen 5: Genuine disposed-press route check (hover reorders tile unkeyed while tile:active sets width,
      // so pressing tile 2 while hovering it disposes slot 2 and verifies _SetPressRegion route cleanup).
      final disposedPressBody = _el(
        'body',
        id: 'b',
        style: const {'display': 'block', 'margin-top': '0px', 'margin-bottom': '0px', 'margin-left': '0px', 'margin-right': '0px'},
        kids: [
          _el(
            'div',
            id: 'row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
            kids: [
              {
                'id': 'tile',
                'tag': 'div',
                'slotLoop': const {'var': 'i', 'count': '3'},
                'style': const {'display': 'block', 'width': '100px', 'height': '20px', 'order': '0', 'background-color': 'rgb(1, 2, 3)'},
                'states': const {
                  'tile:hover': {
                    'style': {'order': '1'},
                  },
                  'tile:active': {
                    'style': {'width': '110px', 'background-color': 'rgb(10, 11, 12)'},
                  },
                },
                'children': const [
                  {'text': 'DispPress'},
                ],
              },
              _el('div', id: 's', style: const {'display': 'block', 'width': '20px', 'height': '20px', 'order': '0'}, kids: ['S']),
            ],
          ),
        ],
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit10_');
      try {
        writePackage(
          [
            _makePage(
              realBody,
              id: 'real_dual_order',
              stateIndex: const {
                'btn:active': ['btn'],
                'btn:focus': ['btn'],
              },
            ),
            _makePage(
              dualLoopBody,
              id: 'dual_loop_order',
              stateIndex: const {
                'tile:active': ['tile'],
                'tile:focus': ['tile'],
              },
            ),
            _makePage(
              swappedAndExtractedBody,
              id: 'swapped_extracted',
              stateIndex: const {
                'card:focus-within': ['card', 'aux'],
                'aux:active': ['aux'],
                'aux:hover': ['aux'],
                'btn:focus': ['btn'],
                'btn:focus-visible': ['btn'],
              },
            ),
            _makePage(
              heldCardBody,
              id: 'held_card',
              stateIndex: const {
                'card:active': ['card'],
                'btn:focus': ['btn'],
                'btn:focus-visible': ['btn'],
              },
            ),
            _makePage(
              disposedPressBody,
              id: 'disposed_press',
              stateIndex: const {
                'tile:hover': ['tile'],
                'tile:active': ['tile'],
              },
            ),
          ],
          tmp.path,
          name: 'h2f_wave3_audit10',
          options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
        );

        final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
        expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

        final analyzeRes = Process.runSync(
          'flutter',
          ['analyze', '--fatal-infos', '--fatal-warnings'],
          workingDirectory: tmp.path,
        );
        expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

        final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
        File('${testDir.path}/audit10_runtime_test.dart').writeAsStringSync('''
import 'dart:ui';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit10/h2f_wave3_audit10.dart';

void main() {
  testWidgets('Audit #10 P1 #1a plain button renders exactly 1 copy on simultaneous focus + press and survives unmount release', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FocusScope(autofocus: true, child: RealDualOrder()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('PressTile'), findsOneWidget);

    Focus.of(tester.element(find.text('PressTile'))).requestFocus();
    await tester.pumpAndSettle();
    expect(find.text('PressTile'), findsOneWidget);

    final g = await tester.startGesture(tester.getCenter(find.text('PressTile')));
    await tester.pumpAndSettle();
    expect(find.text('PressTile'), findsOneWidget, reason: 'Simultaneous focus + active must never render 2 buttons');

    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('PressTile'), findsOneWidget);

    // Press -> unmount -> release must not write to disposed controller notifier.
    final g2 = await tester.startGesture(tester.getCenter(find.text('PressTile')));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await g2.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audit #10 P1 #1b 3-item loop renders exactly 3 tiles on simultaneous focus + press', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FocusScope(autofocus: true, child: DualLoopOrder()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('DualTile'), findsNWidgets(3));

    Focus.of(tester.element(find.text('DualTile').at(0))).requestFocus();
    await tester.pumpAndSettle();
    expect(find.text('DualTile'), findsNWidgets(3));

    final g = await tester.startGesture(tester.getCenter(find.text('DualTile').at(0)));
    await tester.pumpAndSettle();
    expect(find.text('DualTile'), findsNWidgets(3), reason: 'Simultaneous focus + active in loop must never render 4 tiles');

    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('DualTile'), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  for (final idx in [0, 1]) {
    testWidgets('Audit #10 P1 #2 MixBtn \$idx keeps primary focus when AuxBtn reorders inside card and card moves past S', (tester) async {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
      tester.view.physicalSize = const Size(700, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FocusScope(autofocus: true, child: SwappedExtracted()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      FocusNode mixNode(int i) => Focus.of(tester.element(find.text('MixBtn').at(i)));
      FocusNode auxNode(int i) => Focus.of(tester.element(find.text('AuxBtn').at(i)));

      mixNode(idx).requestFocus();
      await tester.pumpAndSettle();

      final sX = tester.getTopLeft(find.text('S')).dx;
      final after = [for (var i = 0; i < 2; i++) if (tester.getTopLeft(find.text('MixBtn').at(i)).dx > sX) i];
      final mixFocused = [for (var i = 0; i < 2; i++) if (mixNode(i).hasPrimaryFocus) i];
      final auxFocused = [for (var i = 0; i < 2; i++) if (auxNode(i).hasPrimaryFocus) i];
      expect(after, [1]);
      expect(mixFocused, [1], reason: 'MixBtn on moved card must keep primary focus');
      expect(auxFocused, isEmpty, reason: 'AuxBtn must not steal primary focus');

      // Blur -> returns cleanly.
      mixNode(1).unfocus();
      await tester.pumpAndSettle();
      expect([for (var i = 0; i < 2; i++) if (mixNode(i).hasPrimaryFocus) i], isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  for (final idx in [0, 1]) {
    testWidgets('Audit #10 P1 #3 pressing blank area of card \$idx moves it past S while child HeldBtn keeps primary focus', (tester) async {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
      tester.view.physicalSize = const Size(700, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FocusScope(autofocus: true, child: HeldCard()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      FocusNode btnNode(int i) => Focus.of(tester.element(find.text('HeldBtn').at(i)));
      btnNode(idx).requestFocus();
      await tester.pumpAndSettle();
      expect([for (var i = 0; i < 2; i++) if (btnNode(i).hasPrimaryFocus) i], [idx]);

      final cardRect = tester.getRect(
        find.ancestor(
          of: find.text('HeldBtn').at(idx),
          matching: find.byWidgetPredicate(
            (w) =>
                (w is Container && w.color == const Color(0xFF010203)) ||
                (w is ColoredBox && w.color == const Color(0xFF010203)),
          ),
        ).first,
      );
      final g = await tester.startGesture(Offset(cardRect.left + 95, cardRect.top + 25));
      await tester.pumpAndSettle();

      final sX = tester.getTopLeft(find.text('S')).dx;
      final after = [for (var i = 0; i < 2; i++) if (tester.getTopLeft(find.text('HeldBtn').at(i)).dx > sX) i];
      final focused = [for (var i = 0; i < 2; i++) if (btnNode(i).hasPrimaryFocus) i];
      expect(after, [1]);
      expect(focused, [1], reason: 'HeldBtn on pressed card moved past S must keep primary focus');

      await g.up();
      await tester.pumpAndSettle();
      expect([for (var i = 0; i < 2; i++) if (btnNode(i).hasPrimaryFocus) i], [idx]);
      expect(tester.takeException(), isNull);
    });
  }

  for (final cancel in [false, true]) {
    testWidgets('Audit #10 P1 #4 extracted AuxBtn release after unmount (cancel=\$cancel) never calls setState after dispose', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SwappedExtracted())));
      await tester.pumpAndSettle();

      final aux = find.text('AuxBtn').first;
      final g = await tester.startGesture(tester.getCenter(aux));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      if (cancel) {
        await g.cancel();
      } else {
        await g.up();
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Audit #10 P2 #1 extracted AuxBtn tracks two fingers and two hover devices independently', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SwappedExtracted())));
    await tester.pumpAndSettle();

    Finder auxBox() => find
        .ancestor(
          of: find.text('AuxBtn').first,
          matching: find.byWidgetPredicate((w) => w is Container && (w.color == const Color(0xFF141516) || w.color == const Color(0xFF1E1F20))),
        )
        .first;
    final pt = tester.getCenter(auxBox());

    // Two fingers on AuxBtn -> releasing 2nd keeps active color until 1st lifts.
    final g1 = await tester.startGesture(pt);
    await tester.pumpAndSettle();
    expect(tester.widget<Container>(auxBox()).color, const Color(0xFF1E1F20));
    final g2 = await tester.startGesture(pt);
    await tester.pumpAndSettle();
    await g2.up();
    await tester.pumpAndSettle();
    expect(tester.widget<Container>(auxBox()).color, const Color(0xFF1E1F20));
    await g1.up();
    await tester.pumpAndSettle();
    expect(tester.widget<Container>(auxBox()).color, const Color(0xFF141516));

    // Two mice on AuxBtn -> moving 101 away keeps width 90 until 102 leaves.
    const outside = Offset(500, 300);
    for (final d in [101, 102]) {
      await tester.sendEventToBinding(PointerAddedEvent(device: d, kind: PointerDeviceKind.mouse, position: outside));
      await tester.sendEventToBinding(PointerHoverEvent(device: d, kind: PointerDeviceKind.mouse, position: pt));
      await tester.pumpAndSettle();
      expect(tester.getSize(auxBox()).width, 90.0);
    }
    await tester.sendEventToBinding(const PointerHoverEvent(device: 101, kind: PointerDeviceKind.mouse, position: outside));
    await tester.pumpAndSettle();
    expect(tester.getSize(auxBox()).width, 90.0);
    await tester.sendEventToBinding(const PointerHoverEvent(device: 102, kind: PointerDeviceKind.mouse, position: outside));
    await tester.pumpAndSettle();
    expect(tester.getSize(auxBox()).width, 80.0);
    for (final d in [101, 102]) {
      await tester.sendEventToBinding(PointerRemovedEvent(device: d, kind: PointerDeviceKind.mouse));
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audit #10 disposed-press route cleanup on unkeyed hover+active tile', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DisposedPress())));
    await tester.pumpAndSettle();
    final router = WidgetsBinding.instance.pointerRouter;
    final before = router.debugGlobalRouteCount;

    final tile2Rect = tester.getRect(find.ancestor(of: find.text('DispPress').at(2), matching: find.byType(ColoredBox)).first);
    final pt = Offset(tile2Rect.left + 6, tile2Rect.center.dy);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(500, 300));
    addTearDown(mouse.removePointer);

    // Press tile 2 first, then hover tile 2 left edge -> hover reorders tile 2 unkeyed and disposes slot 2 while pressed!
    final press = await tester.startGesture(pt);
    await tester.pumpAndSettle();
    await mouse.moveTo(pt);
    await tester.pumpAndSettle();
    expect(router.debugGlobalRouteCount, greaterThan(before));

    await press.cancel();
    await mouse.moveTo(const Offset(500, 300));
    await tester.pumpAndSettle();
    expect(router.debugGlobalRouteCount, before);
    expect(tester.takeException(), isNull);
  });
}
''');

        final testRes = Process.runSync('flutter', ['test', 'test/audit10_runtime_test.dart'], workingDirectory: tmp.path);
        expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
      } finally {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      }
    });

    test(
      'Audit #11 P1s & P2 live Flutter test: display:contents key/guard stability, press/hover release across unkeyed/gone/layout flips, held focus beside hover sibling, and helper State name collision',
      () {
        // 1. P1 #1: .wrap:focus-within .pre { display: contents } + .tile:active { order: 1 }
        final comboPre = _el(
          'div',
          id: 'pre',
          style: const {'display': 'block'},
          states: const {
            'wrap:focus-within': {
              'style': {'display': 'contents'},
            },
          },
          kids: [
            _el('div', id: 'a', style: const {'display': 'block'}, kids: ['A']),
            _el('div', id: 'b', style: const {'display': 'block'}, kids: ['B']),
          ],
        );
        final comboBody = _el(
          'body',
          id: 'root',
          style: const {'display': 'block', 'width': '700px'},
          kids: [
            _el(
              'div',
              id: 'wrap',
              style: const {'display': 'block'},
              kids: [
                _el(
                  'button',
                  id: 'anchor',
                  style: const {'display': 'block', 'width': '100px', 'height': '24px', 'background-color': 'rgb(10, 20, 30)'},
                  states: const {
                    'anchor:focus': {
                      'style': {'background-color': 'rgb(0, 51, 102)'},
                    },
                  },
                  kids: ['Anchor'],
                ),
                _el(
                  'div',
                  id: 'row',
                  style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
                  kids: [
                    comboPre,
                    _el(
                      'button',
                      id: 'tile',
                      style: const {'display': 'block', 'width': '100px', 'height': '30px', 'background-color': 'rgb(1, 2, 3)'},
                      states: const {
                        'tile:active': {
                          'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                        },
                      },
                      kids: ['PressTile'],
                    ),
                    _el('div', id: 'sep', style: const {'display': 'block'}, kids: ['S']),
                  ],
                ),
              ],
            ),
          ],
        );

        // 2. P1 #2a: mix (press order + sibling hover order), mixhot (same button active + hover order),
        //    gone (press hides button), stretch (press flips row to column).
        Map<String, dynamic> makePressLifecycleBody({
          required Map<String, dynamic> tileStates,
          Map<String, dynamic> rowStates = const {},
          Map<String, dynamic> extraStates = const {},
        }) => _el(
          'body',
          id: 'root',
          style: const {'display': 'block', 'width': '700px'},
          kids: [
            _el(
              'div',
              id: 'row',
              style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
              states: rowStates,
              kids: [
                _el(
                  'div',
                  id: 'pre',
                  style: const {'display': 'block'},
                  kids: [
                    _el('div', id: 'a', style: const {'display': 'block'}, kids: ['A']),
                    _el('div', id: 'b', style: const {'display': 'block'}, kids: ['B']),
                  ],
                ),
                _el(
                  'button',
                  id: 'tile',
                  style: const {'display': 'block', 'width': '100px', 'height': '30px', 'background-color': 'rgb(1, 2, 3)'},
                  states: tileStates,
                  kids: ['PressTile'],
                ),
                _el('div', id: 'sep', style: const {'display': 'block'}, kids: ['S']),
                _el(
                  'div',
                  id: 'extra',
                  style: const {'display': 'block', 'width': '40px', 'height': '30px'},
                  states: extraStates,
                  kids: ['H'],
                ),
              ],
            ),
          ],
        );

        final mixBody = makePressLifecycleBody(
          tileStates: const {
            'tile:active': {
              'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
            },
          },
          extraStates: const {
            'extra:hover': {
              'style': {'order': '-1'},
            },
          },
        );
        final mixHotBody = makePressLifecycleBody(
          tileStates: const {
            'tile:active': {
              'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
            },
            'tile:hover': {
              'style': {'order': '-1'},
            },
          },
        );
        final goneBody = makePressLifecycleBody(
          tileStates: const {
            'tile:active': {
              'style': {'order': '1', 'display': 'none'},
            },
          },
        );
        final stretchBody = makePressLifecycleBody(
          tileStates: const {
            'tile:active': {
              'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
            },
          },
          rowStates: const {
            'row:active': {
              'style': {'flex-direction': 'column'},
            },
          },
        );

        // 3. P1 #2b: HeldCard + hover-reordering sibling H preserves primary focus on press reorder.
        final heldWithHoverBody = _el(
          'body',
          id: 'root',
          style: const {'display': 'block', 'width': '700px'},
          kids: [
            _el(
              'div',
              id: 'row',
              style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
              kids: [
                {
                  'id': 'card',
                  'tag': 'div',
                  'slotLoop': const {'var': 'i', 'count': '2'},
                  'style': const {
                    'display': 'flex',
                    'flex-direction': 'column',
                    'width': '120px',
                    'height': '60px',
                    'background-color': 'rgb(1, 2, 3)',
                  },
                  'states': const {
                    'card:active': {
                      'style': {'order': '1', 'background-color': 'rgb(10, 11, 12)'},
                    },
                  },
                  'children': [
                    _el(
                      'button',
                      id: 'btn',
                      style: const {
                        'display': 'block',
                        'width': '80px',
                        'height': '24px',
                        'background-color': 'rgb(20, 21, 22)',
                      },
                      states: const {
                        'btn:focus': {
                          'style': {'background-color': 'rgb(30, 31, 32)'},
                        },
                        'btn:focus-visible': {
                          'style': {
                            'border-top-width': '2px',
                            'border-top-style': 'solid',
                            'border-top-color': 'rgb(0, 100, 255)',
                          },
                        },
                      },
                      kids: ['HeldBtn'],
                    ),
                  ],
                },
                _el('div', id: 'sep', style: const {'display': 'block', 'width': '20px', 'height': '60px'}, kids: ['S']),
                _el(
                  'div',
                  id: 'extra',
                  style: const {'display': 'block', 'width': '40px', 'height': '30px'},
                  states: const {
                    'extra:hover': {
                      'style': {'order': '-1'},
                    },
                  },
                  kids: ['H'],
                ),
              ],
            ),
          ],
        );

        final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit11_');
        try {
          writePackage(
            [
              _makePage(
                comboBody,
                id: 'combo_contents',
                stateIndex: const {
                  'anchor:focus': ['anchor'],
                  'wrap:focus-within': ['pre'],
                  'tile:active': ['tile'],
                },
              ),
              _makePage(
                mixBody,
                id: 'local_press_region',
                stateIndex: const {
                  'tile:active': ['tile'],
                  'extra:hover': ['extra'],
                },
              ),
              _makePage(
                mixBody,
                id: 'local_hover_region',
                stateIndex: const {
                  'tile:active': ['tile'],
                  'extra:hover': ['extra'],
                },
              ),
              _makePage(
                mixHotBody,
                id: 'mix_hot',
                stateIndex: const {
                  'tile:active': ['tile'],
                  'tile:hover': ['tile'],
                },
              ),
              _makePage(
                goneBody,
                id: 'gone_press',
                stateIndex: const {'tile:active': ['tile']},
              ),
              _makePage(
                stretchBody,
                id: 'stretch_press',
                stateIndex: const {
                  'tile:active': ['tile'],
                  'row:active': ['row'],
                },
              ),
              _makePage(
                heldWithHoverBody,
                id: 'held_with_hover',
                stateIndex: const {
                  'card:active': ['card'],
                  'btn:focus': ['btn'],
                  'btn:focus-visible': ['btn'],
                  'extra:hover': ['extra'],
                },
              ),
            ],
            tmp.path,
            name: 'h2f_wave3_audit11',
            options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
          );

          final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
          expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

          final analyzeRes = Process.runSync(
            'flutter',
            ['analyze', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: tmp.path,
          );
          expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

          final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
          File('${testDir.path}/audit11_runtime_test.dart').writeAsStringSync('''
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit11/h2f_wave3_audit11.dart';

void main() {
  testWidgets('Audit #11 P1 #1 focus-within display:contents + press order never duplicates keys or tiles', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FocusScope(autofocus: true, child: ComboContents()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final anchor = find.text('Anchor');
    final tile = find.text('PressTile');
    Focus.of(tester.element(anchor)).requestFocus();
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(anchor)).hasPrimaryFocus, isTrue);
    expect(tile, findsOneWidget);

    final g = await tester.startGesture(tester.getCenter(tile));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tile, findsOneWidget);
    expect(tester.getTopLeft(tile).dx, greaterThan(tester.getTopLeft(find.text('S')).dx));

    await g.up();
    await tester.pumpAndSettle();
    expect(tile, findsOneWidget);
    expect(tester.getTopLeft(tile).dx, lessThan(tester.getTopLeft(find.text('S')).dx));
  });

  final lifecycleScreens = <(String, Widget)>[
    ('mix', const LocalPressRegion()),
    ('mixhot', const MixHot()),
    ('gone', const GonePress()),
    ('stretch', const StretchPress()),
  ];
  for (final (name, page) in lifecycleScreens) {
    for (final cancel in [false, true]) {
      testWidgets('Audit #11 P1 #2a \$name press release (cancel=\$cancel) resets press state and cleans routes on unmount', (tester) async {
        tester.view.physicalSize = const Size(700, 400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
        await tester.pumpAndSettle();

        final router = WidgetsBinding.instance.pointerRouter;
        final routesBefore = router.debugGlobalRouteCount;
        final tile = find.text('PressTile');
        final restX = tester.getTopLeft(tile).dx;

        final g = await tester.startGesture(tester.getCenter(tile));
        await tester.pumpAndSettle();
        if (cancel) {
          await g.cancel();
        } else {
          await g.up();
        }
        await tester.pumpAndSettle();
        expect(tile, findsOneWidget);
        expect(tester.getTopLeft(tile).dx, restX, reason: '\$name cancel=\$cancel stuck after release');
        expect(router.debugGlobalRouteCount, routesBefore);

        // Press then unmount entire screen -> global routes cleaned & late up/cancel does not throw.
        final g2 = await tester.startGesture(tester.getCenter(tile));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        expect(router.debugGlobalRouteCount, routesBefore);
        if (cancel) {
          await g2.cancel();
        } else {
          await g2.up();
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('Audit #11 P1 #2a sibling hover-reorder returns to rest when mouse moves away', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: LocalHoverRegion())));
    await tester.pumpAndSettle();

    final h = find.text('H');
    final restX = tester.getTopLeft(h).dx;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 300));
    addTearDown(mouse.removePointer);

    await mouse.moveTo(tester.getCenter(h));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(h).dx, lessThan(restX));

    await mouse.moveTo(const Offset(600, 300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(h).dx, restX);
    expect(tester.takeException(), isNull);
  });

  for (final idx in [0, 1]) {
    testWidgets('Audit #11 P1 #2b HeldWithHover card \$idx keeps child primary focus beside hover-reordering sibling H', (tester) async {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
      tester.view.physicalSize = const Size(700, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FocusScope(autofocus: true, child: HeldWithHover()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      FocusNode btnNode(int i) => Focus.of(tester.element(find.text('HeldBtn').at(i)));
      btnNode(idx).requestFocus();
      await tester.pumpAndSettle();
      expect([for (var i = 0; i < 2; i++) if (btnNode(i).hasPrimaryFocus) i], [idx]);

      final cardRect = tester.getRect(
        find.ancestor(
          of: find.text('HeldBtn').at(idx),
          matching: find.byWidgetPredicate(
            (w) =>
                (w is Container && w.color == const Color(0xFF010203)) ||
                (w is ColoredBox && w.color == const Color(0xFF010203)),
          ),
        ).first,
      );
      final g = await tester.startGesture(Offset(cardRect.left + 95, cardRect.top + 25));
      await tester.pumpAndSettle();

      final sX = tester.getTopLeft(find.text('S')).dx;
      final after = [for (var i = 0; i < 2; i++) if (tester.getTopLeft(find.text('HeldBtn').at(i)).dx > sX) i];
      final focused = [for (var i = 0; i < 2; i++) if (btnNode(i).hasPrimaryFocus) i];
      expect(after, [1]);
      expect(focused, [1], reason: 'HeldBtn on pressed card moved past S beside hover sibling H must keep primary focus');

      await g.up();
      await tester.pumpAndSettle();
      expect([for (var i = 0; i < 2; i++) if (btnNode(i).hasPrimaryFocus) i], [idx]);
      expect(tester.takeException(), isNull);
    });
  }
}
''');

          final testRes = Process.runSync('flutter', ['test', 'test/audit11_runtime_test.dart'], workingDirectory: tmp.path);
          expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
    );

    test(
      'Audit #12 P2 live Flutter test: reserved loop binders (context, ValueKey, Container, width) rename only bound refs and preserve generated calls',
      () {
        Map<String, dynamic> makeLoopPage({
          required bool legacy,
          required String binder,
        }) {
          final key = legacy ? 'tile:hover' : 'tile:active';
          final tile = <String, dynamic>{
            'id': 'tile',
            'tag': 'div',
            if (legacy)
              'slotLoop': {'var': binder, 'count': '3'}
            else
              'hostRepeat': {'collection': 'items', 'itemVar': binder, 'countExpr': '3'},
            'style': const {'display': 'block', 'width': '100px', 'height': '24px', 'background-color': 'rgb(1, 2, 3)'},
            'states': {
              key: {
                'style': {
                  if (legacy) 'width': '120px' else 'order': '1',
                  'background-color': 'rgb(10, 11, 12)',
                },
              },
            },
            'children': const [
              {'text': 'Tile'},
            ],
          };
          return _el(
            'body',
            id: 'root',
            style: const {'display': 'block', 'width': '700px'},
            kids: [
              _el(
                'div',
                id: 'row',
                style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '1%'},
                kids: [
                  tile,
                  _el('div', id: 'sep', style: const {'display': 'block', 'width': '50px', 'height': '24px'}, kids: ['Sep']),
                ],
              ),
            ],
          );
        }

        final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit12_');
        try {
          writePackage(
            [
              _makePage(
                makeLoopPage(legacy: true, binder: 'context'),
                id: 'legacy_context_var',
                stateIndex: const {'tile:hover': ['tile']},
              ),
              _makePage(
                makeLoopPage(legacy: false, binder: 'ValueKey'),
                id: 'host_value_key_var',
                stateIndex: const {'tile:active': ['tile']},
              ),
              _makePage(
                makeLoopPage(legacy: false, binder: 'Container'),
                id: 'host_container_var',
                stateIndex: const {'tile:active': ['tile']},
              ),
              _makePage(
                makeLoopPage(legacy: true, binder: 'width'),
                id: 'legacy_width_var',
                stateIndex: const {'tile:hover': ['tile']},
              ),
            ],
            tmp.path,
            name: 'h2f_wave3_audit12',
            options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
          );

          final legacySrc = File('${tmp.path}/lib/src/legacy_context_var.dart').readAsStringSync();
          final hostSrc = File('${tmp.path}/lib/src/host_value_key_var.dart').readAsStringSync();
          expect(legacySrc, isNot(contains('context2.stateOf')));
          expect(hostSrc, isNot(contains('ValueKey2(')));
          expect(hostSrc, contains('extends ValueKey<Object>'));
          expect(hostSrc, contains('_Sk(('));

          final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
          expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

          final analyzeRes = Process.runSync(
            'flutter',
            ['analyze', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: tmp.path,
          );
          expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

          final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
          File('${testDir.path}/audit12_runtime_test.dart').writeAsStringSync('''
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit12/h2f_wave3_audit12.dart';

void main() {
  for (final (name, page) in screens) {
    testWidgets('Audit #12 mounts \$name with 3 tiles', (tester) async {
      tester.view.physicalSize = const Size(700, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
      await tester.pumpAndSettle();
      expect(find.text('Tile'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Audit #12 legacy context var hover expands only hovered tile width', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: LegacyContextVar())));
    await tester.pumpAndSettle();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 300));
    addTearDown(mouse.removePointer);

    final tile0 = find.ancestor(of: find.text('Tile').at(0), matching: find.byType(ColoredBox)).first;
    final tile1 = find.ancestor(of: find.text('Tile').at(1), matching: find.byType(ColoredBox)).first;
    expect(tester.getSize(tile0).width, 100.0);
    expect(tester.getSize(tile1).width, 100.0);

    await mouse.moveTo(tester.getCenter(tile0));
    await tester.pumpAndSettle();
    expect(tester.getSize(tile0).width, 120.0);
    expect(tester.getSize(tile1).width, 100.0);
  });

  testWidgets('Audit #12 host ValueKey var active reorders pressed tile past Sep and returns on release', (tester) async {
    tester.view.physicalSize = const Size(700, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: HostValueKeyVar())));
    await tester.pumpAndSettle();

    final sepX = tester.getTopLeft(find.text('Sep')).dx;
    expect(tester.getTopLeft(find.text('Tile').at(0)).dx, lessThan(sepX));

    final g = await tester.startGesture(tester.getCenter(find.text('Tile').at(0)));
    await tester.pumpAndSettle();
    expect(find.text('Tile'), findsNWidgets(3));
    expect(tester.getTopLeft(find.text('Tile').at(2)).dx, greaterThan(tester.getTopLeft(find.text('Sep')).dx));

    await g.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Tile').at(2)).dx, lessThan(tester.getTopLeft(find.text('Sep')).dx));
  });
}
''');

          final testRes = Process.runSync('flutter', ['test', 'test/audit12_runtime_test.dart'], workingDirectory: tmp.path);
          expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
    );

    test(
      'Audit #13 P2 live Flutter test: nested hostSlot bracket indices rename across catalog.builders[i] and context.builders[i].tile',
      () {
        Map<String, dynamic> makeNestedHostBody({
          required String owner,
          required String role,
          bool legacyContextInner = false,
        }) {
          final innerVar = legacyContextInner ? 'context' : 'i';
          final slot = <String, dynamic>{
            'id': 'slot',
            'tag': 'div',
            'style': const {'display': 'block'},
            'hostSlot': {
              'owner': owner,
              'role': role,
              'params': {'x': {'ref': innerVar}},
            },
          };
          final tile = <String, dynamic>{
            'id': 'tile',
            'tag': 'div',
            if (legacyContextInner)
              'slotLoop': const {'var': 'context', 'count': '3'}
            else
              'hostRepeat': const {'collection': 'tiles', 'countExpr': '3'},
            'style': const {'display': 'block', 'width': '100px', 'height': '24px', 'background-color': 'rgb(1, 2, 3)'},
            'states': const {
              'tile:hover': {
                'style': {'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
              },
            },
            'children': [slot],
          };
          final row = <String, dynamic>{
            'id': 'row',
            'tag': 'div',
            'hostRepeat': const {'collection': 'rows', 'countExpr': '2'},
            'style': const {'display': 'flex', 'column-gap': '1%'},
            'children': [tile],
          };
          return _el(
            'body',
            id: 'root',
            style: const {'display': 'block', 'width': '700px'},
            kids: [
              _el(
                'div',
                id: 'stack',
                style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '4px'},
                kids: [row],
              ),
            ],
          );
        }

        final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit13_');
        try {
          writePackage(
            [
              _makePage(
                makeNestedHostBody(owner: 'builders[i]', role: 'tile'),
                id: 'control_host',
                stateIndex: const {'tile:hover': ['tile']},
              ),
              _makePage(
                makeNestedHostBody(owner: 'catalog', role: 'builders[i]'),
                id: 'indexed_role_host',
                stateIndex: const {'tile:hover': ['tile']},
              ),
              _makePage(
                makeNestedHostBody(owner: 'context.builders[i]', role: 'tile'),
                id: 'context_ext_host',
                stateIndex: const {'tile:hover': ['tile']},
              ),
              _makePage(
                makeNestedHostBody(owner: 'context.builders[context]', role: 'tile', legacyContextInner: true),
                id: 'context_var_ext_host',
                stateIndex: const {'tile:hover': ['tile']},
              ),
            ],
            tmp.path,
            name: 'h2f_wave3_audit13',
            options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
          );

          final stubs = '''

class _Tile {
  const _Tile(this.id);
  final int id;
  Widget tile(BuildContext context, {required int x}) => Text('\$id/\$x');
  Widget call(BuildContext context, {required int x}) => tile(context, x: x);
}

const builders = [_Tile(0), _Tile(1), _Tile(2)];
const catalog = (builders: builders,);
''';
          for (final file in ['control_host', 'indexed_role_host', 'context_ext_host', 'context_var_ext_host']) {
            final f = File('${tmp.path}/lib/src/$file.dart');
            final src = f.readAsStringSync();
            if (file == 'control_host') expect(src, contains('builders[i2].tile(context,'));
            if (file == 'indexed_role_host') expect(src, contains('catalog.builders[i2](context,'));
            if (file == 'context_ext_host') expect(src, contains('context.builders[i2].tile(context,'));
            if (file == 'context_var_ext_host') expect(src, contains('context.builders[context2].tile(context,'));
            final ext = file.startsWith('context_')
                ? '\nextension _Host on BuildContext { List<_Tile> get builders => catalog.builders; }\n'
                : '';
            f.writeAsStringSync('$src$stubs$ext');
          }
          final barrel = File('${tmp.path}/lib/h2f_wave3_audit13.dart');
          barrel.writeAsStringSync(
            barrel.readAsStringSync().replaceAllMapped(
              RegExp(r"export 'src/(control_host|indexed_role_host|context_ext_host|context_var_ext_host)\.dart';"),
              (m) => "export 'src/${m[1]}.dart' hide builders, catalog;",
            ),
          );

          final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
          expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

          final analyzeRes = Process.runSync(
            'flutter',
            ['analyze', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: tmp.path,
          );
          expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

          final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
          File('${testDir.path}/audit13_runtime_test.dart').writeAsStringSync('''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit13/h2f_wave3_audit13.dart';

void main() {
  for (final (name, page) in screens) {
    testWidgets('Audit #13 \$name selects inner builder index in every row', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
      await tester.pumpAndSettle();
      expect(
        tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList(),
        ['0/0', '1/1', '2/2', '0/0', '1/1', '2/2'],
      );
      expect(tester.takeException(), isNull);
    });
  }
}
''');

          final testRes = Process.runSync('flutter', ['test', 'test/audit13_runtime_test.dart'], workingDirectory: tmp.path);
          expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
    );

    test(
      'Audit #14 P2 live Flutter test: indexed int-extension receiver (i.tile, i.builders[i].tile) and digit-stemmed itemVar (_1)',
      () {
        Map<String, dynamic> makeBody({
          required String innerVar,
          String? owner,
          required String role,
        }) {
          final slot = <String, dynamic>{
            'id': 'slot',
            'tag': 'div',
            'style': const {'display': 'block'},
            'hostSlot': {
              if (owner != null) 'owner': owner,
              'role': role,
              'params': {'x': {'ref': innerVar}},
            },
          };
          final tile = <String, dynamic>{
            'id': 'tile',
            'tag': 'div',
            'hostRepeat': {'collection': 'tiles', 'itemVar': innerVar, 'countExpr': '3'},
            'style': const {'display': 'block', 'width': '100px', 'height': '24px', 'background-color': 'rgb(1, 2, 3)'},
            'states': const {
              'tile:hover': {
                'style': {'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
              },
            },
            'children': [slot],
          };
          final row = <String, dynamic>{
            'id': 'row',
            'tag': 'div',
            'hostRepeat': const {'collection': 'rows', 'countExpr': '2'},
            'style': const {'display': 'flex', 'column-gap': '1%'},
            'children': [tile],
          };
          return _el(
            'body',
            id: 'root',
            style: const {'display': 'block', 'width': '700px'},
            kids: [
              _el(
                'div',
                id: 'stack',
                style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '4px'},
                kids: [row],
              ),
            ],
          );
        }

        final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit14_');
        try {
          writePackage(
            [
              _makePage(
                makeBody(innerVar: 'i', owner: 'i', role: 'tile'),
                id: 'int_receiver',
                stateIndex: const {'tile:hover': ['tile']},
              ),
              _makePage(
                makeBody(innerVar: 'i', owner: 'i.builders[i]', role: 'tile'),
                id: 'int_receiver_indexed',
                stateIndex: const {'tile:hover': ['tile']},
              ),
              _makePage(
                makeBody(innerVar: '_1', owner: null, role: 'tile'),
                id: 'numeric_binder',
                stateIndex: const {'tile:hover': ['tile']},
              ),
            ],
            tmp.path,
            name: 'h2f_wave3_audit14',
            options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
          );

          final recFile = File('${tmp.path}/lib/src/int_receiver.dart');
          expect(recFile.readAsStringSync(), contains('i2.tile(context, x: i2)'));
          recFile.writeAsStringSync('''${recFile.readAsStringSync()}

extension _IntTile on int {
  Widget tile(BuildContext context, {required int x}) => Text('\$this/\$x');
}
''');

          final recIdxFile = File('${tmp.path}/lib/src/int_receiver_indexed.dart');
          expect(recIdxFile.readAsStringSync(), contains('i2.builders[i2].tile(context, x: i2)'));
          recIdxFile.writeAsStringSync('''${recIdxFile.readAsStringSync()}

class _Tile {
  const _Tile(this.owner, this.slot);
  final int owner;
  final int slot;
  Widget tile(BuildContext context, {required int x}) => Text('\$owner:\$slot/\$x');
}

extension _IntBuilders on int {
  List<_Tile> get builders => [_Tile(this, 0), _Tile(this, 1), _Tile(this, 2)];
}
''');

          final numFile = File('${tmp.path}/lib/src/numeric_binder.dart');
          expect(numFile.readAsStringSync(), contains('for (var idx12 = 0; idx12 < 3; idx12++)'));
          expect(numFile.readAsStringSync(), contains('tile(context, x: idx12)'));
          numFile.writeAsStringSync('''${numFile.readAsStringSync()}

Widget tile(BuildContext context, {required int x}) => Text('\$x/\$x');
''');
          final barrel = File('${tmp.path}/lib/h2f_wave3_audit14.dart');
          barrel.writeAsStringSync(
            barrel.readAsStringSync().replaceFirst(
              "export 'src/numeric_binder.dart';",
              "export 'src/numeric_binder.dart' hide tile;",
            ),
          );

          final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
          expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

          final analyzeRes = Process.runSync(
            'flutter',
            ['analyze', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: tmp.path,
          );
          expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

          final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
          File('${testDir.path}/audit14_runtime_test.dart').writeAsStringSync('''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit14/h2f_wave3_audit14.dart';

void main() {
  testWidgets('Audit #14 int_receiver calls inner i2.tile', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: IntReceiver())));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList(),
      ['0/0', '1/1', '2/2', '0/0', '1/1', '2/2'],
    );
  });

  testWidgets('Audit #14 int_receiver_indexed calls inner i2.builders[i2].tile', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: IntReceiverIndexed())));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList(),
      ['0:0/0', '1:1/1', '2:2/2', '0:0/0', '1:1/1', '2:2/2'],
    );
  });

  testWidgets('Audit #14 numeric_binder (_1) produces valid Dart and renders all 6 cells', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: NumericBinder())));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList(),
      ['0/0', '1/1', '2/2', '0/0', '1/1', '2/2'],
    );
  });
}
''');

          final testRes = Process.runSync('flutter', ['test', 'test/audit14_runtime_test.dart'], workingDirectory: tmp.path);
          expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
    );

    test(
      'Audit #15 P2 live Flutter test: lowering-time hostCall/hostExpr tags rename styles/tokens receivers and ValueKey.indexValue arguments cleanly',
      () {
        Map<String, dynamic> makeHostBody({
          required String binder,
          String? owner,
          required String xRef,
        }) {
          final slot = <String, dynamic>{
            'id': 'slot',
            'tag': 'div',
            'style': const {'display': 'block'},
            'hostSlot': {
              if (owner != null) 'owner': owner,
              'role': 'tile',
              'params': {'x': {'ref': xRef}},
            },
          };
          final tile = <String, dynamic>{
            'id': 'tile',
            'tag': 'div',
            'hostRepeat': {'collection': 'tiles', 'itemVar': binder, 'countExpr': '3'},
            'style': const {'display': 'block', 'width': '100px', 'height': '24px', 'background-color': 'rgb(1, 2, 3)'},
            'states': const {
              'tile:hover': {
                'style': {'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
              },
            },
            'children': [slot],
          };
          final row = <String, dynamic>{
            'id': 'row',
            'tag': 'div',
            'hostRepeat': const {'collection': 'rows', 'countExpr': '2'},
            'style': const {'display': 'flex', 'column-gap': '1%'},
            'children': [tile],
          };
          return _el(
            'body',
            id: 'root',
            style: const {'display': 'block', 'width': '700px'},
            kids: [
              _el(
                'div',
                id: 'stack',
                style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '4px'},
                kids: [row],
              ),
            ],
          );
        }

        final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit15_');
        try {
          writePackage(
            [
              _makePage(
                makeHostBody(binder: 'styles', owner: 'styles', xRef: 'styles'),
                id: 'style_receiver',
                stateIndex: const {'tile:hover': ['tile']},
              ),
              _makePage(
                makeHostBody(binder: 'tokens', owner: 'tokens', xRef: 'tokens'),
                id: 'token_receiver',
                stateIndex: const {'tile:hover': ['tile']},
              ),
              _makePage(
                makeHostBody(binder: 'ValueKey', owner: 'ValueKey', xRef: 'ValueKey.indexValue'),
                id: 'value_key_field',
                stateIndex: const {'tile:hover': ['tile']},
              ),
              _makePage(
                makeHostBody(binder: 'i', owner: 'i[i]', xRef: 'i'),
                id: 'direct_index',
                stateIndex: const {'tile:hover': ['tile']},
              ),
            ],
            tmp.path,
            name: 'h2f_wave3_audit15',
            options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
          );

          final styleFile = File('${tmp.path}/lib/src/style_receiver.dart');
          expect(styleFile.readAsStringSync(), contains('styles2.tile(context, x: styles2)'));
          styleFile.writeAsStringSync('''${styleFile.readAsStringSync()}

extension _StyleIntTile on int {
  Widget tile(BuildContext context, {required int x}) => Text('\$this/\$x');
}
''');

          final tokenFile = File('${tmp.path}/lib/src/token_receiver.dart');
          expect(tokenFile.readAsStringSync(), contains('tokens2.tile(context, x: tokens2)'));
          tokenFile.writeAsStringSync('''${tokenFile.readAsStringSync()}

extension _TokenIntTile on int {
  Widget tile(BuildContext context, {required int x}) => Text('\$this/\$x');
}
''');

          final vkFile = File('${tmp.path}/lib/src/value_key_field.dart');
          expect(vkFile.readAsStringSync(), contains('valueKey2.tile(context, x: valueKey2.indexValue)'));
          vkFile.writeAsStringSync('''${vkFile.readAsStringSync()}

extension _VkVal on int {
  int get indexValue => this;
  Widget tile(BuildContext context, {required int x}) => Text('\$this/\$x');
}
''');

          final directFile = File('${tmp.path}/lib/src/direct_index.dart');
          expect(directFile.readAsStringSync(), contains('i2[i2].tile(context, x: i2)'));
          directFile.writeAsStringSync('''${directFile.readAsStringSync()}

extension _DirectInt on int {
  int operator [](int idx) => idx;
  Widget tile(BuildContext context, {required int x}) => Text('\$this/\$x');
}
''');

          final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
          expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

          final analyzeRes = Process.runSync(
            'flutter',
            ['analyze', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: tmp.path,
          );
          expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

          final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
          File('${testDir.path}/audit15_runtime_test.dart').writeAsStringSync('''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit15/h2f_wave3_audit15.dart';

void main() {
  for (final (name, page) in screens) {
    testWidgets('Audit #15 \$name renders expected cells', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
      await tester.pumpAndSettle();
      expect(
        tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList(),
        ['0/0', '1/1', '2/2', '0/0', '1/1', '2/2'],
      );
      expect(tester.takeException(), isNull);
    });
  }
}
''');

          final testRes = Process.runSync('flutter', ['test', 'test/audit15_runtime_test.dart'], workingDirectory: tmp.path);
          expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
    );

    test(
      'Audit #16 P2 live Flutter test: slotExpr context getter, map literal keys, callable index, and named args/records',
      () {
        Map<String, dynamic> makeSingleLoop(String binder, String expr) {
          final slot = <String, dynamic>{'id': 'slot', 'tag': 'div', 'style': const {'display': 'block'}, 'slotExpr': expr};
          final tile = <String, dynamic>{
            'id': 'tile',
            'tag': 'div',
            'slotLoop': {'var': binder, 'count': '3'},
            'style': const {'display': 'block', 'width': '100px', 'height': '24px', 'background-color': 'rgb(1, 2, 3)'},
            'children': [slot],
          };
          return _el(
            'body',
            id: 'root',
            style: const {'display': 'block', 'width': '700px'},
            kids: [
              _el(
                'div',
                id: 'row',
                style: const {'display': 'flex', 'column-gap': '1%'},
                kids: [
                  tile,
                  _el(
                    'div',
                    id: 'sep',
                    style: const {'display': 'block', 'width': '50px', 'height': '24px'},
                    states: const {
                      'sep:hover': {
                        'style': {'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
                      },
                    },
                    kids: ['Sep'],
                  ),
                ],
              ),
            ],
          );
        }

        final nestedMapBody = _el(
          'body',
          id: 'root',
          style: const {'display': 'block', 'width': '700px'},
          kids: [
            _el(
              'div',
              id: 'stack',
              style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '4px'},
              kids: [
                {
                  'id': 'row',
                  'tag': 'div',
                  'hostRepeat': const {'collection': 'rows', 'countExpr': '2'},
                  'style': const {'display': 'flex', 'column-gap': '1%'},
                  'children': [
                    {
                      'id': 'tile',
                      'tag': 'div',
                      'hostRepeat': const {'collection': 'tiles', 'itemVar': 'i', 'countExpr': '3'},
                      'style': const {'display': 'block', 'width': '100px', 'height': '24px', 'background-color': 'rgb(1, 2, 3)'},
                      'states': const {
                        'tile:hover': {
                          'style': {'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
                        },
                      },
                      'children': [
                        {
                          'id': 'slot',
                          'tag': 'div',
                          'style': const {'display': 'block'},
                          'slotExpr': "Text({i: i.toString()}[i] ?? 'missing')",
                        },
                      ],
                    },
                  ],
                },
              ],
            ),
          ],
        );

        final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit16_');
        try {
          writePackage(
            [
              _makePage(
                makeSingleLoop('context', 'Text(context.indexValue.toString())'),
                id: 'ctx_getter',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop('width', 'Text({width: width.toString()}[width]!)'),
                id: 'map_key_width',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop('styles', 'styles()'),
                id: 'callable_styles',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop('width', "Text((width: width).width.toString())"),
                id: 'record_label_width',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                nestedMapBody,
                id: 'nested_map_key',
                stateIndex: const {'tile:hover': ['tile']},
              ),
            ],
            tmp.path,
            name: 'h2f_wave3_audit16',
            options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
          );

          final ctxFile = File('${tmp.path}/lib/src/ctx_getter.dart');
          expect(ctxFile.readAsStringSync(), contains('Text(context2.indexValue.toString())'));
          ctxFile.writeAsStringSync('${ctxFile.readAsStringSync()}\nextension _Label on int { int get indexValue => this; }\n');

          final mapFile = File('${tmp.path}/lib/src/map_key_width.dart');
          expect(mapFile.readAsStringSync(), contains('Text({width2: width2.toString()}[width2]!)'));

          final callFile = File('${tmp.path}/lib/src/callable_styles.dart');
          expect(callFile.readAsStringSync(), contains('styles2()'));
          callFile.writeAsStringSync('${callFile.readAsStringSync()}\nextension _Call on int { Widget call() => Text(toString()); }\n');

          final recFile = File('${tmp.path}/lib/src/record_label_width.dart');
          expect(recFile.readAsStringSync(), contains('Text((width: width2).width.toString())'));

          final nestedFile = File('${tmp.path}/lib/src/nested_map_key.dart');
          expect(nestedFile.readAsStringSync(), contains("Text({i2: i2.toString()}[i2] ?? 'missing')"));

          final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
          expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

          final analyzeRes = Process.runSync(
            'flutter',
            ['analyze', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: tmp.path,
          );
          expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

          final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
          File('${testDir.path}/audit16_runtime_test.dart').writeAsStringSync('''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit16/h2f_wave3_audit16.dart';

void main() {
  for (final (name, page) in screens.take(4)) {
    testWidgets('Audit #16 \$name renders expected tiles', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
      await tester.pumpAndSettle();
      expect(tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList(), ['0', '1', '2', 'Sep']);
    });
  }

  testWidgets('Audit #16 nested_map_key uses inner i2 as map key', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: NestedMapKey())));
    await tester.pumpAndSettle();
    expect(tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList(), ['0', '1', '2', '0', '1', '2']);
  });
}
''');

          final testRes = Process.runSync('flutter', ['test', 'test/audit16_runtime_test.dart'], workingDirectory: tmp.path);
          expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
    );

    test(
      'Audit #17 P2 live Flutter test: Dart AST renamer preserves spreads, interpolations, comment trivia, and nested scopes',
      () {
        Map<String, dynamic> makeSingleLoop(String binder, String expr) => _el(
          'body',
          id: 'b',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'row',
              style: const {'display': 'flex', 'column-gap': '1%'},
              kids: [
                {
                  'id': 'tile',
                  'tag': 'div',
                  'slotLoop': {'var': binder, 'count': '3'},
                  'style': const {'display': 'block', 'width': '100px', 'height': '24px', 'background-color': 'rgb(1, 2, 3)'},
                  'children': [
                    {
                      'id': 'slot',
                      'tag': 'div',
                      'style': const {'display': 'block'},
                      'slotExpr': expr,
                    },
                  ],
                },
                {
                  'id': 'sep',
                  'tag': 'div',
                  'style': const {'display': 'block', 'width': '50px', 'height': '24px'},
                  'states': const {
                    'sep:hover': {
                      'style': {'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
                    },
                  },
                  'children': const [
                    {'text': 'Sep'},
                  ],
                },
              ],
            ),
          ],
        );

        final nestedComboBody = _el(
          'body',
          id: 'b',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'stack',
              style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '4px'},
              kids: [
                {
                  'id': 'row',
                  'tag': 'div',
                  'hostRepeat': const {'collection': 'rows', 'countExpr': '2'},
                  'style': const {'display': 'flex', 'column-gap': '1%'},
                  'children': [
                    {
                      'id': 'tile',
                      'tag': 'div',
                      'hostRepeat': const {'collection': 'tiles', 'itemVar': 'i', 'countExpr': '3'},
                      'style': const {'display': 'block', 'width': '100px', 'height': '24px', 'background-color': 'rgb(1, 2, 3)'},
                      'states': const {
                        'tile:hover': {
                          'style': {'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
                        },
                      },
                      'children': [
                        {
                          'id': 'slot',
                          'tag': 'div',
                          'style': const {'display': 'block'},
                          'slotExpr': r'''Text('$i$i|${[...i.toString().split('')].join()}|${'}'.length - 1 + i}')''',
                        },
                      ],
                    },
                  ],
                },
              ],
            ),
          ],
        );

        final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit17_');
        try {
          writePackage(
            [
              _makePage(
                makeSingleLoop('width', "Text([... width.toString().split('')].join())"),
                id: 'spread_spaced',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop('width', "Text([...width.toString().split('')].join())"),
                id: 'spread_tight',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop('width', 'Text((/* axis */ width: width).width.toString())'),
                id: 'labels_comment',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop('width', '(({required int width}) => Text(width.toString()))(width: width)'),
                id: 'named_closure',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop('width', r'''Text("${'}'.length - 1 + width}")'''),
                id: 'braces_quoted',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop('width', 'Text(switch ((width: width)) { (:final width) => width.toString() })'),
                id: 'pattern_shorthand',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop('width', r"Text('$width$width'.substring(1))"),
                id: 'adjacent_interp',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop('width', 'SizedBox(/* size */ width: 10, child: Text(width.toString()))'),
                id: 'trivia_named_arg',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop('width', "Text([for (final width in [width]) width].single.toString())"),
                id: 'for_in_outer',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop('width', 'Text([if (width case final width when width >= 0) width else -1].single.toString())'),
                id: 'if_case_shadow',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                nestedComboBody,
                id: 'nested_silent',
                stateIndex: const {'tile:hover': ['tile']},
              ),
            ],
            tmp.path,
            name: 'h2f_wave3_audit17',
            options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
          );

          expect(
            File('${tmp.path}/lib/src/spread_spaced.dart').readAsStringSync(),
            contains("Text([...width2.toString().split('')].join())"),
          );
          expect(
            File('${tmp.path}/lib/src/spread_tight.dart').readAsStringSync(),
            contains("Text([...width2.toString().split('')].join())"),
          );
          expect(
            File('${tmp.path}/lib/src/labels_comment.dart').readAsStringSync(),
            contains('Text((/* axis */ width: width2).width.toString())'),
          );
          expect(
            File('${tmp.path}/lib/src/named_closure.dart').readAsStringSync(),
            contains('(({required int width}) => Text(width.toString()))(width: width2)'),
          );
          expect(
            File('${tmp.path}/lib/src/braces_quoted.dart').readAsStringSync(),
            contains(r'''Text("${'}'.length - 1 + width2}")'''),
          );
          final patternSrc = File('${tmp.path}/lib/src/pattern_shorthand.dart').readAsStringSync();
          expect(patternSrc, contains('switch ((width: width2))'));
          expect(patternSrc, contains('(:final width) => width.toString()'));
          expect(
            File('${tmp.path}/lib/src/adjacent_interp.dart').readAsStringSync(),
            contains(r"Text('$width2$width2'.substring(1))"),
          );
          expect(
            File('${tmp.path}/lib/src/trivia_named_arg.dart').readAsStringSync(),
            contains('SizedBox(/* size */ width: 10, child: Text(width2.toString()))'),
          );
          expect(
            File('${tmp.path}/lib/src/for_in_outer.dart').readAsStringSync(),
            contains('for (final width in [width2]) width'),
          );
          final ifCaseSrc = File('${tmp.path}/lib/src/if_case_shadow.dart').readAsStringSync();
          expect(ifCaseSrc, contains('if (width2 case final width when width >= 0)'));
          expect(
            File('${tmp.path}/lib/src/nested_silent.dart').readAsStringSync(),
            contains(r'''Text('$i2$i2|${[...i2.toString().split('')].join()}|${'}'.length - 1 + i2}')'''),
          );

          final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
          expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

          final analyzeRes = Process.runSync(
            'flutter',
            ['analyze', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: tmp.path,
          );
          expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

          final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
          File('${testDir.path}/audit17_runtime_test.dart').writeAsStringSync('''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit17/h2f_wave3_audit17.dart';

void main() {
  for (final (name, page) in screens.take(10)) {
    testWidgets('Audit #17 \$name renders expected tiles', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
      await tester.pumpAndSettle();
      expect(tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList(), ['0', '1', '2', 'Sep']);
    });
  }

  testWidgets('Audit #17 nested_silent uses inner i2 across interpolation, spread, and braced quotes', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: NestedSilent())));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList(),
      ['00|0|0', '11|1|1', '22|2|2', '00|0|0', '11|1|1', '22|2|2'],
    );
  });
}
''');

          final testRes = Process.runSync('flutter', ['test', 'test/audit17_runtime_test.dart'], workingDirectory: tmp.path);
          expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
    );

    test(
      'Audit #18 P2 live Flutter test: wrapped shorthand pattern assignments and self-referencing/shadowed slotLoop countExpr',
      () {
        Map<String, dynamic> makeSingleLoop(String binder, String count, String expr) => _el(
          'body',
          id: 'b',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'row',
              style: const {'display': 'flex', 'column-gap': '1%'},
              kids: [
                {
                  'id': 'tile',
                  'tag': 'div',
                  'slotLoop': {'var': binder, 'count': count},
                  'style': const {'display': 'block', 'width': '100px', 'height': '24px', 'background-color': 'rgb(1, 2, 3)'},
                  'children': [
                    {
                      'id': 'slot',
                      'tag': 'div',
                      'style': const {'display': 'block'},
                      'slotExpr': expr,
                    },
                  ],
                },
                {
                  'id': 'sep',
                  'tag': 'div',
                  'style': const {'display': 'block', 'width': '50px', 'height': '24px'},
                  'states': const {
                    'sep:hover': {
                      'style': {'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
                    },
                  },
                  'children': const [
                    {'text': 'Sep'},
                  ],
                },
              ],
            ),
          ],
        );

        final nestedShadowedCountBody = _el(
          'body',
          id: 'b',
          style: const {'display': 'block'},
          kids: [
            _el(
              'div',
              id: 'stack',
              style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '4px'},
              kids: [
                {
                  'id': 'row',
                  'tag': 'div',
                  'slotLoop': const {'var': 'width', 'count': '2'},
                  'style': const {'display': 'flex', 'column-gap': '1%'},
                  'children': [
                    {
                      'id': 'tile',
                      'tag': 'div',
                      'slotLoop': const {'var': 'width', 'count': '([true, true, true, false][width] ? 4 : 0)'},
                      'style': const {'display': 'block', 'width': '100px', 'height': '24px', 'background-color': 'rgb(1, 2, 3)'},
                      'states': const {
                        'tile:hover': {
                          'style': {'width': '120px', 'background-color': 'rgb(10, 11, 12)'},
                        },
                      },
                      'children': [
                        {
                          'id': 'slot',
                          'tag': 'div',
                          'style': const {'display': 'block'},
                          'slotExpr': 'Text(width.toString())',
                        },
                      ],
                    },
                  ],
                },
              ],
            ),
          ],
        );

        final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit18_');
        try {
          writePackage(
            [
              _makePage(
                makeSingleLoop(
                  'width',
                  '3',
                  'Text((() { final Object v = width; (:width as int) = (width: v); return width.toString(); })())',
                ),
                id: 'cast_pattern',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop(
                  'width',
                  '3',
                  'Text((() { (:(width)) = (width: width); return width.toString(); })())',
                ),
                id: 'paren_pattern',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop(
                  'width',
                  '3',
                  'Text((() { final v = int.tryParse(width.toString()); (:width!) = (width: v); return width.toString(); })())',
                ),
                id: 'null_pattern',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                makeSingleLoop(
                  'width',
                  '([true, true, true, false][width] ? 4 : 0)',
                  'Text(width.toString())',
                ),
                id: 'self_count',
                stateIndex: const {'sep:hover': ['sep']},
              ),
              _makePage(
                nestedShadowedCountBody,
                id: 'nested_shadowed_count',
                stateIndex: const {'tile:hover': ['tile']},
              ),
            ],
            tmp.path,
            name: 'h2f_wave3_audit18',
            options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
          );

          expect(
            File('${tmp.path}/lib/src/cast_pattern.dart').readAsStringSync(),
            contains('(width: width2 as int) = (width: v);'),
          );
          expect(
            File('${tmp.path}/lib/src/paren_pattern.dart').readAsStringSync(),
            contains('(width: (width2)) = (width: width2);'),
          );
          expect(
            File('${tmp.path}/lib/src/null_pattern.dart').readAsStringSync(),
            contains('(width: width2!) = (width: v);'),
          );
          expect(
            File('${tmp.path}/lib/src/self_count.dart').readAsStringSync(),
            contains('for (var width2 = 0; width2 < ([true, true, true, false][width2] ? 4 : 0); width2++)'),
          );
          final nestedSrc = File('${tmp.path}/lib/src/nested_shadowed_count.dart').readAsStringSync();
          expect(nestedSrc, contains('for (var width2 = 0; width2 < 2; width2++)'));
          expect(nestedSrc, contains('for (var width3 = 0; width3 < ([true, true, true, false][width3] ? 4 : 0); width3++)'));

          final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
          expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

          final analyzeRes = Process.runSync(
            'flutter',
            ['analyze', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: tmp.path,
          );
          expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

          final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
          File('${testDir.path}/audit18_runtime_test.dart').writeAsStringSync('''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit18/h2f_wave3_audit18.dart';

void main() {
  for (final (name, page) in screens.take(4)) {
    testWidgets('Audit #18 \$name renders expected tiles', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
      await tester.pumpAndSettle();
      expect(tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList(), ['0', '1', '2', 'Sep']);
    });
  }

  testWidgets('Audit #18 nested_shadowed_count shadows inner countExpr independently', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: NestedShadowedCount())));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList(),
      ['0', '1', '2', '0', '1', '2'],
    );
  });
}
''');

          final testRes = Process.runSync('flutter', ['test', 'test/audit18_runtime_test.dart'], workingDirectory: tmp.path);
          expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
    );

    test(
      'Audit #19 P1 live Flutter test: pressing or focusing a reordering flex item preserves independent hover width across positive, negative, and responsive orders',
      () {
        Map<String, dynamic> makeOrderHoverBody({
          required String orderState,
          required String orderValue,
          bool responsive = false,
        }) {
          final tile = <String, dynamic>{
            'id': 'tile',
            'tag': 'button',
            'style': {
              'display': 'block',
              'order': responsive ? '1' : '0',
              'width': responsive ? '200px' : '100px',
              'height': '30px',
              'background-color': 'rgb(1, 2, 3)',
            },
            if (responsive)
              'ranges': [
                {
                  'min': 0,
                  'max': 767,
                  'style': const {'order': '0', 'width': '100px'},
                  'states': {
                    'tile:$orderState': {
                      'style': {'order': orderValue},
                    },
                    'tile:hover': const {
                      'style': {'width': '150px', 'background-color': 'rgb(20, 21, 22)'},
                    },
                  },
                },
              ],
            'states': {
              'tile:$orderState': {
                'style': {'order': orderValue},
              },
              'tile:hover': {
                'style': {'width': responsive ? '250px' : '150px', 'background-color': 'rgb(20, 21, 22)'},
              },
            },
            'children': const [
              {'text': 'Button'},
            ],
          };
          return _el(
            'body',
            id: 'b',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'row',
                style: const {'display': 'flex', 'column-gap': '1%', 'width': '600px'},
                kids: [
                  tile,
                  _el(
                    'div',
                    id: 'sep',
                    style: const {'display': 'block', 'width': '50px', 'height': '24px'},
                    kids: const ['Sep'],
                  ),
                ],
              ),
            ],
          );
        }

        final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit19_');
        try {
          writePackage(
            [
              _makePage(
                makeOrderHoverBody(orderState: 'focus', orderValue: '1'),
                id: 'focused_order',
                stateIndex: const {
                  'tile:focus': ['tile'],
                  'tile:hover': ['tile'],
                },
              ),
              _makePage(
                makeOrderHoverBody(orderState: 'active', orderValue: '1'),
                id: 'pressed_order',
                stateIndex: const {
                  'tile:active': ['tile'],
                  'tile:hover': ['tile'],
                },
              ),
              _makePage(
                makeOrderHoverBody(orderState: 'active', orderValue: '-1'),
                id: 'negative_order',
                stateIndex: const {
                  'tile:active': ['tile'],
                  'tile:hover': ['tile'],
                },
              ),
              _makePage(
                makeOrderHoverBody(orderState: 'active', orderValue: '2', responsive: true),
                id: 'responsive_order',
                stateIndex: const {
                  'tile:active': ['tile'],
                  'tile:hover': ['tile'],
                },
              ),
            ],
            tmp.path,
            name: 'h2f_wave3_audit19',
            options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
          );

          for (final file in ['focused_order', 'pressed_order', 'negative_order']) {
            final src = File('${tmp.path}/lib/src/$file.dart').readAsStringSync();
            // Both order buckets must carry the hover mainSize ternary (never static 100).
            expect(RegExp(r'mainSize:\s*\([^)]+\?\s*150\s*:\s*100\)').allMatches(src).length, 2, reason: src);
          }
          final respSrc = File('${tmp.path}/lib/src/responsive_order.dart').readAsStringSync();
          expect(respSrc, contains('250'));
          expect(respSrc, contains('150'));

          final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
          expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

          final analyzeRes = Process.runSync(
            'flutter',
            ['analyze', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: tmp.path,
          );
          expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

          final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
          File('${testDir.path}/audit19_runtime_test.dart').writeAsStringSync('''
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit19/h2f_wave3_audit19.dart';

void main() {
  for (final (name, page) in [
    ('focused_order', const FocusedOrder()),
    ('pressed_order', const PressedOrder()),
    ('negative_order', const NegativeOrder()),
  ]) {
    testWidgets('Audit #19 \$name preserves hover width on reorder', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
      await tester.pumpAndSettle();
      final button = find.ancestor(of: find.text('Button'), matching: find.byType(ColoredBox)).first;
      Rect bounds() => tester.getRect(button);
      expect(bounds().width, closeTo(100, 1));
      const p = Offset(85, 12);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(400, 200));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(p);
      await tester.pumpAndSettle();
      final before = bounds();
      expect(before.width, closeTo(150, 1));
      if (name == 'focused_order') {
        Focus.of(tester.element(find.text('Button'))).requestFocus();
      } else {
        await mouse.down(p);
      }
      await tester.pumpAndSettle();
      final after = bounds();
      final color = tester.widget<ColoredBox>(button).color;
      if (name != 'focused_order') {
        await mouse.up();
        await tester.pumpAndSettle();
      }
      expect(after.contains(p), isTrue);
      expect(color, const Color(0xFF141516));
      expect(after.left > before.left, name != 'negative_order');
      expect(after.width, closeTo(150, 1));
    });
  }

  testWidgets('Audit #19 responsive_order preserves hover width across mobile and desktop reorder', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // Mobile (< 768): base 100, hover 150, active moves to order 2 keeping 150.
    tester.view.physicalSize = const Size(640, 400);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ResponsiveOrder())));
    await tester.pumpAndSettle();
    final buttonMob = find.ancestor(of: find.text('Button'), matching: find.byType(ColoredBox)).first;
    expect(tester.getRect(buttonMob).width, closeTo(100, 1));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(500, 200));
    addTearDown(mouse.removePointer);
    const pMob = Offset(85, 12);
    await mouse.moveTo(pMob);
    await tester.pumpAndSettle();
    expect(tester.getRect(buttonMob).width, closeTo(150, 1));
    await mouse.down(pMob);
    await tester.pumpAndSettle();
    expect(tester.getRect(buttonMob).left, greaterThan(0));
    expect(tester.getRect(buttonMob).width, closeTo(150, 1));
    await mouse.up();
    await tester.pumpAndSettle();

    // Desktop (>= 768): base 200 at order 1 (after Sep), hover 250, active moves to order 2 keeping 250.
    tester.view.physicalSize = const Size(900, 400);
    await mouse.moveTo(const Offset(500, 200));
    await tester.pumpAndSettle();
    final buttonDesk = find.ancestor(of: find.text('Button'), matching: find.byType(ColoredBox)).first;
    expect(tester.getRect(buttonDesk).width, closeTo(200, 1));
    const pDesk = Offset(120, 12);
    await mouse.moveTo(pDesk);
    await tester.pumpAndSettle();
    expect(tester.getRect(buttonDesk).width, closeTo(250, 1));
    await mouse.down(pDesk);
    await tester.pumpAndSettle();
    expect(tester.getRect(buttonDesk).width, closeTo(250, 1));
    await mouse.up();
    await tester.pumpAndSettle();
  });
}
''');

          final testRes = Process.runSync('flutter', ['test', 'test/audit19_runtime_test.dart'], workingDirectory: tmp.path);
          expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
    );

    test(
      'Audit #20 P1 live Flutter test: order-only press state never reveals hover-hidden tile across negative, positive, compound, and responsive orders',
      () {
        Map<String, dynamic> makeHiddenReorderBody({
          required String orderValue,
          bool compoundReveal = false,
          bool responsiveKeepDesktop = false,
        }) {
          final tile = <String, dynamic>{
            'id': 'tile',
            'tag': 'div',
            'style': const {
              'display': 'block',
              'order': '0',
              'width': '100px',
              'height': '30px',
              'background-color': 'rgb(1, 2, 3)',
            },
            if (responsiveKeepDesktop)
              'ranges': [
                {
                  'min': 0,
                  'max': 767,
                  'style': const {'display': 'block', 'order': '0', 'width': '100px'},
                  'states': {
                    'row:hover': const {
                      'style': {'display': 'none'},
                    },
                    'row:active': {
                      'style': {'order': orderValue},
                    },
                  },
                },
              ],
            'states': {
              'row:hover': responsiveKeepDesktop
                  ? const {
                      'style': {'width': '150px', 'background-color': 'rgb(20, 21, 22)'},
                    }
                  : const {
                      'style': {'display': 'none'},
                    },
              'row:active': {
                'style': {'order': orderValue},
              },
              if (compoundReveal)
                'row:hover row:active': const {
                  'style': {'display': 'block', 'order': '2', 'background-color': 'rgb(30, 40, 50)'},
                },
            },
            'children': const [
              {'text': 'Tile'},
            ],
          };
          return _el(
            'body',
            id: 'b',
            style: const {'display': 'block'},
            kids: [
              _el(
                'div',
                id: 'row',
                style: const {
                  'display': 'flex',
                  'column-gap': '1%',
                  'width': '600px',
                  'height': '50px',
                  'background-color': 'rgb(200, 200, 200)',
                },
                kids: [
                  tile,
                  _el(
                    'div',
                    id: 'sep',
                    style: const {'display': 'block', 'width': '50px', 'height': '24px'},
                    kids: const ['Sep'],
                  ),
                ],
              ),
            ],
          );
        }

        final tmp = Directory.systemTemp.createTempSync('h2f_wave3_audit20_');
        try {
          writePackage(
            [
              _makePage(
                makeHiddenReorderBody(orderValue: '-1'),
                id: 'negative_hidden',
                stateIndex: const {
                  'row:hover': ['tile'],
                  'row:active': ['tile'],
                },
              ),
              _makePage(
                makeHiddenReorderBody(orderValue: '1'),
                id: 'positive_hidden',
                stateIndex: const {
                  'row:hover': ['tile'],
                  'row:active': ['tile'],
                },
              ),
              _makePage(
                makeHiddenReorderBody(orderValue: '1', compoundReveal: true),
                id: 'compound_re_reveal',
                stateIndex: const {
                  'row:hover': ['tile'],
                  'row:active': ['tile'],
                  'row:hover row:active': ['tile'],
                },
              ),
              _makePage(
                makeHiddenReorderBody(orderValue: '1', responsiveKeepDesktop: true),
                id: 'responsive_hidden',
                stateIndex: const {
                  'row:hover': ['tile'],
                  'row:active': ['tile'],
                },
              ),
            ],
            tmp.path,
            name: 'h2f_wave3_audit20',
            options: const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
          );

          final pubGet = Process.runSync('flutter', ['pub', 'get'], workingDirectory: tmp.path);
          expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

          final analyzeRes = Process.runSync(
            'flutter',
            ['analyze', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: tmp.path,
          );
          expect(analyzeRes.exitCode, 0, reason: 'flutter analyze failed:\n${analyzeRes.stdout}\n${analyzeRes.stderr}');

          final testDir = Directory('${tmp.path}/test')..createSync(recursive: true);
          File('${testDir.path}/audit20_runtime_test.dart').writeAsStringSync('''
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2f_wave3_audit20/h2f_wave3_audit20.dart';

void main() {
  for (final (name, page) in [
    ('negative_hidden', const NegativeHidden()),
    ('positive_hidden', const PositiveHidden()),
  ]) {
    testWidgets('Audit #20 \$name keeps hover-hidden tile hidden on press', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
      await tester.pumpAndSettle();
      expect(find.text('Tile'), findsOneWidget);
      const p = Offset(20, 12);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(700, 200));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(p);
      await tester.pumpAndSettle();
      expect(find.text('Tile'), findsNothing);
      final beforeSep = tester.getTopLeft(find.text('Sep'));
      await mouse.down(p);
      await tester.pumpAndSettle();
      expect(find.text('Tile'), findsNothing);
      expect(tester.getTopLeft(find.text('Sep')), beforeSep);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(find.text('Tile'), findsNothing);
    });
  }

  testWidgets('Audit #20 compound_re_reveal hides on hover and re-reveals on hover+active at order 2', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: CompoundReReveal())));
    await tester.pumpAndSettle();
    expect(find.text('Tile'), findsOneWidget);
    const p = Offset(20, 12);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 200));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(p);
    await tester.pumpAndSettle();
    expect(find.text('Tile'), findsNothing);
    await mouse.down(p);
    await tester.pumpAndSettle();
    expect(find.text('Tile'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Tile')).dx, greaterThan(tester.getTopLeft(find.text('Sep')).dx));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(find.text('Tile'), findsNothing);
  });

  testWidgets('Audit #20 responsive_hidden hides on mobile hover+press and keeps desktop hover width on press', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // Mobile (< 768): hover hides tile and press keeps it hidden.
    tester.view.physicalSize = const Size(640, 400);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ResponsiveHidden())));
    await tester.pumpAndSettle();
    expect(find.text('Tile'), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(620, 200));
    addTearDown(mouse.removePointer);
    const p = Offset(20, 12);
    await mouse.moveTo(p);
    await tester.pumpAndSettle();
    expect(find.text('Tile'), findsNothing);
    await mouse.down(p);
    await tester.pumpAndSettle();
    expect(find.text('Tile'), findsNothing);
    await mouse.up();
    await tester.pumpAndSettle();

    // Desktop (>= 768): hover expands to 150px and press moves past Sep keeping 150px.
    tester.view.physicalSize = const Size(900, 400);
    await mouse.moveTo(const Offset(700, 200));
    await tester.pumpAndSettle();
    expect(find.text('Tile'), findsOneWidget);
    await mouse.moveTo(p);
    await tester.pumpAndSettle();
    final tileBox = find.ancestor(of: find.text('Tile'), matching: find.byType(ColoredBox)).first;
    expect(tester.getRect(tileBox).width, closeTo(150, 1));
    await mouse.down(p);
    await tester.pumpAndSettle();
    expect(tester.getRect(tileBox).left, greaterThan(tester.getTopLeft(find.text('Sep')).dx));
    expect(tester.getRect(tileBox).width, closeTo(150, 1));
    await mouse.up();
    await tester.pumpAndSettle();
  });
}
''');

          final testRes = Process.runSync('flutter', ['test', 'test/audit20_runtime_test.dart'], workingDirectory: tmp.path);
          expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
        } finally {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        }
      },
    );
  });
}
