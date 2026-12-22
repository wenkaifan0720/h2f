import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/defaults.dart' show usesFormControlCode;
import 'package:test/test.dart';

final _flutter = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

String _emit(
  Map<String, Object?> root, {
  bool splitStyles = false,
  bool states = true,
  bool webLinks = true,
}) {
  final page = Page.fromJson({
    'width': 390,
    'height': 844,
    'root': root,
  }, id: 'semantic_case');
  final e = Emitter(
    page,
    Tokens(),
    options: Options(splitStyles: splitStyles, states: states, webLinks: webLinks),
  );
  e.lower();
  return e.render();
}

void main() {
  group('genuine semantic HTML tag lifting', () {
    test('<img alt="..."> emits semanticLabel and <img alt=""> emits excludeFromSemantics', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '320px'},
        'children': [
          {
            'id': 'img1',
            'tag': 'img',
            'attrs': {'src': 'picture:hero', 'alt': 'Mountain sunrise'},
            'natural': {'width': 320, 'height': 180},
            'style': {'display': 'block', 'width': '320px', 'height': '180px'},
            'children': [],
          },
          {
            'id': 'img2',
            'tag': 'img',
            'attrs': {'src': 'picture:decor', 'alt': ''},
            'natural': {'width': 32, 'height': 32},
            'style': {'display': 'block', 'width': '32px', 'height': '32px'},
            'children': [],
          },
        ],
      });
      expect(code, contains("semanticLabel: 'Mountain sunrise'"));
      expect(code, contains('excludeFromSemantics: true'));
    });

    test('<input type="checkbox"> and <input type="radio"> lift to HtmlCheckbox and HtmlRadio', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'gap': '8px', 'width': '200px'},
        'children': [
          {
            'id': 'cb1',
            'tag': 'input',
            'attrs': {'type': 'checkbox', 'checked': '', 'aria-label': 'Newsletter'},
            'control': {'kind': 'checkbox', 'checked': true, 'disabled': false},
            'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
            'children': [],
          },
          {
            'id': 'rd1',
            'tag': 'input',
            'attrs': {'type': 'radio', 'name': 'g', 'aria-label': 'Option A'},
            'control': {'kind': 'radio', 'checked': false, 'disabled': false},
            'style': {
              'display': 'inline-block',
              'width': '16px',
              'height': '16px',
              'accent-color': 'rgb(217, 66, 11)',
            },
            'children': [],
          },
        ],
      }, webLinks: false);
      expect(code, contains('HtmlCheckbox('));
      expect(code, contains("label: 'Newsletter'"));
      expect(code, contains('HtmlRadio('));
      expect(code, contains("label: 'Option A'"));
      expect(code, contains("import 'form_controls.dart';"));
      expect(code, isNot(contains("Text('✓'")));
    });

    test('determinate <progress> and <meter> lift to Semantics + fill bars with track part color and finite fallback', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px'},
        'children': [
          {
            'id': 'p1',
            'tag': 'progress',
            'attrs': {'value': '6.4', 'max': '20', 'aria-label': 'Upload progress'},
            'parts': {
              'progress-bar': {
                'style': {'background-color': 'rgb(230, 232, 235)'},
              },
            },
            'style': {
              'display': 'block',
              'width': '100%',
              'height': '8px',
              'appearance': 'none',
              'background-color': 'rgb(235, 230, 218)',
              'color': 'rgb(49, 100, 78)',
            },
            'children': [],
          },
          {
            'id': 'm1',
            'tag': 'meter',
            'attrs': {'value': '1350', 'min': '0', 'max': '2325'},
            'style': {
              'display': 'block',
              'width': '100%',
              'height': '8px',
              'appearance': 'none',
              'background-color': 'rgb(235, 230, 218)',
            },
            'children': [],
          },
          {
            'id': 'p_indet',
            'tag': 'progress',
            'attrs': {},
            'style': {
              'display': 'block',
              'width': '100%',
              'height': '8px',
              'appearance': 'none',
              'background-color': 'rgb(235, 230, 218)',
            },
            'children': [],
          },
        ],
      });
      expect(code, contains("label: 'Upload progress'"));
      expect(code, contains("value: '32%'"));
      expect(code, contains('widthFactor: 0.32'));
      expect(code, contains('Color(0xFFE6E8EB)'));
      expect(code, contains("value: '58%'"));
      expect(code, contains('widthFactor: 0.5806'));
      expect(code, contains('LinearProgressIndicator('));
      expect(code, contains('show LinearProgressIndicator;'));
    });

    test('genuine <button> and <a> exclude decorative child text when aria-label is set; styled <div> is never lifted', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '320px'},
        'children': [
          {
            'id': 'b1',
            'tag': 'button',
            'attrs': {'aria-label': 'Close dialog'},
            'style': {'display': 'inline-block', 'width': '32px', 'height': '32px'},
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
            'children': [
              {'text': 'X'},
            ],
          },
          {
            'id': 'a1',
            'tag': 'a',
            'attrs': {'href': '/home', 'aria-label': 'Go home'},
            'style': {'display': 'inline-block', 'width': '32px', 'height': '32px'},
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
            'children': [
              {'text': 'H'},
            ],
          },
          {
            'id': 'd1',
            'tag': 'div',
            'attrs': {'aria-label': 'Card box'},
            'style': {
              'display': 'block',
              'width': '120px',
              'height': '40px',
              'background-color': 'rgb(37, 99, 235)',
              'border-top-left-radius': '8px',
            },
            'children': [
              {'text': 'Not a button'},
            ],
          },
        ],
      }, webLinks: false);
      expect(code, contains("Semantics(button: true, label: 'Close dialog'"));
      expect(code, contains("Semantics(link: true, label: 'Go home'"));
      expect(code, contains('ExcludeSemantics('));
      expect(code, isNot(contains("label: 'Card box'")));
    });

    test('literal strings quoting form widget names do not trigger unused form_controls import', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '320px'},
        'children': [
          {
            'id': 'p1',
            'tag': 'p',
            'style': {'display': 'block', 'font-size': '14px', 'line-height': '20px'},
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
            'children': [
              {'text': 'Example: HtmlCheckbox(checked: false) and HtmlDatePickerIcon()'},
            ],
          },
          {
            'id': 'b1',
            'tag': 'button',
            'attrs': {'aria-label': 'HtmlDatePickerIcon(size: 14)'},
            'style': {'display': 'inline-block', 'width': '32px', 'height': '32px'},
            'children': [],
          },
        ],
      }, webLinks: false);
      expect(code, isNot(contains("import 'form_controls.dart';")));
      expect(
        usesFormControlCode('/* outer /* inner */ HtmlCheckbox(checked: true) */ const SizedBox.shrink()'),
        isFalse,
      );
      expect(
        usesFormControlCode("const Text('/* HtmlCheckbox(checked: true) */');"),
        isFalse,
      );
      expect(
        usesFormControlCode('/* outer /* inner */ */ HtmlCheckbox(checked: true)'),
        isTrue,
      );
    });

    test(
      'generated standalone and web packages pass strict flutter analyze and live Flutter widget + semantics tests',
      () {
        Page buildAdversarialPage() => Page.fromJson({
          'width': 390,
          'height': 844,
          'stateIndex': {
            'cb_cond:checked': ['cb_cond'],
            'cb_cond:hover': ['cb_cond'],
            'scheme:dark': ['cb_cond'],
            'rng_focus:focus': ['rng_focus'],
            'rng_app_flip:focus': ['rng_app_flip'],
            'rng_app_rev:focus': ['rng_app_rev'],
            'date_focus_w:focus': ['date_focus_w'],
            'date_focus_rev:focus': ['date_focus_rev'],
          },
          'root': {
            'id': 'root',
            'tag': 'div',
            'style': {'display': 'block', 'width': '390px', 'position': 'relative'},
            'children': [
              // 1. P0 #1: Conditional accent-color on checkbox (:checked + :hover + scheme:dark) and radio.
              {
                'id': 'cb_cond',
                'tag': 'input',
                'attrs': {'type': 'checkbox', 'aria-label': 'Enable alerts'},
                'control': {'kind': 'checkbox', 'checked': false, 'disabled': false},
                'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                'states': {
                  'cb_cond:checked': {
                    'style': {'accent-color': 'rgb(0, 128, 0)'},
                  },
                  'cb_cond:hover': {
                    'style': {'accent-color': 'rgb(20, 100, 220)'},
                  },
                  'scheme:dark': {
                    'style': {'accent-color': 'rgb(96, 165, 250)'},
                  },
                },
                'children': [],
              },
              {
                'id': 'rd_cond',
                'tag': 'input',
                'attrs': {'type': 'radio', 'name': 'tier', 'aria-label': 'Pro tier'},
                'control': {'kind': 'radio', 'checked': true, 'disabled': false},
                'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                'ranges': [
                  {
                    'min': 768,
                    'max': null,
                    'style': {'accent-color': 'rgb(124, 58, 237)'},
                  },
                ],
                'children': [],
              },
              // Focus-only range background-color (must emit non-nullable trackColor).
              {
                'id': 'rng_focus',
                'tag': 'input',
                'attrs': {'type': 'range', 'min': '0', 'max': '100', 'value': '50'},
                'control': {'kind': 'range', 'value': '50', 'disabled': false},
                'style': {
                  'display': 'inline-block',
                  'appearance': 'auto',
                  'background-color': 'rgb(255, 255, 255)',
                  'width': '120px',
                  'height': '16px',
                },
                'states': {
                  'rng_focus:focus': {
                    'style': {'background-color': 'rgb(220, 230, 240)'},
                  },
                },
                'children': [],
              },
              // P0 #3: Range appearance flip on :focus (auto -> none AND none -> auto).
              {
                'id': 'rng_app_flip',
                'tag': 'input',
                'attrs': {'type': 'range', 'min': '0', 'max': '100', 'value': '40'},
                'control': {'kind': 'range', 'value': '40', 'disabled': false},
                'style': {
                  'display': 'inline-block',
                  'appearance': 'auto',
                  'background-color': 'rgb(255, 255, 255)',
                  'width': '120px',
                  'height': '16px',
                },
                'states': {
                  'rng_app_flip:focus': {
                    'style': {'appearance': 'none', 'background-color': 'rgb(255, 0, 0)'},
                  },
                },
                'children': [],
              },
              {
                'id': 'rng_app_rev',
                'tag': 'input',
                'attrs': {'type': 'range', 'min': '0', 'max': '100', 'value': '60'},
                'control': {'kind': 'range', 'value': '60', 'disabled': false},
                'style': {
                  'display': 'inline-block',
                  'appearance': 'none',
                  'background-color': 'rgb(255, 0, 0)',
                  'width': '120px',
                  'height': '16px',
                },
                'states': {
                  'rng_app_rev:focus': {
                    'style': {'appearance': 'auto', 'background-color': 'rgb(255, 255, 255)'},
                  },
                },
                'children': [],
              },
              // P1 #6: Plain checked checkbox & lone checked/unchecked radios (NO external labels).
              {
                'id': 'cb_plain_checked',
                'tag': 'input',
                'attrs': {'type': 'checkbox', 'checked': '', 'aria-label': 'Plain checked'},
                'control': {'kind': 'checkbox', 'checked': true, 'disabled': false},
                'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                'states': {
                  'cb_plain_checked:focus-visible': {
                    'style': {'outline-width': '2px', 'outline-style': 'solid', 'outline-color': 'rgb(0, 117, 255)'},
                  },
                },
                'children': [],
              },
              {
                'id': 'rad_lone_checked',
                'tag': 'input',
                'attrs': {'type': 'radio', 'checked': '', 'aria-label': 'Lone checked'},
                'control': {'kind': 'radio', 'checked': true, 'disabled': false},
                'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                'states': {
                  'rad_lone_checked:focus-visible': {
                    'style': {'outline-width': '2px', 'outline-style': 'solid', 'outline-color': 'rgb(0, 117, 255)'},
                  },
                },
                'children': [],
              },
              {
                'id': 'rad_lone_unchecked',
                'tag': 'input',
                'attrs': {'type': 'radio', 'aria-label': 'Lone unchecked'},
                'control': {'kind': 'radio', 'checked': false, 'disabled': false},
                'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                'children': [],
              },
              // P1 #7: Radio group with disabled checked member + enabled unchecked peer.
              {
                'id': 'rad_grp_dis',
                'tag': 'input',
                'attrs': {
                  'id': 'rg_a',
                  'type': 'radio',
                  'name': 'plan',
                  'checked': '',
                  'disabled': '',
                  'aria-label': 'Plan A disabled',
                },
                'control': {'kind': 'radio', 'checked': true, 'disabled': true},
                'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                'children': [],
              },
              {
                'id': 'lbl_rad_dis',
                'tag': 'label',
                'attrs': {'for': 'rg_a'},
                'style': {'display': 'inline-block', 'font-size': '14px', 'line-height': '20px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'Disabled Plan A'},
                ],
              },
              {
                'id': 'rad_grp_en',
                'tag': 'input',
                'attrs': {'type': 'radio', 'name': 'plan', 'aria-label': 'Plan B enabled'},
                'control': {'kind': 'radio', 'checked': false, 'disabled': false},
                'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                'children': [],
              },
              // P0 #1: Flex percentage <progress> and <meter> (must not Stack Overflow).
              {
                'id': 'flex_prog_row',
                'tag': 'div',
                'style': {'display': 'flex', 'width': '200px'},
                'children': [
                  {
                    'id': 'flex_prog',
                    'tag': 'progress',
                    'attrs': {'value': '0.5', 'aria-label': 'Flex progress'},
                    'style': {'display': 'block', 'flex-grow': '1', 'flex-basis': '0%', 'width': '100%', 'height': 'auto'},
                    'children': [],
                  },
                ],
              },
              {
                'id': 'flex_meter_row',
                'tag': 'div',
                'style': {'display': 'flex', 'width': '200px'},
                'children': [
                  {
                    'id': 'flex_meter',
                    'tag': 'meter',
                    'attrs': {'value': '0.6', 'aria-label': 'Flex meter'},
                    'style': {'display': 'block', 'flex-grow': '1', 'flex-basis': '0%', 'width': '100%', 'height': 'auto'},
                    'children': [],
                  },
                ],
              },
              // P0 #2: Narrow 20% of 100px date, abspos max-width: 20px date, and max-width: 80px date with value.
              {
                'id': 'date_100_wrap',
                'tag': 'div',
                'style': {'display': 'block', 'width': '100px'},
                'children': [
                  {
                    'id': 'date_pct20',
                    'tag': 'input',
                    'attrs': {'type': 'date', 'value': '2026-04-19', 'disabled': ''},
                    'control': {'kind': 'date', 'value': '2026-04-19', 'disabled': true},
                    'style': {'display': 'inline-block', 'width': '20%', 'font-size': '14px', 'line-height': '20px'},
                    'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                  },
                ],
              },
              {
                'id': 'date_abs_max20',
                'tag': 'input',
                'attrs': {'type': 'date', 'value': '2026-04-19'},
                'control': {'kind': 'date', 'value': '2026-04-19', 'disabled': false},
                'style': {
                  'display': 'block',
                  'position': 'absolute',
                  'left': '0px',
                  'top': '260px',
                  'max-width': '20px',
                  'font-size': '14px',
                  'line-height': '20px',
                },
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
              },
              {
                'id': 'date_max80',
                'tag': 'input',
                'attrs': {'type': 'date', 'value': '2026-04-19'},
                'control': {'kind': 'date', 'value': '2026-04-19', 'disabled': false},
                'style': {'display': 'inline-block', 'max-width': '80px', 'font-size': '14px', 'line-height': '20px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
              },
              // P1 #5: 300px row capped by max-width: 100px with two 45% + 20px gap -> 40px each.
              {
                'id': 'pct_capped_row',
                'tag': 'div',
                'style': {
                  'display': 'flex',
                  'width': '300px',
                  'max-width': '100px',
                  'height': '20px',
                  'column-gap': '20px',
                },
                'children': [
                  {
                    'id': 'pct_cap_a',
                    'tag': 'div',
                    'attrs': {'aria-label': 'CapA'},
                    'style': {'display': 'block', 'width': '45%', 'height': '20px', 'background-color': 'rgb(10, 10, 10)'},
                    'text': {'font-size': '10px', 'line-height': '12px', 'color': 'rgb(255, 255, 255)'},
                    'children': [{'text': 'CapA'}],
                  },
                  {
                    'id': 'pct_cap_b',
                    'tag': 'div',
                    'style': {'display': 'block', 'width': '45%', 'height': '20px', 'background-color': 'rgb(20, 20, 20)'},
                    'text': {'font-size': '10px', 'line-height': '12px', 'color': 'rgb(255, 255, 255)'},
                    'children': [{'text': 'CapB'}],
                  },
                ],
              },
              // P1 #5: 200x40 row with two 50% cells where one has max-height: 10px -> 10px tall.
              {
                'id': 'pct_maxh_row',
                'tag': 'div',
                'style': {'display': 'flex', 'width': '200px', 'height': '40px', 'align-items': 'stretch'},
                'children': [
                  {
                    'id': 'pct_maxh_a',
                    'tag': 'div',
                    'style': {
                      'display': 'block',
                      'width': '50%',
                      'max-height': '10px',
                      'background-color': 'rgb(10, 10, 10)',
                    },
                    'text': {'font-size': '8px', 'line-height': '10px', 'color': 'rgb(255, 255, 255)'},
                    'children': [{'text': 'MaxH10'}],
                  },
                  {
                    'id': 'pct_maxh_b',
                    'tag': 'div',
                    'style': {'display': 'block', 'width': '50%', 'background-color': 'rgb(20, 20, 20)'},
                  },
                ],
              },
              // P1 #8: Partial flex-grow (0.5) text child in 200px column -> 100px tall (not 200px).
              {
                'id': 'col_half_grow',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'width': '120px', 'height': '200px'},
                'children': [
                  {
                    'id': 'half_grow_item',
                    'tag': 'div',
                    'style': {
                      'display': 'block',
                      'flex-grow': '0.5',
                      'flex-shrink': '1',
                      'flex-basis': '0%',
                      'background-color': 'rgb(30, 64, 175)',
                    },
                    'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(255, 255, 255)'},
                    'children': [{'text': 'HalfGrow'}],
                  },
                ],
              },
              // P0 (sign-off #1): Date input width toggled on :focus (auto->100px, 100px->auto) and media query
              // must merge HtmlDateField.expand against non-nullable `false` default (never `null`).
              {
                'id': 'date_focus_w',
                'tag': 'input',
                'attrs': {'type': 'date', 'value': '2025-07-27'},
                'control': {'kind': 'date', 'value': '2025-07-27', 'disabled': false},
                'style': {'display': 'inline-block', 'font-size': '14px', 'line-height': '20px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'states': {
                  'date_focus_w:focus': {
                    'style': {'width': '100px'},
                  },
                },
              },
              {
                'id': 'date_focus_rev',
                'tag': 'input',
                'attrs': {'type': 'date', 'value': '2025-07-27'},
                'control': {'kind': 'date', 'value': '2025-07-27', 'disabled': false},
                'style': {'display': 'inline-block', 'width': '100px', 'font-size': '14px', 'line-height': '20px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'states': {
                  'date_focus_rev:focus': {
                    'style': {'width': 'auto'},
                  },
                },
              },
              {
                'id': 'date_media_w',
                'tag': 'input',
                'attrs': {'type': 'date', 'value': '2025-07-27'},
                'control': {'kind': 'date', 'value': '2025-07-27', 'disabled': false},
                'style': {'display': 'inline-block', 'font-size': '14px', 'line-height': '20px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'ranges': [
                  {
                    'min': 768,
                    'style': {'width': '100px'},
                  },
                ],
              },
              // P1 (sign-off #3): 100x40 flex parent shrinking a 300px block (min-width: 0)
              // containing a gapped 45%+45% row -> cells must shrink to 40px each via FlexLine.
              {
                'id': 'nested_shrink_outer',
                'tag': 'div',
                'style': {'display': 'flex', 'width': '100px', 'height': '40px'},
                'children': [
                  {
                    'id': 'nested_shrink_mid',
                    'tag': 'div',
                    'style': {'display': 'block', 'width': '300px', 'min-width': '0px'},
                    'children': [
                      {
                        'id': 'nested_shrink_row',
                        'tag': 'div',
                        'style': {'display': 'flex', 'height': '20px', 'column-gap': '20px'},
                        'children': [
                          {
                            'id': 'ns_a',
                            'tag': 'div',
                            'style': {'display': 'block', 'width': '45%', 'height': '20px', 'background-color': 'rgb(10, 10, 10)'},
                            'text': {'font-size': '10px', 'line-height': '12px', 'color': 'rgb(255, 255, 255)'},
                            'children': [{'text': 'NsA'}],
                          },
                          {
                            'id': 'ns_b',
                            'tag': 'div',
                            'style': {'display': 'block', 'width': '45%', 'height': '20px', 'background-color': 'rgb(20, 20, 20)'},
                            'text': {'font-size': '10px', 'line-height': '12px', 'color': 'rgb(255, 255, 255)'},
                            'children': [{'text': 'NsB'}],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              // P2 #10: 10 pre-wrap lines at 20.125px line-height -> 201.25px total height.
              {
                'id': 'fine_pitch_box',
                'tag': 'div',
                'style': {
                  'display': 'block',
                  'white-space': 'pre-wrap',
                  'font-size': '14px',
                  'line-height': '20.125px',
                  'background-color': 'rgb(250, 250, 250)',
                },
                'text': {
                  'white-space': 'pre-wrap',
                  'font-size': '14px',
                  'line-height': '20.125px',
                  'color': 'rgb(0, 0, 0)',
                },
                'children': [{'text': 'P1\nP2\nP3\nP4\nP5\nP6\nP7\nP8\nP9\nP10'}],
              },
              // 2. P1 #12: Disabled checked checkbox + associated label (must stay checked & disabled).
              {
                'id': 'cb_dis',
                'tag': 'input',
                'attrs': {'id': 'dis_id', 'type': 'checkbox', 'checked': '', 'disabled': '', 'aria-label': 'Locked'},
                'control': {'kind': 'checkbox', 'checked': true, 'disabled': true},
                'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                'children': [],
              },
              {
                'id': 'lbl_dis',
                'tag': 'label',
                'attrs': {'for': 'dis_id'},
                'style': {'display': 'inline-block', 'font-size': '14px', 'line-height': '20px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'Locked label'},
                ],
              },
              // 3. P1 #12: Accessible button & link with aria-label + visual child text.
              {
                'id': 'btn_close',
                'tag': 'button',
                'attrs': {'aria-label': 'Close'},
                'style': {'display': 'inline-block', 'width': '32px', 'height': '32px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'X'},
                ],
              },
              {
                'id': 'lnk_home',
                'tag': 'a',
                'attrs': {'href': '/home', 'aria-label': 'Home'},
                'style': {'display': 'inline-block', 'width': '32px', 'height': '32px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'H'},
                ],
              },
              // 4. P0 #5: Determinate <progress value="0.5" height: auto> and value="0" in inline flow.
              {
                'id': 'prog_auto',
                'tag': 'progress',
                'attrs': {'value': '0.5', 'aria-label': 'Upload progress'},
                'parts': {
                  'progress-bar': {
                    'style': {'background-color': 'rgb(229, 231, 235)'},
                  },
                },
                'style': {'display': 'inline-block', 'width': '100px', 'height': 'auto'},
                'children': [],
              },
              {
                'id': 'prog_zero',
                'tag': 'progress',
                'attrs': {'value': '0', 'aria-label': 'Empty progress'},
                'style': {'display': 'inline-block', 'width': '100px', 'height': 'auto'},
                'children': [],
              },
              // 5. P0 #4: Unbounded abspos auto-width date input + narrow 20px disabled date input.
              {
                'id': 'date_abs',
                'tag': 'input',
                'attrs': {'type': 'date', 'value': '2026-12-13'},
                'control': {'kind': 'date', 'value': '2026-12-13', 'disabled': false},
                'style': {
                  'display': 'block',
                  'position': 'absolute',
                  'left': '0px',
                  'top': '220px',
                  'font-size': '14px',
                  'line-height': '20px',
                },
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
              },
              {
                'id': 'date_narrow',
                'tag': 'input',
                'attrs': {'type': 'date', 'value': '2026-12-13', 'disabled': ''},
                'control': {'kind': 'date', 'value': '2026-12-13', 'disabled': true},
                'style': {
                  'display': 'inline-block',
                  'width': '20px',
                  'padding-left': '3px',
                  'padding-right': '3px',
                  'border-left-width': '1px',
                  'border-right-width': '1px',
                  'border-left-style': 'solid',
                  'border-right-style': 'solid',
                  'font-size': '14px',
                  'line-height': '20px',
                },
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
              },
              // 6. P0 #3: Gapped percentage row inside stretching flex row (IntrinsicHeight).
              {
                'id': 'stretch_row',
                'tag': 'div',
                'style': {'display': 'flex', 'align-items': 'stretch', 'width': '360px'},
                'children': [
                  {
                    'id': 's_lbl',
                    'tag': 'div',
                    'style': {'display': 'block', 'flex-shrink': '0'},
                    'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                    'children': [
                      {'text': 'Row'},
                    ],
                  },
                  {
                    'id': 's_pct',
                    'tag': 'div',
                    'style': {
                      'display': 'flex',
                      'flex-grow': '1',
                      'flex-basis': '0%',
                      'min-width': '0px',
                      'column-gap': '8px',
                    },
                    'children': [
                      {
                        'id': 's_a',
                        'tag': 'div',
                        'style': {
                          'display': 'block',
                          'width': '45%',
                          'height': '50px',
                          'background-color': 'rgb(10, 10, 10)',
                        },
                      },
                      {
                        'id': 's_b',
                        'tag': 'div',
                        'style': {
                          'display': 'block',
                          'width': '45%',
                          'height': '20px',
                          'background-color': 'rgb(20, 20, 20)',
                        },
                      },
                    ],
                  },
                ],
              },
            ],
          },
        }, id: 'adversarial_controls');

        Page buildLiteralOnlyPage() => Page.fromJson({
          'width': 390,
          'height': 844,
          'root': {
            'id': 'root',
            'tag': 'div',
            'style': {'display': 'block', 'width': '320px'},
            'children': [
              {
                'id': 't1',
                'tag': 'p',
                'style': {'display': 'block', 'font-size': '14px', 'line-height': '20px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'Literal HtmlCheckbox(checked: false) and HtmlDatePickerIcon()'},
                ],
              },
              // P2 #9: Ordinary and nested Dart block comments in slotExpr must not trigger unused form_controls import.
              {
                'id': 'slot_comment',
                'tag': 'div',
                'slotExpr': '/* HtmlCheckbox(checked: true) */ const SizedBox.shrink()',
                'style': {'display': 'block', 'width': '10px', 'height': '10px'},
              },
              {
                'id': 'slot_nested_comment',
                'tag': 'div',
                'slotExpr': '/* outer /* inner */ HtmlCheckbox(checked: true) */ const SizedBox.shrink()',
                'style': {'display': 'block', 'width': '10px', 'height': '10px'},
              },
              // P0 #4: Single-child height: 100% column with slotLoop must compile & mount cleanly.
              {
                'id': 'loop_col',
                'tag': 'div',
                'style': {'display': 'flex', 'flex-direction': 'column', 'width': '100px', 'height': '80px'},
                'children': [
                  {
                    'id': 'loop_kid',
                    'tag': 'div',
                    'slotLoop': {'var': 'i', 'count': '2'},
                    'slotExpr': 'SizedBox(key: ValueKey(i), height: 20)',
                    'style': {'display': 'block', 'height': '100%'},
                  },
                ],
              },
            ],
          },
        }, id: 'literal_only');

        // P1 (sign-off #4): Radio group with layout-changing `input:checked + label { display: block }`
        // and disabled checked A beside enabled B (exercises local group lowering in stateful.dart).
        Page buildRadioLayoutGroupPage() => Page.fromJson({
          'width': 390,
          'height': 844,
          'stateIndex': {
            'ra:not(:checked)': ['la'],
            'rb:checked': ['la', 'lb'],
            'ra:focus-visible': ['ra'],
            'rb:focus-visible': ['rb'],
          },
          'root': {
            'id': 'root',
            'tag': 'div',
            'style': {'display': 'block', 'width': '320px'},
            'children': [
              {
                'id': 'grp_wrap',
                'tag': 'div',
                'style': {'display': 'block'},
                'children': [
                  {
                    'id': 'ra',
                    'tag': 'input',
                    'attrs': {
                      'id': 'ra_dom',
                      'type': 'radio',
                      'name': 'mode',
                      'checked': '',
                      'disabled': '',
                      'aria-label': 'LayoutDisA',
                    },
                    'control': {'kind': 'radio', 'checked': true, 'disabled': true},
                    'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                    'states': {
                      'ra:focus-visible': {
                        'style': {'outline-width': '2px', 'outline-style': 'solid', 'outline-color': 'rgb(0, 117, 255)'},
                      },
                    },
                    'children': [],
                  },
                  {
                    'id': 'la',
                    'tag': 'label',
                    'attrs': {'for': 'ra_dom'},
                    'style': {'display': 'block', 'font-size': '14px', 'line-height': '20px'},
                    'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                    'states': {
                      'ra:not(:checked)': {
                        'style': {'display': 'inline'},
                      },
                      'rb:checked': {
                        'style': {'display': 'inline'},
                      },
                    },
                    'children': [{'text': 'Mode A'}],
                  },
                  {
                    'id': 'rb',
                    'tag': 'input',
                    'attrs': {'id': 'rb_dom', 'type': 'radio', 'name': 'mode', 'aria-label': 'LayoutEnB'},
                    'control': {'kind': 'radio', 'checked': false, 'disabled': false},
                    'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
                    'states': {
                      'rb:focus-visible': {
                        'style': {'outline-width': '2px', 'outline-style': 'solid', 'outline-color': 'rgb(0, 117, 255)'},
                      },
                    },
                    'children': [],
                  },
                  {
                    'id': 'lb',
                    'tag': 'label',
                    'attrs': {'for': 'rb_dom'},
                    'style': {'display': 'inline', 'font-size': '14px', 'line-height': '20px'},
                    'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
                    'states': {
                      'rb:checked': {
                        'style': {'display': 'block'},
                      },
                    },
                    'children': [{'text': 'Mode B'}],
                  },
                ],
              },
            ],
          },
        }, id: 'radio_layout_group');

        for (final webLinks in [false, true]) {
          final tmp = Directory.systemTemp.createTempSync('h2f_sem_live_${webLinks ? 'web' : 'app'}_');
          addTearDown(() => tmp.deleteSync(recursive: true));
          final pkgDir = Directory('${tmp.path}/pkg');
          writePackage(
            [buildAdversarialPage(), buildLiteralOnlyPage(), buildRadioLayoutGroupPage()],
            pkgDir.path,
            name: 'sem_pkg',
            options: Options(splitStyles: true, states: true, webLinks: webLinks),
          );

          final runtimeImport = webLinks ? 'html_request.dart' : 'form_controls.dart';
          File('${pkgDir.path}/test/live_semantics_test.dart').writeAsStringSync('''
import 'dart:ui' show CheckedState, SemanticsAction;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sem_pkg/sem_pkg.dart';
import 'package:sem_pkg/src/$runtimeImport' show HtmlCheckbox, HtmlDateField, HtmlDatePickerIcon, HtmlRadio;

void main() {
  testWidgets('adversarial semantic controls mount without exception and expose exact a11y + disabled behavior', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        debugShowCheckedModeBanner: false,
        builder: (_, _) => const AdversarialControls(),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // 1. Close button announces 'Close' (not 'Close\\nX') with button flag & tap action.
    final closeFinder = find.bySemanticsLabel('Close');
    expect(closeFinder, findsOneWidget);
    final closeSem = tester.getSemantics(closeFinder);
    expect(closeSem.label, equals('Close'));
    expect(closeSem.flagsCollection.isButton, isTrue);
    expect(closeSem.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    // 2. Home link announces 'Home' (not 'Home\\nH') with link flag & tap action.
    final homeFinder = find.bySemanticsLabel('Home');
    expect(homeFinder, findsOneWidget);
    final homeSem = tester.getSemantics(homeFinder);
    expect(homeSem.label, equals('Home'));
    expect(homeSem.flagsCollection.isLink, isTrue);
    expect(homeSem.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    // 3. Determinate progress bar with height: auto has finite size & accessible name/value.
    final progFinder = find.bySemanticsLabel('Upload progress');
    expect(progFinder, findsOneWidget);
    final progSem = tester.getSemantics(progFinder);
    expect(progSem.value, equals('50%'));
    final progSize = tester.getSize(progFinder);
    expect(progSize.width, closeTo(100, 0.5));
    expect(progSize.height, closeTo(16, 0.5));

    // 4. Disabled checked checkbox stays checked when tapping either checkbox or associated label.
    final disFinder = find.byWidgetPredicate((w) => w is HtmlCheckbox && w.label == 'Locked');
    expect(disFinder, findsOneWidget);
    expect(tester.widget<HtmlCheckbox>(disFinder).checked, isTrue);
    expect(tester.widget<HtmlCheckbox>(disFinder).enabled, isFalse);
    await tester.tap(disFinder);
    await tester.pump();
    expect(tester.widget<HtmlCheckbox>(disFinder).checked, isTrue);
    await tester.tap(find.text('Locked label'));
    await tester.pump();
    expect(tester.widget<HtmlCheckbox>(disFinder).checked, isTrue);

    // 5. Enabled checkbox toggles on tap AND updates conditional :checked accentColor to green.
    final enFinder = find.byWidgetPredicate((w) => w is HtmlCheckbox && w.label == 'Enable alerts');
    expect(enFinder, findsOneWidget);
    expect(tester.widget<HtmlCheckbox>(enFinder).checked, isFalse);
    expect(tester.widget<HtmlCheckbox>(enFinder).accentColor, equals(const Color(0xFF0075FF)));
    await tester.tap(enFinder);
    await tester.pump();
    expect(tester.widget<HtmlCheckbox>(enFinder).checked, isTrue);
    expect(tester.widget<HtmlCheckbox>(enFinder).accentColor, equals(const Color(0xFF008000)));

    // 6. P1 #6: Plain checked checkbox (no label) initializes checked with Semantics isChecked, then toggles.
    final plainCbFinder = find.byWidgetPredicate((w) => w is HtmlCheckbox && w.label == 'Plain checked');
    expect(plainCbFinder, findsOneWidget);
    expect(tester.widget<HtmlCheckbox>(plainCbFinder).checked, isTrue);
    expect(tester.getSemantics(find.bySemanticsLabel('Plain checked')).flagsCollection.isChecked, isNot(equals(CheckedState.none)));
    expect(tester.getSemantics(find.bySemanticsLabel('Plain checked')).flagsCollection.isChecked, equals(CheckedState.isTrue));
    await tester.tap(plainCbFinder);
    await tester.pump();
    expect(tester.widget<HtmlCheckbox>(plainCbFinder).checked, isFalse);
    await tester.tap(plainCbFinder);
    await tester.pump();
    expect(tester.widget<HtmlCheckbox>(plainCbFinder).checked, isTrue);

    // 7. P1 #6 & #7: Lone checked radio starts selected & stays selected on tap;
    //    lone unchecked radio selects on first tap and CANNOT toggle off on second tap.
    final loneCheckedFinder = find.byWidgetPredicate((w) => w is HtmlRadio && w.label == 'Lone checked');
    expect(loneCheckedFinder, findsOneWidget);
    expect(tester.widget<HtmlRadio>(loneCheckedFinder).selected, isTrue);
    expect(tester.getSemantics(find.bySemanticsLabel('Lone checked')).flagsCollection.isChecked, equals(CheckedState.isTrue));
    await tester.tap(loneCheckedFinder);
    await tester.pump();
    expect(tester.widget<HtmlRadio>(loneCheckedFinder).selected, isTrue);

    final loneUncheckedFinder = find.byWidgetPredicate((w) => w is HtmlRadio && w.label == 'Lone unchecked');
    expect(loneUncheckedFinder, findsOneWidget);
    expect(tester.widget<HtmlRadio>(loneUncheckedFinder).selected, isFalse);
    await tester.tap(loneUncheckedFinder);
    await tester.pump();
    expect(tester.widget<HtmlRadio>(loneUncheckedFinder).selected, isTrue);
    await tester.tap(loneUncheckedFinder);
    await tester.pump();
    expect(tester.widget<HtmlRadio>(loneUncheckedFinder).selected, isTrue);

    // 8. P1 #7: Radio group with disabled checked A + enabled unchecked B:
    //    starts [true, false], disabled tap/label tap are no-ops, tapping B yields [false, true].
    final radAFinder = find.byWidgetPredicate((w) => w is HtmlRadio && w.label == 'Plan A disabled');
    final radBFinder = find.byWidgetPredicate((w) => w is HtmlRadio && w.label == 'Plan B enabled');
    expect(radAFinder, findsOneWidget);
    expect(radBFinder, findsOneWidget);
    expect(tester.widget<HtmlRadio>(radAFinder).selected, isTrue);
    expect(tester.widget<HtmlRadio>(radAFinder).enabled, isFalse);
    expect(tester.widget<HtmlRadio>(radBFinder).selected, isFalse);
    await tester.tap(radAFinder);
    await tester.pump();
    expect(tester.widget<HtmlRadio>(radAFinder).selected, isTrue);
    expect(tester.widget<HtmlRadio>(radBFinder).selected, isFalse);
    await tester.tap(find.text('Disabled Plan A'));
    await tester.pump();
    expect(tester.widget<HtmlRadio>(radAFinder).selected, isTrue);
    expect(tester.widget<HtmlRadio>(radBFinder).selected, isFalse);
    await tester.tap(radBFinder);
    await tester.pump();
    expect(tester.widget<HtmlRadio>(radAFinder).selected, isFalse);
    expect(tester.widget<HtmlRadio>(radBFinder).selected, isTrue);
    await tester.tap(radBFinder);
    await tester.pump();
    expect(tester.widget<HtmlRadio>(radAFinder).selected, isFalse);
    expect(tester.widget<HtmlRadio>(radBFinder).selected, isTrue);

    // 9. P0 #1: Flex percentage <progress> and <meter> mounted cleanly with finite size.
    final flexProgSize = tester.getSize(find.bySemanticsLabel('Flex progress'));
    expect(flexProgSize.width, closeTo(200, 0.5));
    expect(flexProgSize.height, greaterThan(0));
    final flexMeterSize = tester.getSize(find.bySemanticsLabel('Flex meter'));
    expect(flexMeterSize.width, closeTo(200, 0.5));
    expect(flexMeterSize.height, greaterThan(0));

    // 9b. P1 #5: Capped 300px->100px gapped percentage row shrinks 45% cells to 40px each;
    //     max-height: 10px stretched 50% cell measures 10px tall (not 40px).
    final capABox = find.ancestor(of: find.text('CapA'), matching: find.byType(ColoredBox)).first;
    expect(tester.getSize(capABox).width, closeTo(40, 0.5));
    final capBBox = find.ancestor(of: find.text('CapB'), matching: find.byType(ColoredBox)).first;
    expect(tester.getSize(capBBox).width, closeTo(40, 0.5));
    final maxHBox = find.ancestor(of: find.text('MaxH10'), matching: find.byType(ColoredBox)).first;
    expect(tester.getSize(maxHBox).height, closeTo(10, 0.5));

    // 9c. P1 #8: Partial flex-grow (0.5) text item in 200px column measures 100px (not 200px).
    final halfGrowBox = find.ancestor(of: find.text('HalfGrow'), matching: find.byType(ColoredBox)).first;
    expect(tester.getSize(halfGrowBox).height, closeTo(100, 0.5));

    // 9d. P2 #10: 10 pre-wrap lines at 20.125px pitch measure 201.25px (not 200px).
    final finePitchBox = find.ancestor(of: find.textContaining('P1\\nP2'), matching: find.byType(ColoredBox)).first;
    expect(tester.getSize(finePitchBox).height, closeTo(201.25, 0.5));

    // 9e. P1 (sign-off #3): Nested 100x40 flex parent shrinking 300px block -> gapped 45% cells shrink to 40px each.
    final nsABox = find.ancestor(of: find.text('NsA'), matching: find.byType(ColoredBox)).first;
    final nsBBox = find.ancestor(of: find.text('NsB'), matching: find.byType(ColoredBox)).first;
    expect(tester.getSize(nsABox).width, closeTo(40, 0.5));
    expect(tester.getSize(nsBBox).width, closeTo(40, 0.5));

    // 10. P0 #2 & P1 (sign-off #2): HtmlDateField never overflows at 15px, and clips TextOverflow.visible
    //     strictly before the trailing picker icon at 80px.
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 15,
              child: HtmlDateField(
                expand: true,
                icon: HtmlDatePickerIcon(),
                child: Text('04/19/2026', softWrap: false, overflow: TextOverflow.visible),
              ),
            ),
            SizedBox(
              width: 80,
              child: HtmlDateField(
                key: ValueKey('clip_date_80'),
                icon: HtmlDatePickerIcon(),
                child: Text('07/27/2025', softWrap: false, overflow: TextOverflow.visible),
              ),
            ),
            LiteralOnly(),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    final clipDate = find.byKey(const ValueKey('clip_date_80'));
    final clipBox = find.descendant(of: clipDate, matching: find.byType(ClipRect));
    final iconBox = find.descendant(of: clipDate, matching: find.byType(HtmlDatePickerIcon));
    expect(clipBox, findsOneWidget);
    expect(iconBox, findsOneWidget);
    expect(tester.getRect(clipBox).right, lessThanOrEqualTo(tester.getRect(iconBox).left));

    // 11. P1 (sign-off #4): Radio group with layout-changing `input:checked + label { display: block }`
    //     and disabled checked A + enabled B keeps reads & writes unified -> [false, true] on tap!
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        debugShowCheckedModeBanner: false,
        builder: (_, _) => const RadioLayoutGroup(),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    final lra = find.byWidgetPredicate((w) => w is HtmlRadio && w.label == 'LayoutDisA');
    final lrb = find.byWidgetPredicate((w) => w is HtmlRadio && w.label == 'LayoutEnB');
    expect(tester.widget<HtmlRadio>(lra).selected, isTrue);
    expect(tester.widget<HtmlRadio>(lrb).selected, isFalse);
    await tester.tap(lrb);
    await tester.pump();
    expect(tester.widget<HtmlRadio>(lra).selected, isFalse);
    expect(tester.widget<HtmlRadio>(lrb).selected, isTrue);
    expect(tester.takeException(), isNull);
    } finally {
      handle.dispose();
    }
  });
}
''');

          var pubGet = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir.path);
          if (pubGet.exitCode != 0) {
            pubGet = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: pkgDir.path);
          }
          expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');
          final analyze = Process.runSync(
            _flutter,
            ['analyze', '--no-pub', '--fatal-infos', '--fatal-warnings'],
            workingDirectory: pkgDir.path,
          );
          expect(analyze.exitCode, 0, reason: 'flutter analyze (webLinks=$webLinks) failed:\n${analyze.stdout}\n${analyze.stderr}');
          final testRun = Process.runSync(
            _flutter,
            ['test', 'test/live_semantics_test.dart'],
            workingDirectory: pkgDir.path,
          );
          expect(testRun.exitCode, 0, reason: 'flutter test (webLinks=$webLinks) failed:\n${testRun.stdout}\n${testRun.stderr}');
        }
      },
      timeout: const Timeout(Duration(seconds: 180)),
    );
  });
}
