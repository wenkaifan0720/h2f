/// Regression tests for multi-width plain-mode & app-frame fidelity fixes:
/// - Never emit `const ConstrainedBox(...)` (Flutter asserts non-const).
/// - Root `fillFrame` vertical flex with `flex: 1` stays `FlexLine` so it
///   mounts safely inside an unbounded vertical `SingleChildScrollView`.
/// - Root `Stack` with `position: fixed` keeps `SingleChildScrollView`
///   non-positioned (`StackFit.passthrough`).
/// - Table `<caption>` with `position: absolute` & auto insets never emits `FlexCell`.
/// - Native `<input type="range">` omits UA `#FFFFFF` `trackColor`, and
///   `HtmlRangeInput` uses `CustomPaint` (no `LayoutBuilder` dry-layout bug).
/// - CSS Grid §7.2.3 `1fr` min-content check falls back to `Tracks` when an
///   item's longest word exceeds its equal share at the narrowest band width.
/// - Stretched flex/grid rows with auto-height `max-width` wrapping text avoid
///   Flutter's `IntrinsicHeight` (`RenderConstrainedBox` unclamped width bug).
/// - `width: 0%` never emits `FractionallySizedBox(widthFactor: 0)` (`0/0 = NaN`).
/// - Fixed-height single-row non-stretched grid wraps overflowing cells in
///   `OverflowBox(maxHeight: double.infinity, fit: .deferToChild)`.
/// - Single-cell grid with percentage-sized child stays `Tracks`.
/// - Mixed elliptical `%` `border-radius` resolves against `min-width` before
///   falling back to the `9999` pill sentinel.
library;

import 'package:h2f/h2f.dart';
import 'package:h2f/src/defaults.dart';
import 'package:h2f/src/form_controls.dart';
import 'package:test/test.dart';

String _emit(
  Map<String, Object?> root, {
  double width = 390,
  double height = 844,
  bool plain = true,
  bool keys = true,
  String? frame,
}) {
  final page = Page.fromJson({
    'viewport': {'width': width, 'height': height},
    'fonts': const [],
    if (frame != null) 'frame': frame,
    'root': root,
  }, id: 'loop_fix');
  final emitter = Emitter(
    page,
    Tokens(),
    options: Options(keys: keys, plain: plain),
  )..lower();
  return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
}

