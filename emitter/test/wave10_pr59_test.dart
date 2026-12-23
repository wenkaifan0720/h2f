/// Regression tests for Wave 10 (Round 3) PR #59:
/// 1. Preserve `IntrinsicWidth` on `Text(..., softWrap: false)`.
/// 2. `min-width: max-content` / `width: max-content` + horizontal `overflow-x: auto` scroller & unbounded-flex safety.
/// 3. Tailwind v4 `z-index: calc(-10)` & `min`/`max`/`clamp` integer evaluation.
/// 4. `narrowGridKeepWords` walking through `display: block` / `flow-root` grid items.
/// 5. Live `vw`/`vh` in `_transform`, `position: relative`, `position: sticky`, `positioned.dart`, and inline relative spans.
/// 6. Vector checkmark (`CustomPaint`) in `HtmlCheckbox` / `HtmlSelect` (zero `'✓'` `Text`).
/// 7. Table `rowspan="0"`, oversized `rowspan` clamping per row group, and `table-layout: fixed` non-first-row widths.
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/form_controls.dart';
import 'package:test/test.dart';

const _plain = Options(
  plain: true,
  states: true,
  verifyIr: true,
);

const _ref = Options(
  referenceOnly: true,
  verifyIr: true,
);

Map<String, Object?> _el(
  String tag,
  String id, {
  Map<String, String>? style,
  Map<String, String>? text,
  Map<String, String>? attrs,
  List<Object>? kids,
}) => {
  'id': id,
  'tag': tag,
  'style': {'display': 'block', ...?style},
  if (text != null) 'text': text,
  if (attrs != null) 'attrs': attrs,
  if (kids != null)
    'children': [
      for (final k in kids) k is String ? {'text': k} : k,
    ],
};

Page _page(String id, Map<String, Object?> root, {int width = 390, int height = 844}) => Page.fromJson(
  {
    'viewport': {'width': width, 'height': height},
    'fonts': const <Object>[],
    'root': root,
  },
  id: id,
);

String _emitCode(Page page, {Options options = _plain}) {
  final dir = Directory.systemTemp.createTempSync('h2f_w10_pr59_');
  try {
    emitPages([page], dir.path, options);
    return File('${dir.path}/${page.id}.dart').readAsStringSync();
  } finally {
    dir.deleteSync(recursive: true);
  }
}

