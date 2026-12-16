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

    test('clipping fixed-height column with last growing child lowers via Expanded + OverflowBox', () {
      final code = _emit({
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
                'style': {'display': 'block', 'height': '60px', 'background-color': 'rgb(255, 255, 255)'},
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
      });
      expect(code, isNot(contains('FlexLine(')));
      expect(code, contains('Expanded('));
      expect(code, contains('OverflowBox('));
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
  });
}
