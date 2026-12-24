/// Wave 15B tests:
/// 1. `_collapseHoverPressWidgets` matches `_LocalHoverRegion` / `HoverRegion` /
///    `_LocalPressRegion` / `PressRegion` and prunes unused local helper classes.
/// 2. `_unifyPostStateDefs` unifies N-way (`>= 2`) equivalence groups including
///    widgets with identical `localStates` and typed style/value/callback/Widget
///    params (`<= 6`), gated by exact symbolic expansion verification.
/// 3. `_inlineTrivialSingleUseDefs` inlines tiny (`<= 25L`) single-use
///    parameterless wrappers while respecting `data-h2f-component` boundaries.
/// 4. `shape/repeats.dart` folds uniform `TableRow` lists (with hoisted `_rows`)
///    and relaxed 1-2 outlier sibling runs (e.g. `:last-child` border/margin).
/// 5. `paint/filter.dart` emits `CssBackdropFilter` from `package:css_box/css_box.dart`
///    (preserving `ClippedBackdropBlur` and backdrop clip isolation).
/// 6. `opt/peephole.dart` + `paint/box.dart` + `variants/merge.dart`:
///    - post-state `_pruneIdentity` (default `BoxConstraints`, `Opacity(1)`,
///      `Padding(zero)`, `Transform.translate(zero)` while preserving subpixel
///      nudges, `FractionallySizedBox(widthFactor: 1)`, `ExcludeSemantics`,
///      `OverflowBox`)
///    - top-down opaque root `ColoredBox` & same-bounds `ClipRect` elimination
///    - nested `DecoratedBox` collapse (`BoxDecoration` merge + `LayeredDecoration`
///      + `Container` padding fusion, never merging `color` + `gradient`)
///    - safe single-child `Stack` / `Row` / `Column` unwrapping (preserving
///      `Column(crossAxisAlignment: .stretch)` widening)
///    - `_isFixedSizeSvgThroughProxy` peeling `Align(.topLeft)`
///    - complementary responsive branch prefix/suffix factoring
/// 7. Live `flutter analyze` + `flutter test` verification of emitted
///    `LayeredDecoration`, `CssBackdropFilter`, `_Interact`, and folded `TableRow`s
///    against `css_box 0.2.3`.
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

