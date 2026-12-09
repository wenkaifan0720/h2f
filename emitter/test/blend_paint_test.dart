import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('CSS filters and opacity are inside the group blended with its backdrop', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'id': 'ink',
        'tag': 'div',
        'style': {
          'width': '40px',
          'height': '40px',
          'background-color': 'blue',
          'filter': 'blur(2px)',
          'mix-blend-mode': 'screen',
          'opacity': '0.6',
        },
      },
    }, id: 'ink');
    final source = (Emitter(page, Tokens())..lower()).render();
    expect(source, contains('BlendMode.screen'));
    expect(source, contains('opacity: 0.6'));
    expect(source, contains('CanvasFiltered('));
  });

  test('an isolated ancestor gives its blending descendant a transparent backdrop', () {
    final page = Page.fromJson({
      'viewport': {'width': 100, 'height': 100},
      'root': {
        'tag': 'div',
        'style': {'isolation': 'isolate'},
        'children': [
          {'tag': 'div', 'style': {'background-color': 'red', 'mix-blend-mode': 'multiply'}},
        ],
      },
    }, id: 'group');
    final source = (Emitter(page, Tokens())..lower()).render();
    expect(source, contains('BlendMode.srcOver'));
    expect(source, contains('BlendMode.multiply'));
  });
}
