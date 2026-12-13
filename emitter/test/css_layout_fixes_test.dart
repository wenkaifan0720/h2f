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
}
