import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// Regression tests for Rounds 1–9 fidelity fixes and idiomatic Flutter lowering.
void main() {
  String emitPage(
    Map<String, Object?> root, {
    int width = 390,
    int height = 844,
    bool foldRepeats = true,
    bool splitStyles = false,
    bool sourceShapeOnly = true,
  }) {
    final page = Page.fromJson({
      'viewport': {'width': width, 'height': height},
      'root': root,
    }, id: 'test_screen');
    final tokens = Tokens();
    final emitter = Emitter(
      page,
      tokens,
      options: Options(
        plain: true,
        foldRepeats: foldRepeats,
        splitStyles: splitStyles,
        sourceShapeOnly: sourceShapeOnly,
      ),
    )..lower();
    tokens.frozen = true;
    final rendered = emitter.render();
    final tokenDecls = tokens.declarations().join('\n');
    return '$tokenDecls\n$rendered';
  }

  Map<String, Object?> inBody(Map<String, Object?> child) => {
    'id': 'root_body',
    'tag': 'body',
    'style': {'display': 'block'},
    'children': [child],
  };

  test('R1: display:inline chip with vertical padding protruding past parent line-box stays in InlineFlow', () {
    final code = emitPage({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '300px'},
      'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
      'children': [
        {'text': 'Ranked '},
        {
          'id': 'e1',
          'tag': 'span',
          'style': {
            'display': 'inline',
            'padding-top': '4px',
            'padding-bottom': '4px',
            'padding-left': '6px',
            'padding-right': '6px',
            'background-color': 'rgb(230, 240, 250)',
          },
          'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
          'children': [
            {'text': '9.4'},
          ],
        },
        {'text': ' by friends'},
      ],
    });
    expect(code, contains('InlineFlow('));
    expect(code, isNot(contains('WidgetSpan(')));
  });

  test('R2: grid 1fr item with explicit wider width wraps in OverflowBox(fit: .deferToChild) inside Expanded', () {
    final code = emitPage({
      'id': 'e0',
      'tag': 'div',
      'style': {
        'display': 'grid',
        'width': '350px',
        'grid-template-columns': '1fr 1fr 1fr',
        'column-gap': '8px',
      },
      'children': [
        for (var i = 0; i < 3; i++)
          {
            'id': 'e${i + 1}',
            'tag': 'div',
            'style': {'display': 'block', 'width': '124px', 'height': '160px', 'background-color': 'rgb(200, 200, 200)'},
            'children': const <Object>[],
          },
      ],
    });
    expect(code, contains('Expanded('));
    expect(code, contains('OverflowBox('));
    expect(code, contains('.deferToChild'));
    expect(code, isNot(contains('Tracks(')));
  });

  test('R3: single-line mixed-size Text.rich skips spurious StrutStyle', () {
    final code = emitPage({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '240px'},
      'text': {'font-size': '28px', 'line-height': '32px', 'color': 'rgb(0, 0, 0)'},
      'children': [
        {'text': '52 '},
        {
          'id': 'e1',
          'tag': 'span',
          'style': {'display': 'inline'},
          'text': {'font-size': '14px', 'line-height': '32px', 'color': 'rgb(100, 100, 100)'},
          'children': [
            {'text': 'bpm'},
          ],
        },
      ],
    });
    expect(code, contains('Text.rich('));
    expect(code, isNot(contains('StrutStyle(')));
  });

  test('R4 & R8: standalone display:inline img with width:100% preserves descender gap without InlineFlow', () {
    final code = emitPage({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '350px'},
      'text': {'font-size': '16px', 'line-height': '24px', 'color': 'rgb(0, 0, 0)'},
      'children': [
        {
          'id': 'e1',
          'tag': 'img',
          'attrs': {'src': 'picture:hero'},
          'natural': [1024, 512],
          'style': {'display': 'inline', 'width': '100%', 'height': '178px', 'object-fit': 'cover'},
          'children': const <Object>[],
        },
      ],
    });
    expect(code, isNot(contains('InlineFlow(')));
    expect(code, isNot(contains('FractionalWidth(')));
    expect(code, contains('only(bottom: 7)'));
    expect(code, contains('height: 178'));
  });

  test('R5: fluid clamp() font-size and em letter-spacing emit continuous responsive expressions', () {
    final code = emitPage({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block'},
      'children': [
        {
          'id': 'e1',
          'tag': 'h1',
          'style': {
            'display': 'block',
            'font-size': 'clamp(36px, 4.6vw, 62px)',
            'line-height': '1.02',
            'letter-spacing': '-1.1776px',
          },
          'text': {
            'font-size': '47.104px',
            'line-height': '48.0461px',
            'letter-spacing': '-1.1776px',
            'color': 'rgb(26, 22, 19)',
          },
          'ranges': [
            {
              'min': 0,
              'max': 639,
              'style': {'font-size': '36px', 'letter-spacing': '-0.9px'},
              'text': {'font-size': '36px', 'line-height': '36.72px', 'letter-spacing': '-0.9px'},
            },
            {
              'min': 1181,
              'max': null,
              'style': {'letter-spacing': '-1.55px'},
              'text': {'font-size': '62px', 'line-height': '63.24px', 'letter-spacing': '-1.55px'},
            },
          ],
          'children': [
            {'text': 'Houses that hold the quiet of a place.'},
          ],
        },
      ],
    }, width: 1024, height: 900);
    expect(code, contains('.clamp(36, 62)'));
    expect(code, contains('* -0.025'));
    // Fluid branch (>= 640) must use unitless LineBox(height: 1.02), never a fixed-px lineHeight.
    expect(code, contains('LineBox('));
    expect(code, contains('height: 1.02'));
    expect(code, isNot(contains('lineHeight: 48')));
  });

  test('R5: aligned single-column grid with width:100% max-width child does not wrap in ShrinkWidth', () {
    final code = emitPage(inBody({
      'id': 'e0',
      'tag': 'div',
      'style': {
        'display': 'grid',
        'align-items': 'center',
        'justify-items': 'center',
        'width': '350px',
      },
      'children': [
        {
          'id': 'e1',
          'tag': 'div',
          'style': {
            'display': 'block',
            'width': '100%',
            'max-width': '368px',
            'aspect-ratio': '1.586 / 1',
            'background-color': 'rgb(200, 200, 200)',
          },
          'children': const <Object>[],
        },
      ],
    }));
    expect(code, isNot(contains('ShrinkWidth(')));
    expect(code, contains('maxWidth: 368'));
    expect(code, contains('.topCenter'));
  });

  test('R5: split display:inline wrapping a block child ignores height/overflow per CSS 2.1', () {
    final code = emitPage({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '300px'},
      'children': [
        {
          'id': 'e1',
          'tag': 'span',
          'style': {
            'display': 'inline',
            'height': '4px',
            'overflow-x': 'hidden',
            'overflow-y': 'hidden',
            'background-color': 'rgb(230, 230, 230)',
          },
          'children': [
            {
              'id': 'e2',
              'tag': 'i',
              'style': {'display': 'block', 'width': '100%', 'height': '100%', 'background-color': 'rgb(0, 0, 0)'},
              'children': const <Object>[],
            },
          ],
        },
      ],
    });
    expect(code, isNot(contains('height: 4')));
    expect(code, isNot(contains('ClipRect(')));
  });

  test('R5: unhooked self-closing <status-bar> / <icon> with children preserves real content', () {
    final code = emitPage({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'flex', 'flex-direction': 'column', 'width': '390px'},
      'children': [
        {
          'id': 'e1',
          'tag': 'status-bar',
          'style': {'display': 'inline'},
          'children': [
            {
              'id': 'e2',
              'tag': 'div',
              'style': {'display': 'block'},
              'text': {'font-size': '16px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
              'children': [
                {'text': 'Mill Street Bakehouse'},
              ],
            },
          ],
        },
      ],
    });
    expect(code, contains('Mill Street Bakehouse'));
    expect(code, isNot(contains('StatusBarSlot(')));
  });

  test('R6 & R8: clipping auto-height doc root lowers to SingleChildScrollView without nested FlexLine/ClipRect', () {
    final code = emitPage({
      'id': 'e0',
      'tag': 'html',
      'style': {'display': 'block', 'overflow-x': 'hidden', 'overflow-y': 'hidden'},
      'children': [
        {
          'id': 'e1',
          'tag': 'body',
          'style': {'display': 'block', 'overflow-x': 'hidden', 'overflow-y': 'hidden'},
          'children': [
            {
              'id': 'e2',
              'tag': 'div',
              'style': {
                'display': 'flex',
                'flex-direction': 'column',
                'width': '390px',
                'height': '844px',
                'overflow-x': 'clip',
                'overflow-y': 'clip',
              },
              'children': [
                {
                  'id': 'e3',
                  'tag': 'div',
                  'style': {
                    'display': 'flex',
                    'flex-direction': 'column',
                    'width': '390px',
                    'height': '844px',
                    'background-color': 'rgb(245, 245, 247)',
                    'overflow-x': 'hidden',
                    'overflow-y': 'hidden',
                  },
                  'children': [
                    {
                      'id': 'e4',
                      'tag': 'div',
                      'style': {'display': 'block'},
                      'text': {'font-size': '18px', 'line-height': '22px', 'color': 'rgb(0, 0, 0)'},
                      'children': [
                        {'text': 'Hello World'},
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
      ],
    });
    expect(code, contains('SingleChildScrollView('));
    expect(code, isNot(contains('ScrollBox(')));
    expect(code, isNot(contains('FlexLine(')));
    expect(code, isNot(contains('FlexCell(')));
    expect(RegExp(r'ClipRect\(\s*child:\s*ClipRect\(').hasMatch(code), isFalse);
  });

  test('R6: column-reverse lowers to native Column(verticalDirection: VerticalDirection.up)', () {
    final code = emitPage(inBody({
      'id': 'e0',
      'tag': 'div',
      'style': {
        'display': 'flex',
        'flex-direction': 'column-reverse',
        'width': '20px',
        'height': '100px',
      },
      'children': [
        {
          'id': 'e1',
          'tag': 'div',
          'style': {'display': 'block', 'height': '30px', 'background-color': 'rgb(220, 80, 80)'},
          'children': const <Object>[],
        },
        {
          'id': 'e2',
          'tag': 'div',
          'style': {'display': 'block', 'height': '40px', 'background-color': 'rgb(80, 140, 220)'},
          'children': const <Object>[],
        },
      ],
    }));
    expect(code, contains('Column('));
    expect(code, contains('VerticalDirection.up'));
    expect(code, isNot(contains('FlexLine(')));
  });

  test('R7 & R8: fitting multi-shrink pill row lowers to Row without FlexLine or IntrinsicWidth(Text)', () {
    final code = emitPage(inBody({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'flex', 'width': '358px', 'column-gap': '8px'},
      'children': [
        for (final (i, city) in ['New York', 'Tokyo', 'Paris'].indexed)
          {
            'id': 'e${i + 1}',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'align-items': 'center',
              'justify-content': 'center',
              'padding-left': '10px',
              'padding-right': '10px',
              'padding-top': '6px',
              'padding-bottom': '6px',
              'background-color': 'rgb(240, 240, 240)',
              'border-top-left-radius': '999px',
              'border-top-right-radius': '999px',
              'border-bottom-right-radius': '999px',
              'border-bottom-left-radius': '999px',
            },
            'text': {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(20, 20, 20)'},
            'children': [
              {'text': city},
            ],
          },
      ],
    }));
    expect(code, contains('Row('));
    expect(code, isNot(contains('FlexLine(')));
    expect(code, isNot(contains('IntrinsicWidth(')));
  });

  test('R9: tokens.dart hoists repeated FontFeature preset lists', () {
    final code = emitPage({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '320px'},
      'children': [
        {
          'id': 'e1',
          'tag': 'div',
          'style': {'display': 'block'},
          'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(30, 30, 30)'},
          'children': [
            {'text': 'Body one'},
          ],
        },
        {
          'id': 'e1b',
          'tag': 'div',
          'style': {'display': 'block'},
          'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(30, 30, 30)'},
          'children': [
            {'text': 'Body two'},
          ],
        },
        {
          'id': 'e2',
          'tag': 'div',
          'style': {'display': 'block'},
          'text': {
            'font-size': '20px',
            'line-height': '24px',
            'letter-spacing': '-0.4px',
            'color': 'rgb(10, 10, 10)',
          },
          'children': [
            {'text': 'Heading One'},
          ],
        },
        {
          'id': 'e3',
          'tag': 'div',
          'style': {'display': 'block'},
          'text': {
            'font-size': '18px',
            'line-height': '22px',
            'letter-spacing': '-0.3px',
            'color': 'rgb(20, 20, 20)',
          },
          'children': [
            {'text': 'Heading Two'},
          ],
        },
      ],
    }, sourceShapeOnly: false);
    expect(code, contains('const _noLigatures ='));
  });

  test('R9: interleaved divider + repeated extracted widget pairs fold via collection-for spread', () {
    final code = emitPage(inBody({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'flex', 'flex-direction': 'column', 'width': '350px'},
      'children': [
        for (final (i, label) in ['Split 1', 'Split 2', 'Split 3', 'Split 4'].indexed) ...[
          {
            'id': 'div_$i',
            'tag': 'div',
            'style': {'display': 'block', 'height': '1px', 'background-color': 'rgb(220, 220, 220)'},
            'children': const <Object>[],
          },
          {
            'id': 'row_$i',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'justify-content': 'space-between',
              'align-items': 'center',
              'padding-top': '10px',
              'padding-bottom': '10px',
              'padding-left': '12px',
              'padding-right': '12px',
              'background-color': 'rgb(255, 255, 255)',
            },
            'children': [
              {
                'id': 'rl_$i',
                'tag': 'span',
                'style': {'display': 'block'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(20, 20, 20)'},
                'children': [
                  {'text': label},
                ],
              },
              {
                'id': 'rv_$i',
                'tag': 'span',
                'style': {'display': 'block'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(100, 100, 100)'},
                'children': [
                  {'text': '8:0$i'},
                ],
              },
            ],
          },
        ],
      ],
    }));
    expect(code, contains('for (final '));
    expect(code, contains('...['));
  });

  test('R10: css_box import scan ignores string literals like Cash Balance and Latest 20 Tracks', () {
    final code = emitPage(inBody({
      'id': 't1',
      'tag': 'div',
      'style': {'display': 'block'},
      'text': {'font-size': '16px', 'line-height': '20px', 'color': 'rgb(20, 20, 20)'},
      'children': [
        {'text': 'Cash Balance · Latest 20 Tracks'},
      ],
    }));
    expect(code, isNot(contains("import 'package:css_box/css_box.dart';")));
  });

  test('R10: standalone display:inline img inside fixed-height parent stays in InlineFlow instead of shrinking', () {
    final code = emitPage(inBody({
      'id': 'hero',
      'tag': 'div',
      'style': {
        'display': 'block',
        'height': '82px',
        'overflow-x': 'hidden',
        'overflow-y': 'hidden',
      },
      'text': {'font-size': '16px', 'line-height': '22px'},
      'children': [
        {
          'id': 'photo',
          'tag': 'img',
          'attrs': {'src': 'pic.png'},
          'style': {
            'display': 'inline',
            'width': '100%',
            'height': '140px',
            'object-fit': 'cover',
          },
        },
      ],
    }));
    expect(code, contains('InlineFlow('));
    expect(code, isNot(contains('padding: const .only(bottom:')));
  });

  test('R10: flex row inside table-cell does not assume 240px room and stays shrinkable FlexLine', () {
    final code = emitPage(inBody({
      'id': 'tbl',
      'tag': 'table',
      'style': {'display': 'table', 'width': '100%'},
      'children': [
        {
          'id': 'tr1',
          'tag': 'tr',
          'style': {'display': 'table-row'},
          'children': [
            {
              'id': 'td1',
              'tag': 'td',
              'style': {'display': 'table-cell'},
              'children': [
                {
                  'id': 'cell_flex',
                  'tag': 'span',
                  'style': {'display': 'flex', 'align-items': 'center', 'column-gap': '6px'},
                  'text': {'font-size': '14px', 'line-height': '18px'},
                  'children': [
                    {
                      'id': 'dot',
                      'tag': 'span',
                      'style': {'display': 'block', 'width': '8px', 'height': '8px'},
                      'children': const <Object>[],
                    },
                    {'text': 'Station Name'},
                  ],
                },
              ],
            },
          ],
        },
      ],
    }));
    expect(code, contains('FlexLine('));
  });

  test('R10: inline margin gap WidgetSpan uses aboveBaseline (no line inflation, no computeDryBaseline crash)', () {
    final code = emitPage(inBody({
      'id': 'p1',
      'tag': 'p',
      'style': {'display': 'block'},
      'text': {'font-size': '16px', 'line-height': '22px'},
      'children': [
        {
          'id': 's1',
          'tag': 'span',
          'style': {'display': 'inline', 'margin-right': '6px'},
          'text': {'font-size': '14px', 'font-weight': '700'},
          'children': [
            {'text': '01'},
          ],
        },
        {'text': 'Roast profile'},
      ],
    }));
    expect(code, contains('WidgetSpan('));
    expect(code, contains('PlaceholderAlignment.aboveBaseline'));
    expect(code, isNot(contains('PlaceholderAlignment.baseline')));
  });
}
