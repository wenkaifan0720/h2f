/// Regression tests for Wave 8 PR #55 (P0 Reliability, Layout Crash & Analyzer Hygiene):
/// - Bug 1: `_LocalStatefulWidgets._lowerLocalDisclosures` stack-overflow prevention
///   when `replaceDisInExpr` encounters an unchanged or partially-lowered discrete
///   widget `context.state`/`context.stateOf` call.
/// - Bug 2: Const-context tracking for loop-compressible SVGs referenced inside
///   Dart 3 named-record lists (`const <({..., String svg})>[...]`) and non-const
///   `Lit(name, k: false)` for `final _imageN = base64Decode(...)`.
/// - Bug 3: Never hoisting `!`-containing shared `Ref`s or structural duplicates
///   above their guarding `Sel`, `Cond`, or multi-band `Pick`.
/// - Bug 4: `OverflowBox(fit: .deferToChild)` on zero-height/zero-width wrappers
///   (such as closed `<details>` under `Positioned(right: 0)`) to avoid
///   `RenderConstrainedOverflowBox object was given an infinite size during layout`,
///   while preserving `referenceOnly` output.
/// - Bug 5: Analyzer hygiene — omitting unused `cursor` parameter on private
///   `_Interact`, threading `Sel.renames` / `Sel`-valued `StateToggle` through
///   `pure_states.dart`, preventing multi-checkbox `localToggle` hijacking, and
///   pruning/finalizing read-only local disclosure fields.
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

const _wave8Options = Options(
  states: true,
  plain: true,
  fillFrame: true,
  sourceShapeOnly: true,
  splitStyles: true,
  webLinks: true,
  foldRepeats: true,
);

