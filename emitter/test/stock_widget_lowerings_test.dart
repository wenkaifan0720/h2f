import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String _emit(Map<String, Object?> root) {
  final page = Page.fromJson({
    'width': 390,
    'height': 844,
    'root': root,
  }, id: 'stock_case');
  final e = Emitter(page, Tokens(), options: const Options(splitStyles: false, states: true));
  e.lower();
  return e.render();
}

void main() {
  group('stock Flutter widget lowerings', () {
    test('rational fractional flex-grow lowers to GCD-scaled Expanded weights', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {'display': 'flex', 'width': '360px', 'height': '40px'},
            'children': [
              {
                'id': 'a',
                'tag': 'div',
                'style': {'display': 'block', 'flex-grow': '1', 'flex-basis': '0%', 'background-color': 'rgb(10, 10, 10)'},
              },
              {
                'id': 'b',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'flex-grow': '0.85',
                  'flex-basis': '0%',
                  'background-color': 'rgb(20, 20, 20)',
                },
              },
            ],
          },
        ],
      });
      expect(code, isNot(contains('FlexLine(')));
      expect(code, contains('Expanded('));
      expect(code, contains('flex: 20'));
      expect(code, contains('flex: 17'));
    });

    test('stacked proportional-shrink column-reverse bars lower to Column + Expanded', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'bar',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'column-reverse',
              'width': '24px',
              'height': '80px',
            },
            'children': [
              {
                'id': 'b1',
                'tag': 'div',
                'style': {'display': 'block', 'height': '60px', 'background-color': 'rgb(10, 10, 10)'},
              },
              {
                'id': 'b2',
                'tag': 'div',
                'style': {'display': 'block', 'height': '40px', 'background-color': 'rgb(20, 20, 20)'},
              },
            ],
          },
        ],
      });
      expect(code, isNot(contains('FlexLine(')));
      expect(code, contains('VerticalDirection.up'));
      expect(code, contains('flex: 3'));
      expect(code, contains('flex: 2'));
    });

    test('segmented percentage-width flex row lowers with Expanded/Spacer (gap=0) and LayoutBuilder (gap>0)', () {
      final zeroGap = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {'display': 'flex', 'height': '12px'},
            'children': [
              {
                'id': 's1',
                'tag': 'div',
                'style': {'display': 'block', 'width': '24%', 'background-color': 'rgb(31, 110, 224)'},
              },
              {
                'id': 's2',
                'tag': 'div',
                'style': {'display': 'block', 'width': '16%', 'background-color': 'rgb(31, 191, 90)'},
              },
            ],
          },
        ],
      });
      expect(zeroGap, isNot(contains('FlexLine(')));
      expect(zeroGap, contains('Expanded('));
      expect(zeroGap, contains('Spacer('));
      expect(zeroGap, contains('flex: 6'));
      expect(zeroGap, contains('flex: 4'));
      expect(zeroGap, contains('flex: 15'));

      final gapped = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {'display': 'flex', 'height': '12px', 'column-gap': '2px'},
            'children': [
              {
                'id': 's1',
                'tag': 'div',
                'style': {'display': 'block', 'width': '24%', 'background-color': 'rgb(31, 110, 224)'},
              },
              {
                'id': 's2',
                'tag': 'div',
                'style': {'display': 'block', 'width': '18%', 'background-color': 'rgb(31, 191, 90)'},
              },
            ],
          },
        ],
      });
      expect(gapped, isNot(contains('FlexLine(')));
      expect(gapped, contains('LayoutBuilder('));
      expect(gapped, contains('box.maxWidth * 0.24'));
      expect(gapped, contains('box.maxWidth * 0.18'));
    });

    test('baseline-aligned Row lowers with text-first Column and single-line ellipsis Text', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {'display': 'flex', 'align-items': 'baseline', 'justify-content': 'space-between'},
            'children': [
              {
                'id': 'col',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column'},
                'children': [
                  {
                    'id': 't1',
                    'tag': 'span',
                    'style': {'display': 'block', 'font-size': '12px'},
                    'children': [
                      {'text': 'STATUS'},
                    ],
                  },
                  {
                    'id': 't2',
                    'tag': 'span',
                    'style': {'display': 'block', 'font-size': '24px'},
                    'children': [
                      {'text': 'Active'},
                    ],
                  },
                ],
              },
              {
                'id': 'ell',
                'tag': 'span',
                'style': {
                  'display': 'block',
                  'overflow-x': 'hidden',
                  'overflow-y': 'hidden',
                  'white-space': 'nowrap',
                  'text-overflow': 'ellipsis',
                  'font-size': '14px',
                },
                'children': [
                  {'text': 'Updated just now'},
                ],
              },
            ],
          },
        ],
      });
      expect(code, isNot(contains('FlexLine(')));
      expect(code, contains('crossAxisAlignment: .baseline'));
      expect(code, contains('Column('));
    });

    test('non-stretched auto-height flex column in fixed-height flex row lowers via OverflowBox', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'chart',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'height': '112px',
              'align-items': 'flex-end',
              'justify-content': 'space-between',
            },
            'children': [
              {
                'id': 'col1',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'align-items': 'center', 'row-gap': '6px'},
                'children': [
                  {
                    'id': 'bar1',
                    'tag': 'div',
                    'style': {'display': 'block', 'width': '28px', 'height': '106px', 'background-color': 'rgb(0, 106, 106)'},
                  },
                  {
                    'id': 'lbl1',
                    'tag': 'span',
                    'style': {'display': 'block', 'font-size': '11px'},
                    'children': [
                      {'text': 'T'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      expect(code, isNot(contains('FlexLine(')));
      expect(code, contains('OverflowBox('));
      expect(code, contains('alignment: .bottomCenter'));
    });

    test('plain 1fr 1fr grid with non-grid-placed absolute overlay lowers to Row without Tracks', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'grid',
            'tag': 'div',
            'style': {
              'display': 'grid',
              'position': 'relative',
              'grid-template-columns': '1fr 1fr',
              'column-gap': '12px',
            },
            'children': [
              {
                'id': 'c1',
                'tag': 'div',
                'style': {'display': 'block', 'height': '120px', 'overflow-x': 'hidden', 'background-color': 'rgb(240, 240, 240)'},
              },
              {
                'id': 'c2',
                'tag': 'div',
                'style': {'display': 'block', 'height': '120px', 'overflow-x': 'hidden', 'background-color': 'rgb(230, 230, 230)'},
              },
              {
                'id': 'badge',
                'tag': 'div',
                'style': {
                  'display': 'flex',
                  'position': 'absolute',
                  'left': '160px',
                  'top': '40px',
                  'width': '40px',
                  'height': '40px',
                  'background-color': 'rgb(0, 0, 0)',
                },
              },
            ],
          },
        ],
      });
      expect(code, isNot(contains('Tracks(')));
      expect(code, contains('Stack('));
      expect(code, contains('Expanded('));
    });

    test('clipping fixed-height column lowers via Expanded + OverflowBox only when preceding siblings are inflexible', () {
      Map<String, Object?> makeShell({required String headerShrink}) => {
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '390px'},
        'children': [
          {
            'id': 'shell',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'column',
              'width': '390px',
              'height': '400px',
              'overflow-x': 'hidden',
              'overflow-y': 'hidden',
            },
            'children': [
              {
                'id': 'hdr',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'height': '60px',
                  'flex-shrink': headerShrink,
                  'background-color': 'rgb(255, 255, 255)',
                },
              },
              {
                'id': 'main',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'flex-grow': '1', 'flex-basis': '0%'},
                'children': [
                  {
                    'id': 'tall',
                    'tag': 'div',
                    'style': {'display': 'block', 'height': '600px', 'background-color': 'rgb(245, 245, 245)'},
                  },
                ],
              },
            ],
          },
        ],
      };
      final inflexibleCode = _emit(makeShell(headerShrink: '0'));
      expect(inflexibleCode, isNot(contains('FlexLine(')));
      expect(inflexibleCode, contains('Expanded('));
      expect(inflexibleCode, contains('OverflowBox('));

      // When a preceding header can shrink (`flex-shrink: 1`), CSS shrinks it
      // before clipping, so retain FlexLine instead of keeping full 60px.
      final shrinkableCode = _emit(makeShell(headerShrink: '1'));
      expect(shrinkableCode, contains('FlexLine('));
    });

    test('SVG with explicit width attribute inside plain Column lowers without FlexLine', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'col',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px'},
            'children': [
              {
                'id': 'lbl',
                'tag': 'div',
                'style': {'display': 'block', 'font-size': '12px'},
                'children': [
                  {'text': 'Chart'},
                ],
              },
              {
                'id': 'chart',
                'tag': 'svg',
                'style': {'display': 'block', 'margin-left': 'auto', 'margin-right': 'auto'},
                'svg': '<svg width="322" height="126" viewBox="0 0 322 126" xmlns="http://www.w3.org/2000/svg"><rect width="322" height="126"/></svg>',
              },
            ],
          },
        ],
      });
      expect(code, isNot(contains('FlexLine(')));
      expect(code, contains('SvgPicture.string('));
      expect(code, contains('Column('));
    });

    test('position: absolute flex column inside horizontal flex row keeps FlexLine instead of unbounded Column', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {
          'display': 'flex',
          'position': 'relative',
          'align-items': 'center',
          'width': '26px',
          'height': '26px',
        },
        'children': [
          {
            'id': 'abs_col',
            'tag': 'div',
            'style': {
              'position': 'absolute',
              'left': '0px',
              'top': '0px',
              'display': 'flex',
              'flex-direction': 'column',
            },
            'children': [
              {
                'id': 'ico',
                'tag': 'svg',
                'style': {'display': 'block', 'width': '26px', 'height': '26px', 'flex-shrink': '0'},
                'svg': '<svg width="26" height="26" viewBox="0 0 26 26"><circle cx="13" cy="13" r="13"/></svg>',
              },
            ],
          },
        ],
      });
      expect(code, contains('Positioned('));
      expect(code, contains('FlexLine('));
      expect(code, isNot(contains('crossAxisAlignment: .stretch')));
    });

    test('new stock-widget fast paths reject slotLoop children so loop variables remain bound', () {
      final pctRowNoGap = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {'display': 'flex', 'width': '360px', 'height': '12px'},
            'children': [
              {
                'id': 'seg',
                'tag': 'div',
                'slotLoop': {'var': 'i', 'count': '2'},
                'slotExpr': 'SizedBox(key: ValueKey(i))',
                'style': {'display': 'block', 'width': '25%', 'height': '12px'},
              },
            ],
          },
        ],
      });
      expect(pctRowNoGap, contains('for (var i = 0; i < 2; i++)'));

      final pctRowGap = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {'display': 'flex', 'column-gap': '4px', 'width': '360px', 'height': '12px'},
            'children': [
              {
                'id': 'seg',
                'tag': 'div',
                'slotLoop': {'var': 'i', 'count': '2'},
                'slotExpr': 'SizedBox(key: ValueKey(i))',
                'style': {'display': 'block', 'width': '25%', 'height': '12px'},
              },
            ],
          },
        ],
      });
      expect(pctRowGap, contains('for (var i = 0; i < 2; i++)'));

      final colShrink = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'bar',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'column', 'width': '24px', 'height': '80px'},
            'children': [
              {
                'id': 'b1',
                'tag': 'div',
                'slotLoop': {'var': 'i', 'count': '2'},
                'slotExpr': 'SizedBox(key: ValueKey(i))',
                'style': {'display': 'block', 'height': '60px'},
              },
              {
                'id': 'b2',
                'tag': 'div',
                'style': {'display': 'block', 'height': '40px'},
              },
            ],
          },
        ],
      });
      expect(colShrink, contains('for (var i = 0; i < 2; i++)'));
    });

    test('gapped percentage row inside stretching flex row avoids LayoutBuilder under IntrinsicHeight', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'align-items': 'stretch', 'width': '360px'},
        'children': [
          {
            'id': 'lbl',
            'tag': 'div',
            'style': {'display': 'block', 'flex-shrink': '0'},
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
            'children': [
              {'text': 'Label'},
            ],
          },
          {
            'id': 'inner',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-grow': '1', 'flex-basis': '0%', 'min-width': '0px', 'column-gap': '8px'},
            'children': [
              {
                'id': 'a',
                'tag': 'div',
                'style': {'display': 'block', 'width': '45%', 'height': '50px', 'background-color': 'rgb(10, 10, 10)'},
              },
              {
                'id': 'b',
                'tag': 'div',
                'style': {'display': 'block', 'width': '45%', 'height': '20px', 'background-color': 'rgb(20, 20, 20)'},
              },
            ],
          },
        ],
      });
      expect(code, isNot(contains('LayoutBuilder(')));
    });

    test('percentage row retains FlexLine when gapped items overflow container or mix fixed/auto heights in stretch', () {
      // Two 45% items + 20px gap in 100px = 110px > 100px: must shrink to 40px each via FlexLine.
      final overflowGap = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'width': '100px', 'height': '20px', 'column-gap': '20px'},
        'children': [
          {
            'id': 'a',
            'tag': 'div',
            'style': {'display': 'block', 'width': '45%', 'height': '20px', 'background-color': 'rgb(10, 10, 10)'},
          },
          {
            'id': 'b',
            'tag': 'div',
            'style': {'display': 'block', 'width': '45%', 'height': '20px', 'background-color': 'rgb(20, 20, 20)'},
          },
        ],
      });
      expect(overflowGap, contains('FlexLine('));

      // Mixed fixed 10px height + auto height in stretched 200x40 50% row: must not stretch 10px to 40px.
      final mixedH = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'width': '200px', 'height': '40px', 'align-items': 'stretch'},
        'children': [
          {
            'id': 'a',
            'tag': 'div',
            'style': {'display': 'block', 'width': '50%', 'height': '10px', 'background-color': 'rgb(10, 10, 10)'},
          },
          {
            'id': 'b',
            'tag': 'div',
            'style': {'display': 'block', 'width': '50%', 'background-color': 'rgb(20, 20, 20)'},
          },
        ],
      });
      expect(mixedH, contains('FlexLine('));
    });

    test('partial flex-grow with total active grow < 1 retains FlexLine on both row and column', () {
      final rowPartial = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'width': '200px', 'height': '40px'},
        'children': [
          {
            'id': 'a',
            'tag': 'div',
            'style': {
              'display': 'block',
              'flex-grow': '0.5',
              'flex-shrink': '1',
              'flex-basis': '0%',
              'min-width': '0px',
              'background-color': 'rgb(10, 10, 10)',
            },
          },
        ],
      });
      expect(rowPartial, contains('FlexLine('));
      expect(rowPartial, isNot(contains('Expanded(')));

      final colPartial = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'column', 'width': '40px', 'height': '200px'},
        'children': [
          {
            'id': 'a',
            'tag': 'div',
            'style': {
              'display': 'block',
              'flex-grow': '0.5',
              'flex-shrink': '1',
              'flex-basis': '0%',
              'min-height': '0px',
              'background-color': 'rgb(10, 10, 10)',
            },
          },
        ],
      });
      expect(colPartial, contains('FlexLine('));
      expect(colPartial, isNot(contains('Expanded(')));
    });

    test('stacked column shrink rejects stated flex-basis and gaps exceeding container height', () {
      final statedBasis = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'column', 'width': '40px', 'height': '80px'},
        'children': [
          {
            'id': 'a',
            'tag': 'div',
            'style': {'display': 'block', 'height': '60px', 'flex-basis': '20px', 'background-color': 'rgb(10, 10, 10)'},
          },
          {
            'id': 'b',
            'tag': 'div',
            'style': {'display': 'block', 'height': '40px', 'flex-basis': '20px', 'background-color': 'rgb(20, 20, 20)'},
          },
        ],
      });
      expect(statedBasis, contains('FlexLine('));

      final hugeGap = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'column', 'width': '40px', 'height': '20px', 'row-gap': '32px'},
        'children': [
          {
            'id': 'a',
            'tag': 'div',
            'style': {'display': 'block', 'height': '16px', 'background-color': 'rgb(10, 10, 10)'},
          },
          {
            'id': 'b',
            'tag': 'div',
            'style': {'display': 'block', 'height': '16px', 'background-color': 'rgb(20, 20, 20)'},
          },
        ],
      });
      expect(hugeGap, contains('FlexLine('));
    });

    test('border-box padding hoisting excludes abspos containing blocks and interactive items', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'width': '300px', 'height': '40px'},
        'children': [
          {
            'id': 'rel',
            'tag': 'div',
            'style': {
              'display': 'block',
              'position': 'relative',
              'box-sizing': 'border-box',
              'flex-grow': '1',
              'flex-basis': '0%',
              'min-width': '0px',
              'padding-left': '30px',
            },
            'children': [
              {
                'id': 'badge',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'position': 'absolute',
                  'left': '0px',
                  'top': '0px',
                  'width': '10px',
                  'height': '10px',
                  'background-color': 'rgb(255, 0, 0)',
                },
              },
            ],
          },
          {
            'id': 'sib',
            'tag': 'div',
            'style': {
              'display': 'block',
              'box-sizing': 'border-box',
              'flex-grow': '1',
              'flex-basis': '0%',
              'min-width': '0px',
            },
          },
        ],
      });
      // Must NOT hoist 30px padding out of positioned `rel` into a sibling SizedBox.
      expect(code, contains('FlexLine('));
      expect(code, isNot(contains('SizedBox(width: 30)')));
    });

    test('single-child column fast exits preserve slotLoop on height:100% and growing text children', () {
      final fullHeightLoop = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'column', 'width': '120px', 'height': '80px'},
        'children': [
          {
            'id': 'item',
            'tag': 'div',
            'slotLoop': {'var': 'i', 'count': '2'},
            'slotExpr': 'SizedBox(key: ValueKey(i))',
            'style': {'display': 'block', 'height': '100%'},
          },
        ],
      });
      expect(fullHeightLoop, contains('for (var i = 0; i < 2; i++)'));
      expect(fullHeightLoop, contains('ValueKey(i)'));

      final growingLoop = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'column', 'width': '120px', 'height': '80px'},
        'children': [
          {
            'id': 'item',
            'tag': 'div',
            'slotLoop': {'var': 'i', 'count': '2'},
            'slotExpr': 'SizedBox(key: ValueKey(i))',
            'style': {'display': 'block', 'flex-grow': '1', 'flex-basis': '0%'},
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
            'children': [
              {'text': 'Fallback'},
            ],
          },
        ],
      });
      expect(growingLoop, contains('for (var i = 0; i < 2; i++)'));
      expect(growingLoop, contains('ValueKey(i)'));
    });

    test('percentage rows retain FlexLine when capped, flex-shrunk, fluid-narrow, or cross-axis max-height constrained', () {
      // 300px row capped by max-width: 100px with two 45% + 20px gap must NOT hardcode 135px cells.
      final capped = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'width': '300px',
              'max-width': '100px',
              'height': '20px',
              'column-gap': '20px',
            },
            'children': [
              {'id': 'a', 'tag': 'div', 'style': {'display': 'block', 'width': '45%', 'height': '20px'}},
              {'id': 'b', 'tag': 'div', 'style': {'display': 'block', 'width': '45%', 'height': '20px'}},
            ],
          },
        ],
      });
      expect(capped, contains('FlexLine('));
      expect(capped, isNot(contains('width: 135')));

      // 300px row flex-shrunk inside 100px flex row must NOT hardcode 135px cells.
      final flexShrunk = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'outer',
            'tag': 'div',
            'style': {'display': 'flex', 'width': '100px'},
            'children': [
              {
                'id': 'row',
                'tag': 'div',
                'style': {'display': 'flex', 'width': '300px', 'height': '20px', 'column-gap': '20px'},
                'children': [
                  {'id': 'a', 'tag': 'div', 'style': {'display': 'block', 'width': '45%', 'height': '20px'}},
                  {'id': 'b', 'tag': 'div', 'style': {'display': 'block', 'width': '45%', 'height': '20px'}},
                ],
              },
            ],
          },
        ],
      });
      expect(flexShrunk, contains('FlexLine('));
      expect(flexShrunk, isNot(contains('width: 135')));

      // Fluid 25% row with two 45% + 20px gap must retain FlexLine.
      final fluid25 = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {'display': 'flex', 'width': '25%', 'height': '20px', 'column-gap': '20px'},
            'children': [
              {'id': 'a', 'tag': 'div', 'style': {'display': 'block', 'width': '45%', 'height': '20px'}},
              {'id': 'b', 'tag': 'div', 'style': {'display': 'block', 'width': '45%', 'height': '20px'}},
            ],
          },
        ],
      });
      expect(fluid25, contains('FlexLine('));

      // 200x40 row with two 50% children where one has max-height: 10px must retain FlexLine.
      final maxHeightChild = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {'display': 'flex', 'width': '200px', 'height': '40px', 'align-items': 'stretch'},
            'children': [
              {
                'id': 'a',
                'tag': 'div',
                'style': {'display': 'block', 'width': '50%', 'max-height': '10px', 'background-color': 'rgb(10, 10, 10)'},
              },
              {
                'id': 'b',
                'tag': 'div',
                'style': {'display': 'block', 'width': '50%', 'background-color': 'rgb(20, 20, 20)'},
              },
            ],
          },
        ],
      });
      expect(maxHeightChild, contains('FlexLine('));

      // Nested shrinking flex ancestor: 100x40 flex parent shrinks 300px block (min-width: 0)
      // containing gapped 45%+45% row -> must retain FlexLine (not trust ancestor 300px width).
      final nestedShrink300 = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'outer',
            'tag': 'div',
            'style': {'display': 'flex', 'width': '100px', 'height': '40px'},
            'children': [
              {
                'id': 'mid',
                'tag': 'div',
                'style': {'display': 'block', 'width': '300px', 'min-width': '0px'},
                'children': [
                  {
                    'id': 'row',
                    'tag': 'div',
                    'style': {'display': 'flex', 'height': '20px', 'column-gap': '20px'},
                    'children': [
                      {'id': 'a', 'tag': 'div', 'style': {'display': 'block', 'width': '45%', 'height': '20px'}},
                      {'id': 'b', 'tag': 'div', 'style': {'display': 'block', 'width': '45%', 'height': '20px'}},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      expect(nestedShrink300, contains('FlexLine('));
      expect(nestedShrink300, isNot(contains('LayoutBuilder(')));

      // Nested shrinking flex ancestor: 100px flex parent shrinks 1000px block containing 25% gapped row.
      final nestedShrink1000 = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '360px'},
        'children': [
          {
            'id': 'outer',
            'tag': 'div',
            'style': {'display': 'flex', 'width': '100px', 'height': '40px'},
            'children': [
              {
                'id': 'mid',
                'tag': 'div',
                'style': {'display': 'block', 'width': '1000px', 'min-width': '0px'},
                'children': [
                  {
                    'id': 'row',
                    'tag': 'div',
                    'style': {'display': 'flex', 'width': '25%', 'height': '20px', 'column-gap': '20px'},
                    'children': [
                      {'id': 'a', 'tag': 'div', 'style': {'display': 'block', 'width': '45%', 'height': '20px'}},
                      {'id': 'b', 'tag': 'div', 'style': {'display': 'block', 'width': '45%', 'height': '20px'}},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      expect(nestedShrink1000, contains('FlexLine('));
      expect(nestedShrink1000, isNot(contains('LayoutBuilder(')));
    });

    test('partial flex-grow with content (default min-height: auto) retains FlexLine instead of OverflowBox exit', () {
      final colPartialContent = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '200px'},
        'children': [
          {
            'id': 'col',
            'tag': 'div',
            'style': {'display': 'flex', 'flex-direction': 'column', 'width': '120px', 'height': '200px'},
            'children': [
              {
                'id': 'a',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'flex-grow': '0.5',
                  'flex-shrink': '1',
                  'flex-basis': '0%',
                  'background-color': 'rgb(10, 10, 10)',
                },
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(255, 255, 255)'},
                'children': [
                  {'text': 'Half'},
                ],
              },
            ],
          },
        ],
      });
      expect(colPartialContent, contains('FlexLine('));
      expect(colPartialContent, contains('grow: 0.5'));
      expect(colPartialContent, isNot(contains('maxHeight: double.infinity')));
    });
  });
}
