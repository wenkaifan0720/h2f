/// Wave 12 (Round 5 PR #64): Stock-Flutter promotion for:
/// 1. Single-line fractional `LineBox` -> `ConstrainedBox(minHeight: lh)` with
///    inner `floor(lh)` line-height and signed ascent/paint-offset parity.
/// 2. `table-layout: fixed` definite-column tables (`<colgroup>`/`<col>`,
///    collapsed `tr`/`thead`/`tbody`/`tfoot` borders, proportional
///    `FlexColumnWidth`, `minWidth` + `Spill`, and `StickyBlock` for sticky cells).
/// 3. `_atomicLines` generalized to `width: 100%` atomic inlines (solo &
///    consecutive stacked controls/links, bottom-baseline strut guard + Padding).
/// 4. `_hasMinIntrinsicAncestor` cutoff at `flex-basis` definite + `min-width: 0`.
/// 5. Root `hasSticky && hasFixed` page shell unwrap (`ScrollBox` + `OverflowBox`)
///    and `cssBoxVersion` bump to `^0.2.2`.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

const _plain = Options(plain: true, states: true, keys: false);
const _reference = Options(plain: true, states: true, keys: false, referenceOnly: true);

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

/// Minimal valid SFNT TTF containing `head` + `hhea` tables for deterministic
/// baseline/ascent parity tests.
File _writeMetricFont(Directory dir, String name, {required int upem, required int ascent, required int descent}) {
  final head = ByteData(54)
    ..setUint32(0, 0x00010000)
    ..setUint16(18, upem);
  final hhea = ByteData(36)
    ..setUint32(0, 0x00010000)
    ..setInt16(4, ascent)
    ..setInt16(6, descent)
    ..setInt16(8, 0);
  const headerLen = 12 + 2 * 16;
  const headOff = headerLen;
  const hheaOff = headOff + 56;
  final out = BytesBuilder();
  final dirHdr = ByteData(headerLen)
    ..setUint32(0, 0x00010000)
    ..setUint16(4, 2);
  void writeEntry(int off, String tag, int tableOff, int len) {
    for (var i = 0; i < 4; i++) {
      dirHdr.setUint8(off + i, tag.codeUnitAt(i));
    }
    dirHdr
      ..setUint32(off + 8, tableOff)
      ..setUint32(off + 12, len);
  }

  writeEntry(12, 'head', headOff, 54);
  writeEntry(28, 'hhea', hheaOff, 36);
  out
    ..add(dirHdr.buffer.asUint8List())
    ..add(head.buffer.asUint8List())
    ..add(const [0, 0])
    ..add(hhea.buffer.asUint8List());
  return File('${dir.path}/$name.ttf')..writeAsBytesSync(out.toBytes());
}

Map<String, Object?> _el(
  String id,
  Map<String, String> style, {
  String tag = 'div',
  Map<String, String> attrs = const {},
  Map<String, Object?>? control,
  List<Object> kids = const [],
  Map<String, String>? text,
  List<Map<String, Object?>>? ranges,
  Map<String, Object?>? states,
}) => {
  'id': id,
  'tag': tag,
  'attrs': attrs,
  'style': {'display': 'block', ...style},
  'control': ?control,
  'text': ?text,
  'ranges': ?ranges,
  'states': ?states,
  'children': [
    for (final k in kids) k is String ? {'text': k} : k,
  ],
};

Map<String, String> _type({
  double size = 11,
  double line = 16.5,
  String? family,
  Map<String, String> extra = const {},
}) => {
  if (family != null) 'font-family': family,
  'font-size': '${size}px',
  'line-height': '${line}px',
  'color': 'rgb(20, 20, 20)',
  ...extra,
};

Map<String, Object?> _p(
  String id,
  String text, {
  double size = 11,
  double line = 16.5,
  String? family,
  Map<String, String> style = const {},
  Map<String, String> textExtra = const {},
}) => _el(
  id,
  style,
  tag: 'p',
  text: _type(size: size, line: line, family: family, extra: textExtra),
  kids: [text],
);

Page _makePage(
  String id,
  List<Object> bodyKids, {
  int width = 390,
  int height = 844,
  Map<String, String> htmlStyle = const {},
  Map<String, String> bodyStyle = const {},
  Map<String, String>? bodyText,
  List<Map<String, Object?>> fonts = const [],
  List<int>? bands,
}) => Page.fromJson({
  'viewport': {'width': width, 'height': height},
  if (bands != null) 'bands': bands,
  if (fonts.isNotEmpty) 'fonts': fonts,
  'root': _el(
    'html',
    htmlStyle,
    tag: 'html',
    kids: [
      _el('body', bodyStyle, tag: 'body', text: bodyText, kids: bodyKids),
    ],
  ),
}, id: id);

String _emit(Page page, {Options options = _plain, bool verify = true}) {
  final outDir = Directory.systemTemp.createTempSync('h2f_w12_emit_');
  try {
    final emitted = emitPages(
      [page],
      outDir.path,
      Options(
        plain: options.plain,
        states: options.states,
        keys: options.keys,
        referenceOnly: options.referenceOnly,
        verifyIr: verify,
      ),
    );
    if (verify) {
      expect(verifyEmitterInvariants(emitted), isEmpty);
    }
    return File('${outDir.path}/${page.id}.dart').readAsStringSync();
  } finally {
    outDir.deleteSync(recursive: true);
  }
}