Map<String, Object?> _el(
  String tag, {
  required String id,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? text,
  Map<String, Object?>? states,
  Map<String, Object?>? component,
  List<Map<String, Object?>>? ranges,
  String? svg,
  List<Object>? kids,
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
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

Page _makePage(
  Map<String, Object?> root, {
  required String id,
  int width = 1280,
  int height = 900,
  Map<String, List<String>>? states,
  Map<String, List<String>>? openers,
  Map<String, List<String>>? closers,
  List<Map<String, Object?>>? bands,
}) {
  final indexed = <String, Set<String>>{
    for (final e in (states ?? const {}).entries) e.key: {...e.value},
  };
  void scan(Object? node) {
    if (node is! Map) return;
    final nid = node['id'] as String?;
    final st = node['states'] as Map?;
    if (nid != null && st != null) {
      for (final k in st.keys) {
        (indexed[k as String] ??= <String>{}).add(nid);
      }
    }
    for (final child in (node['children'] as List? ?? const [])) {
      scan(child);
    }
  }

  scan(root);
  return Page.fromJson(
    {
      'viewport': {'width': width, 'height': height},
      'fonts': const <Object>[],
      if (bands != null) 'bands': bands,
      if (indexed.isNotEmpty) 'stateIndex': {for (final e in indexed.entries) e.key: e.value.toList()},
      if (openers != null && openers.isNotEmpty) 'openers': openers,
      if (closers != null && closers.isNotEmpty) 'closers': closers,
      'root': root,
    },
    id: id,
    resources: const PageResources(fonts: []),
  );
}

/// Generates an SVG with 14 repeated `<rect>`/`<circle>` primitives so
/// `_factorSvgLoops` compresses it into `final vectorSvg... = [for (...) ...].join();`
/// unless `_findConstReferencedIds` detects a `const` reference.
String _loopCompressibleSvg(String colorHex, int offset, {bool circles = false}) {
  final shapes = [
    for (var i = 0; i < 14; i++)
      circles
          ? '<circle cx="${2 + i * 2 + offset}" cy="12" r="1.5" fill="$colorHex"/>'
          : '<rect x="${2 + i * 2 + offset}" y="2" width="1.5" height="20" rx="0.5" fill="$colorHex"/>',
  ].join();
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 24">$shapes</svg>';
}

/// Bug 1 synthetic repro: repeated `<details>` disclosures whose body contains
/// discrete widget-valued `context.state` transitions for an inner `:hover`
/// owner (and mixed disclosure + hover state) so `_lowerLocalDisclosures`
/// exercises `replaceDisInExpr` + `walkReplacedDiscrete` without recursing.
Page _makeBug1DisclosureHoverPage() {
  final openers = <String, List<String>>{};
  final closers = <String, List<String>>{};

  Map<String, Object?> makeDisclosure(int idx, String title) {
    final did = 'd$idx';
    final sid = 's$idx';
    final bid = 'b$idx';
    openers['$did:open'] = [sid];
    closers['$did:open'] = [sid];
    return _el(
      'details',
      id: did,
      component: const {'name': 'OpsCard', 'props': <String, Object?>{}},
      style: const {
        'display': 'flex',
        'flex-direction': 'column',
        'row-gap': '8px',
        'padding-top': '12px',
        'padding-bottom': '12px',
        'padding-left': '12px',
        'padding-right': '12px',
        'background-color': 'rgb(255, 255, 255)',
      },
      states: {
        '$did:open': {
          'attrs': {'open': ''},
        },
      },
      kids: [
        _el(
          'summary',
          id: sid,
          style: const {'display': 'block', 'cursor': 'pointer'},
          text: const {'font-size': '14px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'},
          kids: [title],
        ),
        _el(
          'div',
          id: '${did}_body',
          style: const {'display': 'none'},
          states: {
            '$did:open': {
              'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px', 'align-items': 'center'},
            },
          },
          kids: [
            _el(
              'button',
              id: bid,
              style: const {
                'display': 'block',
                'padding-top': '6px',
                'padding-bottom': '6px',
                'padding-left': '10px',
                'padding-right': '10px',
                'background-color': 'rgb(241, 245, 249)',
              },
              text: const {'font-size': '13px', 'color': 'rgb(15, 23, 42)'},
              states: {
                // Discrete shape change (block -> flex + extra child/display toggle)
                // on a non-disclosure owner inside the disclosure body.
                '$bid:hover': {
                  'style': {
                    'display': 'flex',
                    'flex-direction': 'row',
                    'align-items': 'center',
                    'background-color': 'rgb(226, 232, 240)',
                  },
                },
              },
              kids: [
                _el(
                  'span',
                  id: '${bid}_dot',
                  style: const {'display': 'none', 'width': '6px', 'height': '6px', 'background-color': 'rgb(37, 99, 235)'},
                  states: {
                    '$bid:hover': {
                      'style': {'display': 'block'},
                    },
                  },
                ),
                _el(
                  'span',
                  id: '${bid}_lbl',
                  style: const {'display': 'block'},
                  kids: ['Inspect $title'],
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  return _makePage(
    _el(
      'div',
      id: 'root',
      style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'width': '480px'},
      kids: [
        makeDisclosure(1, 'Queues'),
        makeDisclosure(2, 'Incidents'),
      ],
    ),
    id: 'bug1_disclosure_hover',
    openers: openers,
    closers: closers,
  );
}

/// Bug 2 synthetic repro:
/// - 2-card row folded into an INLINE `const <({String iconSvg, String text})>[...]`
///   list (directly exercising `pendingConst` + `skipTypeArgs` on Dart 3 named
///   record type arguments),
/// - 4-card row hoisted into a top-level `const _cards = <({String iconSvg, String text})>[...]`,
/// - plus a standalone loop-compressible SVG outside any `const` context.
Page _makeBug2ConstRecordSvgPage() {
  final inlineCards = [
    ('One', '#111111', 0),
    ('Two', '#222222', 1),
  ];
  final cards = [
    ('Alpha', '#333333', 2),
    ('Beta', '#444444', 3),
    ('Gamma', '#555555', 4),
    ('Delta', '#666666', 5),
  ];
  return _makePage(
    _el(
      'div',
      id: 'root',
      style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'width': '640px'},
      kids: [
        _el(
          'div',
          id: 'inline_cards',
          style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px'},
          kids: [
            for (final (i, (label, color, off)) in inlineCards.indexed)
              _el(
                'div',
                id: 'icard_$i',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'align-items': 'center',
                  'column-gap': '6px',
                  'width': '120px',
                  'padding-top': '6px',
                  'padding-bottom': '6px',
                  'background-color': 'rgb(241, 245, 249)',
                },
                kids: [
                  _el(
                    'svg',
                    id: 'iico_$i',
                    style: const {'display': 'block', 'width': '32px', 'height': '24px'},
                    svg: _loopCompressibleSvg(color, off),
                  ),
                  _el(
                    'span',
                    id: 'ilbl_$i',
                    style: const {'display': 'block'},
                    text: const {'font-size': '13px', 'color': 'rgb(15, 23, 42)'},
                    kids: [label],
                  ),
                ],
              ),
          ],
        ),
        _el(
          'div',
          id: 'cards',
          style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px'},
          kids: [
            for (final (i, (label, color, off)) in cards.indexed)
              _el(
                'div',
                id: 'card_$i',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'column',
                  'align-items': 'center',
                  'row-gap': '6px',
                  'width': '120px',
                  'padding-top': '8px',
                  'padding-bottom': '8px',
                  'background-color': 'rgb(248, 250, 252)',
                },
                kids: [
                  _el(
                    'svg',
                    id: 'ico_$i',
                    style: const {'display': 'block', 'width': '32px', 'height': '24px'},
                    svg: _loopCompressibleSvg(color, off),
                  ),
                  _el(
                    'span',
                    id: 'lbl_$i',
                    style: const {'display': 'block'},
                    text: const {'font-size': '13px', 'color': 'rgb(15, 23, 42)'},
                    kids: [label],
                  ),
                ],
              ),
          ],
        ),
        // Non-const standalone SVG (inside a hovered container so it isn't in a `const` constructor).
        _el(
          'div',
          id: 'solo_wrap',
          style: const {'display': 'block', 'background-color': 'rgb(255, 255, 255)'},
          states: const {
            'solo_wrap:hover': {
              'style': {'background-color': 'rgb(241, 245, 249)'},
            },
          },
          kids: [
            _el(
              'svg',
              id: 'solo_svg',
              style: const {'display': 'block', 'width': '32px', 'height': '24px'},
              svg: _loopCompressibleSvg('#990000', 6, circles: true),
            ),
          ],
        ),
      ],
    ),
    id: 'bug2_const_record_svg',
  );
}

/// Bug 4 synthetic repro: closed `<details>` whose content panel is wrapped in
/// `Positioned(top: 8, right: 0)` (unbounded width!) so `_closedOrBox` emits
/// `SizedBox(height: 0, child: OverflowBox(..., fit: .deferToChild, child: Offstage(...)))`.
Page _makeBug4PositionedDetailsPage() {
  return _makePage(
    _el(
      'div',
      id: 'root',
      style: const {
        'display': 'block',
        'position': 'relative',
        'width': '400px',
        'height': '260px',
        'background-color': 'rgb(255, 255, 255)',
      },
      kids: [
        _el(
          'details',
          id: 'menu',
          style: const {'display': 'block', 'position': 'relative'},
          states: const {
            'menu:open': {
              'attrs': {'open': ''},
            },
          },
          kids: [
            _el(
              'summary',
              id: 'menu_btn',
              style: const {
                'display': 'inline-flex',
                'align-items': 'center',
                'height': '32px',
                'padding-left': '12px',
                'padding-right': '12px',
                'background-color': 'rgb(241, 245, 249)',
                'cursor': 'pointer',
              },
              text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
              kids: ['More menu'],
            ),
            _el(
              'div',
              id: 'menu_pop',
              style: const {
                'display': 'none',
                'position': 'absolute',
                'top': '40px',
                'right': '0px',
                'padding-top': '8px',
                'padding-bottom': '8px',
                'padding-left': '12px',
                'padding-right': '12px',
                'background-color': 'rgb(15, 23, 42)',
              },
              states: const {
                'menu:open': {
                  'style': {'display': 'block'},
                },
              },
              kids: [
                _el(
                  'span',
                  id: 'menu_item',
                  style: const {'display': 'block'},
                  text: const {'font-size': '13px', 'color': 'rgb(255, 255, 255)'},
                  kids: ['Dropdown action'],
                ),
              ],
            ),
          ],
        ),
      ],
    ),
    id: 'bug4_positioned_details',
    openers: const {'menu:open': ['menu_btn']},
    closers: const {'menu:open': ['menu_btn']},
  );
}

/// Bug 5a synthetic repro: 2 repeated groups of distinct interactive widgets
/// with `:hover` + `:active`, so component factoring extracts 2 private
/// StatefulWidgets that `_collapseHoverPressWidgets` collapses into `_Interact`;
/// [withPointerCursor] toggles whether one widget sets `cursor: pointer`.
Page _makeBug5aInteractPage({required String id, required bool withPointerCursor}) {
  Map<String, Object?> pillA(int i, String label) => _el(
    'div',
    id: 'card_a_$i',
    component: const {'name': 'ActionPillA', 'props': <String, Object?>{}},
    style: {
      'display': 'inline-flex',
      'align-items': 'center',
      'height': '36px',
      'padding-left': '12px',
      'padding-right': '12px',
      'background-color': 'rgb(241, 245, 249)',
      if (withPointerCursor) 'cursor': 'pointer',
    },
    text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
    states: {
      'card_a_$i:hover': {
        'style': {'background-color': 'rgb(226, 232, 240)'},
      },
      'card_a_$i:active': {
        'style': {'background-color': 'rgb(203, 213, 225)'},
      },
    },
    kids: [label],
  );

  Map<String, Object?> pillB(int i, String title, String sub) => _el(
    'div',
    id: 'card_b_$i',
    component: const {'name': 'ActionPillB', 'props': <String, Object?>{}},
    style: const {
      'display': 'flex',
      'flex-direction': 'column',
      'row-gap': '2px',
      'padding-top': '6px',
      'padding-bottom': '6px',
      'padding-left': '14px',
      'padding-right': '14px',
      'background-color': 'rgb(254, 242, 242)',
    },
    text: const {'font-size': '13px', 'color': 'rgb(127, 29, 29)'},
    states: {
      'card_b_$i:hover': {
        'style': {'background-color': 'rgb(254, 226, 226)'},
      },
      'card_b_$i:active': {
        'style': {'background-color': 'rgb(254, 202, 202)'},
      },
    },
    kids: [
      _el('span', id: 'card_b_${i}_t1', style: const {'display': 'block'}, kids: [title]),
      _el('span', id: 'card_b_${i}_t2', style: const {'display': 'block'}, kids: [sub]),
    ],
  );

  Map<String, Object?> pillC(int i, String badge, String label) => _el(
    'div',
    id: 'card_c_$i',
    component: const {'name': 'ActionPillC', 'props': <String, Object?>{}},
    style: const {
      'display': 'flex',
      'flex-direction': 'row',
      'align-items': 'center',
      'column-gap': '6px',
      'padding-top': '4px',
      'padding-bottom': '4px',
      'padding-left': '10px',
      'padding-right': '10px',
      'background-color': 'rgb(236, 253, 245)',
    },
    text: const {'font-size': '12px', 'color': 'rgb(6, 95, 70)'},
    states: {
      'card_c_$i:hover': {
        'style': {'background-color': 'rgb(209, 250, 229)'},
      },
      'card_c_$i:active': {
        'style': {'background-color': 'rgb(167, 243, 208)'},
      },
    },
    kids: [
      _el(
        'span',
        id: 'card_c_${i}_dot',
        style: const {'display': 'block', 'width': '8px', 'height': '8px', 'background-color': 'rgb(16, 185, 129)'},
      ),
      _el('span', id: 'card_c_${i}_b', style: const {'display': 'block'}, kids: [badge]),
      _el('span', id: 'card_c_${i}_l', style: const {'display': 'block'}, kids: [label]),
    ],
  );

  return _makePage(
    _el(
      'div',
      id: 'root',
      style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px', 'width': '720px'},
      kids: [
        pillA(0, 'Save'),
        pillA(1, 'Apply'),
        pillB(0, 'Danger', 'Delete'),
        pillB(1, 'Reset', 'Clear'),
        pillC(0, '1', 'Ready'),
        pillC(1, '2', 'Live'),
      ],
    ),
    id: id,
  );
}

/// Bug 5b(i) synthetic repro: 3 sibling tabs where tab 1 has a distinct active
/// structure and tabs 2 & 3 have `:hover` (generating `Sel.renames` inside a
/// factored tab component, mirroring `dev_29` `_PagerLabel`).
Page _makeBug5bSelRenameTabsPage() {
  Map<String, Object?> tab(int i, String label, {required bool active}) {
    final tid = 'tab_$i';
    return _el(
      'a',
      id: tid,
      attrs: const {'href': '#'},
      style: {
        'display': 'inline-flex',
        'align-items': 'center',
        'column-gap': '6px',
        'height': '34px',
        'padding-left': '12px',
        'padding-right': '12px',
        'background-color': active ? 'rgb(15, 23, 42)' : 'rgb(248, 250, 252)',
      },
      text: {
        'font-size': '13px',
        'font-weight': active ? '600' : '400',
        'color': active ? 'rgb(255, 255, 255)' : 'rgb(71, 85, 105)',
      },
      states: active
          ? null
          : {
              '$tid:hover': {
                'style': {'background-color': 'rgb(226, 232, 240)'},
                'text': {'color': 'rgb(15, 23, 42)'},
              },
            },
      kids: [
        if (active)
          _el(
            'span',
            id: '${tid}_dot',
            style: const {'display': 'block', 'width': '6px', 'height': '6px', 'background-color': 'rgb(56, 189, 248)'},
          ),
        _el('span', id: '${tid}_lbl', style: const {'display': 'block'}, kids: [label]),
      ],
    );
  }

  return _makePage(
    _el(
      'nav',
      id: 'root',
      style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px', 'width': '480px'},
      kids: [
        tab(1, 'Overview', active: true),
        tab(2, 'Activity', active: false),
        tab(3, 'Settings', active: false),
      ],
    ),
    id: 'bug5b_sel_rename_tabs',
  );
}

/// Bug 5b(ii) synthetic repro: 2 sibling `<details open>` checklist groups,
/// each containing 3 checked checkboxes, mirroring `dev_26` `_ChecklistGroup`.
Page _makeBug5bMultiCheckboxDetailsPage() {
  final openers = <String, List<String>>{};
  final closers = <String, List<String>>{};

  Map<String, Object?> group(int g, String heading, List<String> items) {
    final gid = 'grp_$g';
    final sid = 'sum_$g';
    openers['$gid:open'] = [sid];
    closers['$gid:open'] = [sid];
    return _el(
      'details',
      id: gid,
      attrs: const {'open': ''},
      component: const {'name': 'ChecklistGroup', 'props': <String, Object?>{}},
      style: const {
        'display': 'flex',
        'flex-direction': 'column',
        'row-gap': '8px',
        'padding-top': '10px',
        'padding-bottom': '10px',
        'padding-left': '12px',
        'padding-right': '12px',
        'background-color': 'rgb(255, 255, 255)',
      },
      states: {
        '$gid:not([open])': {
          'attrs': <String, String>{},
        },
      },
      kids: [
        _el(
          'summary',
          id: sid,
          style: const {'display': 'block', 'cursor': 'pointer'},
          text: const {'font-size': '14px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'},
          kids: [heading],
        ),
        _el(
          'div',
          id: '${gid}_list',
          style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '6px'},
          states: {
            '$gid:not([open])': {
              'style': {'display': 'none'},
            },
          },
          kids: [
            for (final (j, label) in items.indexed)
              _el(
                'label',
                id: '${gid}_row_$j',
                style: const {
                  'display': 'flex',
                  'flex-direction': 'row',
                  'align-items': 'center',
                  'column-gap': '8px',
                  'cursor': 'pointer',
                },
                kids: [
                  _el(
                    'input',
                    id: '${gid}_cb_$j',
                    attrs: const {'type': 'checkbox', 'checked': ''},
                    style: const {'display': 'block', 'width': '16px', 'height': '16px'},
                  ),
                  _el(
                    'span',
                    id: '${gid}_txt_$j',
                    style: const {'display': 'block'},
                    text: const {'font-size': '13px', 'color': 'rgb(15, 23, 42)'},
                    states: {
                      '${gid}_cb_$j:not(:checked)': {
                        'text': {'color': 'rgb(148, 163, 184)'},
                      },
                    },
                    kids: [label],
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  return _makePage(
    _el(
      'div',
      id: 'root',
      style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px', 'width': '480px'},
      kids: [
        group(1, 'Documents', ['Passport', 'Boarding pass', 'Insurance']),
        group(2, 'Electronics', ['Charger', 'Adapter', 'Headphones']),
      ],
    ),
    id: 'bug5b_multi_checkbox_details',
    openers: openers,
    closers: closers,
  );
}

void main() {
  group('Wave 8 P0 Reliability, Layout Crash & Analyzer Hygiene', () {
    test('Bug 1: _lowerLocalDisclosures never overflows stack on discrete non-disclosure context.state', () {
      final page = _makeBug1DisclosureHoverPage();
      final e = Emitter(page, Tokens(), options: _wave8Options);
      e.lower();
      final code = e.render();
      expect(code, contains('class Bug1DisclosureHover'));
      expect(code, contains('Queues'));
      expect(code, contains('Incidents'));
    });

    test('Bug 2: loop-compressible SVGs in const Dart 3 record lists stay const (splitStyles true & false)', () {
      final page = _makeBug2ConstRecordSvgPage();

      // splitStyles: true -> `_styles.dart`
      final tmp = Directory.systemTemp.createTempSync('h2f_w8_bug2_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final emitted = emitPages([page], tmp.path, _wave8Options);
      final stylesCode = File(emitted.files.firstWhere((f) => f.endsWith('_styles.dart'))).readAsStringSync();
      final screenCode = File(emitted.files.firstWhere((f) => f.endsWith('bug2_const_record_svg.dart'))).readAsStringSync();

      // Screen emits BOTH an inline `const <({...})>[...]` and a hoisted
      // `const _cards = <({...})>[...]` Dart 3 named-record list referencing SVGs.
      expect(screenCode, matches(RegExp(r'const\s*<\(\{[^}]*String \w*[Ss]vg\w*[^}]*\}\)>')));
      expect(screenCode, matches(RegExp(r'const\s+_\w+\s*=\s*<\(\{[^}]*String \w*[Ss]vg\w*[^}]*\}\)>')));
      final constRefs = <String>{
        for (final m in RegExp(r'const\s+(?:_\w+\s*=\s*)?<\(\{[^;]*?\]').allMatches(screenCode))
          for (final sm in RegExp(r'styles\.(vectorSvg\w*)').allMatches(m.group(0)!)) sm.group(1)!,
      };
      expect(constRefs.length, greaterThanOrEqualTo(6));
      for (final ref in constRefs) {
        // Every SVG referenced inside `const <({...})>[...]` MUST be `const` (never `final`).
        expect(stylesCode, contains('const $ref ='));
        expect(stylesCode, isNot(contains('final $ref =')));
      }
      // The standalone non-const SVG still compresses via `final` + `[for (...].join()`.
      expect(stylesCode, matches(RegExp(r'final vectorSvg\w* = .*\[for \(')));

      // splitStyles: false -> inline SVG decls in screen file.
      final inlineEmitter = Emitter(
        page,
        Tokens(),
        options: const Options(states: true, plain: true, splitStyles: false, foldRepeats: true),
      )..lower();
      final inlineCode = inlineEmitter.render();
      final inlineRecordMatch = RegExp(r'const\s*<\(\{[^;]*\];').firstMatch(inlineCode);
      if (inlineRecordMatch != null) {
        final inlineSvgs = RegExp(r'\b(_svg\d+)\b').allMatches(inlineRecordMatch.group(0)!).map((m) => m.group(1)!).toSet();
        for (final name in inlineSvgs) {
          expect(inlineCode, contains('const $name ='));
          expect(inlineCode, isNot(contains('final $name =')));
        }
      }

      // Non-const base64 `_imageN` must report `k == false` in `Image.memory`.
      const onePxPng =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
      final imgPage = _makePage(
        _el(
          'div',
          id: 'root',
          style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px', 'width': '300px'},
          kids: [
            for (var i = 0; i < 3; i++)
              _el(
                'img',
                id: 'img_$i',
                attrs: const {'src': onePxPng},
                style: const {'display': 'block', 'width': '24px', 'height': '24px'},
              ),
          ],
        ),
        id: 'bug2_base64_img',
      );
      final imgCode = (Emitter(imgPage, Tokens(), options: const Options(plain: true, foldRepeats: true))..lower()).render();
      expect(imgCode, contains('Image.memory('));
      expect(imgCode, isNot(contains('const Image.memory(')));
    });

    test('Bug 3: never hoists !-guarded shared Refs or structural duplicates above Sel/Pick', () {
      final page = _makePage(_el('div', id: 'r', kids: const []), id: 'bug3_hoist_guard');

      // Case A: Shared Ref (>= 3 widgets) containing `Text(text!)` inside ONE arm of `Sel`,
      // duplicated across a responsive `Pick` (exact shape of `dev_25` `_InlineFlexAlt`).
      {
        final tokens = Tokens();
        final em = Emitter(page, tokens, options: const Options(plain: true, states: false));
        final f = Lit('false');
        final t = Lit("'hello'");
        final sharedBangRef = Ref(
          Call(
            'AnimatedDefaultTextStyle',
            named: {
              'style': const Lit('TextStyle(fontSize: 14)'),
              'duration': const Lit('Duration(milliseconds: 150)'),
              'child': Call(
                'Padding',
                named: {
                  'padding': const Lit('EdgeInsets.all(4)'),
                  'child': Call('Text', pos: [t]),
                },
              ),
            },
            ctorConst: false,
          ),
          hint: 'animateddefaulttextstyle',
          forced: false,
        );
        final sharedSafeRef = Ref(
          Call(
            'Padding',
            named: {
              'padding': const Lit('EdgeInsets.all(2)'),
              'child': Call(
                'DecoratedBox',
                named: {
                  'decoration': const Lit('BoxDecoration()'),
                  'child': Call('SizedBox', named: {'width': const Lit('12'), 'height': const Lit('12')}),
                },
              ),
            },
            ctorConst: false,
          ),
          hint: 'safeBadge',
          forced: false,
        );
        final body = Sel(
          'alt',
          f,
          Call(
            'Row',
            named: {
              'children': ListX([sharedSafeRef, sharedSafeRef]),
            },
          ),
          Pick(
            [
              (0, sharedBangRef),
              (1024, Call('Flexible', named: {'child': sharedBangRef})),
            ],
            tokens,
          ),
        );
        final res = em.inlineAndPruneDefsForTest(
          root: Call(
            'Column',
            named: {
              'children': ListX([
                Call('_InlineFlexAlt', named: {'alt': const Lit('true'), 'text': const Lit('null')}),
                Call('_InlineFlexAlt', named: {'alt': const Lit('false'), 'text': const Lit("'hello'")}),
              ]),
            },
          ),
          defs: [
            (
              name: '_InlineFlexAlt',
              params: [('alt', 'bool'), ('text', 'String?')],
              recordFields: const {},
              body: body,
              subst: {f: const Param('alt'), t: Then(const Param('text'), '!')},
            ),
          ],
        );
        final defSrc = res.defs['_InlineFlexAlt']!;
        // The `!`-bearing expression MUST NOT appear before `return alt ?` (must stay inside `!alt` arm).
        final returnIdx = defSrc.indexOf('return ');
        expect(returnIdx, greaterThan(0));
        final prologue = defSrc.substring(0, returnIdx);
        expect(prologue, isNot(contains('text!')));
        expect(defSrc.substring(returnIdx), contains('Text(text!)'));
        // Non-`-!` shared ref still hoists cleanly.
        expect(prologue, contains('safebadge'));
      }

      // Case B: Structurally duplicate widget call (>110 chars) containing `text!` inside `Sel`.
      {
        final tokens = Tokens();
        final em = Emitter(page, tokens, options: const Options(plain: true, states: false));
        final f = Lit('false');
        Call makeLongCall() => Call(
          'Container',
          named: {
            'padding': const Lit('EdgeInsets.symmetric(horizontal: 16, vertical: 12)'),
            'alignment': const Lit('Alignment.centerLeft'),
            'child': Call(
              'Text',
              pos: [Then(const Param('text'), '!')],
              named: {'maxLines': const Lit('2'), 'overflow': const Lit('TextOverflow.ellipsis')},
            ),
          },
          ctorConst: false,
        );
        final body = Sel(
          'alt',
          f,
          Call('SizedBox'),
          Pick(
            [
              (0, makeLongCall()),
              (1024, Call('Flexible', named: {'child': makeLongCall()})),
            ],
            tokens,
          ),
        );
        final res = em.inlineAndPruneDefsForTest(
          root: Call(
            'Column',
            named: {
              'children': ListX([
                Call('_StructDupAlt', named: {'alt': const Lit('true'), 'text': const Lit('null')}),
                Call('_StructDupAlt', named: {'alt': const Lit('false'), 'text': const Lit("'hello'")}),
              ]),
            },
          ),
          defs: [
            (
              name: '_StructDupAlt',
              params: [('alt', 'bool'), ('text', 'String?')],
              recordFields: const {},
              body: body,
              subst: {f: const Param('alt')},
            ),
          ],
        );
        final defSrc = res.defs['_StructDupAlt']!;
        final returnIdx = defSrc.indexOf('return ');
        expect(returnIdx, greaterThan(0));
        expect(defSrc.substring(0, returnIdx), isNot(contains('text!')));
        expect(defSrc.substring(returnIdx), contains('Text(text!,'));
      }

      // Case C: Shared Ref with `text!` guarded ONLY by a multi-run `Pick` arm.
      {
        final tokens = Tokens();
        final em = Emitter(page, tokens, options: const Options(plain: true, states: false));
        final t = Lit("'ok'");
        final wideRef = Ref(
          Call(
            'Padding',
            named: {
              'padding': const Lit('EdgeInsets.all(8)'),
              'child': Call(
                'DecoratedBox',
                named: {
                  'decoration': const Lit('BoxDecoration()'),
                  'child': Call('Text', pos: [t]),
                },
              ),
            },
            ctorConst: false,
          ),
          hint: 'wideLabel',
          forced: false,
        );
        final body = Pick(
          [
            (0, Call('SizedBox')),
            (
              640,
              Call(
                'Row',
                named: {
                  'children': ListX([wideRef, wideRef]),
                },
              ),
            ),
          ],
          tokens,
        );
        final res = em.inlineAndPruneDefsForTest(
          root: Call('_PickGuard', named: {'text': const Lit('null')}),
          defs: [
            (
              name: '_PickGuard',
              params: [('text', 'String?')],
              recordFields: const {},
              body: body,
              subst: {t: Then(const Param('text'), '!')},
            ),
          ],
        );
        final defSrc = res.defs['_PickGuard']!;
        final returnIdx = defSrc.indexOf('return ');
        expect(returnIdx, greaterThan(0));
        expect(defSrc.substring(0, returnIdx), isNot(contains('text!')));
      }
    });

    test('Bug 4: OverflowBox on closed Positioned <details> emits fit: .deferToChild (and preserves referenceOnly)', () {
      final page = _makeBug4PositionedDetailsPage();
      final normalCode = (Emitter(page, Tokens(), options: _wave8Options)..lower()).render();
      expect(normalCode, contains('OverflowBox('));
      expect(normalCode, contains('fit: .deferToChild'));

      final refCode = (Emitter(
        page,
        Tokens(),
        options: const Options(states: true, plain: true, referenceOnly: true),
      )..lower())
          .render();
      expect(refCode, isNot(contains('fit: .deferToChild')));
    });

    test('Bug 5a: _Interact omits unused cursor parameter when no call passes cursor, keeps it when used', () {
      const legacyWave8 = Options(
        states: true,
        plain: true,
        fillFrame: true,
        sourceShapeOnly: true,
        splitStyles: true,
        webLinks: true,
        foldRepeats: true,
        useCssBoxRuntime: false,
      );
      final noCursorCode = (Emitter(
        _makeBug5aInteractPage(id: 'bug5a_no_cursor', withPointerCursor: false),
        Tokens(),
        options: legacyWave8,
      )..lower())
          .render();
      expect(noCursorCode, contains('class _Interact extends StatefulWidget'));
      expect(noCursorCode, contains('const _Interact({required this.builder});'));
      expect(noCursorCode, isNot(contains('final MouseCursor cursor;')));

      final withCursorCode = (Emitter(
        _makeBug5aInteractPage(id: 'bug5a_with_cursor', withPointerCursor: true),
        Tokens(),
        options: legacyWave8,
      )..lower())
          .render();
      expect(withCursorCode, contains('class _Interact extends StatefulWidget'));
      expect(withCursorCode, contains('const _Interact({this.cursor = MouseCursor.defer, required this.builder});'));
      expect(withCursorCode, contains('final MouseCursor cursor;'));
      expect(withCursorCode, contains('cursor: widget.cursor,'));

      // Default css_box runtime uses Interact from package:css_box/runtime.dart without duplicating _Interact.
      final runtimeCode = (Emitter(
        _makeBug5aInteractPage(id: 'bug5a_runtime', withPointerCursor: false),
        Tokens(),
        options: _wave8Options,
      )..lower())
          .render();
      expect(runtimeCode, contains("import 'package:css_box/runtime.dart';"));
      expect(runtimeCode, contains('Interact('));
      expect(runtimeCode, isNot(contains('class _Interact')));

      // referenceOnly stays untouched.
      final refCode = (Emitter(
        _makeBug5aInteractPage(id: 'bug5a_ref', withPointerCursor: false),
        Tokens(),
        options: const Options(states: true, plain: true, referenceOnly: true, useCssBoxRuntime: false),
      )..lower())
          .render();
      if (refCode.contains('class _Interact extends StatefulWidget')) {
        expect(refCode, contains('this.cursor = MouseCursor.defer'));
      }
    });

    test('Bug 5b: Sel.renames tabs avoid phantom _hovered2/_hovered3 and multi-checkbox <details> avoids dead _checked', () {
      final tabsCode = (Emitter(_makeBug5bSelRenameTabsPage(), Tokens(), options: _wave8Options)..lower()).render();
      expect(tabsCode, isNot(contains('_hovered2')));
      expect(tabsCode, isNot(contains('_hovered3')));

      final checklistCode = (Emitter(_makeBug5bMultiCheckboxDetailsPage(), Tokens(), options: _wave8Options)..lower()).render();
      // Every mutable `var _... =` state field MUST be mutated somewhere (zero `prefer_final_fields`).
      for (final m in RegExp(r'\bvar\s+(_\w+)\s*=').allMatches(checklistCode)) {
        final field = m.group(1)!;
        expect(
          RegExp('\\b${RegExp.escape(field)}\\s*=(?!=)').allMatches(checklistCode).length,
          greaterThanOrEqualTo(2),
          reason: 'State field $field was declared mutable `var` but never reassigned in:\n$checklistCode',
        );
      }
    });

    test('End-to-end Flutter verify: zero analyzer issues (--fatal-infos --fatal-warnings) & zero runtime/layout crashes', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w8_e2e_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      final pages = [
        _makeBug1DisclosureHoverPage(),
        _makeBug2ConstRecordSvgPage(),
        _makeBug4PositionedDetailsPage(),
        // Keep only ONE `_Interact` screen in `writePackage` so `_Interact` stays
        // private (not promoted to public `Interact`) and is strictly checked for
        // `unused_element_parameter`.
        _makeBug5aInteractPage(id: 'bug5a_no_cursor', withPointerCursor: false),
        _makeBug5bSelRenameTabsPage(),
        _makeBug5bMultiCheckboxDetailsPage(),
      ];

      writePackage(pages, tmp.path, name: 'w8_p0_pkg', options: _wave8Options);

      // Emit `bug5a_with_cursor` standalone so its private `_Interact` (with
      // `this.cursor = MouseCursor.defer`) is also strictly analyzed & pumped.
      final withCursorEmitter = Emitter(
        _makeBug5aInteractPage(id: 'bug5a_with_cursor', withPointerCursor: true),
        Tokens(),
        options: const Options(states: true, plain: true, fillFrame: true, sourceShapeOnly: true, foldRepeats: true),
      )..lower();
      File('${tmp.path}/lib/src/bug5a_with_cursor.dart').writeAsStringSync(withCursorEmitter.render());

      // Also emit a live Bug 3 widget file exercising `_renderWithHoistedLocals`
      // on a Sel-guarded `Text(text!)` inside a Pick, then verify both `alt: true`
      // (`text: null`) and `alt: false` (`text: 'Visible'`) at runtime!
      final bug3Tokens = Tokens();
      final bug3Page = _makePage(_el('div', id: 'r', kids: const []), id: 'bug3_live');
      final bug3Em = Emitter(bug3Page, bug3Tokens, options: const Options(plain: true, states: false));
      final f = Lit('false');
      final t = Lit("'Visible'");
      final sharedBangRef = Ref(
        Call(
          'AnimatedDefaultTextStyle',
          named: {
            'style': const Lit('TextStyle(fontSize: 14, color: Color(0xFF0F172A))'),
            'duration': const Lit('Duration(milliseconds: 150)'),
            'child': Call(
              'Padding',
              named: {
                'padding': const Lit('EdgeInsets.all(4)'),
                'child': Call('Text', pos: [t]),
              },
            ),
          },
          ctorConst: false,
        ),
        hint: 'animateddefaulttextstyle',
        forced: false,
      );
      final bug3Res = bug3Em.inlineAndPruneDefsForTest(
        root: Call(
          'Column',
          named: {
            'children': ListX([
              Call('_InlineFlexAlt', named: {'alt': const Lit('true'), 'text': const Lit('null')}),
              Call('_InlineFlexAlt', named: {'alt': const Lit('false'), 'text': const Lit("'Visible'")}),
            ]),
          },
        ),
        defs: [
          (
            name: '_InlineFlexAlt',
            params: [('alt', 'bool'), ('text', 'String?')],
            recordFields: const {},
            body: Sel(
              'alt',
              f,
              Call('SizedBox', named: {'width': const Lit('16'), 'height': const Lit('16')}),
              Pick(
                [
                  (0, sharedBangRef),
                  (1024, Call('Flexible', named: {'child': sharedBangRef})),
                ],
                bug3Tokens,
              ),
            ),
            subst: {f: const Param('alt'), t: Then(const Param('text'), '!')},
          ),
        ],
      );
      File('${tmp.path}/lib/src/bug3_live.dart').writeAsStringSync('''
import 'package:flutter/widgets.dart';

const lg = 1024.0;

extension _CtxWidth on BuildContext {
  double get w => MediaQuery.sizeOf(this).width;
}

class Bug3Live extends StatelessWidget {
  const Bug3Live({super.key});

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        _InlineFlexAlt(alt: true, text: null),
        _InlineFlexAlt(alt: false, text: 'Visible'),
      ],
    );
  }
}

${bug3Res.defs['_InlineFlexAlt']!}
''');

      final pubOffline = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: tmp.path);
      final pub = pubOffline.exitCode == 0
          ? pubOffline
          : Process.runSync(_flutter, ['pub', 'get'], workingDirectory: tmp.path);
      expect(pub.exitCode, 0, reason: 'flutter pub get failed:\n${pub.stdout}\n${pub.stderr}');

      final analyze = Process.runSync(
        _flutter,
        ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
        workingDirectory: tmp.path,
      );
      expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');

      final testFile = File('${tmp.path}/test/w8_p0_runtime_test.dart')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('''
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:w8_p0_pkg/src/bug3_live.dart';
import 'package:w8_p0_pkg/src/bug5a_with_cursor.dart';
import 'package:w8_p0_pkg/w8_p0_pkg.dart';

Widget _wrap(Widget child, {Size size = const Size(1280, 900)}) => MediaQuery(
  data: MediaQueryData(size: size),
  child: Directionality(textDirection: TextDirection.ltr, child: child),
);

void main() {
  testWidgets('Bug 1: disclosure with inner discrete hover mounts and toggles cleanly', (tester) async {
    await tester.pumpWidget(_wrap(const Bug1DisclosureHover()));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Queues'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Inspect Queues'), findsOneWidget);
  });

  testWidgets('Bug 2: const record SVG screen mounts cleanly', (tester) async {
    await tester.pumpWidget(_wrap(const Bug2ConstRecordSvg()));
    expect(tester.takeException(), isNull);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Delta'), findsOneWidget);
  });

  testWidgets('Bug 3: Sel-guarded Text(text!) never throws Null check operator when alt is true', (tester) async {
    for (final size in [const Size(390, 844), const Size(1280, 900)]) {
      await tester.pumpWidget(_wrap(const Bug3Live(), size: size));
      expect(tester.takeException(), isNull);
      expect(find.text('Visible'), findsOneWidget);
    }
  });

  testWidgets('Bug 4: Positioned(right: 0) closed <details> lays out with zero RenderConstrainedOverflowBox error', (tester) async {
    await tester.pumpWidget(_wrap(const Bug4PositionedDetails()));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('More menu'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Dropdown action'), findsOneWidget);
    await tester.tap(find.text('More menu'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bug 5a: _Interact without and with cursor both mount cleanly', (tester) async {
    await tester.pumpWidget(_wrap(const Bug5aNoCursor()));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(_wrap(const Bug5aWithCursor()));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bug 5b: Sel.renames tabs hover cleanly and multi-checkbox <details> toggles cleanly', (tester) async {
    await tester.pumpWidget(_wrap(const Bug5bSelRenameTabs()));
    expect(tester.takeException(), isNull);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.text('Activity')));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await gesture.moveTo(tester.getCenter(find.text('Settings')));
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(_wrap(const Bug5bMultiCheckboxDetails()));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Passport'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Charger'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
''');

      final testRes = Process.runSync(_flutter, ['test', testFile.path], workingDirectory: tmp.path);
      expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
    });
  });
}