void main() {
  test('ConstrainedBox is never emitted as const even with const children', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '390px'},
      'children': [
        {
          'id': 'card',
          'tag': 'div',
          'style': {
            'display': 'block',
            'max-width': '200px',
            'aspect-ratio': '2 / 1',
            'background-color': 'rgb(240, 240, 240)',
          },
          'children': const [],
        },
      ],
    }, keys: false);
    expect(code, isNot(contains('const ConstrainedBox(')));
  });

  test('fillFrame root vertical flex with flex-grow child stays FlexLine for unbounded app-frame safety', () {
    final code = _emit(
      {
        'id': 'e0',
        'tag': 'body',
        'style': {
          'display': 'flex',
          'flex-direction': 'column',
          'width': '390px',
          'overflow': 'hidden',
        },
        'children': [
          {
            'id': 'header',
            'tag': 'div',
            'style': {'display': 'block', 'height': '56px'},
            'children': const [],
          },
          {
            'id': 'main',
            'tag': 'div',
            'style': {'display': 'block', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0px'},
            'children': [
              {'text': 'Body'},
            ],
          },
        ],
      },
      frame: 'e0',
    );
    expect(code, contains('FlexLine(direction: .vertical'));
    expect(code, isNot(contains('Expanded(')));
  });

  test('scrollable root with position: fixed keeps SingleChildScrollView non-positioned in Stack', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'body',
      'style': {'display': 'block', 'width': '390px'},
      'children': [
        {
          'id': 'content',
          'tag': 'div',
          'style': {'display': 'block', 'height': '1200px'},
          'children': [
            {'text': 'Scrollable page'},
          ],
        },
        {
          'id': 'fab',
          'tag': 'div',
          'style': {
            'display': 'block',
            'position': 'fixed',
            'right': '16px',
            'bottom': '16px',
            'width': '48px',
            'height': '48px',
            'background-color': 'rgb(0, 120, 255)',
          },
          'children': const [],
        },
      ],
    });
    expect(code, contains('fit: .passthrough'));
    expect(code, isNot(contains('Positioned.fill(child: SingleChildScrollView(')));
  });

  test('table with position: absolute auto-inset caption never emits FlexCell', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '390px'},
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
                'display': 'table-caption',
                'position': 'absolute',
                'top': 'auto',
                'right': 'auto',
                'bottom': 'auto',
                'left': 'auto',
              },
              'children': [
                {'text': 'Sr-only caption'},
              ],
            },
            {
              'id': 'tb',
              'tag': 'tbody',
              'style': {'display': 'table-row-group'},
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
                        {'text': 'Cell 1'},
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
    // Inside the table's Column, the absolute auto-inset caption is a SizedBox+OverflowBox, never a FlexCell.
    final tblStart = code.indexOf("Column(key: const Key('tbl')");
    expect(tblStart, greaterThan(-1));
    expect(code.substring(tblStart), isNot(contains('FlexCell(')));
    expect(code.substring(tblStart), contains('Sr-only caption'));
  });

  test('native range input omits UA white trackColor and HtmlRangeInput avoids LayoutBuilder', () {
    final uaDefaultCode = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '300px'},
      'children': [
        {
          'id': 'slider',
          'tag': 'input',
          'attrs': {'type': 'range', 'min': '0', 'max': '100', 'value': '50'},
          'control': {'kind': 'range', 'value': '50'},
          'style': {
            'display': 'inline-block',
            'appearance': 'auto',
            'background-color': 'rgb(255, 255, 255)',
            'accent-color': 'rgb(37, 99, 235)',
            'width': '160px',
            'height': '16px',
          },
          'children': const [],
        },
      ],
    });
    expect(uaDefaultCode, contains('HtmlRangeInput('));
    expect(uaDefaultCode, isNot(contains('trackColor:')));

    final customBgCode = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '300px'},
      'children': [
        {
          'id': 'slider',
          'tag': 'input',
          'attrs': {'type': 'range', 'min': '0', 'max': '100', 'value': '50'},
          'control': {'kind': 'range', 'value': '50'},
          'style': {
            'display': 'inline-block',
            'appearance': 'auto',
            'background-color': 'rgb(200, 210, 220)',
            'accent-color': 'rgb(37, 99, 235)',
            'width': '160px',
            'height': '16px',
          },
          'children': const [],
        },
      ],
    });
    expect(customBgCode, contains('trackColor:'));
    expect(formControlsSource, isNot(contains('LayoutBuilder')));
    expect(formControlsSource, contains('CustomPaint'));
  });

  test('repeat(3, 1fr) grid falls back to Tracks when min-content word exceeds equal share', () {
    Map<String, Object?> makePage(String cols, double width) => {
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '${width}px'},
      'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
      'children': [
        {
          'id': 'g',
          'tag': 'div',
          'style': {'display': 'grid', 'grid-template-columns': cols, 'column-gap': '8px'},
          'children': [
            for (final (i, word) in ['Indigo', 'Emerald', 'Rose'].indexed)
              {
                'id': 'c$i',
                'tag': 'div',
                'style': {'display': 'block', 'padding-left': '12px', 'padding-right': '12px'},
                'children': [
                  {'text': word},
                ],
              },
          ],
        },
      ],
    };

    // At 200px, each 1fr track is ~61px, narrower than "Emerald" + 24px padding (~80px).
    final narrow1fr = _emit(makePage('1fr 1fr 1fr', 200), width: 200);
    expect(narrow1fr, contains("Tracks(key: Key('g')"));

    // minmax(0, 1fr) explicitly allows shrinking below min-content, so Row+Expanded is faithful.
    final narrowMinZero = _emit(makePage('minmax(0, 1fr) minmax(0, 1fr) minmax(0, 1fr)', 200), width: 200);
    expect(narrowMinZero, contains('Row('));
    expect(narrowMinZero, isNot(contains("Tracks(key: Key('g')")));
  });

  test('stretched flex row and stretched grid row with max-width wrapping text avoid IntrinsicHeight', () {
    final flexCode = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '600px'},
      'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
      'children': [
        {
          'id': 'r',
          'tag': 'div',
          'style': {'display': 'flex', 'align-items': 'stretch', 'column-gap': '16px'},
          'children': [
            {
              'id': 'a',
              'tag': 'div',
              'style': {'display': 'block', 'flex-grow': '1', 'flex-basis': '0px'},
              'children': [
                {
                  'id': 'p',
                  'tag': 'p',
                  'style': {'display': 'block', 'max-width': '180px'},
                  'children': [
                    {'text': 'Long descriptive paragraph that wraps across multiple lines inside max-width'},
                  ],
                },
              ],
            },
            {
              'id': 'b',
              'tag': 'div',
              'style': {'display': 'block', 'width': '100px', 'background-color': 'rgb(230, 230, 230)'},
              'children': const [],
            },
          ],
        },
      ],
    }, width: 600);
    expect(flexCode, isNot(contains('IntrinsicHeight(')));

    final gridCode = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '600px'},
      'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
      'children': [
        {
          'id': 'g',
          'tag': 'div',
          'style': {'display': 'grid', 'grid-template-columns': '1fr 1fr', 'column-gap': '16px'},
          'children': [
            {
              'id': 'a',
              'tag': 'div',
              'style': {'display': 'block'},
              'children': [
                {
                  'id': 'p',
                  'tag': 'p',
                  'style': {'display': 'block', 'max-width': '160px'},
                  'children': [
                    {'text': 'Long descriptive paragraph that wraps across multiple lines inside max-width'},
                  ],
                },
              ],
            },
            {
              'id': 'b',
              'tag': 'div',
              'style': {'display': 'block'},
              'children': [
                {'text': 'Short'},
              ],
            },
          ],
        },
      ],
    }, width: 600);
    expect(gridCode, isNot(contains('IntrinsicHeight(')));
    expect(gridCode, contains(RegExp(r"Tracks\(key: (?:const )?Key\('g'\)")));
  });

  test('width: 0% never emits FractionallySizedBox(widthFactor: 0) (avoids 0/0 NaN)', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '200px'},
      'children': [
        {
          'id': 'bar',
          'tag': 'div',
          'style': {'display': 'block', 'width': '100%', 'height': '6px', 'background-color': 'rgb(220, 220, 220)'},
          'children': [
            {
              'id': 'fill',
              'tag': 'div',
              'style': {'display': 'block', 'width': '0%', 'height': '100%', 'background-color': 'rgb(37, 99, 235)'},
              'children': const [],
            },
          ],
        },
      ],
    });
    expect(code, isNot(contains('widthFactor: 0')));
    expect(code, contains('width: 0'));
  });

  test('single-row fixed-height non-stretched grid wraps potentially overflowing row in OverflowBox', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '400px'},
      'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(0, 0, 0)'},
      'children': [
        {
          'id': 'g',
          'tag': 'div',
          'style': {
            'display': 'grid',
            'grid-template-columns': '1fr 1fr',
            'height': '40px',
            'align-items': 'center',
          },
          'children': [
            {
              'id': 'c1',
              'tag': 'div',
              'style': {'display': 'block'},
              'children': [
                {
                  'id': 'l1',
                  'tag': 'div',
                  'style': {'display': 'block'},
                  'children': [
                    {'text': 'Line one title'},
                  ],
                },
                {
                  'id': 'l2',
                  'tag': 'div',
                  'style': {'display': 'block'},
                  'children': [
                    {'text': 'Line two subtitle'},
                  ],
                },
              ],
            },
            {
              'id': 'c2',
              'tag': 'div',
              'style': {'display': 'block'},
              'children': [
                {'text': 'Right'},
              ],
            },
          ],
        },
      ],
    }, width: 400);
    expect(code, contains('OverflowBox('));
    expect(code, contains('maxHeight: double.infinity'));
  });

  test('single-cell grid with percentage-sized child stays Tracks instead of Align', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '600px'},
      'children': [
        {
          'id': 'g',
          'tag': 'div',
          'style': {'display': 'grid', 'place-items': 'center', 'width': '400px', 'height': '300px'},
          'children': [
            {
              'id': 'card',
              'tag': 'div',
              'style': {
                'display': 'block',
                'width': '100%',
                'max-width': '320px',
                'aspect-ratio': '16 / 10',
                'background-color': 'rgb(20, 30, 40)',
              },
              'children': const [],
            },
          ],
        },
      ],
    }, width: 600);
    expect(code, contains('Tracks('));
    expect(code, contains("key: Key('card')"));
    expect(code, isNot(contains('IntrinsicWidth(')));
  });

  test('mixed elliptical percentage border-radius resolves via min-width instead of 9999 sentinel', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '300px'},
      'children': [
        {
          'id': 'pebble',
          'tag': 'div',
          'style': {
            'display': 'inline-flex',
            'align-items': 'center',
            'justify-content': 'center',
            'min-width': '30px',
            'height': '28px',
            'background-color': 'rgb(220, 60, 40)',
            'border-top-left-radius': '46% 56%',
            'border-top-right-radius': '54% 44%',
            'border-bottom-right-radius': '58% 56%',
            'border-bottom-left-radius': '42% 44%',
          },
          'children': [
            {'text': '3'},
          ],
        },
      ],
    });
    expect(code, isNot(contains('9999')));
    expect(code, contains('13.8'));
    expect(code, contains('16.2'));
  });

  test('flex row inside narrow sidebar does not promote shrinkable items to rigid when exceeding sidebar room', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '1024px'},
      'text': {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(0, 0, 0)'},
      'children': [
        {
          'id': 'sidebar',
          'tag': 'aside',
          'style': {'display': 'block', 'width': '160px', 'padding-left': '12px', 'padding-right': '12px'},
          'children': [
            {
              'id': 'row',
              'tag': 'div',
              'style': {'display': 'flex', 'align-items': 'center', 'column-gap': '8px'},
              'children': [
                {
                  'id': 'badge',
                  'tag': 'span',
                  'style': {'display': 'block', 'width': '64px', 'height': '20px'},
                  'children': [
                    {'text': 'Active'},
                  ],
                },
                {
                  'id': 'label',
                  'tag': 'span',
                  'style': {'display': 'block'},
                  'children': [
                    {'text': 'LongerNavigationItemLabel'},
                  ],
                },
              ],
            },
          ],
        },
      ],
    }, width: 1024);
    // Inside a 160px sidebar (136px inner), 64px badge + 8px gap + long word (~160px)
    // overflows a Flutter Row, so the flex row must stay FlexLine instead of Row+Flexible.
    expect(code, contains(RegExp(r"FlexLine\(key: (?:const )?Key\('row'\)")));
    expect(code, isNot(contains('Flexible(')));
  });

  test('Wrap has non-nullable defaults in argDefaults so responsive merges never emit WrapCrossAlignment?', () {
    expect(argDefaults['Wrap']?['crossAxisAlignment'], equals('WrapCrossAlignment.start'));
    expect(argDefaults['Wrap']?['alignment'], equals('WrapAlignment.start'));
    expect(argDefaults['Wrap']?['runAlignment'], equals('WrapAlignment.start'));
    expect(argDefaults['OverflowBox']?['fit'], equals('OverflowBoxFit.max'));
  });

  test('stretched Row inside a fixed-height FlexCell keeps IntrinsicHeight for FlexLine._measureMain dry layout', () {
    final code = _emit(
      {
        'id': 'e0',
        'tag': 'body',
        'style': {
          'display': 'flex',
          'flex-direction': 'column',
          'width': '390px',
          'overflow': 'hidden',
        },
        'children': [
          {
            'id': 'item',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'row',
              'align-items': 'stretch',
              'height': '120px',
              'position': 'relative',
              'flex-shrink': '0',
            },
            'children': [
              {
                'id': 'badge',
                'tag': 'div',
                'style': {'display': 'block', 'position': 'absolute', 'left': '8px', 'top': '8px', 'width': '20px', 'height': '20px'},
                'children': const [],
              },
              {
                'id': 'col',
                'tag': 'div',
                'style': {'display': 'block', 'width': '80px'},
                'children': [
                  {'text': 'Hello'},
                ],
              },
            ],
          },
          {
            'id': 'filler',
            'tag': 'div',
            'style': {'display': 'block', 'flex-grow': '1', 'flex-basis': '0px'},
            'children': const [],
          },
        ],
      },
      frame: 'e0',
    );
    expect(code, contains('FlexCell('));
    expect(code, contains('IntrinsicHeight('));
  });
}
