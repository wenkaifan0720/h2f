import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String _emitSingle(Page page) {
  final tmp = Directory.systemTemp.createTempSync('h2f_p6c_');
  try {
    final res = emitPages([page], tmp.path, const Options());
    final screenPath = res.files.firstWhere(
      (f) =>
          f.endsWith('.dart') &&
          !f.endsWith('tokens.dart') &&
          !f.endsWith('runtime.dart') &&
          !f.endsWith('form_controls.dart') &&
          !f.endsWith('html_request.dart'),
    );
    return File(screenPath).readAsStringSync();
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

void main() {
  group('Phase 6C-P0 — CSS pointer-events inheritance, reparenting, and dynamic overrides', () {
    test('inherited pointer-events: none disables undeclared descendant link', () {
      final page = Page.fromJson({
        'id': 'pe_inherited',
        'viewport': {'width': 400, 'height': 200},
        'root': {
          'id': 'e0',
          'tag': 'div',
          'style': {'display': 'block', 'width': '400px', 'pointer-events': 'none'},
          'children': [
            {
              'id': 'e1',
              'tag': 'a',
              'attrs': {'href': '/go'},
              'style': {'display': 'block', 'color': 'rgb(255, 0, 0)'},
              'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(255, 0, 0)'},
              'children': [
                {'text': 'dead'},
              ],
            },
          ],
        },
      }, id: 'pe_inherited');

      final code = _emitSingle(page);
      expect(code, contains('IgnorePointer('));
    });

    test('position: fixed descendant under pointer-events: none gets its own IgnorePointer', () {
      final page = Page.fromJson({
        'id': 'pe_fixed',
        'viewport': {'width': 400, 'height': 200},
        'root': {
          'id': 'e0',
          'tag': 'body',
          'style': {'display': 'block', 'width': '400px', 'height': '200px'},
          'children': [
            {
              'id': 'e1',
              'tag': 'div',
              'style': {'display': 'block', 'width': '200px', 'height': '100px', 'pointer-events': 'none'},
              'children': [
                {
                  'id': 'e2',
                  'tag': 'a',
                  'attrs': {'href': '/go'},
                  'style': {
                    'display': 'block',
                    'position': 'fixed',
                    'top': '5px',
                    'left': '5px',
                    'width': '60px',
                    'height': '50px',
                    'pointer-events': 'none',
                    'color': 'rgb(255, 0, 0)',
                  },
                  'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(255, 0, 0)'},
                  'children': [
                    {'text': 'fixed-dead'},
                  ],
                },
              ],
            },
          ],
        },
      }, id: 'pe_fixed');

      final code = _emitSingle(page);
      final fixedIdx = code.indexOf('Positioned(');
      expect(fixedIdx, greaterThanOrEqualTo(0));
      // The lifted fixed link inside the root Stack must itself be gated by IgnorePointer.
      expect(code.indexOf('IgnorePointer(', fixedIdx), greaterThan(fixedIdx));
    });

    test('state-enabled descendant (pointer-events: auto on hover) is not trapped by ancestor IgnorePointer', () {
      final page = Page.fromJson({
        'id': 'pe_dynamic_override',
        'viewport': {'width': 400, 'height': 200},
        'stateIndex': {
          'e1:hover': ['e4'],
        },
        'root': {
          'id': 'e0',
          'tag': 'div',
          'style': {'display': 'block', 'width': '400px'},
          'children': [
            {
              'id': 'e1',
              'tag': 'div',
              'attrs': {'id': 'control'},
              'style': {'display': 'block', 'width': '100px', 'height': '40px'},
              'text': {'font-size': '14px', 'line-height': '20px'},
              'children': [
                {'text': 'hover'},
              ],
            },
            {
              'id': 'e2',
              'tag': 'div',
              'style': {'display': 'block', 'pointer-events': 'none'},
              'children': [
                {
                  'id': 'e3',
                  'tag': 'a',
                  'attrs': {'href': '/a'},
                  'style': {'display': 'block', 'pointer-events': 'none', 'width': '64px', 'height': '64px'},
                  'text': {'font-size': '14px', 'line-height': '20px'},
                  'children': [
                    {'text': 'dead'},
                  ],
                },
                {
                  'id': 'e4',
                  'tag': 'a',
                  'attrs': {'href': '/b'},
                  'style': {'display': 'block', 'pointer-events': 'none', 'width': '64px', 'height': '64px'},
                  'states': {
                    'e1:hover': {
                      'style': {'pointer-events': 'auto'},
                    },
                  },
                  'text': {'font-size': '14px', 'line-height': '20px'},
                  'children': [
                    {'text': 'alive'},
                  ],
                },
              ],
            },
          ],
        },
      }, id: 'pe_dynamic_override');

      final code = _emitSingle(page);
      // Ancestor IgnorePointer must reactively toggle `ignoring:` when control hovers!
      expect(code, contains('ignoring:'));
      expect(code, contains('alive'));
    });

    test('pointer-events: none link with pointer-events: auto child defers hit testing to child', () {
      final page = Page.fromJson({
        'id': 'pe_self_none_child_auto',
        'viewport': {'width': 400, 'height': 300},
        'root': {
          'id': 'e0',
          'tag': 'a',
          'attrs': {'href': '/go'},
          'style': {
            'display': 'block',
            'width': '200px',
            'height': '200px',
            'background-color': 'rgb(255, 0, 0)',
            'pointer-events': 'none',
          },
          'children': [
            {
              'id': 'e1',
              'tag': 'span',
              'style': {
                'display': 'block',
                'width': '10px',
                'height': '10px',
                'background-color': 'rgb(0, 128, 0)',
                'pointer-events': 'auto',
              },
              'children': [],
            },
          ],
        },
      }, id: 'pe_self_none_child_auto');

      final code = _emitSingle(page);
      expect(code, contains('.deferToChild'));
      expect(code, contains('IgnorePointer('));
    });
  });

  group('Phase 6C-P0 — Positioned percentage-height auto-margin vertical centering', () {
    test('top: 0; bottom: 0; margin: auto 0; height: 50% emits centered vertical offset', () {
      final page = Page.fromJson({
        'id': 'pos_pct_auto_y',
        'viewport': {'width': 300, 'height': 300},
        'root': {
          'id': 'e0',
          'tag': 'div',
          'style': {
            'display': 'block',
            'position': 'relative',
            'width': '200px',
            'height': '200px',
            'background-color': 'rgb(255, 255, 255)',
          },
          'children': [
            {
              'id': 'e1',
              'tag': 'div',
              'style': {
                'display': 'block',
                'position': 'absolute',
                'left': '0px',
                'top': '0px',
                'bottom': '0px',
                'margin-top': 'auto',
                'margin-bottom': 'auto',
                'width': '100px',
                'height': '50%',
                'background-color': 'rgb(255, 0, 0)',
              },
              'children': [],
            },
          ],
        },
      }, id: 'pos_pct_auto_y');

      final code = _emitSingle(page);
      // CSS Position 3 §4.2: remaining vertical space (box.maxHeight - 0.5 * box.maxHeight) / 2.
      expect(code, contains('box.maxHeight'));
      expect(code, contains('/ 2'));
      expect(code, contains('height: 0.5 * box.maxHeight'));
    });
  });
}
