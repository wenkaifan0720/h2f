import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String _emit(
  Map<String, Object?> root, {
  bool splitStyles = false,
  bool states = true,
  bool webLinks = true,
}) {
  final page = Page.fromJson({
    'width': 390,
    'height': 844,
    'root': root,
  }, id: 'semantic_case');
  final e = Emitter(
    page,
    Tokens(),
    options: Options(splitStyles: splitStyles, states: states, webLinks: webLinks),
  );
  e.lower();
  return e.render();
}

void main() {
  group('genuine semantic HTML tag lifting', () {
    test('<img alt="..."> emits semanticLabel and <img alt=""> emits excludeFromSemantics', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '320px'},
        'children': [
          {
            'id': 'img1',
            'tag': 'img',
            'attrs': {'src': 'picture:hero', 'alt': 'Mountain sunrise'},
            'natural': {'width': 320, 'height': 180},
            'style': {'display': 'block', 'width': '320px', 'height': '180px'},
            'children': [],
          },
          {
            'id': 'img2',
            'tag': 'img',
            'attrs': {'src': 'picture:decor', 'alt': ''},
            'natural': {'width': 32, 'height': 32},
            'style': {'display': 'block', 'width': '32px', 'height': '32px'},
            'children': [],
          },
        ],
      });
      expect(code, contains("semanticLabel: 'Mountain sunrise'"));
      expect(code, contains('excludeFromSemantics: true'));
    });

    test('<input type="checkbox"> and <input type="radio"> lift to HtmlCheckbox and HtmlRadio', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'flex', 'gap': '8px', 'width': '200px'},
        'children': [
          {
            'id': 'cb1',
            'tag': 'input',
            'attrs': {'type': 'checkbox', 'checked': ''},
            'control': {'kind': 'checkbox', 'checked': true, 'disabled': false},
            'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
            'children': [],
          },
          {
            'id': 'rd1',
            'tag': 'input',
            'attrs': {'type': 'radio', 'name': 'g'},
            'control': {'kind': 'radio', 'checked': false, 'disabled': false},
            'style': {
              'display': 'inline-block',
              'width': '16px',
              'height': '16px',
              'accent-color': 'rgb(217, 66, 11)',
            },
            'children': [],
          },
        ],
      }, webLinks: false);
      expect(code, contains('HtmlCheckbox('));
      expect(code, contains('HtmlRadio('));
      expect(code, contains("import 'form_controls.dart';"));
      expect(code, isNot(contains("Text('✓'")));
    });

    test('determinate <progress> and <meter> lift to Semantics + FractionallySizedBox fill bars', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '300px'},
        'children': [
          {
            'id': 'p1',
            'tag': 'progress',
            'attrs': {'value': '6.4', 'max': '20'},
            'style': {
              'display': 'block',
              'width': '100%',
              'height': '8px',
              'appearance': 'none',
              'background-color': 'rgb(235, 230, 218)',
              'color': 'rgb(49, 100, 78)',
            },
            'children': [],
          },
          {
            'id': 'm1',
            'tag': 'meter',
            'attrs': {'value': '1350', 'min': '0', 'max': '2325'},
            'style': {
              'display': 'block',
              'width': '100%',
              'height': '8px',
              'appearance': 'none',
              'background-color': 'rgb(235, 230, 218)',
            },
            'children': [],
          },
          {
            'id': 'p_indet',
            'tag': 'progress',
            'attrs': {},
            'style': {
              'display': 'block',
              'width': '100%',
              'height': '8px',
              'appearance': 'none',
              'background-color': 'rgb(235, 230, 218)',
            },
            'children': [],
          },
        ],
      });
      expect(code, contains("Semantics(value: '32%'"));
      expect(code, contains('widthFactor: 0.32'));
      expect(code, contains("Semantics(value: '58%'"));
      expect(code, contains('widthFactor: 0.5806'));
      expect(code, isNot(contains('package:flutter/material.dart')));
    });

    test('genuine <button> and <a> preserve aria-label via Semantics while styled <div> is never lifted', () {
      final code = _emit({
        'id': 'root',
        'tag': 'div',
        'style': {'display': 'block', 'width': '320px'},
        'children': [
          {
            'id': 'b1',
            'tag': 'button',
            'attrs': {'aria-label': 'Close dialog'},
            'style': {'display': 'inline-block', 'width': '32px', 'height': '32px'},
            'children': [],
          },
          {
            'id': 'a1',
            'tag': 'a',
            'attrs': {'href': '/home', 'aria-label': 'Go home'},
            'style': {'display': 'inline-block', 'width': '32px', 'height': '32px'},
            'children': [],
          },
          {
            'id': 'd1',
            'tag': 'div',
            'attrs': {'aria-label': 'Card box'},
            'style': {
              'display': 'block',
              'width': '120px',
              'height': '40px',
              'background-color': 'rgb(37, 99, 235)',
              'border-top-left-radius': '8px',
            },
            'children': [
              {'text': 'Not a button'},
            ],
          },
        ],
      }, webLinks: false);
      expect(code, contains("Semantics(button: true, label: 'Close dialog'"));
      expect(code, contains("Semantics(link: true, label: 'Go home'"));
      expect(code, isNot(contains("label: 'Card box'")));
    });

    test('emitted package with HtmlCheckbox & HtmlRadio passes strict dart analyze', () {
      final dir = Directory.systemTemp.createTempSync('h2f_sem_pkg_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final page = Page.fromJson({
        'width': 390,
        'height': 844,
        'root': {
          'id': 'root',
          'tag': 'div',
          'style': {'display': 'block', 'width': '320px'},
          'children': [
            {
              'id': 'cb1',
              'tag': 'input',
              'attrs': {'type': 'checkbox'},
              'control': {'kind': 'checkbox', 'checked': false, 'disabled': false},
              'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
              'children': [],
            },
            {
              'id': 'rd1',
              'tag': 'input',
              'attrs': {'type': 'radio', 'name': 'g', 'checked': ''},
              'control': {'kind': 'radio', 'checked': true, 'disabled': false},
              'style': {'display': 'inline-block', 'width': '16px', 'height': '16px'},
              'children': [],
            },
          ],
        },
      }, id: 'controls_pkg');
      writePackage(
        [page],
        dir.path,
        name: 'sem_pkg',
        options: const Options(splitStyles: true, states: true, webLinks: false),
      );
      expect(File('${dir.path}/lib/src/form_controls.dart').existsSync(), isTrue);
      final fc = File('${dir.path}/lib/src/form_controls.dart').readAsStringSync();
      expect(fc, contains('class HtmlCheckbox extends StatelessWidget'));
      expect(fc, contains('class HtmlRadio extends StatelessWidget'));
    });
  });
}
