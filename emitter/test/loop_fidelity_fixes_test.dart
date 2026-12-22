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
import 'package:h2f/src/css/length.dart';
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
    // Nothing shows how deep the cells are, so they need not be stretched.
    expect(gridCode, contains(RegExp(r"Row\(key: (?:const )?Key\('g'\), crossAxisAlignment: \.start")));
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

  test('parseBoundedPercentLen parses min(100% - X, MAX) including nested viewport clamp()', () {
    mathViewportWidth = 1440;
    mathViewportHeight = 900;
    final simple = parseBoundedPercentLen('min(100% - 40px, 1240px)');
    expect(simple, isNotNull);
    expect(simple!.preferred.share, closeTo(1.0, 1e-6));
    expect(simple.preferred.px, closeTo(-40.0, 1e-6));
    expect(simple.max?.px, closeTo(1240.0, 1e-6));

    final flipped = parseBoundedPercentLen('min(1340px, 100% - 40px)');
    expect(flipped, isNotNull);
    expect(flipped!.preferred.share, closeTo(1.0, 1e-6));
    expect(flipped.preferred.px, closeTo(-40.0, 1e-6));
    expect(flipped.max?.px, closeTo(1340.0, 1e-6));

    final vp = parseBoundedPercentLen('min(100% - (2 * clamp(16px, 4vw, 40px)), 1240px)');
    expect(vp, isNotNull);
    expect(vp!.preferred.share, closeTo(1.0, 1e-6));
    expect(vp.preferred.px, closeTo(-80.0, 1e-6));
    expect(vp.preferred.dart, contains('.clamp(16, 40)'));
    expect(vp.max?.px, closeTo(1240.0, 1e-6));
  });

  test('centered width: min(100% - 40px, 1240px) emits gutter Padding + topCenter Align + ConstrainedBox', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '1440px'},
      'children': [
        {
          'id': 'shell',
          'tag': 'div',
          'style': {
            'display': 'block',
            'width': 'min(100% - 40px, 1240px)',
            'margin-left': 'auto',
            'margin-right': 'auto',
          },
          'children': [
            {'text': 'Centered content'},
          ],
        },
      ],
    }, width: 1440);
    expect(code, contains('maxWidth: 1240'));
    expect(code, contains('alignment: .topCenter'));
    expect(code, isNot(contains('Center(')));
    expect(code, contains('horizontal: 20'));
  });

  test('SVG stop-color/fill rgba() splits alpha into SVG 1.1 stop-opacity/fill-opacity', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '300px'},
      'children': [
        {
          'id': 'arch',
          'tag': 'svg',
          'style': {'display': 'block', 'width': '100px', 'height': '100px'},
          'svg':
              '<svg viewBox="0 0 100 100" xmlns="http://www.w3.org/2000/svg"><defs><radialGradient id="g"><stop offset="0" stop-color="rgba(240, 190, 92, 0.62)"/><stop offset="1" stop-color="rgba(224, 162, 58, 0)"/></radialGradient></defs><rect width="100" height="100" fill="url(#g)"/><circle cx="50" cy="50" r="10" fill="rgba(10, 20, 30, 0.5)" fill-opacity="0.5"/></svg>',
          'children': const [],
        },
      ],
    });
    expect(code, contains('stop-opacity="0.62"'));
    expect(code, contains('stop-opacity="0"'));
    expect(code, contains('fill-opacity="0.25"'));
    expect(code, isNot(contains('rgba(')));
  });

  test('height: 100% img inside aspect-ratio parent does not wrap in natural AspectRatio', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '720px'},
      'children': [
        {
          'id': 'fig',
          'tag': 'figure',
          'style': {'display': 'block', 'width': '100%', 'aspect-ratio': '4 / 3', 'position': 'relative'},
          'children': [
            {
              'id': 'pic',
              'tag': 'img',
              'natural': {'width': 800, 'height': 800},
              'attrs': {'src': 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='},
              'style': {'display': 'block', 'width': '100%', 'height': '100%', 'object-fit': 'cover'},
              'children': const [],
            },
            {
              'id': 'cap',
              'tag': 'figcaption',
              'style': {'display': 'block', 'position': 'absolute', 'left': '12px', 'bottom': '12px'},
              'children': [
                {'text': 'Caption'},
              ],
            },
          ],
        },
      ],
    }, width: 720);
    // Parent figure uses 4/3 ratio, while child 800x800 img must NOT emit AspectRatio(aspectRatio: 1).
    expect(code, isNot(contains('AspectRatio(aspectRatio: 1,')));
  });

  test('inline-block button with align-content: center inside Wrap emits Align with widthFactor: 1', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '600px'},
      'children': [
        {
          'id': 'chips',
          'tag': 'div',
          'style': {'display': 'flex', 'flex-wrap': 'wrap', 'column-gap': '8px', 'row-gap': '8px'},
          'children': [
            {
              'id': 'b1',
              'tag': 'button',
              'style': {
                'display': 'inline-block',
                'align-content': 'center',
                'min-height': '36px',
                'padding-left': '14px',
                'padding-right': '14px',
                'text-align': 'center',
              },
              'children': [
                {'text': 'Collection code'},
              ],
            },
          ],
        },
      ],
    }, width: 600);
    expect(code, contains('Wrap('));
    expect(code, contains('widthFactor: 1'));
  });

  test('word-break: break-all text inside flex row stays Flexible instead of OverflowBox(maxWidth: infinity)', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '350px'},
      'text': {'font-size': '53px', 'line-height': '62px', 'color': 'rgb(255, 255, 255)'},
      'children': [
        {
          'id': 'row',
          'tag': 'div',
          'style': {'display': 'flex', 'width': '326px'},
          'children': [
            {
              'id': 'email',
              'tag': 'div',
              'style': {'display': 'block', 'word-break': 'break-all'},
              'text': {
                'font-size': '53px',
                'line-height': '62px',
                'word-break': 'break-all',
                'overflow-wrap': 'anywhere',
                'color': 'rgb(255, 255, 255)',
              },
              'children': [
                {'text': 'eli.navarro@icloud.com'},
              ],
            },
          ],
        },
      ],
    }, width: 350);
    expect(code, contains('Flexible('));
    expect(code, isNot(contains("OverflowBox(alignment: .topLeft, minWidth: 0, maxWidth: double.infinity, fit: .deferToChild, child: IntrinsicHeight")));
  });

  test('CSS ruby renders rt above base inline and skips display: none rp', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '400px'},
      'children': [
        {
          'id': 'h1',
          'tag': 'h1',
          'style': {'display': 'block'},
          'children': [
            {'text': 'カフェで'},
            {
              'id': 'r1',
              'tag': 'ruby',
              'style': {'display': 'ruby'},
              'children': [
                {'text': '注'},
                {
                  'id': 'rp1',
                  'tag': 'rp',
                  'style': {'display': 'none'},
                  'children': [
                    {'text': '('},
                  ],
                },
                {
                  'id': 'rt1',
                  'tag': 'rt',
                  'style': {'display': 'ruby-text'},
                  'children': [
                    {'text': 'ちゅう'},
                  ],
                },
              ],
            },
            {'text': 'する'},
          ],
        },
      ],
    }, width: 400);
    expect(code, contains('InlineAtom('));
    expect(code, contains('LastBaseline('));
    expect(code, contains('ちゅう'));
    expect(code, isNot(contains("'('")));
  });

  test('aspect-ratio box with only height: 100% img in-flow sets RatioBox maxFloor: 0', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '720px'},
      'children': [
        {
          'id': 'fig',
          'tag': 'figure',
          'style': {'display': 'block', 'width': '100%', 'aspect-ratio': '4 / 3', 'position': 'relative'},
          'children': [
            {
              'id': 'pic',
              'tag': 'img',
              'natural': {'width': 800, 'height': 800},
              'attrs': {'src': 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='},
              'style': {'display': 'block', 'width': '100%', 'height': '100%', 'object-fit': 'cover'},
              'children': const [],
            },
            {
              'id': 'cap',
              'tag': 'figcaption',
              'style': {'display': 'block', 'position': 'absolute', 'left': '12px', 'bottom': '12px'},
              'children': [
                {'text': 'Caption'},
              ],
            },
          ],
        },
      ],
    }, width: 720);
    expect(code, contains('RatioBox('));
    expect(code, contains('maxFloor: 0'));
  });

  test('position: relative unbreakable inline span with absolute accent stays inline inside InlineFlow', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '600px'},
      'children': [
        {
          'id': 'h1',
          'tag': 'h1',
          'style': {'display': 'block'},
          'children': [
            {'text': 'A good walk, with a '},
            {
              'id': 'em',
              'tag': 'em',
              'style': {'display': 'inline', 'position': 'relative', 'text-wrap-mode': 'nowrap'},
              'children': [
                {'text': 'friend'},
                {
                  'id': 'u',
                  'tag': 'span',
                  'style': {
                    'display': 'block',
                    'position': 'absolute',
                    'left': '0px',
                    'bottom': '-4px',
                    'width': '100%',
                    'height': '4px',
                    'background-color': 'rgb(200, 100, 50)',
                  },
                  'children': const [],
                },
              ],
            },
            {'text': ' they already know.'},
          ],
        },
      ],
    }, width: 600);
    expect(code, contains('InlineFlow('));
    expect(code, contains('InlineAtom('));
    expect(code, contains('friend'));
  });

  test('-webkit-line-clamp on display: block does not emit TextOverflow.ellipsis; -webkit-box does', () {
    final blockCode = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '350px'},
      'children': [
        {
          'id': 'p1',
          'tag': 'p',
          'style': {
            'display': 'block',
            'overflow-x': 'hidden',
            'overflow-y': 'hidden',
            '-webkit-box-orient': 'vertical',
            '-webkit-line-clamp': '2',
          },
          'children': [
            {'text': 'Four nights in Lisbon with Jonas, 13–17 May. Book train.'},
          ],
        },
      ],
    }, width: 350);
    expect(blockCode, isNot(contains('ellipsis')));
    expect(blockCode, isNot(contains('maxLines: 2')));

    final boxCode = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '350px'},
      'children': [
        {
          'id': 'p2',
          'tag': 'p',
          'style': {
            'display': '-webkit-box',
            'overflow-x': 'hidden',
            'overflow-y': 'hidden',
            '-webkit-box-orient': 'vertical',
            '-webkit-line-clamp': '2',
          },
          'children': [
            {'text': 'Four nights in Lisbon with Jonas, 13–17 May. Book train.'},
          ],
        },
      ],
    }, width: 350);
    expect(boxCode, contains('maxLines: 2'));
    expect(boxCode, contains('ellipsis'));
  });

  test('max-width block inside grid 1fr does not fuse width: double.infinity into Container(constraints: maxWidth)', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'grid', 'grid-template-columns': '1fr 600px', 'column-gap': '40px', 'width': '1100px'},
      'children': [
        {
          'id': 'col0',
          'tag': 'div',
          'style': {'display': 'block'},
          'children': [
            {
              'id': 'head',
              'tag': 'div',
              'style': {'display': 'block', 'max-width': '520px'},
              'children': [
                {'text': 'A wrapping heading that must not lock 1fr track min-content to 520px'},
              ],
            },
          ],
        },
        {
          'id': 'col1',
          'tag': 'div',
          'style': {'display': 'block'},
          'children': [
            {'text': 'Right 600px column'},
          ],
        },
      ],
    }, width: 1100);
    expect(code, isNot(contains('width: double.infinity, constraints: const BoxConstraints(maxWidth: 520)')));
    expect(code, contains('maxWidth: 520'));
  });

  test('shrinking column inside Row under horizontal FlexLine uses ShrinkWidth instead of IntrinsicWidth', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'flex', 'flex-direction': 'row', 'width': '688px', 'column-gap': '24px'},
      'children': [
        {
          'id': 'photo',
          'tag': 'div',
          'style': {'display': 'block', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0px', 'min-height': '260px', 'overflow-x': 'hidden', 'overflow-y': 'hidden'},
          'children': const [],
        },
        {
          'id': 'list',
          'tag': 'ul',
          'style': {'display': 'flex', 'flex-direction': 'column', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0px', 'row-gap': '18px'},
          'children': [
            {
              'id': 'li1',
              'tag': 'li',
              'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '14px'},
              'children': [
                {
                  'id': 'ic',
                  'tag': 'div',
                  'style': {'display': 'block', 'width': '24px', 'height': '24px', 'flex-shrink': '0'},
                  'children': const [],
                },
                {
                  'id': 'txt',
                  'tag': 'div',
                  'style': {'display': 'flex', 'flex-direction': 'column'},
                  'children': [
                    {'id': 't1', 'tag': 'div', 'style': {'display': 'block'}, 'children': [{'text': 'Opening hours'}]},
                    {'id': 't2', 'tag': 'div', 'style': {'display': 'block'}, 'children': [{'text': 'Tue–Sat 18:00–23:00 · Sun 12:30–15:00 and 18:00–22:30 · Closed Mondays'}]},
                  ],
                },
              ],
            },
          ],
        },
      ],
    }, width: 768);
    expect(code, contains('ShrinkWidth('));
    expect(code, isNot(contains('Flexible(child: IntrinsicWidth(')));
  });

  test('tight space-between Row with wrappable label beside wide rigid seg-group falls back to FlexLine', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '350px', 'padding-left': '20px', 'padding-right': '20px'},
      'children': [
        {
          'id': 'bar',
          'tag': 'div',
          'style': {'display': 'flex', 'align-items': 'center', 'justify-content': 'space-between', 'column-gap': '10px'},
          'children': [
            {
              'id': 'lbl',
              'tag': 'span',
              'style': {'font-size': '13px', 'font-weight': '600'},
              'children': [{'text': 'Services'}],
            },
            {
              'id': 'grp',
              'tag': 'div',
              'style': {'display': 'flex', 'flex-shrink': '0', 'column-gap': '4px', 'padding-left': '3px', 'padding-right': '3px'},
              'children': [
                {'id': 'b1', 'tag': 'button', 'style': {'padding-left': '12px', 'padding-right': '12px', 'font-size': '12px'}, 'children': [{'text': 'All (9)'}]},
                {'id': 'b2', 'tag': 'button', 'style': {'padding-left': '12px', 'padding-right': '12px', 'font-size': '12px'}, 'children': [{'text': 'Degraded (2)'}]},
                {'id': 'b3', 'tag': 'button', 'style': {'padding-left': '12px', 'padding-right': '12px', 'font-size': '12px'}, 'children': [{'text': 'Paused (1)'}]},
              ],
            },
          ],
        },
      ],
    }, width: 350);
    expect(code, contains('FlexLine('));
    expect(code, isNot(contains("Flexible(child: Text('Services'")));
  });

  test('flex-basis with calc viewport units emits size.width expression on FlexCell', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'flex', 'overflow-x': 'auto', 'width': '390px', 'column-gap': '12px'},
      'children': [
        {
          'id': 'col1',
          'tag': 'section',
          'style': {'display': 'flex', 'flex-direction': 'column', 'flex-grow': '0', 'flex-shrink': '0', 'flex-basis': 'calc(-52px + 100vw)', 'min-width': '0px'},
          'children': [
            {'id': 't', 'tag': 'div', 'style': {'display': 'block'}, 'children': [{'text': 'Kanban column'}]},
          ],
        },
      ],
    }, width: 390);
    expect(code, contains('basis: math.max<double>(0.0, context.w - 52)'));
    expect(code, isNot(contains('basis: -52,')));
  });

  test('fixed top+bottom overflow-y: auto sidebar lowers to SingleChildScrollView without RenderFlex overflow', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '390px', 'height': '844px'},
      'children': [
        {
          'id': 'nav',
          'tag': 'aside',
          'style': {
            'display': 'block',
            'position': 'fixed',
            'left': '0px',
            'top': '64px',
            'bottom': '0px',
            'width': '300px',
            'overflow-y': 'auto',
          },
          'children': [
            {'id': 'i1', 'tag': 'div', 'style': {'display': 'block', 'height': '600px'}, 'children': [{'text': 'Top'}]},
            {'id': 'i2', 'tag': 'div', 'style': {'display': 'block', 'height': '600px'}, 'children': [{'text': 'Bottom'}]},
          ],
        },
      ],
    }, width: 390);
    expect(code, contains('SingleChildScrollView('));
  });

  test('responsive ranges[].svg override is parsed and emitted in desktop band', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '390px'},
      'children': [
        {
          'id': 'ic',
          'tag': 'svg',
          'style': {'display': 'block', 'width': '26px', 'height': '26px'},
          'svg': '<svg viewBox="0 0 28 28" xmlns="http://www.w3.org/2000/svg"><path d="M2 2L26 26" stroke="rgb(29, 29, 36)"/></svg>',
          'ranges': [
            {
              'min': 900,
              'max': null,
              'style': {'width': '30px', 'height': '30px'},
              'svg': '<svg viewBox="0 0 28 28" xmlns="http://www.w3.org/2000/svg"><path d="M2 2L26 26" stroke="rgb(247, 248, 240)"/></svg>',
            },
          ],
          'children': const [],
        },
      ],
    }, width: 390);
    expect(code, contains('#1d1d24'));
    expect(code, contains('#f7f8f0'));
    expect(code, contains('width >= 900 ? _svg1 : _svg0'));
  });

  test('RatioBox preserves exact 4 / 3 aspectRatio expression instead of 4-decimal 1.3333', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'grid', 'grid-template-columns': '1fr', 'width': '400px'},
      'children': [
        {
          'id': 'img1',
          'tag': 'img',
          'natural': {'width': 1200, 'height': 900},
          'attrs': {'src': 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='},
          'style': {'display': 'block', 'width': '100%', 'height': 'auto', 'aspect-ratio': '4 / 3'},
          'children': const [],
        },
      ],
    }, width: 400);
    expect(code, contains('aspectRatio: 4 / 3'));
    expect(code, isNot(contains('aspectRatio: 1.3333')));
  });

  test('overflow-y: auto flex column with margin-top: auto stays FlexLine instead of Spacer inside ScrollBox', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'div',
      'style': {'display': 'block', 'width': '390px', 'height': '844px'},
      'children': [
        {
          'id': 'nav',
          'tag': 'aside',
          'style': {
            'display': 'flex',
            'flex-direction': 'column',
            'position': 'fixed',
            'left': '0px',
            'top': '64px',
            'bottom': '0px',
            'width': '300px',
            'overflow-y': 'auto',
          },
          'children': [
            {'id': 'i1', 'tag': 'div', 'style': {'display': 'block', 'height': '600px'}, 'children': [{'text': 'Top'}]},
            {'id': 'i2', 'tag': 'div', 'style': {'display': 'block', 'margin-top': 'auto', 'height': '300px'}, 'children': [{'text': 'Foot'}]},
          ],
        },
      ],
    }, width: 390);
    expect(code, contains('FlexLine('));
    expect(code, isNot(contains('Spacer(')));
  });

  test('wrappable flex row inside auto-width table-cell lowers to FlexLine instead of rigid Row', () {
    final code = _emit({
      'id': 'e0',
      'tag': 'table',
      'style': {'display': 'table', 'width': '100%'},
      'children': [
        {
          'id': 'tr1',
          'tag': 'tr',
          'style': {'display': 'table-row'},
          'children': [
            {
              'id': 'th1',
              'tag': 'th',
              'style': {'display': 'table-cell'},
              'children': [
                {
                  'id': 'sp',
                  'tag': 'span',
                  'style': {'display': 'flex', 'align-items': 'center', 'column-gap': '6px'},
                  'children': [
                    {
                      'id': 'lbl',
                      'tag': 'span',
                      'style': {'font-size': '14px', 'font-weight': '600'},
                      'children': [{'text': 'Harbour Junction'}],
                    },
                  ],
                },
              ],
            },
          ],
        },
      ],
    }, width: 390);
    expect(code, isNot(contains("Row(mainAxisSize: .min, spacing: 6, children: [Text('Harbour Junction'")));
  });
}
