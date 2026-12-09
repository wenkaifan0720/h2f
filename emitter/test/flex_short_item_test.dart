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
}
