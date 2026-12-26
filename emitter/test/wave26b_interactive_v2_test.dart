import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart' show parseString;
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

class _PositionedInvariantChecker extends RecursiveAstVisitor<void> {
  final violations = <String>[];
  var positionedCount = 0;

  void _checkArgs(String source, NodeList<Argument> arguments) {
    positionedCount++;
    final args = <String>{};
    for (final arg in arguments) {
      if (arg is NamedArgument) args.add(arg.name.lexeme);
    }
    if (args.contains('left') && args.contains('right') && args.contains('width')) {
      violations.add('Positioned has left, right, and width: $source');
    }
    if (args.contains('top') && args.contains('bottom') && args.contains('height')) {
      violations.add('Positioned has top, bottom, and height: $source');
    }
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (node.constructorName.toSource() == 'Positioned') {
      _checkArgs(node.toSource(), node.argumentList.arguments);
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.target == null && node.methodName.name == 'Positioned') {
      _checkArgs(node.toSource(), node.argumentList.arguments);
    }
    super.visitMethodInvocation(node);
  }
}

String _emitSingle(Page page) {
  final tmp = Directory.systemTemp.createTempSync('h2f_w26b_');
  try {
    final res = emitPages([page], tmp.path, const Options());
    final screenPath = res.files.firstWhere(
      (f) => f.endsWith('.dart') && !f.endsWith('tokens.dart') && !f.endsWith('runtime.dart') && !f.endsWith('form_controls.dart'),
    );
    return File(screenPath).readAsStringSync();
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

void main() {
  test('centered absolute child with percentage width/height satisfies Positioned invariant', () {
    // Flex parent with justify-content: center + align-items: center gives an
    // absolute child without explicit insets `centre = true` with both
    // `left`/`right` and `top`/`bottom` set; `width: 100%; height: 100%` must
    // size the child inside `Align` rather than over-constraining `Positioned`.
    final page = Page.fromJson({
      'id': 'centered_abs_pct',
      'viewport': {'width': 400, 'height': 300},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {
          'display': 'flex',
          'align-items': 'center',
          'justify-content': 'center',
          'position': 'relative',
          'width': '48px',
          'height': '48px',
          'background-color': 'rgb(255, 255, 255)',
        },
        'children': [
          {
            'id': 'e1',
            'tag': 'span',
            'style': {
              'position': 'absolute',
              'width': '100%',
              'height': '100%',
              'background-color': 'rgb(16, 185, 129)',
              'border-radius': '999px',
            },
            'children': [],
          },
          {
            'id': 'e2',
            'tag': 'span',
            'style': {
              'display': 'block',
              'width': '12px',
              'height': '12px',
              'background-color': 'rgb(5, 150, 105)',
            },
            'children': [],
          },
        ],
      },
    }, id: 'centered_abs_pct');

    final code = _emitSingle(page);
    final parsed = parseString(content: code, throwIfDiagnostics: false);
    expect(parsed.errors, isEmpty);
    final checker = _PositionedInvariantChecker();
    parsed.unit.accept(checker);
    expect(checker.positionedCount, greaterThan(0), reason: 'Checker must visit Positioned calls');
    expect(checker.violations, isEmpty, reason: 'Generated code:\n$code');
  });

  test('_PositionedInvariantChecker detects both dynamic MethodInvocation and const InstanceCreationExpression triples', () {
    const badCode = '''
Widget f(Widget x) => Stack(children: [
  Positioned(left: 0, right: 0, width: 3, child: x),
  const Positioned(top: 0, bottom: 0, height: 4, child: SizedBox()),
]);
''';
    final parsed = parseString(content: badCode, throwIfDiagnostics: false);
    final checker = _PositionedInvariantChecker();
    parsed.unit.accept(checker);
    expect(checker.positionedCount, 2);
    expect(checker.violations, hasLength(2));
  });

  test('pointer-events: none floating label emits IgnorePointer', () {
    final page = Page.fromJson({
      'id': 'pe_none_label',
      'viewport': {'width': 400, 'height': 200},
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {
          'display': 'block',
          'position': 'relative',
          'width': '300px',
          'height': '50px',
          'background-color': 'rgb(255, 255, 255)',
        },
        'children': [
          {
            'id': 'e1',
            'tag': 'input',
            'attrs': {'id': 'entry', 'type': 'text', 'placeholder': ' '},
            'control': {'kind': 'text', 'value': '', 'disabled': false, 'placeholder': ' '},
            'style': {
              'display': 'block',
              'width': '300px',
              'height': '50px',
              'background-color': 'rgb(255, 255, 255)',
            },
            'children': [],
          },
          {
            'id': 'e2',
            'tag': 'label',
            'attrs': {'for': 'entry'},
            'style': {
              'display': 'block',
              'position': 'absolute',
              'left': '12px',
              'top': '14px',
              'pointer-events': 'none',
            },
            'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(100, 116, 139)'},
            'children': [
              {'text': 'Floating Label'},
            ],
          },
        ],
      },
    }, id: 'pe_none_label');

    final code = _emitSingle(page);
    expect(code, contains('IgnorePointer('));
    expect(code, contains('Floating Label'));
  });

  test('initially-open <details open> preserves reactive close toggle on body', () {
    final page = Page.fromJson({
      'id': 'details_init_open',
      'viewport': {'width': 600, 'height': 400},
      'stateIndex': {
        'e1:not(:open)': ['e1', 'e2'],
      },
      'openers': {
        'e1:not(:open)': ['e2'],
      },
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block', 'width': '600px', 'background-color': 'rgb(255, 255, 255)'},
        'children': [
          {
            'id': 'e1',
            'tag': 'details',
            'attrs': {'id': 'faq-1', 'open': ''},
            'style': {
              'display': 'block',
              'border-top-width': '1px',
              'border-top-style': 'solid',
              'border-top-color': 'rgb(194, 65, 12)',
            },
            'states': {
              'e1:not(:open)': {
                'attrs': {'open': null},
                'style': {'border-top-color': 'rgb(231, 224, 214)'},
              },
            },
            'children': [
              {
                'id': 'e2',
                'tag': 'summary',
                'style': {'display': 'block', 'background-color': 'rgb(255, 250, 245)', 'cursor': 'pointer'},
                'text': {'font-size': '15px', 'line-height': '20px', 'color': 'rgb(28, 25, 23)'},
                'states': {
                  'e1:not(:open)': {
                    'style': {'background-color': 'rgb(255, 255, 255)'},
                  },
                },
                'children': [
                  {'text': 'Toggle Question'},
                ],
              },
              {
                'id': 'e3',
                'tag': 'div',
                'style': {'display': 'block', 'padding-top': '12px'},
                'text': {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(68, 64, 60)'},
                'children': [
                  {'text': 'Body text that must hide when closed'},
                ],
              },
            ],
          },
        ],
      },
    }, id: 'details_init_open');

    final code = _emitSingle(page);
    expect(code, contains('Body text that must hide when closed'));
    // Body must switch to Offstage when closed rather than staying unconditionally visible.
    expect(code, contains('Offstage('));
    // And must not emit an unreferenced StateScope.of helper.
    if (code.contains('StateScope')) {
      expect(code, contains('StateScope.of('));
    }
  });

  test('compound scheme:dark + details:open + summary:hover preserves reactive details body toggle', () {
    final page = Page.fromJson({
      'id': 'details_dark_hover',
      'viewport': {'width': 800, 'height': 600},
      'stateIndex': {
        'e1:open': ['e1', 'e2'],
        'e2:hover': ['e2'],
        'scheme:dark': ['e0', 'e1', 'e2', 'e3'],
        'scheme:dark e1:open': ['e1', 'e2'],
        'scheme:dark e2:hover': ['e2'],
      },
      'openers': {
        'e1:open': ['e2'],
      },
      'closers': {
        'e1:open': ['e2'],
      },
      'root': {
        'id': 'e0',
        'tag': 'div',
        'style': {'display': 'block', 'width': '800px', 'background-color': 'rgb(255, 255, 255)'},
        'states': {
          'scheme:dark': {'style': {'background-color': 'rgb(11, 17, 32)'}},
        },
        'children': [
          {
            'id': 'e1',
            'tag': 'details',
            'attrs': {'id': 'dossier'},
            'style': {
              'display': 'block',
              'border-top-width': '2px',
              'border-top-style': 'solid',
              'border-top-color': 'rgb(203, 213, 225)',
              'background-color': 'rgb(255, 255, 255)',
            },
            'states': {
              'e1:open': {'attrs': {'open': ''}, 'style': {'border-top-color': 'rgb(217, 119, 6)'}},
              'scheme:dark': {'style': {'background-color': 'rgb(19, 30, 54)', 'border-top-color': 'rgb(37, 54, 88)'}},
              'scheme:dark e1:open': {
                'attrs': {'open': ''},
                'style': {'background-color': 'rgb(19, 30, 54)', 'border-top-color': 'rgb(245, 158, 11)'},
              },
            },
            'children': [
              {
                'id': 'e2',
                'tag': 'summary',
                'style': {'display': 'block', 'background-color': 'rgb(255, 255, 255)', 'cursor': 'pointer'},
                'text': {'font-size': '14px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
                'states': {
                  'e1:open': {'style': {'background-color': 'rgb(254, 243, 199)'}},
                  'e2:hover': {'style': {'background-color': 'rgb(241, 245, 249)'}},
                  'scheme:dark': {'style': {'background-color': 'rgb(19, 30, 54)'}},
                  'scheme:dark e1:open': {'style': {'background-color': 'rgb(46, 32, 10)'}},
                  'scheme:dark e2:hover': {'style': {'background-color': 'rgb(13, 22, 41)'}},
                },
                'children': [
                  {'text': 'Inspect Dossier'},
                ],
              },
              {
                'id': 'e3',
                'tag': 'div',
                'style': {'display': 'block', 'padding-top': '12px', 'background-color': 'rgb(255, 255, 255)'},
                'text': {'font-size': '13px', 'line-height': '18px', 'color': 'rgb(15, 23, 42)'},
                'states': {
                  'scheme:dark': {'style': {'background-color': 'rgb(19, 30, 54)'}},
                },
                'children': [
                  {'text': 'Ephemeris Dossier Content'},
                ],
              },
            ],
          },
        ],
      },
    }, id: 'details_dark_hover');

    final code = _emitSingle(page);
    expect(code, contains('Ephemeris Dossier Content'));
    // Body must remain conditionally toggled (not hardcoded to const SizedBox(height: 0, ... Offstage)).
    expect(code, isNot(contains('const SizedBox(\n')));
    expect(code, contains('Offstage('));
    expect(code, contains('_dossierOpen.value'));
  });
}
