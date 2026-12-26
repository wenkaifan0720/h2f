/// Regression test for wave 26C: a use of a widget that stands in the bodies of
/// two is written anew for each as their states are lowered, not in place.
library;

import 'package:h2f/src/code.dart';
import 'package:h2f/src/emitter.dart';
import 'package:h2f/src/ir_verify.dart' show IrDef;
import 'package:h2f/src/page.dart';
import 'package:test/test.dart';

void main() {
  final page = Page.fromJson({
    'viewport': {'width': 390, 'height': 844},
    'root': {
      'id': 'root',
      'tag': 'body',
      'style': {'display': 'block'},
    },
  }, id: 'shared');

  for (final first in ['the one it is a parameter of', 'the other']) {
    test('a width by scheme stays the parameter of one of two bodies, $first lowered first', () {
      final width = Call(
        'context.state',
        pos: [
          const Lit('1'),
          MapX(['scheme:dark'], [const Lit('2')]),
        ],
        ctorConst: false,
      );
      final body = Call('SizedBox', named: {'width': width});
      final use = Ref(body, id: 'cell', hint: 'Cell', forced: false);
      final card = IrDef(
        '_Card',
        Call('Center', named: {'child': use}),
        params: const [('width', 'double')],
        subst: {width: const Param('width')},
      );
      final panel = IrDef('_Panel', Call('Align', named: {'child': use}));
      final graph = PostStateGraphForTest(
        page,
        Call(
          'Column',
          named: {
            'children': ListX([
              Call('_Card', named: {'width': const Lit('3')}),
              Call('_Panel'),
            ]),
          },
        ),
        origins: {use: page.root},
        defs: first == 'the other' ? [panel, card] : [card, panel],
      )..lowerCssStates();

      X widthIn(String name) {
        final cell = (graph.definition(name).body as Call).named['child']! as Ref;
        expect(graph.originOf(cell), same(page.root));
        return (cell.body as Call).named['width']!;
      }

      expect(widthIn('_Card'), same(width));
      expect(widthIn('_Panel').render(RenderContext.empty), '(context.isDark ? 2 : 1)');
      expect(use.body, same(body));
      expect(body.named['width'], same(width));
    });
  }
}