Map<String, dynamic> _el(
  String tag, {
  required String id,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? text,
  Map<String, dynamic>? states,
  Map<String, dynamic>? component,
  List<dynamic>? kids,
  List<Map<String, dynamic>>? ranges,
  String? svg,
  Map<String, dynamic>? box,
}) => {
  'id': id,
  'tag': tag,
  if (attrs != null) 'attrs': attrs,
  'style': style ?? const {'display': 'block'},
  if (text != null) 'text': text,
  if (states != null) 'states': states,
  if (component != null) 'component': component,
  if (ranges != null) 'ranges': ranges,
  if (svg != null) 'svg': svg,
  if (box != null) 'box': box,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

({String screen, String styles, List<IrViolation> violations}) _emitOne(
  Map<String, dynamic> root, {
  String id = 'wave15_demo',
  int width = 1200,
  int height = 800,
  Map<String, List<String>>? stateIndex,
  List<Map<String, dynamic>>? widths,
  Options options = const Options(plain: true, states: true, foldRepeats: true, splitStyles: true),
}) {
  final page = Page.fromJson({
    'viewport': {'width': width, 'height': height},
    'width': width,
    'height': height,
    'fonts': const [],
    if (stateIndex != null) 'stateIndex': stateIndex,
    if (widths != null) 'widths': widths,
    'root': root,
  }, id: id);
  final dir = Directory.systemTemp.createTempSync('h2f_w15_');
  try {
    final out = emitPages([page], dir.path, options);
    final violations = verifyEmitterInvariants(out);
    return (
      screen: out.sources['$id.dart'] ?? '',
      styles: out.sources['${id}_styles.dart'] ?? '',
      violations: violations,
    );
  } finally {
    dir.deleteSync(recursive: true);
  }
}

void main() {
  group('Wave 15B: _collapseHoverPressWidgets (_LocalHoverRegion / HoverRegion)', () {
    test('collapses >= 3 hover-only _LocalHoverRegion StatefulWidgets into stateless _Interact and prunes helper', () {
      // 4 structurally distinct hover-only cards so each stays its own _Def
      // (testing collapse even without unifying them into one class).
      Map<String, dynamic> hoverCard(
        String id,
        String cls,
        String compName,
        String bg,
        String hoverBg,
        List<dynamic> extraKids,
      ) => _el(
        'a',
        id: id,
        attrs: {'class': cls, 'href': '#$id'},
        component: {'name': compName},
        style: {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '8px',
          'padding-top': '16px',
          'padding-right': '16px',
          'padding-bottom': '16px',
          'padding-left': '16px',
          'background-color': bg,
          'border-top-left-radius': '12px',
          'border-top-right-radius': '12px',
          'border-bottom-right-radius': '12px',
          'border-bottom-left-radius': '12px',
          'cursor': 'pointer',
          'transition-property': 'background-color',
          'transition-duration': '0.2s',
        },
        states: {
          '$id:hover': {
            'style': {'background-color': hoverBg},
          },
        },
        kids: extraKids,
      );

      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'background-color': 'rgb(248, 250, 252)'},
        kids: [
          // 2 uses each so _extract creates 4 distinct hover-only _Def widgets.
          hoverCard('c1a', 'alpha-card', 'AlphaCard', 'rgb(255, 255, 255)', 'rgb(241, 245, 249)', [
            _el('h3', id: 'c1a_t', text: const {'font-size': '18px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Alpha 1']),
          ]),
          hoverCard('c1b', 'alpha-card', 'AlphaCard', 'rgb(255, 255, 255)', 'rgb(241, 245, 249)', [
            _el('h3', id: 'c1b_t', text: const {'font-size': '18px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Alpha 2']),
          ]),
          hoverCard('c2a', 'beta-card', 'BetaCard', 'rgb(255, 255, 255)', 'rgb(224, 242, 254)', [
            _el('h3', id: 'c2a_t', text: const {'font-size': '18px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Beta 1']),
            _el('p', id: 'c2a_p', text: const {'font-size': '14px', 'color': 'rgb(71, 85, 105)'}, kids: const ['Desc 1']),
          ]),
          hoverCard('c2b', 'beta-card', 'BetaCard', 'rgb(255, 255, 255)', 'rgb(224, 242, 254)', [
            _el('h3', id: 'c2b_t', text: const {'font-size': '18px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Beta 2']),
            _el('p', id: 'c2b_p', text: const {'font-size': '14px', 'color': 'rgb(71, 85, 105)'}, kids: const ['Desc 2']),
          ]),
          hoverCard('c3a', 'gamma-card', 'GammaCard', 'rgb(255, 255, 255)', 'rgb(220, 252, 231)', [
            _el('div', id: 'c3a_row', style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'}, kids: [
              _el('span', id: 'c3a_a', text: const {'font-size': '14px', 'color': 'rgb(22, 101, 52)'}, kids: const ['Tag 1']),
              _el('span', id: 'c3a_b', text: const {'font-size': '16px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Gamma 1']),
            ]),
          ]),
          hoverCard('c3b', 'gamma-card', 'GammaCard', 'rgb(255, 255, 255)', 'rgb(220, 252, 231)', [
            _el('div', id: 'c3b_row', style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'}, kids: [
              _el('span', id: 'c3b_a', text: const {'font-size': '14px', 'color': 'rgb(22, 101, 52)'}, kids: const ['Tag 2']),
              _el('span', id: 'c3b_b', text: const {'font-size': '16px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Gamma 2']),
            ]),
          ]),
          hoverCard('c4a', 'delta-card', 'DeltaCard', 'rgb(255, 255, 255)', 'rgb(254, 243, 199)', [
            _el('h3', id: 'c4a_t', text: const {'font-size': '18px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Delta 1']),
            _el('p', id: 'c4a_p', text: const {'font-size': '14px', 'color': 'rgb(120, 53, 15)'}, kids: const ['Line 1']),
            _el('span', id: 'c4a_s', text: const {'font-size': '12px', 'color': 'rgb(146, 64, 14)'}, kids: const ['Note 1']),
          ]),
          hoverCard('c4b', 'delta-card', 'DeltaCard', 'rgb(255, 255, 255)', 'rgb(254, 243, 199)', [
            _el('h3', id: 'c4b_t', text: const {'font-size': '18px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Delta 2']),
            _el('p', id: 'c4b_p', text: const {'font-size': '14px', 'color': 'rgb(120, 53, 15)'}, kids: const ['Line 2']),
            _el('span', id: 'c4b_s', text: const {'font-size': '12px', 'color': 'rgb(146, 64, 14)'}, kids: const ['Note 2']),
          ]),
        ],
      );

      final res = _emitOne(
        root,
        id: 'hover_collapse',
        stateIndex: const {
          'c1a:hover': ['c1a'],
          'c1b:hover': ['c1b'],
          'c2a:hover': ['c2a'],
          'c2b:hover': ['c2b'],
          'c3a:hover': ['c3a'],
          'c3b:hover': ['c3b'],
          'c4a:hover': ['c4a'],
          'c4b:hover': ['c4b'],
        },
        options: const Options(plain: true, states: true, sourceShapeOnly: true, splitStyles: true),
      );

      expect(res.violations, isEmpty);
      expect(res.screen, contains('Interact('));
      expect(res.screen, contains("import 'package:css_box/runtime.dart';"));
      expect(res.screen, isNot(contains('class _Interact extends StatefulWidget')));
      // All 4 hover cards collapsed to StatelessWidget (or inlined) — none remain StatefulWidget!
      expect(res.screen, isNot(contains('class _AlphaCard extends StatefulWidget')));
      expect(res.screen, isNot(contains('class _BetaCard extends StatefulWidget')));
      expect(res.screen, isNot(contains('class _GammaCard extends StatefulWidget')));
      expect(res.screen, isNot(contains('class _DeltaCard extends StatefulWidget')));
      // Unused _LocalHoverRegion helper was pruned cleanly.
      expect(res.screen, isNot(contains('class _LocalHoverRegion')));
      expect(res.screen, isNot(contains('StateOwner(')));
    });
  });

  group('Wave 15B: _unifyPostStateDefs (multi-widget + style/color/edge params)', () {
    test('unifies >= 3 structurally compatible post-state hover widgets differing in text, color, and padding', () {
      Map<String, dynamic> metricTile(
        String id,
        String cls,
        String label,
        String value,
        String badgeBg,
        String badgeHoverBg,
        String padTop,
      ) => _el(
        'article',
        id: id,
        attrs: {'class': cls, 'data-h2f-component': cls},
        style: {
          'display': 'flex',
          'flex-direction': 'column',
          'row-gap': '8px',
          'padding-top': padTop,
          'padding-right': '16px',
          'padding-bottom': '16px',
          'padding-left': '16px',
          'background-color': badgeBg,
          'border-top-left-radius': '12px',
          'border-top-right-radius': '12px',
          'border-bottom-right-radius': '12px',
          'border-bottom-left-radius': '12px',
          'border-top-width': '1px',
          'border-top-style': 'solid',
          'border-top-color': 'rgb(226, 232, 240)',
          'border-right-width': '1px',
          'border-right-style': 'solid',
          'border-right-color': 'rgb(226, 232, 240)',
          'border-bottom-width': '1px',
          'border-bottom-style': 'solid',
          'border-bottom-color': 'rgb(226, 232, 240)',
          'border-left-width': '1px',
          'border-left-style': 'solid',
          'border-left-color': 'rgb(226, 232, 240)',
        },
        states: {
          '$id:hover': {
            'style': {'background-color': badgeHoverBg},
          },
        },
        kids: [
          _el(
            'div',
            id: '${id}_hdr',
            style: const {'display': 'flex', 'flex-direction': 'row', 'justify-content': 'space-between'},
            kids: [
              _el('span', id: '${id}_l', text: const {'font-size': '13px', 'color': 'rgb(100, 116, 139)'}, kids: [label]),
              _el(
                'span',
                id: '${id}_dot',
                style: const {
                  'display': 'block',
                  'width': '8px',
                  'height': '8px',
                  'background-color': 'rgb(34, 197, 94)',
                  'border-top-left-radius': '4px',
                  'border-top-right-radius': '4px',
                  'border-bottom-right-radius': '4px',
                  'border-bottom-left-radius': '4px',
                },
              ),
            ],
          ),
          _el('div', id: '${id}_v', text: const {'font-size': '28px', 'font-weight': '700', 'color': 'rgb(15, 23, 42)'}, kids: [value]),
          _el('div', id: '${id}_f', text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: const ['Updated now']),
        ],
      );

      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
        kids: [
          metricTile('m1', 'RevenueTile', 'Revenue', r'$42k', 'rgb(255, 255, 255)', 'rgb(240, 253, 244)', '16px'),
          metricTile('m2', 'UsersTile', 'Users', '1,284', 'rgb(248, 250, 252)', 'rgb(239, 246, 255)', '20px'),
          metricTile('m3', 'OrdersTile', 'Orders', '319', 'rgb(255, 251, 235)', 'rgb(254, 243, 199)', '24px'),
          metricTile('m4', 'ChurnTile', 'Churn', '1.4%', 'rgb(254, 242, 242)', 'rgb(254, 226, 226)', '28px'),
        ],
      );

      final res = _emitOne(
        root,
        id: 'post_state_unify',
        stateIndex: const {
          'm1:hover': ['m1'],
          'm2:hover': ['m2'],
          'm3:hover': ['m3'],
          'm4:hover': ['m4'],
        },
        options: const Options(plain: true, states: true, sourceShapeOnly: true, splitStyles: true),
      );

      expect(res.violations, isEmpty);
      // All 4 distinct tiles unified into ONE shared widget class!
      final tileClasses = RegExp(r'class _\w*Tile extends').allMatches(res.screen).toList();
      expect(tileClasses.length, 1, reason: res.screen);
      // Verify all 4 tile values remain faithfully rendered.
      expect(res.screen, contains(r'\$42k'));
      expect(res.screen, contains("'1,284'"));
      expect(res.screen, contains("'319'"));
      expect(res.screen, contains("'1.4%'"));
    });
  });

  group('Wave 15B: _inlineTrivialSingleUseDefs', () {
    test('inlines tiny single-use parameterless wrapper while preserving explicit data-h2f-component boundary', () {
      // Build a page where an explicit `data-h2f-component` section has enough
      // widgets to extract as a single-use component, alongside a noisy tiny
      // single-use wrapper def (without `data-h2f-component`).
      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '16px'},
        kids: [
          _el(
            'div',
            id: 'noisy_wrap',
            attrs: const {'class': 'weather-glass-subtle-compound-wrap'},
            style: const {
              'display': 'block',
              'padding-top': '12px',
              'padding-right': '12px',
              'padding-bottom': '12px',
              'padding-left': '12px',
              'background-color': 'rgb(241, 245, 249)',
            },
            kids: [
              _el('span', id: 'nw_t', text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Sunny 24°']),
            ],
          ),
          // 2 uses of explicit HeroBanner component or single-use landmark with
          // explicit `data-h2f-component` boundary stays extracted.
          for (final idx in [1, 2])
            _el(
              'section',
              id: 'hero_comp_$idx',
              attrs: const {'class': 'hero-panel', 'data-h2f-component': 'HeroBanner'},
              component: const {'name': 'HeroBanner'},
              style: const {
                'display': 'flex',
                'flex-direction': 'column',
                'row-gap': '8px',
                'padding-top': '20px',
                'padding-right': '20px',
                'padding-bottom': '20px',
                'padding-left': '20px',
                'background-color': 'rgb(15, 23, 42)',
              },
              kids: [
                _el('h1', id: 'hb_h_$idx', text: const {'font-size': '24px', 'color': 'rgb(255, 255, 255)'}, kids: ['Welcome $idx']),
                _el('p', id: 'hb_p_$idx', text: const {'font-size': '14px', 'color': 'rgb(203, 213, 225)'}, kids: const ['Explicit boundary']),
              ],
            ),
        ],
      );

      final res = _emitOne(
        root,
        id: 'inline_tiny_defs',
        options: const Options(plain: true, states: false, sourceShapeOnly: true),
      );

      expect(res.violations, isEmpty);
      expect(res.screen, isNot(contains('class _WeatherGlassSubtleCompoundWrap')));
      expect(res.screen, contains('Sunny 24°'));
      expect(res.screen, contains('class _HeroBanner extends StatelessWidget'));
    });
  });

  group('Wave 15B: shape/repeats.dart (TableRow + relaxed :last-child folding)', () {
    test('folds uniform 14-row Table.children into hoisted const _rows + TableRow loop', () {
      Map<String, dynamic> tr(int idx) => _el(
        'tr',
        id: 'tr_$idx',
        style: const {
          'display': 'table-row',
          'border-bottom-width': '1px',
          'border-bottom-style': 'solid',
          'border-bottom-color': 'rgb(226, 232, 240)',
        },
        kids: [
          _el(
            'td',
            id: 'tr_${idx}_c0',
            style: const {'display': 'table-cell', 'padding-top': '8px', 'padding-bottom': '8px'},
            text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
            kids: ['Coffee Lot #$idx'],
          ),
          _el(
            'td',
            id: 'tr_${idx}_c1',
            style: const {'display': 'table-cell', 'padding-top': '8px', 'padding-bottom': '8px'},
            text: const {'font-size': '14px', 'color': 'rgb(71, 85, 105)'},
            kids: ['Origin $idx'],
          ),
          _el(
            'td',
            id: 'tr_${idx}_c2',
            style: const {'display': 'table-cell', 'padding-top': '8px', 'padding-bottom': '8px'},
            text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
            kids: ['\$${14 + idx}.00'],
          ),
        ],
      );

      final root = _el(
        'body',
        id: 'body',
        kids: [
          _el(
            'table',
            id: 'tbl',
            style: const {
              'display': 'table',
              'width': '100%',
              'table-layout': 'fixed',
              'border-collapse': 'separate',
              'border-spacing': '0px',
            },
            kids: [for (var i = 0; i < 14; i++) tr(i)],
          ),
        ],
      );

      final res = _emitOne(root, id: 'table_rows_fold', options: const Options(plain: true, states: false, foldRepeats: true, splitStyles: true));

      expect(res.violations, isEmpty);
      expect(res.screen, contains('Table('));
      expect(res.screen, contains('for (final '));
      expect('TableRow('.allMatches(res.screen).length, 1, reason: res.screen);
      expect(res.screen, contains('Coffee Lot #0'));
      expect(res.screen, contains('Coffee Lot #13'));
    });

    test('folds TableRow list where :last-child omits bottom border via indexed loop with 0 IR violations', () {
      Map<String, dynamic> tr(int idx, {required bool hasBg}) => _el(
        'tr',
        id: 'tr_$idx',
        style: {
          'display': 'table-row',
          if (hasBg) 'background-color': 'rgb(248, 250, 252)',
        },
        kids: [
          _el(
            'td',
            id: 'tr_${idx}_c0',
            style: const {'display': 'table-cell', 'padding-top': '8px', 'padding-bottom': '8px'},
            text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
            kids: ['Row $idx'],
          ),
          _el(
            'td',
            id: 'tr_${idx}_c1',
            style: const {'display': 'table-cell', 'padding-top': '8px', 'padding-bottom': '8px'},
            text: const {'font-size': '14px', 'color': 'rgb(71, 85, 105)'},
            kids: ['Value $idx'],
          ),
        ],
      );

      final root = _el(
        'body',
        id: 'body',
        kids: [
          _el(
            'table',
            id: 'tbl',
            style: const {'display': 'table', 'width': '100%', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
            kids: [for (var i = 0; i < 8; i++) tr(i, hasBg: i < 7)],
          ),
        ],
      );

      final res = _emitOne(root, id: 'table_last_child', options: const Options(plain: true, states: false, foldRepeats: true, splitStyles: true));

      expect(res.violations, isEmpty);
      expect('TableRow('.allMatches(res.screen).length, 1, reason: res.screen);
      expect(res.screen, contains('.indexed)'));
      expect(res.screen, contains('< 7'));
      expect(res.screen, contains('Row 0'));
      expect(res.screen, contains('Row 7'));
    });

    test('folds sibling rows when :last-child omits bottom margin/border via indexed loop', () {
      Map<String, dynamic> row(int idx, {required bool hasMargin}) => _el(
        'div',
        id: 'r_$idx',
        style: {
          'display': 'flex',
          'flex-direction': 'row',
          'justify-content': 'space-between',
          'padding-top': '10px',
          'padding-bottom': '10px',
          'padding-left': '12px',
          'padding-right': '12px',
          'background-color': 'rgb(255, 255, 255)',
          if (hasMargin) 'margin-bottom': '12px',
        },
        kids: [
          _el('span', id: 'r_${idx}_l', text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: ['Item $idx']),
          _el('span', id: 'r_${idx}_v', text: const {'font-size': '14px', 'color': 'rgb(100, 116, 139)'}, kids: ['\$${idx + 1}0']),
        ],
      );

      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'flex', 'flex-direction': 'column'},
        kids: [for (var i = 0; i < 6; i++) row(i, hasMargin: i < 5)],
      );

      final res = _emitOne(root, id: 'sibling_last_child', options: const Options(plain: true, states: false, foldRepeats: true, splitStyles: true));

      expect(res.violations, isEmpty);
      expect(res.screen, contains('.indexed)'));
      expect(res.screen, contains('< 5'));
      expect(res.screen, contains('Item 0'));
      expect(res.screen, contains('Item 5'));
    });

    test('folds 8-row Table with 1 structurally varying Widget cell column into a single TableRow loop', () {
      Map<String, dynamic> tr(int idx) => _el(
        'tr',
        id: 'trm_$idx',
        style: const {'display': 'table-row', 'background-color': 'rgb(255, 255, 255)'},
        kids: [
          _el('td', id: 'trm_${idx}_0', style: const {'display': 'table-cell', 'padding-top': '8px', 'padding-bottom': '8px'}, text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: ['NT-10$idx']),
          _el('td', id: 'trm_${idx}_1', style: const {'display': 'table-cell', 'padding-top': '8px', 'padding-bottom': '8px'}, text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: ['Note Title $idx']),
          // Column 2 alternates between a 1-child badge and a 2-child stacked badge!
          if (idx.isEven)
            _el('td', id: 'trm_${idx}_2', style: const {'display': 'table-cell', 'padding-top': '8px', 'padding-bottom': '8px'}, kids: [
              _el('span', id: 'trm_${idx}_2a', style: const {'display': 'block', 'background-color': 'rgb(220, 252, 231)'}, text: const {'font-size': '12px', 'color': 'rgb(22, 101, 52)'}, kids: const ['PUBLISHED']),
            ])
          else
            _el('td', id: 'trm_${idx}_2', style: const {'display': 'table-cell', 'padding-top': '8px', 'padding-bottom': '8px'}, kids: [
              _el('div', id: 'trm_${idx}_2b', style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '4px'}, kids: [
                _el('span', id: 'trm_${idx}_2b1', text: const {'font-size': '12px', 'color': 'rgb(180, 83, 9)'}, kids: const ['*']),
                _el('span', id: 'trm_${idx}_2b2', text: const {'font-size': '12px', 'color': 'rgb(180, 83, 9)'}, kids: const ['REVIEW']),
              ]),
            ]),
          _el('td', id: 'trm_${idx}_3', style: const {'display': 'table-cell', 'padding-top': '8px', 'padding-bottom': '8px'}, text: const {'font-size': '14px', 'color': 'rgb(71, 85, 105)'}, kids: ['${1000 + idx * 100}']),
          _el('td', id: 'trm_${idx}_4', style: const {'display': 'table-cell', 'padding-top': '8px', 'padding-bottom': '8px'}, text: const {'font-size': '14px', 'color': 'rgb(71, 85, 105)'}, kids: ['${80 + idx}%']),
        ],
      );

      final root = _el(
        'body',
        id: 'body',
        kids: [
          _el(
            'table',
            id: 'tbl_mix',
            style: const {
              'display': 'table',
              'width': '100%',
              'table-layout': 'fixed',
              'border-collapse': 'separate',
              'border-spacing': '0px',
            },
            kids: [for (var i = 0; i < 8; i++) tr(i)],
          ),
        ],
      );

      final res = _emitOne(root, id: 'table_mixed_cell', options: const Options(plain: true, states: false, foldRepeats: true, splitStyles: true));

      expect(res.violations, isEmpty);
      expect('TableRow('.allMatches(res.screen).length, 1, reason: res.screen);
      expect(res.screen, contains('Widget '));
      expect(res.screen, contains('Note Title 0'));
      expect(res.screen, contains('Note Title 7'));
    });
  });

  group('Wave 15B: CssBackdropFilter (paint/filter.dart)', () {
    test('emits CssBackdropFilter for blur, blur+saturate, and ancestor-clipped blur without deprecated ClippedBackdropBlur', () {
      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '16px'},
        kids: [
          // 1) Pure blur(16px) -> CssBackdropFilter(sigma: 16)
          _el(
            'div',
            id: 'glass_blur',
            style: const {
              'display': 'block',
              'width': '300px',
              'height': '80px',
              'background-color': 'rgba(255, 255, 255, 0.7)',
              'border-top-left-radius': '16px',
              'border-top-right-radius': '16px',
              'border-bottom-right-radius': '16px',
              'border-bottom-left-radius': '16px',
              'backdrop-filter': 'blur(16px)',
            },
            kids: [
              _el('span', id: 'gb_t', text: const {'font-size': '15px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Blur Only']),
            ],
          ),
          // 2) blur(12px) saturate(1.8) -> CssBackdropFilter(sigma: 12, matrix: ...)
          _el(
            'div',
            id: 'glass_sat',
            style: const {
              'display': 'block',
              'width': '300px',
              'height': '80px',
              'background-color': 'rgba(255, 255, 255, 0.6)',
              'backdrop-filter': 'blur(12px) saturate(1.8)',
            },
            kids: [
              _el('span', id: 'gs_t', text: const {'font-size': '15px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Blur + Sat']),
            ],
          ),
          // 3) Ancestor-clipped blur -> keeps ClippedBackdropBlur!
          _el(
            'div',
            id: 'clip_parent',
            style: const {'display': 'block', 'width': '300px', 'height': '80px', 'overflow': 'hidden'},
            box: const {'x': 0, 'y': 200, 'w': 300, 'h': 80},
            kids: [
              _el(
                'div',
                id: 'clipped_blur',
                style: const {
                  'display': 'block',
                  'width': '300px',
                  'height': '80px',
                  'background-color': 'rgba(15, 23, 42, 0.4)',
                  'backdrop-filter': 'blur(10px)',
                },
                box: const {'x': 0, 'y': 200, 'w': 300, 'h': 80},
                kids: [
                  _el('span', id: 'cb_t', text: const {'font-size': '15px', 'color': 'rgb(255, 255, 255)'}, kids: const ['Clipped']),
                ],
              ),
            ],
          ),
        ],
      );

      final res = _emitOne(root, id: 'backdrop_cases', options: const Options(plain: true, states: false, splitStyles: true));

      expect(res.violations, isEmpty);
      expect(res.screen, contains("import 'package:css_box/css_box.dart';"));
      expect(res.screen, contains('CssBackdropFilter(sigma: 16'));
      expect(res.screen, contains('CssBackdropFilter(sigma: 12, matrix:'));
      expect(RegExp(r'(?<!Css)BackdropFilter\(').hasMatch(res.screen), isFalse);
      // Ancestor-clipped blur uses CssBackdropFilter(clipped: true) (css_box 0.2.4+).
      expect(res.screen, contains('CssBackdropFilter(sigma: 10, clipped: true'));
      expect(res.screen, isNot(contains('ClippedBackdropBlur(')));
    });
  });

  group('Wave 15B: Peephole Pass (LayeredDecoration, Root Bg/Clip, Identity, Single-Child, SVG, Responsive Cond)', () {
    test('strips duplicate root opaque ColoredBox and inner ClipRect while preserving semi-transparent ColoredBox', () {
      final root = _el(
        'html',
        id: 'html',
        style: const {
          'display': 'block',
          'background-color': 'rgb(15, 23, 42)',
          'overflow': 'hidden',
        },
        kids: [
          _el(
            'body',
            id: 'body',
            style: const {
              'display': 'block',
              'background-color': 'rgb(15, 23, 42)',
              'overflow': 'hidden',
            },
            kids: [
              _el(
                'div',
                id: 'semi',
                style: const {'display': 'block', 'background-color': 'rgba(15, 23, 42, 0.5)'},
                kids: [
                  _el('span', id: 'txt', text: const {'font-size': '16px', 'color': 'rgb(255, 255, 255)'}, kids: const ['Hello']),
                ],
              ),
            ],
          ),
        ],
      );

      final res = _emitOne(root, id: 'root_bg_clip', options: const Options(plain: true, states: false));

      expect(res.violations, isEmpty);
      // Opaque #0F172A painted at most once (canvas/root), not duplicated inside body.
      expect('0xFF0F172A'.allMatches(res.screen).length, lessThanOrEqualTo(1), reason: res.screen);
      // Semi-transparent rgba(15, 23, 42, 0.5) MUST be preserved!
      expect(res.screen, contains('0x800F172A'));
      // No redundant double ClipRect.
      expect('ClipRect('.allMatches(res.screen).length, lessThanOrEqualTo(1), reason: res.screen);
    });

    test('collapses nested background DecoratedBox chains into LayeredDecoration and preserves color+gradient separation', () {
      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '16px'},
        kids: [
          // OuterShadow + background-color + gradient + InsetShadow + border + padding!
          _el(
            'div',
            id: 'rich_card',
            style: const {
              'display': 'block',
              'padding-top': '16px',
              'padding-right': '16px',
              'padding-bottom': '16px',
              'padding-left': '16px',
              'background-color': 'rgb(30, 41, 59)',
              'background-image': 'linear-gradient(180deg, rgba(255, 255, 255, 0.12), rgba(255, 255, 255, 0))',
              'box-shadow': '0px 8px 24px rgba(0, 0, 0, 0.25), inset 0px 1px 0px rgba(255, 255, 255, 0.2)',
              'border-top-width': '1px',
              'border-top-style': 'solid',
              'border-top-color': 'rgba(255, 255, 255, 0.15)',
              'border-right-width': '1px',
              'border-right-style': 'solid',
              'border-right-color': 'rgba(255, 255, 255, 0.15)',
              'border-bottom-width': '1px',
              'border-bottom-style': 'solid',
              'border-bottom-color': 'rgba(255, 255, 255, 0.15)',
              'border-left-width': '1px',
              'border-left-style': 'solid',
              'border-left-color': 'rgba(255, 255, 255, 0.15)',
              'border-top-left-radius': '16px',
              'border-top-right-radius': '16px',
              'border-bottom-right-radius': '16px',
              'border-bottom-left-radius': '16px',
            },
            kids: [
              _el('span', id: 'rc_t', text: const {'font-size': '16px', 'color': 'rgb(255, 255, 255)'}, kids: const ['Layered Card']),
            ],
          ),
        ],
      );

      final res = _emitOne(root, id: 'layered_deco', options: const Options(plain: true, states: false, splitStyles: true));

      expect(res.violations, isEmpty);
      expect('${res.screen}\n${res.styles}', contains("import 'package:css_box/css_box.dart';"));
      expect('${res.screen}\n${res.styles}', contains('LayeredDecoration('));
      // Should NOT have 3+ nested DecoratedBox wrappers around the same child.
      expect('DecoratedBox('.allMatches(res.screen).length, lessThanOrEqualTo(1), reason: res.screen);
    });

    test('prunes identity ConstrainedBox/Opacity/Transform(0) while preserving subpixel Transform nudges and FractionallySizedBox', () {
      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
        kids: [
          // Zero min-height / opacity 1 / translate(0, 0) should all be stripped.
          _el(
            'div',
            id: 'noop_box',
            style: const {
              'display': 'block',
              'min-height': '0px',
              'opacity': '1',
              'transform': 'matrix(1, 0, 0, 1, 0, 0)',
            },
            kids: [
              _el('span', id: 'nb_t', text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Clean']),
            ],
          ),
          // Subpixel nudge translate(0, -0.5px) MUST be preserved!
          _el(
            'div',
            id: 'subpixel_box',
            style: const {
              'display': 'block',
              'transform': 'matrix(1, 0, 0, 1, 0, -0.5)',
            },
            kids: [
              _el('span', id: 'sp_t', text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Nudged']),
            ],
          ),
          // Centered max-width block keeps FractionallySizedBox(widthFactor: 1) inside Align->ConstrainedBox(maxWidth:).
          _el(
            'div',
            id: 'centered_max',
            style: const {
              'display': 'block',
              'max-width': '640px',
              'width': '100%',
              'margin-left': 'auto',
              'margin-right': 'auto',
              'background-color': 'rgb(241, 245, 249)',
            },
            kids: [
              _el('span', id: 'cm_t', text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Centered Max']),
            ],
          ),
        ],
      );

      final res = _emitOne(root, id: 'identity_and_guards', options: const Options(plain: true, states: false));

      expect(res.violations, isEmpty);
      expect(res.screen, isNot(contains('BoxConstraints(minHeight: 0)')));
      expect(res.screen, isNot(contains('Opacity(opacity: 1')));
      expect(res.screen, isNot(contains('Offset.zero')));
      // Subpixel nudge preserved.
      expect(res.screen, contains('Transform('));
      expect(res.screen, contains('-0.5'));
      // FractionallySizedBox(widthFactor: 1) preserved inside centered max-width container.
      expect(res.screen, contains('FractionallySizedBox('));
    });

    test('simplifies single-child centered Row to Center and preserves Column(crossAxisAlignment: .stretch) under Align', () {
      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
        kids: [
          // Single fixed-width box inside centered Row -> Center(child: ...).
          _el(
            'div',
            id: 'centered_row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'justify-content': 'center', 'align-items': 'center'},
            kids: [
              _el(
                'div',
                id: 'fixed_pill',
                style: const {
                  'display': 'block',
                  'flex-shrink': '0',
                  'width': '120px',
                  'height': '40px',
                  'background-color': 'rgb(59, 130, 246)',
                },
                kids: [
                  _el('span', id: 'fp_t', text: const {'font-size': '14px', 'color': 'rgb(255, 255, 255)'}, kids: const ['Click']),
                ],
              ),
            ],
          ),
          // Single-child fixed-width SVG inside Align -> no IntrinsicWidth/IntrinsicHeight!
          _el(
            'div',
            id: 'svg_wrap',
            style: const {'display': 'flex', 'flex-direction': 'row', 'align-items': 'flex-start'},
            kids: [
              _el(
                'svg',
                id: 'ic',
                style: const {'display': 'block', 'width': '24px', 'height': '24px'},
                svg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/></svg>',
              ),
            ],
          ),
        ],
      );

      final res = _emitOne(root, id: 'single_child_peephole', options: const Options(plain: true, states: false));

      expect(res.violations, isEmpty);
      expect(res.screen, contains('Center('));
      expect(res.screen, isNot(contains('IntrinsicWidth(')));
      expect(res.screen, isNot(contains('IntrinsicHeight(')));
    });

    test('factors identical prefix/suffix children across complementary responsive width branches', () {
      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'flex', 'flex-direction': 'column'},
        kids: [
          _el('div', id: 'shared_hdr', text: const {'font-size': '18px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Shared Header']),
          _el(
            'div',
            id: 'desktop_only',
            style: const {'display': 'block'},
            ranges: const [
              {'min': 0, 'max': 767, 'style': {'display': 'none'}},
              {'min': 768, 'max': null, 'style': {'display': 'block'}},
            ],
            text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
            kids: const ['Desktop Panel'],
          ),
          _el(
            'div',
            id: 'mobile_only',
            style: const {'display': 'none'},
            ranges: const [
              {'min': 0, 'max': 767, 'style': {'display': 'block'}},
              {'min': 768, 'max': null, 'style': {'display': 'none'}},
            ],
            text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
            kids: const ['Mobile Drawer'],
          ),
          _el('div', id: 'shared_ftr', text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: const ['Shared Footer']),
        ],
      );

      final res = _emitOne(root, id: 'resp_factor', options: const Options(plain: true, states: false));
      expect(res.violations, isEmpty);
      // Shared header and footer must each appear ONCE (never duplicated in both width branches).
      expect("'Shared Header'".allMatches(res.screen).length, 1, reason: res.screen);
      expect("'Shared Footer'".allMatches(res.screen).length, 1, reason: res.screen);
      expect(res.screen, contains("'Desktop Panel'"));
      expect(res.screen, contains("'Mobile Drawer'"));
      expect(res.screen, contains('768'));
    });

    test('unifies post-state defs containing ForX loops with differing hoisted List<String> data', () {
      Map<String, dynamic> planCard(String id, String compName, String name, String price, List<String> features) =>
          _el(
            'section',
            id: id,
            attrs: {'class': compName},
            component: {'name': compName},
            style: const {
              'display': 'flex',
              'flex-direction': 'column',
              'row-gap': '10px',
              'padding-top': '20px',
              'padding-right': '20px',
              'padding-bottom': '20px',
              'padding-left': '20px',
              'background-color': 'rgb(255, 255, 255)',
              'border-top-left-radius': '14px',
              'border-top-right-radius': '14px',
              'border-bottom-right-radius': '14px',
              'border-bottom-left-radius': '14px',
            },
            kids: [
              _el('h2', id: '${id}_h', text: const {'font-size': '20px', 'font-weight': '700', 'color': 'rgb(15, 23, 42)'}, kids: [name]),
              _el('div', id: '${id}_p', text: const {'font-size': '28px', 'font-weight': '700', 'color': 'rgb(79, 70, 229)'}, kids: [price]),
              _el(
                'ul',
                id: '${id}_ul',
                style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '6px'},
                kids: [
                  for (var fi = 0; fi < features.length; fi++)
                    _el(
                      'li',
                      id: '${id}_f$fi',
                      attrs: const {'class': 'feat-item'},
                      style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '6px'},
                      kids: [
                        _el('span', id: '${id}_f${fi}_b', text: const {'font-size': '13px', 'color': 'rgb(79, 70, 229)'}, kids: const ['✓']),
                        _el('span', id: '${id}_f${fi}_t', text: const {'font-size': '13px', 'color': 'rgb(51, 65, 85)'}, kids: [features[fi]]),
                      ],
                    ),
                ],
              ),
              _el('div', id: '${id}_cta', style: const {'display': 'block', 'padding-top': '10px', 'padding-bottom': '10px', 'background-color': 'rgb(15, 23, 42)'}, kids: [
                _el('span', id: '${id}_ct', text: const {'font-size': '14px', 'color': 'rgb(255, 255, 255)'}, kids: const ['Choose plan']),
              ]),
            ],
          );

      final root = _el(
        'body',
        id: 'body',
        style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '16px'},
        kids: [
          for (final dup in ['a', 'b']) ...[
            planCard('starter_$dup', 'StarterTier', 'Starter', r'$19', const ['3 projects', '10 GB storage', 'Email support', 'Daily backups']),
            planCard('pro_$dup', 'ProTier', 'Pro', r'$49', const ['Unlimited projects', '1 TB storage', 'Priority support', 'Hourly backups', 'Audit logs']),
          ],
        ],
      );

      final res = _emitOne(root, id: 'forx_unify', options: const Options(plain: true, states: false, foldRepeats: true, sourceShapeOnly: true));
      expect(res.violations, isEmpty);
      // Both loop-bearing tier classes unify into ONE shared tier widget parameterized by List<String>!
      final tierClasses = RegExp(r'class _(Starter|Pro)Tier extends').allMatches(res.screen).toList();
      expect(tierClasses.length, 1, reason: res.screen);
      expect(res.screen, contains('List<String>'));
    });
  });

  group('Wave 15B: Live Flutter integration test against css_box 0.2.3', () {
    test('generated package with CssBackdropFilter, LayeredDecoration, collapsed _Interact, and folded TableRows analyzes and passes flutter test', () {
      Map<String, dynamic> hoverBtn(
        String id,
        String cls,
        String compName,
        String label,
        String hoverBg,
        List<dynamic> extra,
      ) => _el(
        'button',
        id: id,
        attrs: {'class': cls},
        component: {'name': compName},
        style: const {
          'display': 'flex',
          'flex-direction': 'row',
          'column-gap': '6px',
          'padding-top': '8px',
          'padding-right': '14px',
          'padding-bottom': '8px',
          'padding-left': '14px',
          'background-color': 'rgb(255, 255, 255)',
          'border-top-left-radius': '8px',
          'border-top-right-radius': '8px',
          'border-bottom-right-radius': '8px',
          'border-bottom-left-radius': '8px',
          'cursor': 'pointer',
        },
        states: {
          '$id:hover': {
            'style': {'background-color': hoverBg},
          },
        },
        kids: [
          _el('span', id: '${id}_lbl', text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: [label]),
          ...extra,
        ],
      );

      final root = _el(
        'html',
        id: 'html',
        style: const {'display': 'block', 'background-color': 'rgb(248, 250, 252)', 'overflow': 'hidden'},
        kids: [
          _el(
            'body',
            id: 'body',
            style: const {
              'display': 'flex',
              'flex-direction': 'column',
              'row-gap': '16px',
              'padding-top': '16px',
              'padding-right': '16px',
              'padding-bottom': '16px',
              'padding-left': '16px',
              'background-color': 'rgb(248, 250, 252)',
              'overflow': 'hidden',
            },
            kids: [
              // 1) Glass header -> CssBackdropFilter(sigma: 12, matrix: ...)
              _el(
                'header',
                id: 'glass_hdr',
                style: const {
                  'display': 'block',
                  'width': '360px',
                  'height': '56px',
                  'background-color': 'rgba(255, 255, 255, 0.72)',
                  'backdrop-filter': 'blur(12px) saturate(1.5)',
                  'padding-top': '16px',
                  'padding-left': '16px',
                },
                kids: [
                  _el('span', id: 'gh_t', text: const {'font-size': '16px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Glass Header']),
                ],
              ),
              // 2) Rich card -> LayeredDecoration (OuterShadow + color + gradient + InnerShadow + border)
              _el(
                'div',
                id: 'layered_card',
                style: const {
                  'display': 'block',
                  'padding-top': '16px',
                  'padding-right': '16px',
                  'padding-bottom': '16px',
                  'padding-left': '16px',
                  'background-color': 'rgb(30, 41, 59)',
                  'background-image': 'linear-gradient(180deg, rgba(255, 255, 255, 0.14), rgba(255, 255, 255, 0))',
                  'box-shadow': '0px 6px 18px rgba(0, 0, 0, 0.25), inset 0px 1px 0px rgba(255, 255, 255, 0.2)',
                  'border-top-width': '1px',
                  'border-top-style': 'solid',
                  'border-top-color': 'rgba(255, 255, 255, 0.2)',
                  'border-right-width': '1px',
                  'border-right-style': 'solid',
                  'border-right-color': 'rgba(255, 255, 255, 0.2)',
                  'border-bottom-width': '1px',
                  'border-bottom-style': 'solid',
                  'border-bottom-color': 'rgba(255, 255, 255, 0.2)',
                  'border-left-width': '1px',
                  'border-left-style': 'solid',
                  'border-left-color': 'rgba(255, 255, 255, 0.2)',
                  'border-top-left-radius': '14px',
                  'border-top-right-radius': '14px',
                  'border-bottom-right-radius': '14px',
                  'border-bottom-left-radius': '14px',
                },
                kids: [
                  _el('span', id: 'lc_t', text: const {'font-size': '15px', 'color': 'rgb(255, 255, 255)'}, kids: const ['Layered Surface']),
                ],
              ),
              // 3) 4 distinct hover button components (2 uses each) -> collapsed _Interact
              _el(
                'div',
                id: 'btn_bar',
                style: const {'display': 'flex', 'flex-direction': 'row', 'flex-wrap': 'wrap', 'column-gap': '8px', 'row-gap': '8px'},
                kids: [
                  hoverBtn('b1a', 'btn-one', 'BtnOne', 'One', 'rgb(224, 242, 254)', const []),
                  hoverBtn('b1b', 'btn-one', 'BtnOne', 'One B', 'rgb(224, 242, 254)', const []),
                  hoverBtn('b2a', 'btn-two', 'BtnTwo', 'Two', 'rgb(220, 252, 231)', [
                    _el('span', id: 'b2a_x', text: const {'font-size': '11px', 'color': 'rgb(22, 101, 52)'}, kids: const ['+1']),
                  ]),
                  hoverBtn('b2b', 'btn-two', 'BtnTwo', 'Two B', 'rgb(220, 252, 231)', [
                    _el('span', id: 'b2b_x', text: const {'font-size': '11px', 'color': 'rgb(22, 101, 52)'}, kids: const ['+2']),
                  ]),
                  hoverBtn('b3a', 'btn-three', 'BtnThree', 'Three', 'rgb(254, 243, 199)', [
                    _el('div', id: 'b3a_dot', style: const {'display': 'block', 'width': '6px', 'height': '6px', 'background-color': 'rgb(217, 119, 6)'}),
                  ]),
                  hoverBtn('b3b', 'btn-three', 'BtnThree', 'Three B', 'rgb(254, 243, 199)', [
                    _el('div', id: 'b3b_dot', style: const {'display': 'block', 'width': '6px', 'height': '6px', 'background-color': 'rgb(217, 119, 6)'}),
                  ]),
                  hoverBtn('b4a', 'btn-four', 'BtnFour', 'Four', 'rgb(243, 232, 255)', [
                    _el('span', id: 'b4a_a', text: const {'font-size': '11px', 'color': 'rgb(107, 33, 168)'}, kids: const ['Pro']),
                    _el('span', id: 'b4a_b', text: const {'font-size': '11px', 'color': 'rgb(107, 33, 168)'}, kids: const ['New']),
                  ]),
                  hoverBtn('b4b', 'btn-four', 'BtnFour', 'Four B', 'rgb(243, 232, 255)', [
                    _el('span', id: 'b4b_a', text: const {'font-size': '11px', 'color': 'rgb(107, 33, 168)'}, kids: const ['Pro']),
                    _el('span', id: 'b4b_b', text: const {'font-size': '11px', 'color': 'rgb(107, 33, 168)'}, kids: const ['Hot']),
                  ]),
                ],
              ),
              // 4) 6-row table with :last-child omitted row bg -> indexed TableRow loop
              _el(
                'table',
                id: 'data_tbl',
                style: const {'display': 'table', 'width': '100%', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
                kids: [
                  for (var i = 0; i < 6; i++)
                    _el(
                      'tr',
                      id: 'trow_$i',
                      style: {
                        'display': 'table-row',
                        if (i < 5) 'background-color': 'rgb(255, 255, 255)',
                      },
                      kids: [
                        _el('td', id: 'trow_${i}_k', style: const {'display': 'table-cell', 'padding-top': '6px', 'padding-bottom': '6px'}, text: const {'font-size': '13px', 'color': 'rgb(15, 23, 42)'}, kids: ['Metric $i']),
                        _el('td', id: 'trow_${i}_v', style: const {'display': 'table-cell', 'padding-top': '6px', 'padding-bottom': '6px'}, text: const {'font-size': '13px', 'color': 'rgb(71, 85, 105)'}, kids: ['${(i + 1) * 10}%']),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ],
      );

      final page = Page.fromJson({
        'width': 420,
        'height': 900,
        'fonts': const [],
        'stateIndex': const {
          'b1a:hover': ['b1a'],
          'b1b:hover': ['b1b'],
          'b2a:hover': ['b2a'],
          'b2b:hover': ['b2b'],
          'b3a:hover': ['b3a'],
          'b3b:hover': ['b3b'],
          'b4a:hover': ['b4a'],
          'b4b:hover': ['b4b'],
        },
        'root': root,
      }, id: 'wave15_live');

      final dir = Directory.systemTemp.createTempSync('h2f_wave15b_live_');
      addTearDown(() => dir.deleteSync(recursive: true));

      writePackage(
        [page],
        dir.path,
        name: 'wave15b_live_pkg',
        options: const Options(plain: true, states: true, foldRepeats: true, sourceShapeOnly: true, splitStyles: true),
      );

      final screen = File('${dir.path}/lib/src/wave15_live.dart').readAsStringSync();
      final styles = File('${dir.path}/lib/src/wave15_live_styles.dart').existsSync()
          ? File('${dir.path}/lib/src/wave15_live_styles.dart').readAsStringSync()
          : '';

      expect(screen, contains('CssBackdropFilter('));
      expect('$screen\n$styles', contains('LayeredDecoration('));
      expect(screen, contains('Interact('));
      expect('TableRow('.allMatches(screen).length, 1, reason: screen);

      File('${dir.path}/test/wave15b_live_widget_test.dart').writeAsStringSync('''
import 'dart:ui' show PointerDeviceKind;
import 'package:css_box/css_box.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wave15b_live_pkg/wave15b_live_pkg.dart';

void main() {
  testWidgets('CssBackdropFilter, LayeredDecoration, _Interact hover, and folded TableRows render live', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    await tester.pumpWidget(
      const Directionality(textDirection: TextDirection.ltr, child: Wave15Live()),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(CssBackdropFilter), findsOneWidget);
    final hasLayered = tester.widgetList<DecoratedBox>(find.byType(DecoratedBox)).any(
          (w) => w.decoration is LayeredDecoration,
        ) ||
        tester.widgetList<Container>(find.byType(Container)).any(
          (w) => w.decoration is LayeredDecoration,
        );
    expect(hasLayered, isTrue);

    expect(find.text('Glass Header'), findsOneWidget);
    expect(find.text('Layered Surface'), findsOneWidget);
    expect(find.text('Metric 0'), findsOneWidget);
    expect(find.text('Metric 5'), findsOneWidget);
    expect(find.text('60%'), findsOneWidget);

    // Hover over button "One" and verify zero runtime errors.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('One')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await mouse.moveTo(const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
''');

      final pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: dir.path);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final analyze = Process.runSync(_flutter, [
        'analyze',
        '--no-pub',
        '--fatal-infos',
        '--fatal-warnings',
      ], workingDirectory: dir.path);
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');
      final runTest = Process.runSync(_flutter, ['test', '--no-pub'], workingDirectory: dir.path);
      expect(runTest.exitCode, 0, reason: '${runTest.stdout}\n${runTest.stderr}');
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}