void main() {
  group('1. Single-line fractional LineBox -> ConstrainedBox(minHeight: lh)', () {
    test('stacked single-line off-grid labels promote to ConstrainedBox(minHeight: lh) with floor(lh) Text', () {
      final page = _makePage('w12_single_line', [
        _p('a', 'First'),
        _p('b', 'Second'),
        _p('c', 'Third'),
      ]);

      final plainCode = _emit(page);
      expect(plainCode, isNot(contains('LineBox(')));
      expect(plainCode, contains('ConstrainedBox('));
      expect(plainCode, contains('minHeight: 16.5'));
      expect(plainCode, isNot(contains('SizedBox(height: 16.5')));
      // floor(16.5) / 11 = 16 / 11 = 1.45455 (rendered as 1.4546).
      expect(plainCode, contains('height: 1.4546'));

      final refCode = _emit(page, options: _reference);
      expect(refCode, anyOf(contains('LineBox('), contains('InlineFlow(')));
    });

    test('nowrap single-line with spaces inside intrinsic ancestor keeps IntrinsicWidth around ConstrainedBox', () {
      final page = _makePage('w12_nowrap_intrinsic', [
        _el(
          'row',
          {'display': 'flex', 'flex-direction': 'row', 'align-items': 'flex-start', 'column-gap': '12px'},
          kids: [
            _el(
              'col',
              const {},
              kids: [
                _p('a', 'Alpha Beta', style: {'white-space': 'nowrap'}, textExtra: {'white-space': 'nowrap'}),
                _p('b', 'Gamma Delta', style: {'white-space': 'nowrap'}, textExtra: {'white-space': 'nowrap'}),
                _p('c', 'Epsilon Zeta', style: {'white-space': 'nowrap'}, textExtra: {'white-space': 'nowrap'}),
              ],
            ),
            _el('bar', {'flex-grow': '1', 'height': '10px', 'background-color': 'rgb(0, 0, 0)'}),
          ],
        ),
      ]);

      final code = _emit(page);
      expect(code, isNot(contains('LineBox(')));
      expect(code, contains('IntrinsicWidth('));
      expect(code, contains('ConstrainedBox('));
      expect(code, contains('minHeight: 16.5'));
    });

    test('signed ascent/paint-offset parity emits Transform.translate for both negative and positive delta', () {
      final fontDir = Directory.systemTemp.createTempSync('h2f_w12_fonts_');
      addTearDown(() => fontDir.deleteSync(recursive: true));

      // Negative delta: upem=1000, ascent=900, descent=-360; fs=10, lh=11.6 (floor=11):
      // pa0=9, pd0=4 -> blinkAscent = 9 + floor((11.6 - 13)/2) = 8.
      // metricDiff = (900 - 360) * 10 / 1000 = 5.4; asc = (11 + 5.4)/2 = 8.2 -> skiaPainted=8 (delta=0).
      // Use fs=10, ascent=840, descent=-440 -> pa0=8, pd0=4 -> blinkAscent = 8 + floor((11.6 - 12)/2) = 7.
      // metricDiff = (840 - 440) * 10 / 1000 = 4.0; asc = (11 + 4.0)/2 = 7.5 -> skiaPainted=8.
      // delta = 7 - 8 = -1.0 (< -0.52) -> Offset(0, -1)!
      final negFont = _writeMetricFont(fontDir, 'NegMetric', upem: 1000, ascent: 840, descent: -440);

      // Positive delta: `Helvetica-Test` triggers `_tallerOnMac` (+15% ascent
      // padding on Blink's `pa0`), raising `blinkAscent` above `skiaPainted`
      // for `floor(lh) = 18` so `delta >= +0.52` emits positive `Offset(0, +dy)`.
      final posFont = _writeMetricFont(fontDir, 'Helvetica-Test', upem: 1000, ascent: 770, descent: -230);

      final negPage = _makePage(
        'w12_neg_delta',
        [
          _p('n1', 'Row one', size: 10, line: 11.6, family: 'NegMetric'),
          _p('n2', 'Row two', size: 10, line: 11.6, family: 'NegMetric'),
          _p('n3', 'Row three', size: 10, line: 11.6, family: 'NegMetric'),
        ],
        fonts: [
          {'family': 'NegMetric', 'weight': '400', 'style': 'normal', 'file': negFont.path},
        ],
      );
      final negCode = _emit(negPage);
      expect(negCode, isNot(contains('LineBox(')));
      expect(negCode, contains('minHeight: 11.6'));
      expect(negCode, contains('Transform.translate('));
      expect(negCode, contains(RegExp(r'Offset\(0, -1(?:\.0)?,?\)')));

      final posPage = _makePage(
        'w12_pos_delta',
        [
          _p('p1', 'Row one', size: 14, line: 18.6, family: 'Helvetica'),
          _p('p2', 'Row two', size: 14, line: 18.6, family: 'Helvetica'),
          _p('p3', 'Row three', size: 14, line: 18.6, family: 'Helvetica'),
        ],
        fonts: [
          {'family': 'Helvetica', 'weight': '400', 'style': 'normal', 'file': posFont.path},
        ],
      );
      final posCode = _emit(posPage);
      expect(posCode, isNot(contains('LineBox(')));
      expect(posCode, contains('minHeight: 18.6'));
      expect(posCode, contains('Transform.translate('));
      // Positive delta clamped to [0.52, 1.5] (e.g. +1.0 or +1.5).
      expect(posCode, contains(RegExp(r'Offset\(0, (?:1(?:\.5|\.0)?|0\.[5-9]\d*),?\)')));
    });

    test('multi-line paragraphs, hard breaks, multi-line clamp, baseline rows, and InlineAtom keep LineBox', () {
      const longPara =
          'We are a small design studio in Portland creating lighting and furniture for everyday rituals across seasons.';
      final multiPage = _makePage('w12_keep_multiline', [
        _p('m1', longPara, size: 13, line: 18.2),
        _p('m2', 'Line A\nLine B', size: 13, line: 18.2, style: {'white-space': 'pre-line'}, textExtra: {'white-space': 'pre-line'}),
        _p(
          'm3',
          'Clamped short',
          size: 11,
          line: 16.5,
          style: {'display': '-webkit-box', '-webkit-line-clamp': '2', '-webkit-box-orient': 'vertical', 'overflow': 'hidden'},
        ),
        _p('m4', 'Stack helper 1', size: 11, line: 16.5),
        _p('m5', 'Stack helper 2', size: 11, line: 16.5),
      ]);
      final multiCode = _emit(multiPage);
      // m1, m2, m3 keep LineBox; m4, m5 promote to ConstrainedBox.
      expect(RegExp(r'LineBox\(').allMatches(multiCode).length, 3);
      expect(RegExp(r'minHeight: 16\.5').allMatches(multiCode).length, 2);

      // Baseline-aligned flex row keeps LineBox.
      final basePage = _makePage('w12_keep_baseline', [
        _el('r1', {'display': 'flex', 'align-items': 'baseline'}, kids: [_p('b1', 'One'), _p('b2', 'Two')]),
        _el('r2', {'display': 'flex', 'align-items': 'baseline'}, kids: [_p('b3', 'Three'), _p('b4', 'Four')]),
      ]);
      final baseCode = _emit(basePage);
      expect(baseCode, contains('LineBox('));

      // Table cell with vertical-align: middle promotes; vertical-align: baseline keeps LineBox.
      final tableCellPage = _makePage('w12_table_cell_line', [
        _el(
          'tbl',
          {'display': 'table', 'width': '100%', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
          tag: 'table',
          kids: [
            _el(
              'tb',
              {'display': 'table-row-group'},
              tag: 'tbody',
              kids: [
                for (var i = 0; i < 3; i++)
                  _el(
                    'tr$i',
                    {'display': 'table-row'},
                    tag: 'tr',
                    kids: [
                      _el(
                        'td${i}a',
                        {'display': 'table-cell', 'width': '50%', 'vertical-align': 'middle'},
                        tag: 'td',
                        text: _type(),
                        kids: ['Mid $i'],
                      ),
                      _el(
                        'td${i}b',
                        {'display': 'table-cell', 'width': '50%', 'vertical-align': 'middle'},
                        tag: 'td',
                        text: _type(),
                        kids: ['Val $i'],
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ]);
      final cellCode = _emit(tableCellPage);
      expect(cellCode, isNot(contains('LineBox(')));
      expect(cellCode, contains('minHeight: 16.5'));
    });

    test('promoted ConstrainedBox(minHeight) stays content-wide (no bogus IntrinsicWidth) and narrow multi-child FlexLine siblings keep LineBox', () {
      // 1. Vertical-only ConstrainedBox inside a crossAxisAlignment.end Column
      // must NOT be wrapped in a bogus IntrinsicWidth around ConstrainedBox.
      final endColPage = _makePage('w12_no_bogus_iw', [
        _el(
          'col',
          {'display': 'flex', 'flex-direction': 'column', 'align-items': 'flex-end', 'width': '360px'},
          kids: [
            _p('a0', r'$12,849,301.40', size: 11, line: 16.5),
            _p('a1', r'$04,192,880.25', size: 11, line: 16.5),
            _p('a2', r'$08,610,445.90', size: 11, line: 16.5),
          ],
        ),
      ]);
      final endColCode = _emit(endColPage);
      expect(endColCode, contains('minHeight: 16.5'));
      expect(endColCode, isNot(contains('IntrinsicWidth(')));

      // 2. Multi-word text inside a multi-child Column beside a wide fixed sibling
      // in a narrow flex row can wrap to 2-3 lines -> must keep LineBox so each
      // wrapped line preserves exact 16.5px pitch instead of losing 0.5px/line.
      final narrowSiblingPage = _makePage('w12_narrow_sibling_wrap', [
        _el(
          'card',
          {'display': 'flex', 'flex-direction': 'row', 'justify-content': 'space-between', 'width': '220px', 'column-gap': '8px'},
          kids: [
            _el('gauge', {'width': '160px', 'height': '80px', 'flex-shrink': '0'}),
            _el(
              'metrics',
              {'display': 'block'},
              kids: [
                _p('m1', 'MOVE 840 kcal', size: 11, line: 16.5),
                _p('m2', 'EXER 68 min', size: 11, line: 16.5),
                _p('m3', 'STAND 11 hrs', size: 11, line: 16.5),
              ],
            ),
          ],
        ),
      ]);
      final narrowCode = _emit(narrowSiblingPage);
      expect(narrowCode, contains('LineBox('));
      expect(narrowCode, contains('lineHeight: 16.5'));
    });
  });

  group('2. Fixed-layout definite-column tables in _plainTable', () {
    test('promotes <colgroup>/<col> with span, collapsed tr/thead/tfoot borders, and FlexColumnWidth + Spill', () {
      final page = _makePage('w12_fixed_colgroup', [
        _el(
          'wrap',
          {'overflow-x': 'auto'},
          kids: [
            _el(
              'tbl',
              {'display': 'table', 'width': '100%', 'min-width': '500px', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
              tag: 'table',
              kids: [
                _el(
                  'cg',
                  {'display': 'table-column-group'},
                  tag: 'colgroup',
                  kids: [
                    _el('c1', {'display': 'table-column', 'width': '120px'}, tag: 'col'),
                    _el('c2', {'display': 'table-column', 'width': '240px'}, tag: 'col', attrs: {'span': '2'}),
                  ],
                ),
                _el(
                  'thg',
                  {
                    'display': 'table-header-group',
                    'background-color': 'rgb(245, 245, 245)',
                    'border-bottom-width': '2px',
                    'border-bottom-style': 'solid',
                    'border-bottom-color': 'rgb(30, 30, 30)',
                  },
                  tag: 'thead',
                  kids: [
                    _el(
                      'hr',
                      {'display': 'table-row'},
                      tag: 'tr',
                      kids: [
                        _el('h0', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'th', kids: ['SKU']),
                        _el('h1', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'th', kids: ['Item']),
                        _el('h2', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'th', kids: ['Notes']),
                      ],
                    ),
                  ],
                ),
                _el(
                  'tbg',
                  {'display': 'table-row-group'},
                  tag: 'tbody',
                  kids: [
                    _el(
                      'r1',
                      {
                        'display': 'table-row',
                        'border-bottom-width': '1px',
                        'border-bottom-style': 'solid',
                        'border-bottom-color': 'rgb(220, 220, 220)',
                      },
                      tag: 'tr',
                      kids: [
                        _el('d0', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['A-1']),
                        _el('d1', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['Lamp']),
                        _el('d2', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['Brass']),
                      ],
                    ),
                  ],
                ),
                _el(
                  'tfg',
                  {
                    'display': 'table-footer-group',
                    'border-top-width': '2px',
                    'border-top-style': 'solid',
                    'border-top-color': 'rgb(50, 50, 50)',
                  },
                  tag: 'tfoot',
                  kids: [
                    _el(
                      'fr',
                      {'display': 'table-row'},
                      tag: 'tr',
                      kids: [
                        _el('f0', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['Total']),
                        _el('f1', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['1']),
                        _el('f2', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['OK']),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ]);

      final plainCode = _emit(page);
      expect(plainCode, contains('Table('));
      expect(plainCode, isNot(contains('TableBox(')));
      expect(plainCode, isNot(contains('TableSlot(')));
      expect(plainCode, isNot(contains('TableShift(')));
      expect(plainCode, isNot(contains('TableBand(')));
      expect(plainCode, contains('0: FlexColumnWidth(120)'));
      expect(plainCode, contains('1: FlexColumnWidth(240)'));
      expect(plainCode, contains('2: FlexColumnWidth(240)'));
      // Column sum 120+240+240 = 600 > min-width 500 -> enforces minWidth: 600 + horizontal Spill.
      expect(plainCode, contains('minWidth: 600'));
      expect(plainCode, contains('Spill('));
      // Collapsed thead/tr/tfoot borders resolved into cells.
      expect(plainCode, contains('Border('));

      final refCode = _emit(page, options: _reference);
      expect(refCode, contains('TableBox('));
    });

    test('promotes percentage fixed table with sticky th cells into StickyBlock(child: Table(...))', () {
      final page = _makePage('w12_fixed_pct_sticky', [
        _el(
          'tbl',
          {'display': 'table', 'width': '100%', 'min-width': '680px', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
          tag: 'table',
          kids: [
            _el(
              'thg',
              {'display': 'table-header-group', 'background-color': 'rgb(17, 19, 26)'},
              tag: 'thead',
              kids: [
                _el(
                  'hr',
                  {'display': 'table-row'},
                  tag: 'tr',
                  kids: [
                    _el('h0', {'display': 'table-cell', 'width': '30%', 'position': 'sticky', 'top': '0px', 'vertical-align': 'middle'}, tag: 'th', kids: ['Route']),
                    _el('h1', {'display': 'table-cell', 'width': '50%', 'position': 'sticky', 'top': '0px', 'vertical-align': 'middle'}, tag: 'th', kids: ['Details']),
                    _el('h2', {'display': 'table-cell', 'width': '20%', 'position': 'sticky', 'top': '0px', 'vertical-align': 'middle'}, tag: 'th', kids: ['ETA']),
                  ],
                ),
              ],
            ),
            _el(
              'tbg',
              {'display': 'table-row-group'},
              tag: 'tbody',
              kids: [
                _el(
                  'r1',
                  {'display': 'table-row', 'border-bottom-width': '1px', 'border-bottom-style': 'solid', 'border-bottom-color': 'rgb(220, 220, 220)'},
                  tag: 'tr',
                  kids: [
                    _el('d0', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['M1']),
                    _el('d1', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['On time']),
                    _el('d2', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['3m']),
                  ],
                ),
              ],
            ),
          ],
        ),
      ]);

      final code = _emit(page);
      expect(code, contains('Table('));
      expect(code, isNot(contains('TableBox(')));
      expect(code, contains('StickyBlock('));
      expect(code, contains('Sticky('));
      expect(code, contains('0: FlexColumnWidth(0.3)'));
      expect(code, contains('1: FlexColumnWidth(0.5)'));
      expect(code, contains('2: FlexColumnWidth(0.2)'));
      expect(code, contains('Spill('));
    });

    test('bails to TableBox for col background, tr box-shadow, auto multi-col, colspan, and border-spacing', () {
      Page tableWith({
        Map<String, String> tableStyle = const {'display': 'table', 'width': '100%', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
        Map<String, String> colStyle = const {'display': 'table-column', 'width': '50%'},
        Map<String, String> trStyle = const {'display': 'table-row'},
        Map<String, String> td0Attrs = const {},
      }) => _makePage('w12_table_bail', [
        _el(
          'tbl',
          tableStyle,
          tag: 'table',
          kids: [
            _el('cg', {'display': 'table-column-group'}, tag: 'colgroup', kids: [
              _el('c0', colStyle, tag: 'col'),
              _el('c1', {'display': 'table-column', 'width': '50%'}, tag: 'col'),
            ]),
            _el('tb', {'display': 'table-row-group'}, tag: 'tbody', kids: [
              _el('r0', trStyle, tag: 'tr', kids: [
                _el('d0', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', attrs: td0Attrs, kids: ['A']),
                if (td0Attrs['colspan'] == null)
                  _el('d1', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['B']),
              ]),
            ]),
          ],
        ),
      ]);

      // <col> drawing background -> TableBox
      expect(_emit(tableWith(colStyle: {'display': 'table-column', 'width': '50%', 'background-color': 'rgb(240, 240, 240)'})), contains('TableBox('));
      // <tr> with box-shadow -> TableBox
      expect(_emit(tableWith(trStyle: {'display': 'table-row', 'box-shadow': '0 2px 4px rgba(0, 0, 0, 0.2)'})), contains('TableBox('));
      // border-spacing != 0 -> TableBox
      expect(
        _emit(tableWith(tableStyle: {'display': 'table', 'width': '100%', 'table-layout': 'fixed', 'border-collapse': 'separate', 'border-spacing': '4px'})),
        contains('TableBox('),
      );
      // colspan > 1 -> TableBox
      expect(_emit(tableWith(td0Attrs: {'colspan': '2'})), contains('TableBox('));
    });
  });

  group('3. _atomicLines for width: 100% atomic inlines', () {
    test('solo and consecutive stacked w-full controls/links drop InlineFlow/InlineAtom/FractionalWidth/Align', () {
      final soloPage = _makePage('w12_wfull_solo', [
        _el(
          'field1',
          const {},
          text: _type(size: 16, line: 24),
          kids: [
            _el(
              'inp',
              {
                'display': 'inline-block',
                'width': '100%',
                'box-sizing': 'border-box',
                'padding-top': '10px',
                'padding-bottom': '10px',
                'overflow-x': 'clip',
                'overflow-y': 'clip',
              },
              tag: 'input',
              attrs: {'type': 'text', 'value': '123 Main St'},
              control: {'kind': 'text', 'value': '123 Main St'},
              text: _type(size: 14, line: 20),
            ),
          ],
        ),
        _el(
          'field2',
          const {},
          text: _type(size: 16, line: 24),
          kids: [
            _el(
              'ta',
              {
                'display': 'inline-block',
                'width': '100%',
                'box-sizing': 'border-box',
                'padding-top': '10px',
                'padding-bottom': '10px',
              },
              tag: 'textarea',
              attrs: {'rows': '3'},
              control: {'kind': 'textarea', 'value': 'Leave at door'},
              text: _type(size: 14, line: 20),
            ),
          ],
        ),
        _el(
          'ctaWrap',
          const {},
          text: _type(size: 16, line: 24),
          kids: [
            _el(
              'cta',
              {
                'display': 'inline-flex',
                'width': '100%',
                'box-sizing': 'border-box',
                'margin-top': '12px',
                'padding-top': '8px',
                'padding-bottom': '8px',
                'justify-content': 'center',
                'background-color': 'rgb(20, 90, 200)',
              },
              tag: 'a',
              text: _type(size: 14, line: 20),
              kids: ['Continue'],
            ),
          ],
        ),
      ]);

      final soloCode = _emit(soloPage);
      expect(soloCode, isNot(contains('InlineFlow(')));
      expect(soloCode, isNot(contains('InlineAtom(')));
      expect(soloCode, isNot(contains('FractionalWidth(')));
      expect(soloCode, isNot(contains('widthFactor: 1')));
      // Bottom descender padding preserved for baseline-at-bottom <textarea>.
      expect(soloCode, contains('.only(bottom:'));

      // Consecutive w-full atoms without <br> -> Column(stretch).
      final stackedPage = _makePage('w12_wfull_stacked', [
        _el(
          'formBox',
          {'width': '350px'},
          text: _type(size: 16, line: 24),
          kids: [
            _el(
              'i1',
              {'display': 'inline-block', 'width': '100%', 'box-sizing': 'border-box', 'padding-top': '10px', 'padding-bottom': '10px'},
              tag: 'input',
              attrs: {'type': 'text', 'value': 'Pickup'},
              control: {'kind': 'text', 'value': 'Pickup'},
              text: _type(size: 14, line: 20),
            ),
            _el(
              'i2',
              {'display': 'inline-block', 'width': '100%', 'box-sizing': 'border-box', 'padding-top': '10px', 'padding-bottom': '10px'},
              tag: 'select',
              control: {
                'kind': 'select',
                'value': 'Standard',
                'options': [
                  {'label': 'Standard', 'value': 'Standard', 'selected': true},
                ],
              },
              text: _type(size: 14, line: 20),
            ),
          ],
        ),
      ]);
      final stackedCode = _emit(stackedPage);
      expect(stackedCode, isNot(contains('InlineFlow(')));
      expect(stackedCode, isNot(contains('InlineAtom(')));
      expect(stackedCode, isNot(contains('FractionalWidth(')));
      expect(stackedCode, contains('crossAxisAlignment: .stretch'));

      final refCode = _emit(soloPage, options: _reference);
      expect(refCode, contains('InlineFlow('));
    });

    test('strut-guard rejects short bottom-baseline atom or fixed-height container and keeps InlineFlow', () {
      final shortRange = _makePage('w12_wfull_short_range', [
        _el(
          'box',
          {'width': '350px'},
          text: _type(size: 16, line: 24),
          kids: [
            _el(
              'rng',
              {'display': 'inline-block', 'width': '100%', 'height': '10px'},
              tag: 'input',
              attrs: {'type': 'range', 'min': '0', 'max': '100', 'value': '50'},
              control: {'kind': 'range', 'min': 0, 'max': 100, 'value': 50},
            ),
          ],
        ),
      ]);
      expect(_emit(shortRange), contains('InlineFlow('));

      final fixedParent = _makePage('w12_wfull_fixed_parent', [
        _el(
          'box',
          {'width': '350px', 'height': '40px'},
          text: _type(size: 16, line: 24),
          kids: [
            _el(
              'ov',
              {'display': 'inline-block', 'width': '100%', 'height': '36px', 'overflow': 'hidden', 'background-color': 'rgb(200, 200, 200)'},
              kids: ['Clipped'],
            ),
          ],
        ),
      ]);
      expect(_emit(fixedParent), contains('InlineFlow('));
    });
  });

  group('4. _hasMinIntrinsicAncestor cutoff at flex-basis definite + min-width: 0', () {
    Page flexLayout({
      required Map<String, String> mainStyle,
      Map<String, String> outerStyle = const {'display': 'block'},
      String leafText = '7:54 /mi',
    }) => _makePage('w12_flex_cutoff', [
      _el(
        'outer',
        outerStyle,
        kids: [
          _el(
            'shell',
            {'display': 'flex', 'flex-direction': 'row', 'column-gap': '16px'},
            kids: [
              _el('aside', {'width': '180px', 'flex-shrink': '0', 'order': '1'}, kids: [_p('nav', 'Sidebar', size: 14, line: 20)]),
              _el(
                'main',
                {'order': '2', ...mainStyle},
                kids: [
                  _el(
                    'row',
                    {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center', 'column-gap': '12px'},
                    kids: [
                      _el('av', {'width': '40px', 'height': '40px', 'flex-shrink': '0', 'background-color': 'rgb(0, 0, 0)'}),
                      _el(
                        'who',
                        {'min-width': '0px'},
                        kids: [
                          _p('t1', 'A very long descriptive title that may wrap inside the column', size: 14, line: 20),
                          _el('bar', {'height': '4px', 'background-color': 'rgb(0, 0, 0)'}),
                        ],
                      ),
                    ],
                  ),
                  _p('pace', leafText, size: 14, line: 20),
                ],
              ),
            ],
          ),
        ],
      ),
    ]);

    test('flex-1 min-w-0 promotes Flexible(ShrinkWidth) -> Flexible(IntrinsicWidth) and drops bare_zwsp LineBox', () {
      final page = flexLayout(
        mainStyle: {'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%', 'min-width': '0px'},
      );
      final plainCode = _emit(page);
      expect(plainCode, isNot(contains('ShrinkWidth(')));
      expect(plainCode, isNot(contains('LineBox(')));
      expect(plainCode, contains('Flexible('));
      expect(plainCode, contains('IntrinsicWidth('));

      final refCode = _emit(page, options: _reference);
      expect(refCode, contains('FlexLine('));
      expect(refCode, contains('InlineFlow('));
    });

    test('without min-width: 0, or when shell sits inside inline-block, keeps ShrinkWidth and LineBox', () {
      final autoMin = flexLayout(
        mainStyle: {'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%'},
      );
      final autoMinCode = _emit(autoMin);
      expect(autoMinCode, contains('ShrinkWidth('));
      expect(autoMinCode, contains('LineBox('));

      final autoBasis = flexLayout(
        mainStyle: {'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': 'auto', 'min-width': '0px'},
      );
      final autoBasisCode = _emit(autoBasis);
      expect(autoBasisCode, contains('ShrinkWidth('));
      expect(autoBasisCode, contains('LineBox('));

      final insideInlineBlock = flexLayout(
        outerStyle: {'display': 'inline-block'},
        mainStyle: {'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%', 'min-width': '0px'},
      );
      final ibCode = _emit(insideInlineBlock);
      expect(ibCode, contains('ShrinkWidth('));
      expect(ibCode, contains('LineBox('));
    });
  });

  group('5. Root hasSticky && hasFixed shell unwrap + cssBoxVersion bump', () {
    test('unwraps nested FlexLine/FlexCell page board when root has both sticky and fixed elements', () {
      final page = _makePage('w12_sticky_fixed_root', [
        _el(
          'hdr',
          {'position': 'sticky', 'top': '0px', 'height': '56px', 'background-color': 'rgb(255, 255, 255)'},
          tag: 'header',
          kids: [_p('ht', 'Sticky Top Bar', size: 16, line: 24)],
        ),
        for (var i = 0; i < 6; i++)
          _el('sec$i', {'height': '200px', 'background-color': 'rgb(245, 245, 245)'}, kids: [_p('st$i', 'Section $i', size: 14, line: 20)]),
        _el(
          'fab',
          {
            'position': 'fixed',
            'bottom': '16px',
            'right': '16px',
            'width': '120px',
            'height': '44px',
            'background-color': 'rgb(20, 90, 200)',
          },
          kids: [_p('ft', 'Fixed Action', size: 14, line: 20)],
        ),
      ]);

      final plainCode = _emit(page);
      expect(plainCode, contains('ScrollBox('));
      expect(plainCode, contains('OverflowBox('));
      // Normal root `position: fixed` overlays lift beside `ScrollBox` in a stock `Stack`
      // (eliminating `FixedLayer` and preserving hit-testing even on short pages).
      expect(plainCode, contains('Stack('));
      expect(plainCode, isNot(contains('FixedLayer(')));
      expect(plainCode, contains('Sticky('));
      // Root ScrollBox wraps OverflowBox directly (zero nested FlexLine/FlexCell page board).
      expect(
        RegExp(r'ScrollBox\(\s*vertical:\s*true,\s*child:\s*OverflowBox\(').hasMatch(plainCode),
        isTrue,
      );

      final refCode = _emit(page, options: _reference);
      expect(RegExp(r'ScrollBox\(\s*vertical:\s*true,\s*child:\s*FlexLine\(').hasMatch(refCode), isTrue);
    });

    test('cssBoxVersion is bumped to ^0.2.3', () {
      expect(cssBoxVersion, '^0.2.3');
      final tmp = Directory.systemTemp.createTempSync('h2f_w12_ver_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final page = _makePage('w12_ver_page', [
        _el('st', {'position': 'sticky', 'top': '0px', 'height': '40px'}, kids: [_p('t', 'Sticky', size: 14, line: 20)]),
      ]);
      writePackage([page], tmp.path, name: 'w12_ver_pkg');
      expect(File('${tmp.path}/pubspec.yaml').readAsStringSync(), contains('  css_box: ^0.2.3\n'));
    });
  });

  group('6. Live Flutter widget tests (320px/390px/1200px/1440px + Dynamic Type 1.3x/1.5x)', () {
    test('all 5 Wave 12 promotions analyze cleanly and render with zero overflow and exact layout', () async {
      final tmp = Directory.systemTemp.createTempSync('h2f_w12_live_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final singleLinePage = _makePage('single_line_screen', [
        _p('s1', 'Metric Alpha', size: 11, line: 16.5),
        _p('s2', 'Metric Beta', size: 11, line: 16.5),
        _p('s3', 'Metric Gamma', size: 11, line: 16.5),
      ]);

      final fixedTablePage = _makePage('fixed_table_screen', [
        _el(
          'scrollWrap',
          {'overflow-x': 'auto'},
          kids: [
            _el(
              'tbl',
              {'display': 'table', 'width': '100%', 'table-layout': 'fixed', 'border-collapse': 'collapse'},
              tag: 'table',
              kids: [
                _el('cg', {'display': 'table-column-group'}, tag: 'colgroup', kids: [
                  _el('c0', {'display': 'table-column', 'width': '150px'}, tag: 'col'),
                  _el('c1', {'display': 'table-column', 'width': '300px'}, tag: 'col'),
                  _el('c2', {'display': 'table-column', 'width': '150px'}, tag: 'col'),
                ]),
                _el(
                  'thg',
                  {
                    'display': 'table-header-group',
                    'background-color': 'rgb(240, 240, 240)',
                    'border-bottom-width': '2px',
                    'border-bottom-style': 'solid',
                    'border-bottom-color': 'rgb(30, 30, 30)',
                  },
                  tag: 'thead',
                  kids: [
                    _el('hr', {'display': 'table-row'}, tag: 'tr', kids: [
                      _el('h0', {'display': 'table-cell', 'position': 'sticky', 'top': '0px', 'vertical-align': 'middle'}, tag: 'th', kids: ['Col A']),
                      _el('h1', {'display': 'table-cell', 'position': 'sticky', 'top': '0px', 'vertical-align': 'middle'}, tag: 'th', kids: ['Col B']),
                      _el('h2', {'display': 'table-cell', 'position': 'sticky', 'top': '0px', 'vertical-align': 'middle'}, tag: 'th', kids: ['Col C']),
                    ]),
                  ],
                ),
                _el('tbg', {'display': 'table-row-group'}, tag: 'tbody', kids: [
                  _el(
                    'r0',
                    {'display': 'table-row', 'border-bottom-width': '1px', 'border-bottom-style': 'solid', 'border-bottom-color': 'rgb(200, 200, 200)'},
                    tag: 'tr',
                    kids: [
                      _el('d0', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['Cell 1']),
                      _el('d1', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['Cell 2']),
                      _el('d2', {'display': 'table-cell', 'vertical-align': 'middle'}, tag: 'td', kids: ['Cell 3']),
                    ],
                  ),
                ]),
              ],
            ),
          ],
        ),
      ]);

      final wFullPage = _makePage('wfull_controls_screen', [
        _el(
          'panel',
          {'padding-left': '16px', 'padding-right': '16px'},
          text: _type(size: 16, line: 24),
          kids: [
            _el(
              'i1',
              {'display': 'inline-block', 'width': '100%', 'box-sizing': 'border-box', 'padding-top': '10px', 'padding-bottom': '10px'},
              tag: 'input',
              attrs: {'type': 'text', 'value': 'Origin'},
              control: {'kind': 'text', 'value': 'Origin'},
              text: _type(size: 14, line: 20),
            ),
            _el(
              'ta1',
              {'display': 'inline-block', 'width': '100%', 'box-sizing': 'border-box', 'padding-top': '10px', 'padding-bottom': '10px'},
              tag: 'textarea',
              attrs: {'rows': '2'},
              control: {'kind': 'textarea', 'value': 'Notes'},
              text: _type(size: 14, line: 20),
            ),
          ],
        ),
      ]);

      final flexCutoffPage = _makePage('flex_cutoff_screen', [
        _el(
          'shell',
          {'display': 'flex', 'flex-direction': 'row', 'column-gap': '12px'},
          kids: [
            _el('side', {'width': '100px', 'flex-shrink': '0'}, kids: [_p('sl', 'Menu', size: 14, line: 20)]),
            _el(
              'main',
              {'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%', 'min-width': '0px'},
              kids: [
                _el('row', {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'}, kids: [
                  _el('av', {'width': '32px', 'height': '32px', 'flex-shrink': '0', 'background-color': 'rgb(0, 0, 0)'}),
                  _el('who', const {}, kids: [
                    _p('t1', 'Long title that shrinks cleanly inside flex-1 min-w-0', size: 14, line: 20),
                    _el('bar', {'height': '4px', 'background-color': 'rgb(0, 0, 0)'}),
                  ]),
                ]),
              ],
            ),
          ],
        ),
      ]);

      final stickyFixedPage = _makePage('sticky_fixed_screen', [
        _el('hdr', {'position': 'sticky', 'top': '0px', 'height': '50px', 'background-color': 'rgb(255, 255, 255)'}, kids: [_p('ht', 'Sticky Header', size: 16, line: 24)]),
        for (var i = 0; i < 6; i++)
          _el('b$i', {'height': '220px', 'background-color': 'rgb(240, 240, 240)'}, kids: [_p('bt$i', 'Block $i', size: 14, line: 20)]),
        _el('bar', {'position': 'fixed', 'bottom': '0px', 'left': '0px', 'right': '0px', 'height': '56px', 'background-color': 'rgb(20, 20, 20)'}, kids: [_p('ft', 'Fixed Footer', size: 14, line: 20)]),
      ]);

      final cssBoxLocal = Directory('/Users/wenkaifan/Dev/css_box').existsSync() ? '/Users/wenkaifan/Dev/css_box' : null;
      writePackage(
        [singleLinePage, fixedTablePage, wFullPage, flexCutoffPage, stickyFixedPage],
        tmp.path,
        name: 'w12_live_pkg',
        cssBoxPath: cssBoxLocal,
        options: _plain,
      );

      File('${tmp.path}/test/w12_widget_test.dart')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(r'''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:w12_live_pkg/w12_live_pkg.dart';

Widget _host(Widget child) => WidgetsApp(
  color: const Color(0xFFFFFFFF),
  builder: (context, _) => child,
);

void main() {
  testWidgets('1. Single-line ConstrainedBox(minHeight: 16.5) is exact at 1.0x and grows cleanly at 1.3x and 1.5x', (tester) async {
    final errors = <FlutterErrorDetails>[];
    final prev = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = prev);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    tester.platformDispatcher.textScaleFactorTestValue = 1.0;
    await tester.pumpWidget(_host(const SingleLineScreen()));
    await tester.pump();
    expect(errors, isEmpty);
    final boxFinder = find.ancestor(of: find.text('Metric Alpha'), matching: find.byType(ConstrainedBox)).first;
    final h10 = tester.getSize(boxFinder).height;
    expect(h10, closeTo(16.5, 0.05));

    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    await tester.pumpWidget(_host(const SingleLineScreen()));
    await tester.pump();
    expect(errors, isEmpty);
    final h13 = tester.getSize(boxFinder).height;
    expect(h13, greaterThan(16.5));

    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    await tester.pumpWidget(_host(const SingleLineScreen()));
    await tester.pump();
    expect(errors, isEmpty);
    final h15 = tester.getSize(boxFinder).height;
    expect(h15, greaterThan(h13));
  });

  testWidgets('2. Fixed Table scales proportionally at 1200px, preserves 600px floor at 390px, zero overflow at 1.5x', (tester) async {
    final errors = <FlutterErrorDetails>[];
    final prev = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = prev);

    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    // Wide desktop: 1200px -> columns scale 150:300:150 -> 300:600:300.
    tester.platformDispatcher.textScaleFactorTestValue = 1.0;
    tester.view.physicalSize = const Size(1200, 800);
    await tester.pumpWidget(_host(const FixedTableScreen()));
    await tester.pump();
    expect(errors, isEmpty);
    final tableWide = tester.getSize(find.byType(Table));
    expect(tableWide.width, closeTo(1200, 0.5));
    final colA = tester.getTopLeft(find.text('Col A')).dx;
    final colB = tester.getTopLeft(find.text('Col B')).dx;
    final colC = tester.getTopLeft(find.text('Col C')).dx;
    expect(colB - colA, closeTo(300, 1.0));
    expect(colC - colB, closeTo(600, 1.0));

    // Narrow mobile: 390px -> columns stay uncrushed at 150:300:150 = 600px inside ScrollBox.
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpWidget(_host(const FixedTableScreen()));
    await tester.pump();
    expect(errors, isEmpty);
    final tableNarrow = tester.getSize(find.byType(Table));
    expect(tableNarrow.width, closeTo(600, 0.5));
    final nA = tester.getTopLeft(find.text('Col A')).dx;
    final nB = tester.getTopLeft(find.text('Col B')).dx;
    final nC = tester.getTopLeft(find.text('Col C')).dx;
    expect(nB - nA, closeTo(150, 1.0));
    expect(nC - nB, closeTo(300, 1.0));

    // Dynamic Type 1.5x at 390px -> zero overflow.
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    await tester.pumpWidget(_host(const FixedTableScreen()));
    await tester.pump();
    expect(errors, isEmpty);
  });

  testWidgets('3. Stacked w-full controls fill width at 390px/1440px and 1.5x with zero overflow', (tester) async {
    final errors = <FlutterErrorDetails>[];
    final prev = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = prev);

    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    for (final size in const [Size(390, 844), Size(1440, 900)]) {
      for (final scale in const [1.0, 1.5]) {
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpWidget(_host(const WfullControlsScreen()));
        await tester.pump();
        expect(errors, isEmpty, reason: 'overflow at $size scale=$scale');
      }
    }
  });

  testWidgets('4. flex-1 min-w-0 shrinks cleanly at 320px/1440px and 1.5x with zero overflow', (tester) async {
    final errors = <FlutterErrorDetails>[];
    final prev = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = prev);

    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    for (final size in const [Size(320, 700), Size(1440, 900)]) {
      for (final scale in const [1.0, 1.5]) {
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpWidget(_host(const FlexCutoffScreen()));
        await tester.pump();
        expect(errors, isEmpty, reason: 'overflow at $size scale=$scale');
      }
    }
  });

  testWidgets('5. Root ScrollBox + OverflowBox with simultaneous sticky header and fixed footer scrolls cleanly', (tester) async {
    final errors = <FlutterErrorDetails>[];
    final prev = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = prev);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 600);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_host(const StickyFixedScreen()));
    await tester.pump();
    expect(errors, isEmpty);

    // Sticky header starts at y=0, fixed footer starts at y=544 (600 - 56).
    final hdrBefore = tester.getTopLeft(find.text('Sticky Header')).dy;
    final ftrBefore = tester.getTopLeft(find.text('Fixed Footer')).dy;
    expect(hdrBefore, lessThan(20));
    expect(ftrBefore, greaterThan(540));

    // Scroll down 300px: Sticky header stays pinned near top, Fixed footer stays at bottom!
    await tester.drag(find.byType(Scrollable), const Offset(0, -300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(errors, isEmpty);

    final hdrAfter = tester.getTopLeft(find.text('Sticky Header')).dy;
    final ftrAfter = tester.getTopLeft(find.text('Fixed Footer')).dy;
    expect(hdrAfter, closeTo(hdrBefore, 1.0));
    expect(ftrAfter, closeTo(ftrBefore, 1.0));
  });
}
''');

      Future<ProcessResult> flutter(List<String> args) => Process.run(_flutter, args, workingDirectory: tmp.path);
      var pub = await flutter(['pub', 'get', '--offline']);
      if (pub.exitCode != 0) pub = await flutter(['pub', 'get']);
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');

      final analyze = await flutter(['analyze']);
      expect(analyze.exitCode, 0, reason: '${analyze.stdout}\n${analyze.stderr}');

      final live = await flutter(['test', '--no-pub', 'test/w12_widget_test.dart']);
      expect(live.exitCode, 0, reason: '${live.stdout}\n${live.stderr}');
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}
