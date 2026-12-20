/// Spec-level unit tests for CSS Values 4 math/env, CSS Grid 2 track math &
/// viewport gaps, CSS Positioned min/max clamping & percentage math, CSS Display
/// 3 `display: contents`, and CSS Flexbox 1 §9.4 form-control cross-axis stretch.
library;

import 'package:h2f/h2f.dart';
import 'package:h2f/src/css/length.dart';
import 'package:test/test.dart';

String _emit(Map<String, dynamic> root, {double width = 390, double height = 844, bool referenceOnly = true}) {
  final page = Page.fromJson(
    {
      'viewport': {'width': width, 'height': height},
      'fonts': const [],
      'root': root,
    },
    id: 'spec_layout',
  );
  final tokens = Tokens();
  final em = Emitter(page, tokens, options: Options(referenceOnly: referenceOnly, plain: !referenceOnly, keys: false));
  em.lower();
  em.render();
  tokens.frozen = true;
  return em.render();
}

void main() {
  group('CSS Environment Variables 1 §2 & CSS Values 4 §10 length math', () {
    test('expands env(name, fallback) inside calc() and standalone', () {
      expect(parseLen('env(safe-area-inset-bottom, 12px)')?.px, closeTo(0, 1e-6));
      expect(parseLen('env(unknown-env, 12px)')?.px, closeTo(12, 1e-6));
      expect(parseLen('env(safe-area-inset-bottom)')?.px, closeTo(0, 1e-6));
      expect(parseLen('calc(78px + env(safe-area-inset-bottom, 0px))')?.px, closeTo(78, 1e-6));
      expect(parseLen('calc(78px + env(unknown-env, 16px))')?.px, closeTo(94, 1e-6));
    });

    test('folds linear percentage calc() with multiplication and nested parentheses', () {
      final l = parseLen('calc(0.465116 * (100% - 12px - 16px))');
      expect(l, isNotNull);
      expect(l!.share, closeTo(0.465116, 1e-6));
      expect(l.px, closeTo(0.465116 * -28, 1e-4));

      final l2 = parseLen('calc((100% - 24px) / 3)');
      expect(l2, isNotNull);
      expect(l2!.share, closeTo(1 / 3, 1e-6));
      expect(l2.px, closeTo(-8, 1e-4));
    });

    test('percentLengthExpression emits non-linear percentage min/max/clamp', () {
      final expr = percentLengthExpression('max(100%, 320px)', basis: 'box.maxWidth');
      expect(expr, isNotNull);
      expect(expr, contains('math.max<double>'));
      expect(expr, contains('box.maxWidth'));
      expect(expr, contains('320'));
    });
  });

  group('CSS Grid 2 §7.2.1 track min/max/clamp & viewport-reactive gaps', () {
    test('emits TrackSize.least, TrackSize.most, TrackSize.clamp and viewport gap expressions', () {
      final code = _emit({
        'id': 'e0',
        'tag': 'div',
        'style': {
          'display': 'grid',
          'grid-auto-flow': 'column',
          'grid-auto-columns': 'min(80%, 300px)',
          'grid-template-rows': 'clamp(40px, 20%, 120px) max(10%, 64px)',
          'row-gap': 'clamp(28px, 3vw, 36px)',
          'column-gap': 'clamp(20px, 2.4vw, 32px)',
        },
        'children': [
          {'id': 'e1', 'tag': 'div', 'style': {'display': 'block'}, 'children': const []},
        ],
      });
      expect(code, contains('TrackSize.least(TrackSize.fraction(0.8), TrackSize.fixed(300)'));
      expect(code, contains('TrackSize.clamp(TrackSize.fixed(40), TrackSize.fraction(0.2), TrackSize.fixed(120)'));
      expect(code, contains('TrackSize.most(TrackSize.fraction(0.1), TrackSize.fixed(64)'));
      expect(code, contains('width * 0.03'));
      expect(code, contains('width * 0.024'));
    });
  });

  group('CSS Positioned 3 §4 min/max clamping and non-linear percentage math', () {
    test('clamps calc(100% - 40px) by max-width and evaluates max(100%, 320px) in LayoutBuilder', () {
      final code = _emit({
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block', 'position': 'relative'},
        'children': [
          {
            'id': 'e1',
            'tag': 'div',
            'style': {
              'display': 'block',
              'position': 'fixed',
              'left': '50%',
              'bottom': 'calc(78px + env(safe-area-inset-bottom, 0px))',
              'width': 'calc(100% - 40px)',
              'max-width': '448px',
            },
            'children': const [],
          },
          {
            'id': 'e2',
            'tag': 'div',
            'style': {
              'display': 'block',
              'position': 'absolute',
              'top': 'calc(100% + 6px)',
              'left': '0px',
              'width': 'max(100%, 320px)',
              'max-width': 'calc(-32px + 100vw)',
            },
            'children': const [],
          },
        ],
      });
      expect(code, contains('bottom: 78'));
      expect(code, contains('.clamp(0.0, (448).clamp(0.0, double.infinity).toDouble())'));
      expect(code, contains('math.max<double>(box.maxWidth * 1, 320)'));
    });
  });

  group('CSS Values 4 viewport margins, Display 3 contents, Flexbox §9.4 input stretch', () {
    test('preserves clamp() vertical margin in block flow without dropping to zero', () {
      final code = _emit({
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'children': [
          {'id': 'e1', 'tag': 'div', 'style': {'display': 'block', 'height': '20px'}, 'children': const []},
          {
            'id': 'e2',
            'tag': 'div',
            'style': {'display': 'block', 'margin-top': 'clamp(48px, 7vw, 96px)', 'height': '20px'},
            'children': const [],
          },
        ],
      });
      expect(code, contains('context.w * 0.07'));
    });

    test('flattens display: contents children directly into parent grid', () {
      final code = _emit({
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'grid', 'grid-template-columns': '1fr 1fr'},
        'children': [
          {
            'id': 'e1',
            'tag': 'div',
            'style': {'display': 'contents'},
            'children': [
              {
                'id': 'e2',
                'tag': 'p',
                'style': {'display': 'block', 'grid-column-start': '1', 'grid-column-end': '-1'},
                'children': [{'text': 'Full row'}],
              },
            ],
          },
        ],
      });
      expect(code, contains('column: 0'));
      expect(code, contains('columnEnd: -1'));
    });

    test('does not lock auto-width email input to intrinsic width inside column flex stretch', () {
      final code = _emit({
        'id': 'e0',
        'tag': 'form',
        'style': {'display': 'flex', 'flex-direction': 'column'},
        'children': [
          {
            'id': 'e1',
            'tag': 'input',
            'attrs': {'type': 'email'},
            'control': {'kind': 'email', 'placeholder': 'a@b.com', 'value': ''},
            'style': {'display': 'inline-block', 'box-sizing': 'border-box', 'flex-grow': '1', 'flex-basis': '0%'},
            'children': const [],
          },
        ],
      });
      // Should NOT have a locked synthetic crossSize like 210 or 229 on the FlexCell.
      expect(code, isNot(contains('crossSize:')));
    });

    test('decomposes width: clamp(120px, 44%, 200px) on a flex item into mainSizeFraction + min/max', () {
      final code = _emit({
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-wrap': 'wrap'},
        'children': [
          {
            'id': 'e1',
            'tag': 'div',
            'style': {'display': 'block', 'box-sizing': 'border-box', 'width': 'clamp(120px, 44%, 200px)'},
            'children': const [],
          },
        ],
      });
      expect(code, contains('mainSizeFraction: 0.44'));
      expect(code, contains('min: 120'));
      expect(code, contains('max: 200'));
    });

    test('floors sr-only border-box width/height at padding + border instead of 1x1', () {
      final code = _emit({
        'id': 'e0',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'e1',
            'tag': 'a',
            'style': {
              'position': 'absolute',
              'box-sizing': 'border-box',
              'width': '1px',
              'height': '1px',
              'padding-left': '16px',
              'padding-right': '16px',
              'padding-top': '8px',
              'padding-bottom': '8px',
              'overflow-x': 'hidden',
              'overflow-y': 'hidden',
              'clip': 'rect(0px, 0px, 0px, 0px)',
            },
            'children': [{'text': 'Skip'}],
          },
        ],
      });
      expect(code, contains('width: 32'));
      expect(code, contains('height: 16'));
    });

    test('shrink-to-fits rendered <legend> and hoists it outside flex/grid <fieldset> gap (HTML §15.5.8 & §15.5.10)', () {
      final code = _emit(
        {
          'id': 'e0',
          'tag': 'fieldset',
          'style': {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
          'children': [
            {
              'id': 'e1',
              'tag': 'legend',
              'style': {'display': 'block', 'margin-bottom': '8px'},
              'children': [{'text': 'Contact'}],
            },
            {
              'id': 'e2',
              'tag': 'div',
              'style': {'display': 'block'},
              'children': [{'text': 'Field A'}],
            },
            {
              'id': 'e3',
              'tag': 'div',
              'style': {'display': 'block'},
              'children': [{'text': 'Field B'}],
            },
          ],
        },
        referenceOnly: false,
      );
      // Legend is shrink-to-fit aligned at topLeft, hoisted outside the inner
      // spacing: 12 column so row-gap applies only between Field A and Field B.
      expect(code, contains('alignment: .topLeft'));
      expect(code, contains('spacing: 12'));
      expect(code.indexOf('Contact'), lessThan(code.indexOf('spacing: 12')));
    });

    test('HTML §15.5.14: <textarea rows="4"> with width: 100% resolves intrinsic rows height', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'ta1',
              'tag': 'textarea',
              'attrs': {'rows': '4', 'placeholder': 'Short'},
              'control': {'kind': 'textarea', 'value': '', 'placeholder': 'Short'},
              'style': {
                'display': 'block',
                'width': '100%',
                'box-sizing': 'border-box',
                'padding-top': '10px',
                'padding-bottom': '10px',
                'border-top-width': '1px',
                'border-bottom-width': '1px',
                'border-top-style': 'solid',
                'border-bottom-style': 'solid',
                'font-size': '14px',
                'line-height': '22.75px',
              },
              'text': {'font-size': '14px', 'line-height': '22.75px', 'color': 'rgb(0, 0, 0)'},
            },
          ],
        },
        referenceOnly: false,
      );
      // 4 * 22.75 + 20 padding + 2 border = 113px
      expect(code, contains('height: 113'));
    });

    test('HTML <input type="file"> renders ::file-selector-button part', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'f1',
              'tag': 'input',
              'attrs': {'type': 'file', 'multiple': ''},
              'control': {'kind': 'file', 'value': ''},
              'style': {'display': 'block', 'width': '100%', 'padding-top': '4px', 'padding-bottom': '4px'},
              'text': {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(0, 0, 0)'},
              'parts': {
                'file-selector-button': {
                  'style': {'height': '40px', 'padding-left': '16px', 'padding-right': '16px', 'margin-right': '12px'},
                  'text': {'font-size': '14px', 'font-weight': '700', 'color': 'rgb(31, 77, 58)'},
                },
              },
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('Choose Files'));
      expect(code, contains('No file chosen'));
      expect(code, contains('height: 40'));
    });

    test('CSS Multi-column Layout §2: column-count establishes BFC containing child margins', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'wrap',
              'tag': 'div',
              'style': {'display': 'block', 'padding-top': '10px', 'padding-bottom': '10px'},
              'children': [
                {
                  'id': 'mc',
                  'tag': 'div',
                  'style': {'display': 'block', 'column-count': '2', 'column-gap': '20px'},
                  'children': [
                    {
                      'id': 'card1',
                      'tag': 'div',
                      'style': {'display': 'block', 'margin-bottom': '20px'},
                      'children': [{'text': 'A'}],
                    },
                  ],
                },
              ],
            },
          ],
        },
        referenceOnly: false,
      );
      // Child's margin-bottom: 20px must stay inside multi-column container, not collapse onto wrap.
      expect(code, isNot(contains('padding: const .only(bottom: 20)')));
    });

    test('CSS Flexbox §9.7: border-box unequal flex-grow with horizontal padding keeps FlexLine', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'flex', 'width': '400px'},
          'children': [
            {
              'id': 'a',
              'tag': 'div',
              'style': {
                'display': 'block',
                'box-sizing': 'border-box',
                'flex-grow': '2',
                'flex-basis': '0px',
                'min-width': '0px',
                'padding-left': '8px',
                'padding-right': '8px',
              },
              'children': [{'text': 'A'}],
            },
            {
              'id': 'b',
              'tag': 'div',
              'style': {
                'display': 'block',
                'box-sizing': 'border-box',
                'flex-grow': '4',
                'flex-basis': '0px',
                'min-width': '0px',
                'padding-left': '8px',
                'padding-right': '8px',
              },
              'children': [{'text': 'B'}],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('FlexLine('));
    });

    test('single inline-flex atom inside Wrap label sets widthFactor: 1 to preserve shrink-to-fit', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'flex', 'flex-wrap': 'wrap', 'column-gap': '8px'},
          'children': [
            {
              'id': 'lbl',
              'tag': 'label',
              'style': {'position': 'relative'},
              'children': [
                {
                  'id': 'inp',
                  'tag': 'input',
                  'attrs': {'type': 'radio'},
                  'style': {
                    'position': 'absolute',
                    'top': '0px',
                    'right': '0px',
                    'bottom': '0px',
                    'left': '0px',
                    'width': '100%',
                    'height': '100%',
                    'opacity': '0',
                  },
                },
                {
                  'id': 'pill',
                  'tag': 'span',
                  'style': {'display': 'inline-flex', 'padding-left': '12px', 'padding-right': '12px'},
                  'children': [{'text': 'Chip'}],
                },
              ],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('widthFactor: 1'));
    });

    test('CSS 2.1 §10.3.7: abs-positioned auto-inset table caption sits at static table position', () {
      final code = _emit({
        'id': 'root',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'tbl',
            'tag': 'table',
            'style': {'display': 'table', 'width': '300px'},
            'children': [
              {
                'id': 'cap',
                'tag': 'caption',
                'style': {
                  'display': 'block',
                  'position': 'absolute',
                  'top': 'auto',
                  'left': 'auto',
                  'right': 'auto',
                  'bottom': 'auto',
                  'width': '1px',
                  'height': '1px',
                  'overflow': 'hidden',
                },
                'children': [
                  {'text': 'Hidden caption'},
                ],
              },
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
                      {'text': 'Cell'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      expect(code, contains('TableCaptions('));
      expect(code, isNot(contains('Positioned(')));
    });

    test('HTML §15.5.4: temporal input (date) emits locale-formatted single-line control content', () {
      final code = _emit({
        'id': 'root',
        'tag': 'body',
        'style': {'display': 'block'},
        'children': [
          {
            'id': 'd1',
            'tag': 'input',
            'attrs': {'type': 'date'},
            'control': {'kind': 'date', 'value': '2026-12-05'},
            'style': {'display': 'inline-block', 'width': '180px'},
            'text': {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
          },
        ],
      });
      expect(code, contains('12/05/2026'));
    });
  });

  group('Sprint 4 long-tail CSS fidelity fixes', () {
    test('CSS Tables 3: emits <colgroup>/<col> TableBand, TableBox(fixed: true), and <caption> margins', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'tbl',
              'tag': 'table',
              'style': {'display': 'table', 'width': '100%', 'table-layout': 'fixed'},
              'children': [
                {
                  'id': 'cap',
                  'tag': 'caption',
                  'style': {'display': 'table-caption', 'margin-bottom': '12px'},
                  'children': [{'text': 'Quarterly Ledger'}],
                },
                {
                  'id': 'cg',
                  'tag': 'colgroup',
                  'style': {'display': 'table-column-group'},
                  'children': [
                    {'id': 'c1', 'tag': 'col', 'style': {'display': 'table-column', 'width': '96px'}},
                    {'id': 'c2', 'tag': 'col', 'attrs': {'span': '2'}, 'style': {'display': 'table-column', 'width': '25%'}},
                  ],
                },
                {
                  'id': 'tb',
                  'tag': 'tbody',
                  'style': {'display': 'table-row-group'},
                  'children': [
                    {
                      'id': 'r1',
                      'tag': 'tr',
                      'style': {'display': 'table-row'},
                      'children': [
                        {'id': 'd1', 'tag': 'td', 'style': {'display': 'table-cell'}, 'children': [{'text': 'A'}]},
                        {'id': 'd2', 'tag': 'td', 'style': {'display': 'table-cell'}, 'children': [{'text': 'B'}]},
                        {'id': 'd3', 'tag': 'td', 'style': {'display': 'table-cell'}, 'children': [{'text': 'C'}]},
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('TableBox('));
      expect(code, contains('fixed: true'));
      expect(code, contains('TableBand('));
      expect(code, contains('width: 96'));
      expect(code, contains('widthFactor: 0.25'));
      expect(code, contains('bottom: 12'));
    });

    test('CSS Tables 3 §8.2: auto-layout multi-column width:100% table with unsized columns uses TableBox', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'tbl',
              'tag': 'table',
              'style': {'display': 'table', 'width': '100%', 'table-layout': 'auto'},
              'children': [
                {
                  'id': 'r1',
                  'tag': 'tr',
                  'style': {'display': 'table-row'},
                  'children': [
                    {'id': 'd1', 'tag': 'td', 'style': {'display': 'table-cell'}, 'children': [{'text': 'Item'}]},
                    {'id': 'd2', 'tag': 'td', 'style': {'display': 'table-cell'}, 'children': [{'text': 'Value'}]},
                  ],
                },
              ],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('TableBox('));
    });

    test('CSS Fonts 4 §5.2: resolves system-ui/-apple-system to loaded .SF NS and omits emoji fallback on bare arrow', () {
      final page = Page.fromJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'fonts': [
            {'family': '.SF NS', 'file': '/System/Library/Fonts/SFNS.ttf', 'weight': '1 1000', 'style': 'normal'},
          ],
          'root': {
            'id': 'root',
            'tag': 'body',
            'style': {'display': 'block'},
            'children': [
              {
                'id': 's1',
                'tag': 'span',
                'style': {'display': 'block', 'font-size': '12px', 'font-weight': '600'},
                'text': {
                  'font-family': '-apple-system, BlinkMacSystemFont, Inter, system-ui, sans-serif',
                  'font-size': '12px',
                  'font-weight': '600',
                  'line-height': 'normal',
                  'color': 'rgb(0, 0, 0)',
                },
                'children': [{'text': 'Inspect \u2192'}],
              },
            ],
          },
        },
        id: 'sfns_test',
      );
      final tokens = Tokens();
      final em = Emitter(page, tokens, options: const Options(referenceOnly: false, plain: true, keys: false));
      em.lower();
      em.render();
      tokens.frozen = true;
      final code = em.render();
      expect(code, contains("fontFamily: '.SF NS'"));
      expect(code, isNot(contains("fontFamily: 'Helvetica'")));
      expect(code, isNot(contains('Apple Color Emoji')));
    });

    test('CSS 2.1 §9.4.3: relative-positioned inline span emits InlineBox offset', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'p',
          'style': {'display': 'block'},
          'text': {'font-size': '16px', 'line-height': '24px', 'color': 'rgb(0, 0, 0)'},
          'children': [
            {'text': 'Note'},
            {
              'id': 'sup1',
              'tag': 'sup',
              'style': {'display': 'inline', 'position': 'relative', 'top': '-6px', 'font-size': '11px'},
              'text': {'font-size': '11px', 'line-height': '16px', 'color': 'rgb(0, 0, 0)'},
              'children': [{'text': '1'}],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('InlineBox('));
      expect(code, contains('offset: Offset(0, -6'));
    });

    test('CSS Sizing 3 / Grid 2: calc(50% - 10px) max-width emits FractionalConstraints and TrackCell maxWidthFraction', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'blk',
              'tag': 'div',
              'style': {'display': 'block', 'max-width': 'calc(50% - 10px)'},
              'children': [{'text': 'Half'}],
            },
            {
              'id': 'grd',
              'tag': 'div',
              'style': {'display': 'grid', 'grid-template-columns': '1fr'},
              'children': [
                {
                  'id': 'cell',
                  'tag': 'div',
                  'style': {'display': 'block', 'max-width': 'calc(50% - 10px)'},
                  'children': [{'text': 'GridHalf'}],
                },
              ],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('crossMax: -10'));
      expect(code, contains('crossMaxFraction: 0.5'));
      expect(code, contains('maxWidthFraction: 0.5'));
      expect(code, contains('maxWidth: -10'));
    });

    test('CSS Sizing 3: ConstrainedBox max-width uses FractionallySizedBox instead of double.infinity', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'card',
              'tag': 'div',
              'style': {'display': 'block', 'max-width': '640px'},
              'children': [{'text': 'Bounded paragraph text'}],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('maxWidth: 640'));
      expect(code, contains('FractionallySizedBox('));
      expect(code, isNot(contains('SizedBox(width: double.infinity')));
    });

    test('CSS Grid 2: auto grid track does not falsely promote wrapping flex child to plain Wrap with spacing', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'grid', 'grid-template-columns': 'auto 1fr'},
          'children': [
            {
              'id': 'fx',
              'tag': 'div',
              'style': {'display': 'flex', 'flex-wrap': 'wrap', 'column-gap': '20px'},
              'children': [
                {'id': 'a', 'tag': 'span', 'style': {'display': 'inline-block'}, 'children': [{'text': 'One'}]},
                {'id': 'b', 'tag': 'span', 'style': {'display': 'inline-block'}, 'children': [{'text': 'Two'}]},
              ],
            },
            {'id': 'c', 'tag': 'div', 'style': {'display': 'block'}, 'children': [{'text': 'Right'}]},
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('FlexLine('));
      expect(code, isNot(contains('Wrap(')));
    });

    test('CSS Flexbox §9.9: baseline-aligned inline-flex with empty ::before bar keeps FlexLine', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'p',
          'style': {'display': 'block'},
          'text': {'font-size': '16px', 'line-height': '24px', 'color': 'rgb(0, 0, 0)'},
          'children': [
            {'text': 'Intro '},
            {
              'id': 'tag1',
              'tag': 'span',
              'style': {'display': 'inline-flex', 'align-items': 'center', 'column-gap': '6px'},
              'children': [
                {
                  'id': 'bar',
                  'tag': 'span',
                  'style': {'display': 'block', 'width': '16px', 'height': '2px', 'background-color': 'rgb(0, 0, 0)'},
                  'children': const [],
                },
                {'text': 'Chapter 1'},
              ],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('FlexLine('));
    });

    test('CSS Line Height: single-line nowrap label emits plain Text while multi-line <pre> emits LineBox', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'lbl',
              'tag': 'span',
              'style': {'display': 'block', 'white-space': 'nowrap', 'font-size': '12px', 'line-height': '14.4px'},
              'text': {'font-size': '12px', 'line-height': '14.4px', 'white-space': 'nowrap', 'color': 'rgb(0, 0, 0)'},
              'children': [{'text': 'Rent & home'}],
            },
            {
              'id': 'codeblk',
              'tag': 'pre',
              'style': {'display': 'block', 'white-space': 'pre', 'font-size': '13px', 'line-height': '22.75px'},
              'text': {'font-size': '13px', 'line-height': '22.75px', 'white-space': 'pre', 'color': 'rgb(0, 0, 0)'},
              'children': [{'text': 'line 1\nline 2\nline 3'}],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, isNot(contains('lineHeight: 14.4')));
      expect(code, contains('lineHeight: 22.75'));
    });

    test('HTML temporal input includes Blink UA 2px vertical padding on auto height', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'body',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'd1',
              'tag': 'input',
              'attrs': {'type': 'date'},
              'control': {'kind': 'date', 'value': '2026-12-05'},
              'style': {
                'display': 'block',
                'width': '180px',
                'box-sizing': 'border-box',
                'padding-top': '10px',
                'padding-bottom': '10px',
                'border-top-width': '1px',
                'border-bottom-width': '1px',
                'border-top-style': 'solid',
                'border-bottom-style': 'solid',
                'font-size': '14px',
                'line-height': '21px',
              },
              'text': {'font-size': '14px', 'line-height': '21px', 'color': 'rgb(0, 0, 0)'},
            },
          ],
        },
        referenceOnly: false,
      );
      // 10px CSS padding + 1px Blink datetime-edit vertical padding each side = 11px vertical padding.
      expect(code, contains('vertical: 11'));
    });

    test('Fixed-height flex column with zero slack for fractional text height wraps in OverflowBox to prevent Column float overflow', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'flex', 'flex-direction': 'column', 'height': '22.4px'},
          'children': [
            {
              'id': 't1',
              'tag': 'span',
              'style': {'display': 'block', 'white-space': 'nowrap', 'font-size': '16px', 'line-height': '22.4px'},
              'text': {'font-size': '16px', 'line-height': '22.4px', 'white-space': 'nowrap', 'color': 'rgb(0, 0, 0)'},
              'children': [{'text': 'Tight'}],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('OverflowBox('));
    });

    test('Stretched flex row with fractional line-height text child skips IntrinsicHeight to avoid LineBox float overflow', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'flex', 'align-items': 'stretch', 'width': '360px'},
          'children': [
            {
              'id': 'c1',
              'tag': 'div',
              'style': {'display': 'block', 'flex-grow': '1', 'flex-basis': '0px', 'min-width': '0px'},
              'children': [
                {
                  'id': 'p1',
                  'tag': 'p',
                  'style': {'display': 'block', 'font-size': '16px', 'line-height': '22.4px'},
                  'text': {'font-size': '16px', 'line-height': '22.4px', 'color': 'rgb(0, 0, 0)'},
                  'children': [{'text': 'Fractional line height card text inside stretched row'}],
                },
              ],
            },
            {
              'id': 'c2',
              'tag': 'div',
              'style': {'display': 'block', 'flex-grow': '1', 'flex-basis': '0px', 'min-width': '0px'},
              'children': [{'text': 'Sibling'}],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, isNot(contains('IntrinsicHeight(')));
      expect(code, contains('FlexLine('));
    });
  });

  group('PR #5 HTML5 & CSS fidelity fixes', () {
    test('CSS Ruby Layout 1: keeps full base line-height and overlaps <rt> via OverflowBox', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'r1',
              'tag': 'ruby',
              'style': {'display': 'ruby', 'ruby-align': 'center'},
              'text': {'font-size': '28px', 'line-height': '40px', 'color': 'rgb(0, 0, 0)'},
              'children': [
                {'text': '小'},
                {
                  'id': 'rt1',
                  'tag': 'rt',
                  'style': {'display': 'ruby-text', 'font-size': '12px', 'line-height': '14px'},
                  'text': {'font-size': '12px', 'line-height': '14px', 'color': 'rgb(0, 0, 0)'},
                  'children': [{'text': 'xiǎo'}],
                },
              ],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('OverflowBox('));
      expect(code, contains('LastBaseline('));
      // Base keeps its full 40px/28px line-height instead of shrinking to ~32px.
      expect(code, contains('1.4286'));
    });

    test('CSS Lists 3: renders outside text and circle ::marker pseudo-elements with const Border', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'ul',
          'style': {'display': 'block', 'padding-left': '24px'},
          'children': [
            {
              'id': 'li1',
              'tag': 'li',
              'style': {'display': 'list-item'},
              'text': {'font-size': '16px', 'line-height': '24px', 'color': 'rgb(0, 0, 0)'},
              'pseudo': {
                'marker': {
                  'id': 'li1::marker',
                  'tag': '::marker',
                  'position': 'outside',
                  'style': {'color': 'rgb(14, 124, 134)'},
                  'text': {'font-size': '16px', 'line-height': '24px', 'color': 'rgb(14, 124, 134)'},
                  'children': [{'text': '01. '}],
                },
              },
              'children': [{'text': 'First item'}],
            },
            {
              'id': 'li2',
              'tag': 'li',
              'style': {'display': 'list-item'},
              'text': {'font-size': '16px', 'line-height': '24px', 'color': 'rgb(0, 0, 0)'},
              'pseudo': {
                'marker': {
                  'id': 'li2::marker',
                  'tag': '::marker',
                  'position': 'outside',
                  'symbol': 'circle',
                  'style': {'color': 'rgb(14, 124, 134)'},
                  'text': {'font-size': '16px', 'line-height': '24px', 'color': 'rgb(14, 124, 134)'},
                  'children': [],
                },
              },
              'children': [{'text': 'Second item'}],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains("'01. '"));
      expect(code, contains('OverflowBox('));
      expect(code, contains('.fromBorderSide('));
      expect(code, isNot(contains('Border.all(')));
    });

    test('HTML §4.5.28: <wbr> emits U+200B break opportunity without joining slashes', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'a',
          'attrs': {'href': 'https://example.org/a/b'},
          'style': {'display': 'block', 'overflow-wrap': 'anywhere', 'font-size': '14px', 'line-height': '20px'},
          'text': {'font-size': '14px', 'line-height': '20px', 'overflow-wrap': 'anywhere', 'color': 'rgb(0, 0, 0)'},
          'children': [
            {'text': 'https://'},
            {'id': 'w1', 'tag': 'wbr', 'style': {}, 'children': []},
            {'text': 'example.org/'},
            {'id': 'w2', 'tag': 'wbr', 'style': {}, 'children': []},
            {'text': 'path'},
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains(r'https://\u200Bexample.org/\u200Bpath'));
      expect(code, isNot(contains(r'\u2060')));
    });

    test('CSS Text 3 §5.1: InlineFlow emits U+200B soft wrap opportunity before InlineAtom', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'td',
          'style': {'display': 'block', 'font-size': '14px', 'line-height': '20px'},
          'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
          'children': [
            {
              'id': 's1',
              'tag': 'span',
              'style': {'display': 'inline', 'font-weight': '700'},
              'text': {'font-size': '14px', 'font-weight': '700', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
              'children': [{'text': 'Tilery Brighton'}],
            },
            {
              'id': 'b1',
              'tag': 'button',
              'style': {'display': 'inline-flex', 'margin-left': '8px'},
              'text': {'font-size': '11px', 'line-height': '14px', 'color': 'rgb(0, 0, 0)'},
              'children': [{'text': 'Photo'}],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('InlineFlow('));
      expect(code, contains(r"InlineText('\u200B')"));
      expect(code, contains('InlineAtom('));
    });

    test('CSS Text 3 §5.5: overflow-wrap: anywhere on inline-flex anonymous text run emits LineBox(anywhere: true)', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'a',
          'attrs': {'href': 'mailto:legal@northwindstorage.com'},
          'style': {
            'display': 'inline-flex',
            'align-items': 'center',
            'column-gap': '6px',
            'max-width': '100%',
            'overflow-wrap': 'anywhere',
            'font-size': '13px',
            'line-height': '18px',
          },
          'text': {
            'font-size': '13px',
            'line-height': '18px',
            'overflow-wrap': 'anywhere',
            'color': 'rgb(0, 0, 0)',
          },
          'children': [
            {
              'id': 'ic',
              'tag': 'span',
              'style': {'display': 'block', 'width': '14px', 'height': '14px', 'flex-shrink': '0'},
              'children': [],
            },
            {'text': 'legal@northwindstorage.com'},
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('LineBox('));
      expect(code, contains('anywhere: true'));
    });

    test('CSS 2.1 §8.3.1: trailing self-collapsing empty child collapses its top margin out of parent', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '350px'},
          'children': [
            {
              'id': 'wrap',
              'tag': 'div',
              'style': {'display': 'block'},
              'children': [
                {
                  'id': 'c1',
                  'tag': 'div',
                  'style': {'display': 'block', 'height': '40px'},
                  'children': [],
                },
                {
                  'id': 'c2',
                  'tag': 'p',
                  'style': {'display': 'block', 'margin-top': '12px'},
                  'children': [],
                },
              ],
            },
          ],
        },
        referenceOnly: false,
      );
      // Empty trailing <p> margin-top: 12px must escape instead of adding 12px padding inside `wrap`.
      expect(code, isNot(contains('top: 12')));
    });

    test('CSS 2.1 §10.3.7 & §10.8.1: table-cell static sr-only label stays in cell and checkbox keeps strut descender', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'table',
          'style': {'display': 'table', 'width': '200px'},
          'children': [
            {
              'id': 'tr1',
              'tag': 'tr',
              'style': {'display': 'table-row'},
              'children': [
                {
                  'id': 'td1',
                  'tag': 'td',
                  'style': {'display': 'table-cell', 'text-align': 'center', 'vertical-align': 'middle'},
                  'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                  'children': [
                    {
                      'id': 'lbl',
                      'tag': 'label',
                      'style': {
                        'position': 'absolute',
                        'width': '1px',
                        'height': '1px',
                        'margin-top': '-1px',
                        'margin-left': '-1px',
                        'overflow-x': 'hidden',
                        'overflow-y': 'hidden',
                        'clip': 'rect(0px, 0px, 0px, 0px)',
                      },
                      'children': [{'text': 'Enable notifications'}],
                    },
                    {
                      'id': 'cb',
                      'tag': 'input',
                      'attrs': {'type': 'checkbox'},
                      'control': {'kind': 'checkbox', 'checked': false, 'disabled': false},
                      'style': {'display': 'inline-block', 'width': '18px', 'height': '18px'},
                      'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                      'children': [],
                    },
                  ],
                },
              ],
            },
          ],
        },
        referenceOnly: false,
      );
      // Positioned static box must constrain 0x0 around OverflowBox (`SizedBox.shrink`).
      expect(code, contains('SizedBox.shrink(child: OverflowBox('));
      // Baseline-aligned checkbox preserves strut descender gap (bottom padding > 0).
      expect(code, contains('bottom:'));
    });

    test('flutter_svg aspect guard: does not fuse SizedBox into SvgPicture.string when viewBox aspect differs', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '320px'},
          'children': [
            {
              'id': 's1',
              'tag': 'svg',
              'svg': '<svg viewBox="0 0 120 38" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M0 0L120 38"/></svg>',
              'style': {'display': 'block', 'width': '96px', 'height': '36px'},
              'children': [],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('SizedBox(width: 96, height: 36, child: SvgPicture.string('));
    });

    test('Fractional line-height paragraph with inline code chip inside grid uses InlineFlow instead of dropping LineBox', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'grid', 'grid-template-columns': '200px 1fr', 'width': '900px'},
          'children': [
            {
              'id': 'aside',
              'tag': 'aside',
              'style': {'display': 'block'},
              'children': [{'text': 'Sidebar'}],
            },
            {
              'id': 'p1',
              'tag': 'p',
              'style': {'display': 'block', 'font-size': '18px', 'line-height': '31.5px'},
              'text': {'font-size': '18px', 'line-height': '31.5px', 'color': 'rgb(0, 0, 0)'},
              'children': [
                {'text': 'Run '},
                {
                  'id': 'c1',
                  'tag': 'code',
                  'style': {
                    'display': 'inline',
                    'font-size': '15px',
                    'line-height': '26px',
                    'padding-top': '1px',
                    'padding-bottom': '1px',
                    'padding-left': '4px',
                    'padding-right': '4px',
                    'background-color': 'rgb(240, 240, 240)',
                  },
                  'text': {'font-size': '15px', 'line-height': '26px', 'color': 'rgb(0, 0, 0)'},
                  'children': [{'text': 'pnpm install'}],
                },
                {'text': ' to restore the cache across builds.'},
              ],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('InlineFlow('));
      expect(code, contains('lineHeight: 31.5'));
    });

    test('CSS 2.1 §10.8.1: wrapping paragraph with smaller same-line-height <small> emits non-forced StrutStyle on Text.rich', () {
      final code = _emit(
        {
          'id': 'root',
          'tag': 'figcaption',
          'style': {'display': 'block', 'width': '400px', 'font-size': '14px', 'line-height': '20px'},
          'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(100, 116, 139)'},
          'children': [
            {'text': 'Slack water is the still hour between two tides. '},
            {
              'id': 's1',
              'tag': 'small',
              'style': {'display': 'inline', 'font-size': '11.2px', 'line-height': '20px'},
              'text': {'font-size': '11.2px', 'line-height': '20px', 'color': 'rgb(100, 116, 139)'},
              'children': [{'text': 'Recorded across fourteen coastal stations during spring tide cycles.'}],
            },
          ],
        },
        referenceOnly: false,
      );
      expect(code, contains('Text.rich('));
      expect(code, contains('StrutStyle('));
      expect(code, isNot(contains('forceStrutHeight: true')));
    });
  });
}