void main() {
  group('1. Preserve IntrinsicWidth on Text(..., softWrap: false)', () {
    test('keeps IntrinsicWidth around multi-word softWrap: false Text inside FlexLine / inner Row', () {
      final page = _page(
        'nowrap_intrinsic',
        _el(
          'div',
          'root',
          style: const {'width': '360px'},
          kids: [
            _el(
              'div',
              'outer',
              style: const {'display': 'flex', 'flex-direction': 'row', 'flex-wrap': 'wrap', 'column-gap': '12px'},
              kids: [
                _el(
                  'div',
                  'inner_row',
                  style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
                  kids: [
                    _el(
                      'span',
                      'badge',
                      style: const {'display': 'block', 'flex-shrink': '0'},
                      text: const {'white-space': 'nowrap', 'font-size': '14px', 'line-height': '20px'},
                      kids: ['Book Express Ride'],
                    ),
                    _el(
                      'span',
                      'price',
                      style: const {'display': 'block', 'flex-shrink': '0'},
                      text: const {'white-space': 'nowrap', 'font-size': '14px', 'line-height': '20px'},
                      kids: ['Est. 4 min'],
                    ),
                  ],
                ),
                _el(
                  'div',
                  'other',
                  style: const {'display': 'block', 'flex-grow': '1'},
                  text: const {'font-size': '14px', 'line-height': '20px'},
                  kids: ['Secondary description that can wrap onto multiple lines'],
                ),
              ],
            ),
          ],
        ),
      );

      final code = _emitCode(page);
      expect(code, contains('FlexLine('));
      expect(code, contains('IntrinsicWidth('));
      expect(code, contains('softWrap: false'));
      expect(
        RegExp(r'IntrinsicWidth\(\s*child:\s*(?:const\s+)?Text\([\s\S]*?softWrap:\s*false').hasMatch(code),
        isTrue,
        reason: 'Expected IntrinsicWidth to remain around softWrap: false Text:\n$code',
      );
    });
  });

  group('2. max-content width/min-width & horizontal overflow-x: auto scrollers', () {
    test('width: max-content inside overflow-x: auto wraps with Spill in reference mode and SingleChildScrollView in plain mode', () {
      final page = _page(
        'width_max_content_scroll',
        _el(
          'div',
          'root',
          style: const {'width': '360px'},
          kids: [
            _el(
              'div',
              'scroller',
              style: const {'display': 'block', 'overflow-x': 'auto', 'width': '100%'},
              kids: [
                _el(
                  'div',
                  'track',
                  style: const {'display': 'flex', 'width': 'max-content', 'column-gap': '12px'},
                  kids: [
                    for (var i = 0; i < 6; i++)
                      _el(
                        'div',
                        'chip$i',
                        style: const {'display': 'block', 'padding-left': '12px', 'padding-right': '12px'},
                        text: const {'font-size': '14px', 'line-height': '20px'},
                        kids: ['Category Item $i'],
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final refCode = _emitCode(page, options: _ref);
      expect(refCode, contains('ScrollBox('));
      expect(refCode, contains('Spill('));
      expect(refCode, contains('IntrinsicWidth('));

      final plainCode = _emitCode(page, options: _plain);
      expect(plainCode, contains('SingleChildScrollView('));
      expect(plainCode, contains('scrollDirection:'));
      expect(plainCode, isNot(contains('ScrollBox(')));
    });

    test('block min-width: max-content ticker row lowers to native horizontal SingleChildScrollView when no container fill needed', () {
      final page = _page(
        'block_min_width_max_content',
        _el(
          'div',
          'root',
          style: const {'width': '360px'},
          kids: [
            _el(
              'div',
              'scroller',
              style: const {'display': 'block', 'overflow-x': 'auto', 'padding-left': '16px', 'padding-right': '16px'},
              kids: [
                _el(
                  'div',
                  'ticker',
                  style: const {'display': 'flex', 'min-width': 'max-content', 'align-items': 'center', 'column-gap': '20px'},
                  kids: [
                    for (var i = 0; i < 6; i++)
                      _el(
                        'span',
                        't$i',
                        style: const {'display': 'inline-flex', 'align-items': 'center'},
                        text: const {'font-size': '11px', 'line-height': '16px'},
                        kids: ['DISTRICT $i LIVE UPDATE'],
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final refCode = _emitCode(page, options: _ref);
      expect(refCode, contains('Spill('));
      expect(refCode, contains('fill: true'));

      final plainCode = _emitCode(page, options: _plain);
      expect(plainCode, contains('SingleChildScrollView('));
      expect(plainCode, contains('.horizontal'));
      expect(plainCode, isNot(contains('ScrollBox(')));
    });

    test('block min-width: max-content with background and space-between keeps ScrollBox + Spill(fill: true)', () {
      final page = _page(
        'block_min_width_fill_preserved',
        _el(
          'div',
          'root',
          style: const {'width': '360px'},
          kids: [
            _el(
              'div',
              'scroller',
              style: const {'display': 'block', 'overflow-x': 'auto'},
              kids: [
                _el(
                  'div',
                  'bar',
                  style: const {
                    'display': 'flex',
                    'min-width': 'max-content',
                    'justify-content': 'space-between',
                    'background-color': 'rgb(20, 30, 40)',
                  },
                  kids: [
                    _el('div', 'a', text: const {'font-size': '14px'}, kids: ['Left']),
                    _el('div', 'b', text: const {'font-size': '14px'}, kids: ['Right']),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final plainCode = _emitCode(page, options: _plain);
      expect(plainCode, contains('ScrollBox('));
      expect(plainCode, contains('Spill('));
      expect(plainCode, contains('fill: true'));
    });

    test('inline-flex min-width: max-content inside overflow-x: auto uses Spill+IntrinsicWidth in ref and SingleChildScrollView in plain', () {
      final page = _page(
        'inline_flex_min_width_max_content',
        _el(
          'div',
          'root',
          style: const {'width': '360px'},
          kids: [
            _el(
              'nav',
              'nav',
              style: const {'display': 'block', 'width': '100%', 'overflow-x': 'auto'},
              kids: [
                _el(
                  'div',
                  'tabs',
                  style: const {
                    'display': 'inline-flex',
                    'min-width': 'max-content',
                    'align-items': 'center',
                    'column-gap': '4px',
                    'background-color': 'rgb(240, 242, 249)',
                  },
                  kids: [
                    for (var i = 0; i < 5; i++)
                      _el(
                        'button',
                        'b$i',
                        style: const {'display': 'inline-flex', 'padding-left': '12px', 'padding-right': '12px'},
                        text: const {'font-size': '12px', 'line-height': '18px'},
                        kids: ['Tab Specimen $i'],
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final refCode = _emitCode(page, options: _ref);
      expect(refCode, contains('Spill('));
      expect(refCode, contains('IntrinsicWidth('));

      final plainCode = _emitCode(page, options: _plain);
      expect(plainCode, contains('SingleChildScrollView('));
      expect(plainCode, contains('.horizontal'));
    });

    test('safety invariant: min-width: max-content with flex-grow child passes IR verification cleanly (no unbounded Expanded crash)', () {
      final page = _page(
        'min_width_max_content_expanded_safe',
        _el(
          'div',
          'root',
          style: const {'width': '360px'},
          kids: [
            _el(
              'div',
              'scroller',
              style: const {'display': 'block', 'overflow-x': 'auto'},
              kids: [
                _el(
                  'div',
                  'row',
                  style: const {'display': 'flex', 'min-width': 'max-content'},
                  kids: [
                    _el('div', 'a', style: const {'flex-grow': '1'}, text: const {'font-size': '14px'}, kids: ['Grow A']),
                    _el('div', 'b', style: const {'width': '200px'}, text: const {'font-size': '14px'}, kids: ['Fixed B']),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      // Must emit without throwing IrInvariantError (verifyIr: true).
      final plainCode = _emitCode(page, options: _plain);
      expect(plainCode, isNot(contains('scrollDirection:')));
      expect(plainCode, contains('ScrollBox(horizontal: true'));
      // Never wrap a bare Row with Expanded directly in Spill without IntrinsicWidth:
      // PR #60 cleanly lowers growing min-width: max-content rows to FlexLine (which handles
      // unbounded maxWidth safely), so there must be zero Expanded/Row crash hazard.
      expect(plainCode, contains('Spill('));
      expect(plainCode, anyOf(contains('FlexLine('), contains('IntrinsicWidth(')));
      expect(plainCode, isNot(contains('Expanded(')));
    });

    test('width: max-content with explicit max-width does not emit Spill', () {
      final page = _page(
        'max_content_with_max_width',
        _el(
          'div',
          'root',
          style: const {'width': '360px'},
          kids: [
            _el(
              'div',
              'scroller',
              style: const {'display': 'block', 'overflow-x': 'auto'},
              kids: [
                _el(
                  'div',
                  'capped',
                  style: const {'display': 'flex', 'width': 'max-content', 'max-width': '240px'},
                  kids: [
                    _el('div', 'a', text: const {'font-size': '14px'}, kids: ['Hello world']),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final code = _emitCode(page, options: _plain);
      expect(code, isNot(contains('Spill(')));
    });
  });

  group('3. Tailwind v4 z-index: calc(-10) & math functions', () {
    test('negative z-index calc(-10) paints behind normal-flow sibling while positive calc(10) paints on top', () {
      final page = _page(
        'z_index_calc',
        _el(
          'div',
          'root',
          style: const {'position': 'relative', 'width': '320px', 'height': '200px'},
          kids: [
            _el(
              'div',
              'flow_text',
              style: const {'display': 'block'},
              text: const {'font-size': '16px'},
              kids: ['FOREGROUND_HEADLINE'],
            ),
            _el(
              'div',
              'bg_layer',
              style: const {
                'position': 'absolute',
                'top': '0px',
                'left': '0px',
                'width': '200px',
                'height': '100px',
                'z-index': 'calc(-10)',
                'background-color': 'rgb(255, 0, 0)',
              },
              kids: ['BEHIND_BACKDROP'],
            ),
            _el(
              'div',
              'bg_layer2',
              style: const {
                'position': 'absolute',
                'top': '0px',
                'left': '0px',
                'width': '100px',
                'height': '50px',
                'z-index': 'min(-5, 2)',
                'background-color': 'rgb(0, 255, 0)',
              },
              kids: ['BEHIND_MIN'],
            ),
            _el(
              'div',
              'fg_layer',
              style: const {
                'position': 'absolute',
                'top': '0px',
                'left': '0px',
                'width': '80px',
                'height': '40px',
                'z-index': 'clamp(1, 2 * 5, 20)',
                'background-color': 'rgb(0, 0, 255)',
              },
              kids: ['FRONT_BADGE'],
            ),
          ],
        ),
      );

      final code = _emitCode(page);
      final idxBg = code.indexOf('BEHIND_BACKDROP');
      final idxMin = code.indexOf('BEHIND_MIN');
      final idxFlow = code.indexOf('FOREGROUND_HEADLINE');
      final idxFront = code.indexOf('FRONT_BADGE');
      expect(idxBg, greaterThan(-1));
      expect(idxMin, greaterThan(-1));
      expect(idxFlow, greaterThan(-1));
      expect(idxFront, greaterThan(-1));
      expect(idxBg, lessThan(idxFlow), reason: 'z-index: calc(-10) must paint before flow');
      expect(idxMin, lessThan(idxFlow), reason: 'z-index: min(-5, 2) must paint before flow');
      expect(idxFront, greaterThan(idxFlow), reason: 'z-index: clamp(1, 2 * 5, 20) must paint after flow');
    });
  });

  group('4. narrowGridKeepWords through display: block / flow-root grid items', () {
    test('keeps LineBox(keepWords) on long monospace metric inside block and flow-root grid items', () {
      for (final itemDisplay in const ['block', 'flow-root']) {
        final page = _page(
          'grid_keep_words_${itemDisplay.replaceAll('-', '_')}',
          _el(
            'div',
            'root',
            style: const {'width': '320px'},
            kids: [
              _el(
                'div',
                'grid',
                style: const {
                  'display': 'grid',
                  'grid-template-columns': 'repeat(3, minmax(0px, 1fr))',
                  'column-gap': '12px',
                },
                kids: [
                  _el(
                    'div',
                    'cell1',
                    style: {
                      'display': itemDisplay,
                      'padding-left': '12px',
                      'padding-right': '12px',
                      'border-left-width': '1px',
                      'border-right-width': '1px',
                      'border-left-style': 'solid',
                      'border-right-style': 'solid',
                    },
                    kids: [
                      _el(
                        'span',
                        'val1',
                        style: const {'display': 'block'},
                        text: const {
                          'font-family': 'monospace',
                          'font-size': '18px',
                          'line-height': '24px',
                          'white-space': 'normal',
                          'overflow-wrap': 'normal',
                          'word-break': 'normal',
                        },
                        kids: ['20,000mm'],
                      ),
                    ],
                  ),
                  _el(
                    'div',
                    'cell2',
                    style: {
                      'display': itemDisplay,
                      'padding-left': '12px',
                      'padding-right': '12px',
                      'border-left-width': '1px',
                      'border-right-width': '1px',
                      'border-left-style': 'solid',
                      'border-right-style': 'solid',
                    },
                    kids: [
                      _el(
                        'span',
                        'val2',
                        style: const {'display': 'block'},
                        text: const {
                          'font-family': 'monospace',
                          'font-size': '18px',
                          'line-height': '24px',
                          'white-space': 'normal',
                          'overflow-wrap': 'normal',
                          'word-break': 'normal',
                        },
                        kids: ['04:18:52'],
                      ),
                    ],
                  ),
                  _el(
                    'div',
                    'cell3',
                    style: {'display': itemDisplay},
                    kids: [
                      _el(
                        'span',
                        'val3',
                        style: const {'display': 'block'},
                        text: const {'font-size': '12px', 'line-height': '16px'},
                        kids: ['OK'],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          width: 320,
        );

        final code = _emitCode(page);
        expect(code, contains('LineBox('), reason: 'Expected LineBox keepWords for $itemDisplay grid item');
        expect(
          RegExp(r'LineBox\([\s\S]*?20,000mm').hasMatch(code),
          isTrue,
          reason: 'Expected 20,000mm wrapped in LineBox for $itemDisplay:\n$code',
        );
        expect(
          RegExp(r'LineBox\([\s\S]*?04:18:52').hasMatch(code),
          isTrue,
          reason: 'Expected 04:18:52 wrapped in LineBox for $itemDisplay:\n$code',
        );
      }
    });
  });

  group('5. Live vw/vh in transform, relative, sticky, positioned, and inline relative spans', () {
    test('transform: translate(10vw, -5vh) emits live MediaQuery expressions', () {
      final page = _page(
        'vw_transform',
        _el(
          'div',
          'root',
          kids: [
            _el(
              'div',
              'box',
              style: const {'width': '100px', 'height': '50px', 'transform': 'translate(10vw, -5vh)'},
              kids: ['Shifted'],
            ),
          ],
        ),
      );

      final code = _emitCode(page);
      expect(code, contains('Transform.translate('));
      expect(code, contains('size.width * 0.1'));
      expect(code, contains('size.height * -0.05'));
    });

    test('position: relative preserves live vw/vh, right/bottom negation, and LTR/RTL precedence', () {
      final page = _page(
        'vw_relative',
        _el(
          'div',
          'root',
          kids: [
            _el(
              'div',
              'ltr_box',
              style: const {'position': 'relative', 'left': '5vw', 'right': '20vw', 'bottom': '2vh'},
              kids: ['LTR'],
            ),
            _el(
              'div',
              'rtl_parent',
              style: const {'direction': 'rtl'},
              kids: [
                _el(
                  'div',
                  'rtl_box',
                  style: const {'position': 'relative', 'left': '5vw', 'right': '8vw'},
                  kids: ['RTL'],
                ),
              ],
            ),
          ],
        ),
      );

      final code = _emitCode(page);
      expect(code, contains('size.width * 0.05'));
      expect(code, contains('size.height * -0.02'));
      expect(code, contains('size.width * -0.08'));
    });

    test('position: sticky preserves live vw/vh insets', () {
      final page = _page(
        'vw_sticky',
        _el(
          'div',
          'root',
          style: const {'height': '1200px'},
          kids: [
            _el(
              'div',
              'sticky_bar',
              style: const {'position': 'sticky', 'top': '10vh', 'height': '40px'},
              kids: ['Sticky'],
            ),
          ],
        ),
      );

      final code = _emitCode(page);
      expect(code, contains('Sticky('));
      expect(code, anyOf(contains('top: context.h * 0.1'), contains('top: size.height * 0.1')));
    });

    test('positioned.dart preserves live vw/vh insets on absolute boxes and does not collapse left: 10vw + width: 100%', () {
      final page = _page(
        'vw_positioned',
        _el(
          'div',
          'root',
          style: const {'position': 'relative', 'width': '400px', 'height': '300px'},
          kids: [
            _el(
              'div',
              'abs1',
              style: const {'position': 'absolute', 'left': '10vw', 'top': '5vh', 'width': '80px', 'height': '40px'},
              kids: ['A1'],
            ),
            _el(
              'div',
              'abs2',
              style: const {'position': 'absolute', 'left': '10vw', 'top': '0px', 'width': '100%', 'height': '20px'},
              kids: ['A2'],
            ),
          ],
        ),
      );

      final code = _emitCode(page);
      expect(code, contains('Positioned(left: size.width * 0.1, top: size.height * 0.05'));
      expect(code, contains('Positioned(left: size.width * 0.1, top: 0, width: box.maxWidth'));
    });

    test('inline position: relative span preserves live vw/vh offsets on InlineBox', () {
      final page = _page(
        'vw_inline_relative',
        _el(
          'div',
          'root',
          style: const {'width': '360px'},
          text: const {'font-size': '14px', 'line-height': '20px'},
          kids: [
            'Before ',
            _el(
              'span',
              'rel_span',
              style: const {
                'display': 'inline',
                'position': 'relative',
                'left': '3vw',
                'top': '1vh',
                'background-color': 'rgb(255, 240, 200)',
              },
              text: const {'font-size': '14px', 'line-height': '20px'},
              kids: ['InlineShifted'],
            ),
            ' After',
          ],
        ),
      );

      final code = _emitCode(page);
      expect(code, contains('InlineBox('));
      expect(code, contains('offset: Offset(size.width * 0.03, size.height * 0.01'));
    });
  });

  group('6. HtmlCheckbox & HtmlSelect vector checkmark', () {
    test('form_controls.dart emits CustomPaint _HtmlCheckmarkPainter with zero Text checkmark glyph', () {
      final full = buildFormControlsSource(
        usedControls: allFormControlGroups,
        hasDarkStyles: true,
        usesFormOverlay: true,
      );
      expect(full, isNot(contains("'✓'")));
      expect(full, isNot(contains('✓')));
      expect(full, contains('class _HtmlCheckmarkPainter extends CustomPainter'));
      expect(full, contains('_HtmlCheckmarkPainter('));

      final checkboxOnly = buildSharedControlsSource(usedControls: const {'checkbox'}, hasDarkStyles: false);
      expect(checkboxOnly, contains('class _HtmlCheckmarkPainter'));
      expect(checkboxOnly, contains('CustomPaint('));
      expect(checkboxOnly, isNot(contains('✓')));

      final selectOnly = buildSharedControlsSource(usedControls: const {'select'}, hasDarkStyles: false);
      expect(selectOnly, contains('class _HtmlCheckmarkPainter'));
      expect(selectOnly, isNot(contains('✓')));

      final radioOnly = buildSharedControlsSource(usedControls: const {'radio'}, hasDarkStyles: false);
      expect(radioOnly, isNot(contains('_HtmlCheckmarkPainter')));
    });
  });

  group('7. Table rowspan="0" & table-layout: fixed non-first-row widths', () {
    test('rowspan="0" bails _plainTable, spans remaining rows in its row group only, and clamps oversized rowspan', () {
      final page = _page(
        'table_rowspan_zero',
        _el(
          'div',
          'root',
          style: const {'width': '400px'},
          kids: [
            _el(
              'table',
              'tbl',
              style: const {'display': 'table', 'width': '100%', 'border-collapse': 'collapse'},
              kids: [
                _el(
                  'tbody',
                  'tb',
                  style: const {'display': 'table-row-group'},
                  kids: [
                    _el(
                      'tr',
                      'r0',
                      style: const {'display': 'table-row'},
                      kids: [
                        _el(
                          'td',
                          'c00',
                          style: const {'display': 'table-cell', 'height': '90px'},
                          attrs: const {'rowspan': '0'},
                          kids: ['SpanAll'],
                        ),
                        _el('td', 'c01', style: const {'display': 'table-cell'}, kids: ['R0C1']),
                      ],
                    ),
                    _el(
                      'tr',
                      'r1',
                      style: const {'display': 'table-row'},
                      kids: [
                        _el(
                          'td',
                          'c11',
                          style: const {'display': 'table-cell'},
                          attrs: const {'rowspan': '99'},
                          kids: ['Oversized'],
                        ),
                      ],
                    ),
                    _el(
                      'tr',
                      'r2',
                      style: const {'display': 'table-row'},
                      kids: [
                        _el('td', 'c22', style: const {'display': 'table-cell'}, kids: ['R2C2']),
                      ],
                    ),
                  ],
                ),
                _el(
                  'tfoot',
                  'tf',
                  style: const {'display': 'table-footer-group'},
                  kids: [
                    _el(
                      'tr',
                      'rf',
                      style: const {'display': 'table-row'},
                      kids: [
                        _el('td', 'cf0', style: const {'display': 'table-cell'}, kids: ['Foot0']),
                        _el('td', 'cf1', style: const {'display': 'table-cell'}, kids: ['Foot1']),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final code = _emitCode(page);
      expect(code, contains('TableBox('));
      // c00 in 3-row tbody gets rowSpan: 3 (not 1, not 4).
      expect(RegExp(r'TableSlot\([\s\S]*?row:\s*0,[\s\S]*?rowSpan:\s*3,[\s\S]*?SpanAll').hasMatch(code), isTrue);
      // c00's height: 90px must NOT be hoisted onto row 0's TableBand.height.
      expect(RegExp(r'TableBand\([^)]*height:\s*90').hasMatch(code), isFalse);
      // c11 with rowspan="99" in row 1 of 3-row tbody clamps to rowSpan: 2 (not 99).
      expect(RegExp(r'TableSlot\([\s\S]*?row:\s*1,[\s\S]*?rowSpan:\s*2,[\s\S]*?Oversized').hasMatch(code), isTrue);
      expect(code, isNot(contains('rowSpan: 99')));
      // Foot0 starts at column 0 (held did NOT leak from tbody into tfoot!).
      expect(RegExp(r'TableSlot\([\s\S]*?row:\s*3,[\s\S]*?column:\s*0,[\s\S]*?Foot0').hasMatch(code), isTrue);
    });

    test('table-layout: fixed ignores non-first-row widths in _plainTable and omits them on TableSlot in _table', () {
      // Plain fixed table with unsized first row and wide second-row cell:
      final plainFixed = _page(
        'table_fixed_non_first_plain',
        _el(
          'div',
          'root',
          style: const {'width': '400px'},
          kids: [
            _el(
              'table',
              'tbl',
              style: const {'display': 'table', 'width': '100%', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
              kids: [
                _el(
                  'tbody',
                  'tb',
                  style: const {'display': 'table-row-group'},
                  kids: [
                    _el(
                      'tr',
                      'r0',
                      style: const {'display': 'table-row'},
                      kids: [
                        _el('td', 'c00', style: const {'display': 'table-cell'}, kids: ['H0']),
                        _el('td', 'c01', style: const {'display': 'table-cell'}, kids: ['H1']),
                      ],
                    ),
                    _el(
                      'tr',
                      'r1',
                      style: const {'display': 'table-row'},
                      kids: [
                        _el('td', 'c10', style: const {'display': 'table-cell', 'width': '250px'}, kids: ['B0']),
                        _el('td', 'c11', style: const {'display': 'table-cell'}, kids: ['B1']),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final plainCode = _emitCode(plainFixed);
      expect(plainCode, contains('Table('));
      expect(plainCode, isNot(contains('FixedColumnWidth(250)')));

      // TableBox fixed table (due to border-spacing) omits width/widthFactor on TableSlot for row > 0:
      final boxFixed = _page(
        'table_fixed_non_first_box',
        _el(
          'div',
          'root',
          style: const {'width': '400px'},
          kids: [
            _el(
              'table',
              'tbl',
              style: const {
                'display': 'table',
                'width': '400px',
                'table-layout': 'fixed',
                'border-collapse': 'separate',
                'border-spacing': '4px',
              },
              kids: [
                _el(
                  'tbody',
                  'tb',
                  style: const {'display': 'table-row-group'},
                  kids: [
                    _el(
                      'tr',
                      'r0',
                      style: const {'display': 'table-row'},
                      kids: [
                        _el('td', 'c00', style: const {'display': 'table-cell', 'width': '120px'}, kids: ['H0']),
                        _el('td', 'c01', style: const {'display': 'table-cell'}, kids: ['H1']),
                      ],
                    ),
                    _el(
                      'tr',
                      'r1',
                      style: const {'display': 'table-row'},
                      kids: [
                        _el('td', 'c10', style: const {'display': 'table-cell', 'width': '260px'}, kids: ['B0']),
                        _el('td', 'c11', style: const {'display': 'table-cell', 'width': '50%'}, kids: ['B1']),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final boxCode = _emitCode(boxFixed);
      expect(boxCode, contains('TableBox('));
      expect(boxCode, contains('fixed: true'));
      expect(RegExp(r'TableSlot\(row:\s*0,\s*column:\s*0,[^)]*width:\s*120').hasMatch(boxCode), isTrue);
      expect(RegExp(r'TableSlot\(row:\s*1,\s*column:\s*0,\s*align:\s*TableAlign\.middle,\s*child:').hasMatch(boxCode), isTrue);
      expect(RegExp(r'TableSlot\(row:\s*1,\s*column:\s*1,\s*align:\s*TableAlign\.middle,\s*child:').hasMatch(boxCode), isTrue);
      expect(boxCode, isNot(contains('widthFactor: 0.5')));
    });

    test('table-layout: fixed with mixed Fixed+Fraction or all columns sized bails _plainTable to TableBox', () {
      final mixed = _page(
        'table_fixed_mixed',
        _el(
          'div',
          'root',
          style: const {'width': '500px'},
          kids: [
            _el(
              'table',
              'tbl',
              style: const {'display': 'table', 'width': '500px', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
              kids: [
                _el(
                  'tbody',
                  'tb',
                  style: const {'display': 'table-row-group'},
                  kids: [
                    _el(
                      'tr',
                      'r0',
                      style: const {'display': 'table-row'},
                      kids: [
                        _el('td', 'c0', style: const {'display': 'table-cell', 'width': '200px'}, kids: ['A']),
                        _el('td', 'c1', style: const {'display': 'table-cell', 'width': '50%'}, kids: ['B']),
                        _el('td', 'c2', style: const {'display': 'table-cell'}, kids: ['C']),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      expect(_emitCode(mixed), contains('TableBox('));

      final allSized = _page(
        'table_fixed_all_sized',
        _el(
          'div',
          'root',
          style: const {'width': '500px'},
          kids: [
            _el(
              'table',
              'tbl',
              style: const {'display': 'table', 'width': '500px', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
              kids: [
                _el(
                  'tbody',
                  'tb',
                  style: const {'display': 'table-row-group'},
                  kids: [
                    _el(
                      'tr',
                      'r0',
                      style: const {'display': 'table-row'},
                      kids: [
                        _el('td', 'c0', style: const {'display': 'table-cell', 'width': '100px'}, kids: ['A']),
                        _el('td', 'c1', style: const {'display': 'table-cell', 'width': '100px'}, kids: ['B']),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );

      final allSizedCode = _emitCode(allSized);
      expect(allSizedCode, contains('Table('));
      expect(allSizedCode, isNot(contains('TableBox(')));
      expect(allSizedCode, contains('FlexColumnWidth(100)'));
    });

    test('table-layout: fixed with width: auto falls back to automatic layout and direct implicit tr runs resolve rowspan="0"', () {
      final autoFixed = _page(
        'table_fixed_auto_w',
        _el(
          'div',
          'root',
          style: const {'width': '400px'},
          kids: [
            _el(
              'table',
              'tbl',
              style: const {'display': 'table', 'width': 'auto', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
              kids: [
                _el(
                  'tr',
                  'r0',
                  style: const {'display': 'table-row'},
                  kids: [
                    _el('td', 'c0', style: const {'display': 'table-cell'}, kids: ['A']),
                    _el('td', 'c1', style: const {'display': 'table-cell'}, kids: ['B']),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final autoCode = _emitCode(autoFixed);
      expect(autoCode, contains('IntrinsicColumnWidth()'));

      final directTr = _page(
        'table_direct_tr_rowspan0',
        _el(
          'div',
          'root',
          style: const {'width': '400px'},
          kids: [
            _el(
              'table',
              'tbl',
              style: const {'display': 'table', 'width': '100%', 'border-collapse': 'collapse'},
              kids: [
                _el(
                  'tr',
                  'r0',
                  style: const {'display': 'table-row'},
                  kids: [
                    _el('td', 'c0', style: const {'display': 'table-cell'}, attrs: const {'rowspan': '0'}, kids: ['DirectSpan']),
                    _el('td', 'c1', style: const {'display': 'table-cell'}, kids: ['R0']),
                  ],
                ),
                _el(
                  'tr',
                  'r1',
                  style: const {'display': 'table-row'},
                  kids: [
                    _el('td', 'c2', style: const {'display': 'table-cell'}, kids: ['R1']),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final directCode = _emitCode(directTr);
      expect(directCode, contains('TableBox('));
      expect(RegExp(r'TableSlot\([\s\S]*?row:\s*0,[\s\S]*?rowSpan:\s*2,[\s\S]*?DirectSpan').hasMatch(directCode), isTrue);
    });
  });
}
