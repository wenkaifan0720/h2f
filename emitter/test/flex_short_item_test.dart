import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// A flex row item that may shrink and is held to a short least content
/// width, beside items of a stated width: a `Flexible` in a `Row`.
void main() {
  String emit(List<Map<String, Object?>> items, {Map<String, Object?> rowStyle = const {}}) {
    final page = Page.fromJson({
      'viewport': {'width': 300, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-size': '13px', 'line-height': '16px', 'color': 'rgb(0, 0, 0)'},
        'children': [
          {
            'id': 'row',
            'tag': 'div',
            'style': {'display': 'flex', 'column-gap': '8px', ...rowStyle},
            'children': items,
          },
        ],
      },
    }, id: 'row');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true, plain: true))..lower();
    return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
  }

  final icon = {
    'id': 'icon',
    'tag': 'div',
    'style': {'display': 'block', 'width': '24px', 'height': '24px', 'flex-shrink': '0'},
  };
  Map<String, Object?> label(String text, {Map<String, Object?> style = const {}, Map<String, Object?>? font}) => {
    'id': 'label',
    'tag': 'div',
    'style': {'display': 'block', ...style},
    'text': ?font,
    'children': [
      {'text': text},
    ],
  };

  test('a short label beside an icon is a Flexible', () {
    final code = emit([icon, label('Settings')]);
    expect(code, contains("IntrinsicHeight(key: Key('row'), child: Row("));
    expect(code, contains("Flexible(child: Text('Settings'"));
  });

  test('a short item beside text of no stated width stays a flex line', () {
    // The text may take the whole line, where CSS keeps the item at its
    // least width and a Flexible gives it nothing.
    final code = emit([
      label('Record half out of its sleeve', style: {'flex-shrink': '0'}),
      {
        ...icon,
        'id': 'tail',
        'style': {'display': 'flex', 'flex-direction': 'row'},
        'children': [icon],
      },
    ]);
    expect(code, isNot(contains('Flexible(')));
  });

  test('a line of text taller than a row of a stated height stays a flex line', () {
    final code = emit(
      [
        label('14', font: {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(0, 0, 0)'}),
      ],
      rowStyle: {'height': '16px'},
    );
    expect(code, isNot(contains('Flexible(')));
  });

  test('many short shrinkable pills that exceed room stay FlexLine instead of crushing one Flexible', () {
    final page = Page.fromJson({
      'viewport': {'width': 400, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block', 'width': '400px'},
        'text': {'font-size': '12px', 'line-height': '18px', 'color': 'rgb(0, 0, 0)'},
        'children': [
          {
            'id': 'nav',
            'tag': 'nav',
            'style': {'display': 'flex', 'column-gap': '6px', 'align-items': 'center'},
            'children': [
              for (final (i, text) in [
                '2D Bento',
                'auto·1fr Grid',
                'Flex Shrink',
                'Wrap+Grow',
                'Inline+Float',
                'Sticky+Scroll',
              ].indexed)
                {
                  'id': 'p$i',
                  'tag': 'a',
                  'style': {'display': 'block', 'padding-left': '11px', 'padding-right': '11px'},
                  'children': [
                    {'text': text},
                  ],
                },
            ],
          },
        ],
      },
    }, id: 'nav');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true))..lower();
    final code = emitter.render().replaceAll(RegExp(r'\s+'), ' ');
    expect(code, contains("FlexLine(key: Key('nav')"));
    expect(code, isNot(contains('Flexible(')));
  });

  test('an auto-width flex row inside a squeezing FlexLine stays FlexLine without asymmetric Flexible', () {
    final page = Page.fromJson({
      'viewport': {'width': 1024, 'height': 768},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-size': '12px', 'line-height': '16px', 'color': 'rgb(0, 0, 0)'},
        'children': [
          {
            'id': 'controls',
            'tag': 'div',
            'style': {'display': 'flex', 'column-gap': '8px', 'align-items': 'center'},
            'children': [
              {
                'id': 'search',
                'tag': 'div',
                'style': {'display': 'flex', 'padding-left': '12px', 'padding-right': '12px'},
                'children': [
                  {
                    'id': 'input',
                    'tag': 'div',
                    'style': {'display': 'block', 'width': '260px'},
                    'children': [
                      {'text': 'Filter services...'},
                    ],
                  },
                ],
              },
              {
                'id': 'seg',
                'tag': 'div',
                'style': {'display': 'flex', 'column-gap': '2px', 'padding-left': '3px', 'padding-right': '3px'},
                'children': [
                  {
                    'id': 'b0',
                    'tag': 'button',
                    'style': {'display': 'block', 'padding-left': '10px', 'padding-right': '10px'},
                    'children': [
                      {'text': 'All (9)'},
                    ],
                  },
                  {
                    'id': 'b1',
                    'tag': 'button',
                    'style': {'display': 'block', 'padding-left': '10px', 'padding-right': '10px'},
                    'children': [
                      {'text': 'Degraded (2)'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'seg');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true))..lower();
    final code = emitter.render().replaceAll(RegExp(r'\s+'), ' ');
    expect(code, contains("Padding(key: const Key('seg')"));
    expect(code, contains('FlexLine(spacing: 2,'));
    expect(code, isNot(contains('Flexible(')));
  });

  test('sticky plain document root emits OverflowBox with deferToChild fit', () {
    final page = Page.fromJson({
      'viewport': {'width': 1024, 'height': 1280},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
        'children': [
          {
            'id': 'hdr',
            'tag': 'header',
            'style': {'display': 'block', 'position': 'sticky', 'top': '0px', 'height': '64px'},
            'children': [
              {'text': 'Header'},
            ],
          },
          {
            'id': 'main',
            'tag': 'div',
            'style': {'display': 'block', 'height': '1600px'},
          },
        ],
      },
    }, id: 'sticky_root');
    final emitter = Emitter(page, Tokens(), options: const Options())..lower();
    final code = emitter.render().replaceAll(RegExp(r'\s+'), ' ');
    expect(code, contains('ScrollBox('));
    expect(code, contains('fit: .deferToChild'));
  });
}
