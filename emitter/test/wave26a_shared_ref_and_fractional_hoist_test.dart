import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart' show parseString;
import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

void main() {
  test('shared Ref inside fractional-band Sel preserves narrow-width typography', () {
    // Regression test for _pruneDegenerateSelsAndDeadLocalStates mutating a
    // shared Ref.body in place with the `on` branch's known predicate
    // (`width >= 640.0 == true`), which erased `< 640` styles for the `off`
    // branch on pages with fractional breakpoints (e.g. `@media (min-width: 768.5px)`).
    final page = Page.fromJson({
      'id': 'shared_ref_frac',
      'viewport': {'width': 390, 'height': 844},
      'root': {
        'id': 'root',
        'tag': 'div',
        'style': {
          'display': 'flex',
          'flex-direction': 'column',
          'width': '390px',
          'background-color': 'rgb(255, 255, 255)',
        },
        'children': [
          {
            'id': 'hero_split',
            'tag': 'div',
            'style': {
              'display': 'flex',
              'flex-direction': 'column',
              'row-gap': '16px',
            },
            'ranges': [
              {
                'min': 640,
                'max': 768,
                'maxExact': 768.5,
                'maxExclusive': true,
                'style': {'display': 'grid', 'grid-template-columns': '1fr 120px', 'column-gap': '12px', 'row-gap': '0px'},
              },
              {
                'min': 769,
                'max': null,
                'minExact': 768.5,
                'style': {'display': 'flex', 'flex-direction': 'row', 'column-gap': '24px', 'row-gap': '0px'},
              },
            ],
            'children': [
              {
                'id': 'hero_copy',
                'tag': 'div',
                'style': {'display': 'block', 'min-width': '0px'},
                'children': [
                  {
                    'id': 'hero_h1',
                    'tag': 'h1',
                    'style': {'display': 'block', 'font-size': '20px', 'line-height': '1.25', 'font-weight': '700'},
                    'text': {'font-size': '20px', 'line-height': '25px', 'font-weight': '700'},
                    'ranges': [
                      {
                        'min': 640,
                        'max': 1023,
                        'style': {'font-size': '24px'},
                        'text': {'font-size': '24px', 'line-height': '30px'},
                      },
                      {
                        'min': 1024,
                        'max': null,
                        'style': {'font-size': '30px'},
                        'text': {'font-size': '30px', 'line-height': '37.5px'},
                      },
                    ],
                    'children': [
                      {'text': 'Architectural Notes'},
                    ],
                  },
                  {
                    'id': 'hero_p',
                    'tag': 'p',
                    'style': {'display': 'block', 'font-size': '12px', 'line-height': '1.625'},
                    'text': {'font-size': '12px', 'line-height': '19.5px'},
                    'ranges': [
                      {
                        'min': 640,
                        'max': null,
                        'style': {'font-size': '14px'},
                        'text': {'font-size': '14px', 'line-height': '22.75px'},
                      },
                    ],
                    'children': [
                      {'text': 'Curated study route across courtyards and canal locks.'},
                    ],
                  },
                ],
              },
              {
                'id': 'hero_cta',
                'tag': 'div',
                'style': {'display': 'block', 'width': '120px', 'height': '40px', 'background-color': 'rgb(22, 91, 99)'},
                'children': [
                  {'text': 'Resume'},
                ],
              },
            ],
          },
        ],
      },
    }, id: 'shared_ref_frac');

    expect(page.hasFractionalBands, isTrue);

    final tmp = Directory.systemTemp.createTempSync('h2f_w26a_shared_ref_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    emitPages(
      [page],
      tmp.path,
      const Options(plain: true, states: true, splitStyles: true, verifyIr: true),
    );

    final dartFiles = tmp
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
    expect(dartFiles, isNotEmpty);
    for (final f in dartFiles) {
      final parsed = parseString(content: f.readAsStringSync(), throwIfDiagnostics: false);
      expect(parsed.errors, isEmpty, reason: 'Syntax errors in ${f.path}');
    }
    final allCode = dartFiles.map((f) => f.readAsStringSync()).join('\n');

    // All three heading sizes (30 / 24 / 20) and both paragraph sizes (14 / 12)
    // must survive when hero_copy is hoisted and shared across the 768.5 / 640 fork.
    expect(allCode, contains('>= 768.5'));
    expect(allCode, contains('>= 640.0'));
    expect(allCode, contains('fontSize: 30'));
    expect(allCode, contains('fontSize: 24'));
    expect(allCode, contains('fontSize: 20'));
    expect(allCode, anyOf(contains('fontSize: 12'), contains('? 14 : 12')));
    expect(allCode, anyOf(contains('fontSize: 14'), contains('? 14 : 12')));
  });
}
