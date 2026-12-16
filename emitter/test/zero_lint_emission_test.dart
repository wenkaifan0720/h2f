import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:test/test.dart';

String _emit(Map<String, Object?> root, {bool splitStyles = false, bool states = true}) {
  final page = Page.fromJson({
    'width': 390,
    'height': 844,
    'root': root,
  }, id: 'lint_case');
  final e = Emitter(page, Tokens(), options: Options(splitStyles: splitStyles, states: states));
  e.lower();
  return e.render();
}

void main() {
  group('zero-lint emission invariants', () {
    test('SizedBox 0x0 and infxinf render as SizedBox.shrink / SizedBox.expand', () {
      expect(Call('SizedBox', named: {'width': const Lit('0'), 'height': const Lit('0')}).render(false),
          'const SizedBox.shrink()');
      expect(
        Call('SizedBox', named: {'width': const Lit('double.infinity'), 'height': const Lit('double.infinity')})
            .render(false),
        'const SizedBox.expand()',
      );
      expect(
        Call('SizedBox', named: {'width': const Lit('0'), 'height': const Lit('0'), 'child': Call('SizedBox')})
            .render(false),
        'const SizedBox.shrink(child: SizedBox())',
      );
    });

    test('Semantics is never emitted as const even when all children are const', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '200px'},
        'children': [
          {
            'id': 'sr',
            'tag': 'span',
            'style': {
              'position': 'absolute',
              'width': '1px',
              'height': '1px',
              'overflow-x': 'hidden',
              'overflow-y': 'hidden',
              'clip': 'rect(0px, 0px, 0px, 0px)',
            },
            'children': [
              {'text': 'Hidden label'},
            ],
          },
        ],
      });
      expect(code, contains("Semantics(label: 'Hidden label'"));
      expect(code, isNot(contains('const Semantics(')));
    });

    test('localDecl promotes whole const expressions and ignores chained non-const expressions', () {
      expect(localDecl('badge', 'const SizedBox(width: 8)'), 'const badge = SizedBox(width: 8);');
      expect(
        localDecl('shader', 'const LinearGradient(colors: []).createShader(rect)'),
        'final shader = const LinearGradient(colors: []).createShader(rect);',
      );
      expect(localDecl('items', 'const [1, 2]'), 'const items = [1, 2];');
    });

    test('dead :focus-visible state with identical visual output is pruned cleanly', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '320px'},
        'children': [
          {
            'id': 'btn',
            'tag': 'button',
            'style': {
              'display': 'inline-flex',
              'align-items': 'center',
              'height': '34px',
              'padding-left': '14px',
              'padding-right': '14px',
              'background-color': 'rgb(18, 21, 28)',
              'border-top-left-radius': '17px',
              'border-top-right-radius': '17px',
              'border-bottom-right-radius': '17px',
              'border-bottom-left-radius': '17px',
              'cursor': 'pointer',
            },
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(255, 255, 255)'},
            'states': {
              'btn:focus-visible': {
                'style': {
                  'outline-color': 'rgb(124, 156, 255)',
                  'outline-style': 'solid',
                  'outline-width': '2px',
                  'outline-offset': '2px',
                },
              },
            },
            'children': [
              {'text': 'Action'},
            ],
          },
        ],
      });
      expect(code, isNot(contains('_focusVisible')));
      expect(code, isNot(contains('FocusNode')));
    });

    test('Positioned height: 0% emits const Positioned without LayoutBuilder', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'position': 'relative', 'width': '200px', 'height': '100px'},
        'children': [
          {
            'id': 'bar',
            'tag': 'div',
            'style': {
              'position': 'absolute',
              'left': '0px',
              'right': '0px',
              'bottom': '0px',
              'height': '0%',
              'background-color': 'rgb(188, 217, 211)',
            },
            'children': [],
          },
        ],
      });
      expect(code, isNot(contains('LayoutBuilder')));
      expect(code, contains('return const ScrollBox('));
      expect(code, contains('Positioned(left: 0, right: 0, bottom: 0, height: 0,'));
    });

    test('Pick with single run reports k == true when inner is const', () {
      final t = Tokens();
      final single = Pick([(0, Call('SizedBox', named: {'width': const Lit('8')}))], t);
      expect(single.k, isTrue);
      final multi = Pick([
        (0, Call('SizedBox', named: {'width': const Lit('8')})),
        (640, Call('SizedBox', named: {'width': const Lit('16')})),
      ], t);
      expect(multi.k, isFalse);
    });
  });
}
