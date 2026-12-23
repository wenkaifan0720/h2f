import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/form_controls.dart';
import 'package:h2f/src/html_request.dart';
import 'package:test/test.dart';

String _emit(
  Map<String, Object?> root, {
  List<Map<String, Object?>> fonts = const [],
  bool webLinks = true,
}) {
  final page = Page.fromJson({
    'viewport': {'width': 390, 'height': 844},
    'fonts': fonts,
    'root': root,
  }, id: 'mae_tail_case');
  final e = Emitter(page, Tokens(), options: Options(splitStyles: false, states: false, webLinks: webLinks));
  e.lower();
  return e.render();
}

void main() {
  group('MAE tail visual-fidelity fixes', () {
    test('isolates U+200B and U+2060 into letterSpacing: 0 spans under non-zero tracking', () {
      final tracked = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'row', 'width': '200px'},
        'children': [
          {
            'id': 'p1',
            'tag': 'div',
            'style': {
              'display': 'block',
              'font-size': '20px',
              'line-height': '24px',
              'letter-spacing': '-0.4px',
            },
            'text': {
              'font-size': '20px',
              'line-height': '24px',
              'letter-spacing': '-0.4px',
              'color': 'rgb(17, 24, 39)',
            },
            'children': [
              {'text': '7:54 /mi'},
            ],
          },
        ],
      });
      expect(tracked, contains('Text.rich('));
      expect(tracked, contains(r"TextSpan(text: '\u200B'"));
      expect(tracked, contains(r"TextSpan(text: '\u2060'"));
      expect(tracked, contains('letterSpacing: 0'));
      expect(tracked, contains('letterSpacing: -0.4'));

      // Without letter-spacing, keeps a single plain Text without splitting spans.
      final untracked = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'flex-direction': 'row', 'width': '200px'},
        'children': [
          {
            'id': 'p1',
            'tag': 'div',
            'style': {'display': 'block', 'font-size': '20px', 'line-height': '24px'},
            'text': {'font-size': '20px', 'line-height': '24px', 'color': 'rgb(17, 24, 39)'},
            'children': [
              {'text': '7:54 /mi'},
            ],
          },
        ],
      });
      expect(untracked, isNot(contains('Text.rich(')));
      expect(untracked, contains(r"Text('7:54 \u200B/${_wordJoiner}mi'"));
    });

    test('preserves wide tracking Transform.translate compensation after isolating break-control spans', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '260px'},
        'children': [
          {
            'id': 'h1',
            'tag': 'div',
            'style': {'display': 'block', 'font-size': '14px', 'line-height': '20px', 'letter-spacing': '2px'},
            'text': {
              'font-size': '14px',
              'line-height': '20px',
              'letter-spacing': '2px',
              'color': 'rgb(0, 0, 0)',
            },
            'children': [
              {'text': 'Q1 /Q2'},
            ],
          },
        ],
      });
      expect(code, contains('Text.rich('));
      expect(code, contains('Transform.translate('));
      expect(code, contains('Offset(-1, 0'));
    });

    test('floors inner Text height inside LineBox when Skia round-up pushes baseline past -0.5px', () {
      if (!File('/System/Library/Fonts/Supplemental/Arial.ttf').existsSync()) return;
      const arial = [
        {'family': 'Arial', 'file': '/System/Library/Fonts/Supplemental/Arial.ttf', 'weight': '400', 'style': 'normal'},
      ];
      // 15px Arial at 22.5px line-height: Skia rounds 22.5 -> 23 (+0.5 on ascent),
      // pushing baseline >0.5px below Blink's ascent so LineBox would drop shift.
      // Flooring inner height to 22/15 = 1.46667 lets LineBox align to exact ascent
      // while keeping LineBox(lineHeight: 22.5).
      final roundUp = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '320px'},
          'children': [
            {
              'id': 'p1',
              'tag': 'p',
              'style': {'display': 'block', 'font-size': '15px', 'line-height': '22.5px'},
              'text': {
                'font-family': 'Arial',
                'font-size': '15px',
                'line-height': '22.5px',
                'color': 'rgb(17, 24, 39)',
              },
              'children': [
                {'text': 'Keep a steady wake time every morning so your circadian rhythm locks in cleanly.'},
              ],
            },
          ],
        },
        fonts: arial,
      );
      expect(roundUp, contains('lineHeight: 22.5'));
      expect(roundUp, contains('height: 1.4667'));

      // 15px Arial at 22.4px line-height: Skia rounds DOWN (22.4 -> 22), so inner
      // height stays exact 22.4/15 = 1.49333.
      final roundDown = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '320px'},
          'children': [
            {
              'id': 'p1',
              'tag': 'p',
              'style': {'display': 'block', 'font-size': '15px', 'line-height': '22.4px'},
              'text': {
                'font-family': 'Arial',
                'font-size': '15px',
                'line-height': '22.4px',
                'color': 'rgb(17, 24, 39)',
              },
              'children': [
                {'text': 'Keep a steady wake time every morning so your circadian rhythm locks in cleanly.'},
              ],
            },
          ],
        },
        fonts: arial,
      );
      expect(roundDown, contains('lineHeight: 22.4'));
      expect(roundDown, contains('height: 1.4933'));
    });

    test('native range input uses 16px solid thumb without white ring and 6px native rail', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px'},
        'children': [
          {
            'id': 'r1',
            'tag': 'input',
            'attrs': {'type': 'range', 'min': '10', 'max': '500', 'value': '180'},
            'control': {'kind': 'range', 'value': '180'},
            'style': {
              'display': 'inline-block',
              'appearance': 'auto',
              'background-color': 'rgb(255, 255, 255)',
              'accent-color': 'rgb(79, 70, 229)',
              'width': '160px',
              'height': '16px',
            },
          },
        ],
      });
      expect(code, contains('HtmlRangeInput('));
      expect(code, contains('thumbSize: 16'));
      expect(code, contains('solidThumb: true'));
      expect(code, isNot(contains('trackColor:')));
      for (final runtime in [formControlsSource, htmlRequestSource]) {
        expect(runtime, contains('border: widget.solidThumb'));
        expect(runtime, contains('boxShadow: widget.solidThumb'));
        expect(runtime, contains('final railH = trackHeight ?? (h > 8.0 ? 6.0 : h);'));
      }
    });

    test('date inputs emit HtmlDatePickerIcon in bounded and auto-width layouts without nested LineBox', () {
      final bounded = _emit(
        {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '300px'},
          'children': [
            {
              'id': 'd1',
              'tag': 'input',
              'attrs': {'type': 'date', 'value': '2026-12-13'},
              'control': {'kind': 'date', 'value': '2026-12-13'},
              'style': {
                'display': 'block',
                'width': '100%',
                'appearance': 'none',
                'font-size': '16px',
                'line-height': '22.4px',
                'color': 'rgb(14, 26, 43)',
              },
              'text': {'font-size': '16px', 'line-height': '22.4px', 'color': 'rgb(14, 26, 43)'},
            },
          ],
        },
        webLinks: false,
      );
      expect(bounded, contains("import 'package:css_box/runtime.dart';"));
      expect(bounded, contains('HtmlDateField('));
      expect(bounded, contains('expand: true'));
      expect(bounded, contains('HtmlDatePickerIcon('));
      expect(bounded, contains("'12/13/2026'"));
      expect('LineBox('.allMatches(bounded).length, equals(1));

      final intrinsic = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px'},
        'children': [
          {
            'id': 'd2',
            'tag': 'input',
            'attrs': {'type': 'date', 'value': '2026-12-20'},
            'control': {'kind': 'date', 'value': '2026-12-20'},
            'style': {
              'display': 'inline-block',
              'font-size': '14px',
              'line-height': '20px',
              'color': 'rgb(14, 26, 43)',
            },
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(14, 26, 43)'},
          },
        ],
      });
      expect(intrinsic, contains('HtmlDateField('));
      expect(intrinsic, contains('HtmlDatePickerIcon('));
      expect(intrinsic, isNot(contains('expand: true')));
    });

    test('standalone inline-flex starting with SVG inside block keeps FlexLine for CSS Flexbox §8.5 baseline', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '320px', 'font-size': '16px', 'line-height': '24px'},
        'text': {'font-size': '16px', 'line-height': '24px', 'color': 'rgb(0, 0, 0)'},
        'children': [
          {
            'id': 'brand',
            'tag': 'a',
            'attrs': {'href': '#top'},
            'style': {
              'display': 'inline-flex',
              'align-items': 'center',
              'column-gap': '10px',
              'font-size': '20px',
              'line-height': '28px',
            },
            'text': {'font-size': '20px', 'line-height': '28px', 'color': 'rgb(0, 0, 0)'},
            'children': [
              {
                'id': 'logo',
                'tag': 'svg',
                'style': {'display': 'block', 'width': '32px', 'height': '32px'},
                'svg': '<svg width="32" height="32" viewBox="0 0 32 32"><circle cx="16" cy="16" r="16"/></svg>',
              },
              {
                'id': 'name',
                'tag': 'span',
                'style': {'display': 'block', 'font-size': '20px', 'line-height': '28px'},
                'text': {'font-size': '20px', 'line-height': '28px', 'color': 'rgb(0, 0, 0)'},
                'children': [
                  {'text': 'Acme'},
                ],
              },
            ],
          },
        ],
      });
      expect(code, contains('InlineFlow('));
      expect(code, contains('FlexLine('));
    });

    test('forced multiline text (<br> and pre-wrap newlines) inside fixed-height box retains LineBox', () {
      final brCode = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '240px', 'height': '100px'},
        'children': [
          {
            'id': 'p1',
            'tag': 'div',
            'style': {'display': 'block', 'font-size': '14px', 'line-height': '20.5px'},
            'text': {'font-size': '14px', 'line-height': '20.5px', 'color': 'rgb(0, 0, 0)'},
            'children': [
              {'text': 'A'},
              {'id': 'b1', 'tag': 'br', 'style': {}},
              {'text': 'B'},
              {'id': 'b2', 'tag': 'br', 'style': {}},
              {'text': 'C'},
              {'id': 'b3', 'tag': 'br', 'style': {}},
              {'text': 'D'},
            ],
          },
        ],
      });
      expect(brCode, contains('LineBox('));
      expect(brCode, contains('lineHeight: 20.5'));

      final preWrapCode = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '240px', 'height': '100px'},
        'children': [
          {
            'id': 'p1',
            'tag': 'div',
            'style': {'display': 'block', 'white-space': 'pre-wrap', 'font-size': '14px', 'line-height': '20.5px'},
            'text': {
              'white-space': 'pre-wrap',
              'font-size': '14px',
              'line-height': '20.5px',
              'color': 'rgb(0, 0, 0)',
            },
            'children': [
              {'text': 'A\nB\nC\nD'},
            ],
          },
        ],
      });
      expect(preWrapCode, contains('LineBox('));
      expect(preWrapCode, contains('lineHeight: 20.5'));

      // P2 #10: Sub-0.15px fractional line-height on hard-break pre-wrap lines (20.125px)
      // still preserves exact CSS line pitch via LineBox so 10 lines match Chromium (181.125px).
      final finePitchCode = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '240px', 'height': '250px'},
        'children': [
          {
            'id': 'p2',
            'tag': 'div',
            'style': {'display': 'block', 'white-space': 'pre-wrap', 'font-size': '14px', 'line-height': '20.125px'},
            'text': {
              'white-space': 'pre-wrap',
              'font-size': '14px',
              'line-height': '20.125px',
              'color': 'rgb(0, 0, 0)',
            },
            'children': [
              {'text': 'L1\nL2\nL3\nL4\nL5\nL6\nL7\nL8\nL9\nL10'},
            ],
          },
        ],
      });
      expect(finePitchCode, contains('LineBox('));
      expect(finePitchCode, contains('lineHeight: 20.125'));
    });

    test('date input respects hidden picker indicator, unbounded abspos width, and narrow width guard', () {
      final hiddenPicker = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '200px'},
        'children': [
          {
            'id': 'd1',
            'tag': 'input',
            'attrs': {'type': 'date', 'value': '2026-12-13'},
            'control': {'kind': 'date', 'value': '2026-12-13'},
            'parts': {
              'calendar-picker-indicator': {
                'style': {'display': 'none'},
              },
            },
            'style': {'display': 'block', 'width': '180px', 'font-size': '14px', 'line-height': '20px'},
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
          },
        ],
      });
      expect(hiddenPicker, isNot(contains('HtmlDatePickerIcon(')));

      final absDate = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'position': 'relative', 'width': '300px', 'height': '100px'},
        'children': [
          {
            'id': 'd2',
            'tag': 'input',
            'attrs': {'type': 'date', 'value': '2026-12-13'},
            'control': {'kind': 'date', 'value': '2026-12-13'},
            'style': {
              'display': 'block',
              'position': 'absolute',
              'left': '0px',
              'top': '0px',
              'font-size': '14px',
              'line-height': '20px',
            },
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
          },
        ],
      });
      expect(absDate, contains('HtmlDateField('));
      expect(absDate, contains('HtmlDatePickerIcon('));
      expect(absDate, isNot(contains('expand: true')));

      final narrowDate = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '200px'},
        'children': [
          {
            'id': 'd3',
            'tag': 'input',
            'attrs': {'type': 'date', 'value': '2026-12-13', 'disabled': ''},
            'control': {'kind': 'date', 'value': '2026-12-13', 'disabled': true},
            'style': {'display': 'inline-block', 'width': '20px', 'font-size': '14px', 'line-height': '20px'},
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
          },
        ],
      });
      expect(narrowDate, isNot(contains('HtmlDatePickerIcon(')));

      // P0 #2: 20% of 100px (20px) and abspos max-width: 20px omit picker icon;
      // max-width: 80px with date value uses overflow-safe HtmlDateField.
      final pctNarrowDate = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '200px'},
        'children': [
          {
            'id': 'wrap100',
            'tag': 'div',
            'style': {'display': 'block', 'width': '100px'},
            'children': [
              {
                'id': 'd_pct20',
                'tag': 'input',
                'attrs': {'type': 'date', 'value': '2026-04-19', 'disabled': ''},
                'control': {'kind': 'date', 'value': '2026-04-19', 'disabled': true},
                'style': {'display': 'inline-block', 'width': '20%', 'font-size': '14px', 'line-height': '20px'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
              },
            ],
          },
        ],
      });
      expect(pctNarrowDate, isNot(contains('HtmlDatePickerIcon(')));

      final absMax20 = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'position': 'relative', 'width': '200px', 'height': '60px'},
        'children': [
          {
            'id': 'd_max20',
            'tag': 'input',
            'attrs': {'type': 'date', 'value': '2026-04-19'},
            'control': {'kind': 'date', 'value': '2026-04-19'},
            'style': {
              'display': 'block',
              'position': 'absolute',
              'left': '0px',
              'top': '0px',
              'max-width': '20px',
              'font-size': '14px',
              'line-height': '20px',
            },
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
          },
        ],
      });
      expect(absMax20, isNot(contains('HtmlDatePickerIcon(')));

      final max80 = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '200px'},
        'children': [
          {
            'id': 'd_max80',
            'tag': 'input',
            'attrs': {'type': 'date', 'value': '2026-04-19'},
            'control': {'kind': 'date', 'value': '2026-04-19'},
            'style': {'display': 'inline-block', 'max-width': '80px', 'font-size': '14px', 'line-height': '20px'},
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
          },
        ],
      });
      expect(max80, contains('HtmlDateField('));
      expect(max80, contains('HtmlDatePickerIcon('));
    });
  });
}
