import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

/// Grids that lay out as a built-in widget does: one column as tall as its
/// rows (a `Column`), and one area round one item (an `Align`).
void main() {
  String emit(Map<String, Object?> grid) {
    final page = Page.fromJson({
      'viewport': {'width': 300, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-size': '13px', 'color': 'rgb(0, 0, 0)'},
        'children': [grid],
      },
    }, id: 'g');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true, plain: true))..lower();
    return emitter.render().replaceAll(RegExp(r'\s+'), ' ');
  }

  Map<String, Object?> block(String id) => {
    'id': id,
    'tag': 'div',
    'style': {'display': 'block'},
    'children': [
      {'text': id},
    ],
  };

  test('a grid of one column as tall as its rows is a Column', () {
    final code = emit({
      'id': 'g',
      'tag': 'div',
      'style': {'display': 'grid', 'row-gap': '8px'},
      'children': [block('a'), block('b')],
    });
    expect(code, contains('Column('));
    expect(code, contains('spacing: 8'));
    expect(code, isNot(contains('Tracks(')));
  });

  test('a grid of two equal columns is a Row of Expanded items', () {
    final code = emit({
      'id': 'g',
      'tag': 'div',
      'style': {'display': 'grid', 'grid-template-columns': '1fr 1fr'},
      'children': [block('a'), block('b')],
    });
    expect(code, contains('Row('));
    expect(code, contains('Expanded('));
    expect(code, isNot(contains('Tracks(')));
  });

  test('an auto-fit minmax grid stays Tracks', () {
    final code = emit({
      'id': 'g',
      'tag': 'div',
      'style': {'display': 'grid', 'grid-template-columns': 'repeat(auto-fit, minmax(120px, 1fr))'},
      'children': [block('a'), block('b')],
    });
    expect(code, contains('Tracks('));
  });

  test('an icon centred in a button of a stated size is an Align', () {
    final code = emit({
      'id': 'g',
      'tag': 'span',
      'style': {
        'display': 'grid',
        'width': '40px',
        'height': '40px',
        'place-items': 'center',
        'align-items': 'center',
        'justify-items': 'center',
      },
      'children': [
        {
          'id': 'i',
          'tag': 'span',
          'style': {'display': 'block', 'width': '20px', 'height': '20px', 'background-color': 'black'},
        },
      ],
    });
    expect(
      code,
      contains(RegExp(r"Container\(key: (?:const )?Key\('g'\), width: 40, height: 40, alignment: \.center,")),
    );
    expect(code, isNot(contains('Tracks(')));
  });

  test('a centred numeral is an Align round its text at its own width', () {
    final code = emit({
      'id': 'g',
      'tag': 'span',
      'style': {
        'display': 'grid',
        'width': '36px',
        'height': '36px',
        'align-items': 'center',
        'justify-items': 'center',
      },
      'children': [
        {'text': '2'},
      ],
    });
    expect(
      code,
      contains(
        RegExp(r"Container\(key: (?:const )?Key\('g'\), width: 36, height: 36, alignment: \.center, child: (?:const )?Text\('2'"),
      ),
    );
  });

  test('an item larger than its area stays in Tracks', () {
    final code = emit({
      'id': 'g',
      'tag': 'span',
      'style': {
        'display': 'grid',
        'width': '40px',
        'height': '40px',
        'align-items': 'center',
        'justify-items': 'center',
      },
      'children': [
        {
          'id': 'i',
          'tag': 'span',
          'style': {'display': 'block', 'width': '48px', 'height': '48px'},
        },
      ],
    });
    expect(code, contains('Tracks('));
  });

  test('minmax(0, 1fr) grid with white-space:nowrap child inside auto grid stays Tracks', () {
    final page = Page.fromJson({
      'viewport': {'width': 320, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block'},
        'text': {'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
        'children': [
          {
            'id': 'legend',
            'tag': 'ul',
            'style': {'display': 'grid', 'row-gap': '6px'},
            'children': [
              {
                'id': 'item',
                'tag': 'li',
                'style': {
                  'display': 'grid',
                  'grid-template-columns': '10px minmax(0px, 1fr) auto',
                  'column-gap': '12px',
                  'align-items': 'center',
                },
                'children': [
                  {
                    'id': 'sw',
                    'tag': 'span',
                    'style': {'display': 'block', 'width': '10px', 'height': '30px'},
                  },
                  {
                    'id': 'meta',
                    'tag': 'span',
                    'style': {'display': 'block'},
                    'children': [
                      {
                        'id': 'val',
                        'tag': 'span',
                        'style': {'display': 'block'},
                        'text': {'white-space': 'nowrap', 'font-size': '14px', 'color': 'rgb(0, 0, 0)'},
                        'children': [
                          {'text': '8,432 / 10,000 steps'},
                        ],
                      },
                    ],
                  },
                  {
                    'id': 'pct',
                    'tag': 'span',
                    'style': {'display': 'block'},
                    'children': [
                      {'text': '84%'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
    }, id: 'ring_item');
    final emitter = Emitter(page, Tokens(), options: const Options(keys: true))..lower();
    final code = emitter.render().replaceAll(RegExp(r'\s+'), ' ');
    expect(code, contains("Tracks(key: Key('item')"));
    expect(code, contains('TrackSize.between(TrackSize.fixed(0), TrackSize.flex(1),'));
  });
}
