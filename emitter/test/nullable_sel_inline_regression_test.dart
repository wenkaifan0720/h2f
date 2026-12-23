/// Regression tests for nullable ternary arguments (`flag ? null : expr`) and
/// non-null assertion (`!`) soundness during component factoring,
/// `_optimizeSelDefParams`, `_inlineTrivialSingleUseDefs`, and
/// `_pruneDegenerateSelsAndDeadLocalStates`.
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/code.dart';
import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

Map<String, dynamic> _el(
  String tag, {
  required String id,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? text,
  Map<String, dynamic>? component,
  List<dynamic>? kids,
}) => {
  'id': id,
  'tag': tag,
  if (attrs != null) 'attrs': attrs,
  'style': style ?? const {'display': 'block'},
  if (text != null) 'text': text,
  if (component != null) 'component': component,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

/// Minimal synthetic 3-shape nested-component repro (no macOS system fonts)
/// mirroring the exact Linux factoring path: a repeated `ul` list whose `li`
/// items share an inner `min-w-0 flex-1` body unified across 3 distinct header
/// shapes (`alt` + `detailed` flags) and single-use inlined into `_Thread`.
Page _makeThreeShapeNestedPage({String id = 'three_shape_inbox'}) {
  Map<String, dynamic> thread({
    required String tid,
    required String avatarBg,
    required String initials,
    required String name,
    required String time,
    required String preview,
    required String previewColor,
    required String variant, // 'spacer' | 'unread' | 'plain'
  }) {
    final Map<String, dynamic> header;
    if (variant == 'spacer') {
      header = _el(
        'div',
        id: '${tid}_hdr',
        style: const {
          'display': 'flex',
          'flex-direction': 'row',
          'align-items': 'center',
          'column-gap': '8px',
          'background-color': 'rgb(241, 245, 249)',
          'border-top-left-radius': '6px',
          'border-top-right-radius': '6px',
          'border-bottom-right-radius': '6px',
          'border-bottom-left-radius': '6px',
          'padding-top': '2px',
          'padding-bottom': '2px',
          'padding-left': '6px',
          'padding-right': '6px',
        },
        text: const {'font-size': '14px', 'font-weight': '600', 'line-height': '20px', 'color': 'rgb(33, 35, 60)'},
        kids: [
          _el('span', id: '${tid}_name', style: const {'display': 'block'}, kids: [name]),
          _el(
            'span',
            id: '${tid}_time',
            style: const {'display': 'block', 'margin-left': 'auto'},
            text: const {'font-size': '11px', 'font-weight': '400', 'line-height': '15px', 'color': 'rgb(98, 116, 142)'},
            kids: [time],
          ),
        ],
      );
    } else if (variant == 'unread') {
      header = _el(
        'div',
        id: '${tid}_hdr',
        style: const {
          'display': 'flex',
          'flex-direction': 'row',
          'align-items': 'center',
          'column-gap': '8px',
          'padding-bottom': '2px',
        },
        text: const {'font-size': '14px', 'font-weight': '600', 'line-height': '20px', 'color': 'rgb(33, 35, 60)'},
        kids: [
          _el('span', id: '${tid}_name', style: const {'display': 'block'}, kids: [name]),
          _el(
            'span',
            id: '${tid}_dot',
            style: const {
              'display': 'block',
              'width': '8px',
              'height': '8px',
              'border-top-left-radius': '9999px',
              'border-top-right-radius': '9999px',
              'border-bottom-right-radius': '9999px',
              'border-bottom-left-radius': '9999px',
              'background-color': 'rgb(79, 57, 246)',
            },
          ),
          _el(
            'span',
            id: '${tid}_time',
            style: const {'display': 'block', 'margin-left': 'auto'},
            text: const {'font-size': '11px', 'font-weight': '400', 'line-height': '15px', 'color': 'rgb(98, 116, 142)'},
            kids: [time],
          ),
        ],
      );
    } else {
      header = _el(
        'div',
        id: '${tid}_hdr',
        style: const {
          'display': 'flex',
          'flex-direction': 'row',
          'align-items': 'center',
          'column-gap': '8px',
          'padding-bottom': '2px',
        },
        text: const {'font-size': '14px', 'font-weight': '600', 'line-height': '20px', 'color': 'rgb(33, 35, 60)'},
        kids: [
          _el(
            'span',
            id: '${tid}_name',
            style: const {'display': 'block', 'flex-grow': '1', 'flex-shrink': '1', 'flex-basis': '0%'},
            kids: [name],
          ),
          _el(
            'span',
            id: '${tid}_time',
            style: const {'display': 'block'},
            text: const {'font-size': '11px', 'font-weight': '400', 'line-height': '15px', 'color': 'rgb(98, 116, 142)'},
            kids: [time],
          ),
        ],
      );
    }

    return _el(
      'li',
      id: tid,
      attrs: const {'class': 'flex items-center gap-3 rounded-xl px-3 py-4'},
      style: const {
        'display': 'flex',
        'flex-direction': 'row',
        'align-items': 'center',
        'column-gap': '12px',
        'padding-top': '18px',
        'padding-bottom': '18px',
        'padding-left': '12px',
        'padding-right': '12px',
      },
      kids: [
        _el(
          'div',
          id: '${tid}_av',
          style: {
            'display': 'grid',
            'align-items': 'center',
            'justify-items': 'center',
            'flex-shrink': '0',
            'width': '40px',
            'height': '40px',
            'border-top-left-radius': '9999px',
            'border-top-right-radius': '9999px',
            'border-bottom-right-radius': '9999px',
            'border-bottom-left-radius': '9999px',
            'background-color': avatarBg,
          },
          text: const {'font-size': '12px', 'font-weight': '700', 'line-height': '16px', 'color': 'rgb(49, 65, 88)'},
          kids: [initials],
        ),
        _el(
          'div',
          id: '${tid}_body',
          attrs: const {'class': 'min-w-0 flex-1'},
          style: const {
            'display': 'block',
            'min-width': '0px',
            'flex-grow': '1',
            'flex-shrink': '1',
            'flex-basis': '0%',
          },
          kids: [
            header,
            _el(
              'p',
              id: '${tid}_prev',
              style: const {'display': 'block', 'margin-top': '4px', 'overflow': 'hidden', 'white-space': 'nowrap', 'text-overflow': 'ellipsis'},
              text: {'font-size': '13px', 'line-height': '19.5px', 'color': previewColor},
              kids: [preview],
            ),
          ],
        ),
      ],
    );
  }

  final root = _el(
    'ul',
    id: 'root',
    component: const {'repeat': 'threads'},
    style: const {
      'display': 'block',
      'box-sizing': 'border-box',
      'width': '319px',
      'padding-top': '8px',
      'padding-right': '8px',
      'padding-bottom': '8px',
      'padding-left': '8px',
      'background-color': 'rgb(255, 255, 255)',
    },
    text: const {'font-family': 'Arial', 'font-size': '16px', 'line-height': '24px', 'color': 'rgb(98, 116, 142)'},
    kids: [
      thread(tid: 't1', avatarBg: 'rgb(223, 242, 254)', initials: 'OB', name: 'Oliver Banks', time: '10:38', preview: 'Can I add another editor to this project?', previewColor: 'rgb(29, 41, 61)', variant: 'unread'),
      thread(tid: 't2', avatarBg: 'rgb(255, 228, 230)', initials: 'AP', name: 'Asha Patel', time: '10:24', preview: 'Our team just switched to the annual plan.', previewColor: 'rgb(29, 41, 61)', variant: 'unread'),
      thread(tid: 't3', avatarBg: 'rgb(203, 251, 241)', initials: 'BR', name: 'Ben Ray', time: '09:56', preview: 'Thanks for the quick reply!', previewColor: 'rgb(98, 116, 142)', variant: 'spacer'),
      thread(tid: 't4', avatarBg: 'rgb(237, 233, 254)', initials: 'SR', name: 'Sofia Rossi', time: '09:41', preview: 'Where can I find the export settings?', previewColor: 'rgb(29, 41, 61)', variant: 'unread'),
      thread(tid: 't5', avatarBg: 'rgb(254, 243, 198)', initials: 'SB', name: 'Samira Bell', time: '09:30', preview: 'That worked. Have a great weekend!', previewColor: 'rgb(98, 116, 142)', variant: 'plain'),
      thread(tid: 't6', avatarBg: 'rgb(224, 231, 255)', initials: 'TM', name: 'Theo Müller', time: '09:15', preview: 'You: I sent the invite again.', previewColor: 'rgb(98, 116, 142)', variant: 'plain'),
      thread(tid: 't7', avatarBg: 'rgb(250, 232, 255)', initials: 'IG', name: 'Isla Grant', time: 'Yesterday', preview: 'We are ready to share the prototype.', previewColor: 'rgb(98, 116, 142)', variant: 'plain'),
      thread(tid: 't8', avatarBg: 'rgb(208, 250, 229)', initials: 'RP', name: 'Remy Park', time: 'Yesterday', preview: 'You: The invoice is in your inbox.', previewColor: 'rgb(98, 116, 142)', variant: 'plain'),
    ],
  );

  return Page.fromJson(
    {
      'viewport': {'width': 320, 'height': 900},
      'fonts': const [],
      'root': root,
    },
    id: id,
    // Simulate a Linux host without `/System/Library/Fonts`.
    resources: const PageResources(fonts: []),
  );
}

void main() {
  group('Nullable ternary & non-null assertion soundness in factoring/inlining', () {
    test('synthetic 3-shape nested component without system fonts emits valid Dart (flutter analyze + widget test)', () {
      final page = _makeThreeShapeNestedPage();
      final tmp = Directory.systemTemp.createTempSync('h2f_null_sel_repro_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      writePackage(
        [page],
        tmp.path,
        name: 'three_shape_inbox_pkg',
        options: const Options(plain: true, splitStyles: true, states: false),
      );

      final screenCode = File('${tmp.path}/lib/src/three_shape_inbox.dart').readAsStringSync();
      // The outer factored component must exist with nullable record fields and
      // must NEVER emit a nullable ternary like `Text((data.alt ? null : ...))`.
      expect(screenCode, matches(RegExp(r'class _Thread\w* extends StatelessWidget')));
      expect(screenCode, contains('String?'));
      expect(screenCode, contains('Text(data.'));
      expect(screenCode, isNot(contains('? null :')));
      expect(screenCode, isNot(contains(': null)')));

      // Run `flutter pub get`, `flutter analyze`, and a live `flutter test`
      // verifying every thread variant mounts and renders its exact text.
      final pub = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: tmp.path);
      final pubFinal = pub.exitCode == 0
          ? pub
          : Process.runSync(_flutter, ['pub', 'get'], workingDirectory: tmp.path);
      expect(pubFinal.exitCode, 0, reason: 'flutter pub get failed:\n${pubFinal.stdout}\n${pubFinal.stderr}');

      final analyze = Process.runSync(_flutter, ['analyze'], workingDirectory: tmp.path);
      expect(analyze.exitCode, 0, reason: 'flutter analyze failed:\n${analyze.stdout}\n${analyze.stderr}');

      final testFile = File('${tmp.path}/test/three_shape_inbox_test.dart')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:three_shape_inbox_pkg/three_shape_inbox_pkg.dart';

void main() {
  testWidgets('all 3 factored variants render exact names and times without error', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(320, 900)),
        child: Directionality(textDirection: TextDirection.ltr, child: SingleChildScrollView(child: ThreeShapeInbox())),
      ),
    );
    expect(find.text('Oliver Banks'), findsOneWidget);
    expect(find.text('Asha Patel'), findsOneWidget);
    expect(find.text('Ben Ray'), findsOneWidget);
    expect(find.text('09:56'), findsOneWidget);
    expect(find.text('Sofia Rossi'), findsOneWidget);
    expect(find.text('Samira Bell'), findsOneWidget);
    expect(find.text('Theo Müller'), findsOneWidget);
    expect(find.text('Isla Grant'), findsOneWidget);
    expect(find.text('Remy Park'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
''');
      final testRes = Process.runSync(_flutter, ['test', testFile.path], workingDirectory: tmp.path);
      expect(testRes.exitCode, 0, reason: 'flutter test failed:\n${testRes.stdout}\n${testRes.stderr}');
    });

    test('direct AST: path-sensitive simplification works for any non-nullable widget arg (Text, Padding, ColoredBox)', () {
      final page = Page.fromJson(
        {
          'viewport': {'width': 320, 'height': 600},
          'fonts': const [],
          'root': _el('div', id: 'r', kids: const []),
        },
        id: 'ast_any_widget',
        resources: const PageResources(fonts: []),
      );
      final em = Emitter(page, Tokens(), options: const Options(plain: true, states: false));

      // Inner `_Inner` uses nullable `text`, `pad`, `tint` under `data.alt == false`
      // with `!` non-null assertions into non-nullable `Text`, `Padding.padding`, `ColoredBox.color`.
      final iFlag = Lit('false');
      final iText = Lit("'a'");
      final iPad = Lit('EdgeInsets.zero');
      final iTint = Lit('Color(0xFF112233)');
      final innerBody = Sel(
        'alt',
        iFlag,
        Call('SizedBox'),
        Call(
          'Padding',
          named: {
            'padding': iPad,
            'child': Call(
              'ColoredBox',
              named: {
                'color': iTint,
                'child': Call('Text', pos: [iText]),
              },
            ),
          },
        ),
      );

      // Outer `_Outer` forwards `alt` and wraps `text`, `pad`, `tint` in
      // `Sel('', oFlag, Lit('null'), ...)` just as `_optimizeSelDefParams` does.
      final oFlag = Lit('false');
      final oText = Lit("'a'");
      final oPad = Lit('EdgeInsets.zero');
      final oTint = Lit('Color(0xFF112233)');
      final outerBody = Call(
        '_Inner',
        named: {
          'data': RecordX([
            ('alt', oFlag),
            ('text', Sel('', oFlag, const Lit('null'), oText)),
            ('pad', Sel('', oFlag, const Lit('null'), oPad)),
            ('tint', Sel('', oFlag, const Lit('null'), oTint)),
          ]),
        },
      );

      final root = Call(
        'Column',
        named: {
          'children': ListX([
            Call(
              '_Outer',
              named: {
                'data': RecordX([
                  ('alt', const Lit('true')),
                  ('text', const Lit('null')),
                  ('pad', const Lit('null')),
                  ('tint', const Lit('null')),
                ]),
              },
            ),
            Call(
              '_Outer',
              named: {
                'data': RecordX([
                  ('alt', const Lit('false')),
                  ('text', const Lit("'Hello'")),
                  ('pad', const Lit('const EdgeInsets.all(8)')),
                  ('tint', const Lit('const Color(0xFFABCDEF)')),
                ]),
              },
            ),
          ]),
        },
      );

      final res = em.inlineAndPruneDefsForTest(
        root: root,
        defs: [
          (
            name: '_Inner',
            params: [('data', '({bool alt, String? text, EdgeInsets? pad, Color? tint})')],
            recordFields: {
              'data': [
                ('alt', 'bool', 'alt'),
                ('text', 'String?', 'text'),
                ('pad', 'EdgeInsets?', 'padding'),
                ('tint', 'Color?', 'color'),
              ],
            },
            body: innerBody,
            subst: {
              iFlag: const Param('data.alt'),
              iText: Then(const Param('data.text'), '!'),
              iPad: Then(const Param('data.pad'), '!'),
              iTint: Then(const Param('data.tint'), '!'),
            },
          ),
          (
            name: '_Outer',
            params: [('data', '({bool alt, String? text, EdgeInsets? pad, Color? tint})')],
            recordFields: {
              'data': [
                ('alt', 'bool', 'alt'),
                ('text', 'String?', 'text'),
                ('pad', 'EdgeInsets?', 'padding'),
                ('tint', 'Color?', 'color'),
              ],
            },
            body: outerBody,
            subst: {
              oFlag: const Param('data.alt'),
              oText: Then(const Param('data.text'), '!'),
              oPad: Then(const Param('data.pad'), '!'),
              oTint: Then(const Param('data.tint'), '!'),
            },
          ),
        ],
      );

      // `_Inner` inlines cleanly into `_Outer`, and every nullable ternary collapses
      // to its non-null `!` arm across Text, Padding, and ColoredBox.
      expect(res.defs.containsKey('_Inner'), isFalse);
      final outerSrc = res.defs['_Outer']!;
      expect(outerSrc, isNot(contains('? null :')));
      expect(outerSrc, contains('Text(data.text!)'));
      expect(outerSrc, contains('padding: data.pad!'));
      expect(outerSrc, contains('color: data.tint!'));
    });

    test('direct AST: refuses to inline when non-null `!` slot would receive an unprovable nullable expression', () {
      final page = Page.fromJson(
        {
          'viewport': {'width': 320, 'height': 600},
          'fonts': const [],
          'root': _el('div', id: 'r', kids: const []),
        },
        id: 'ast_soundness_guards',
        resources: const PageResources(fonts: []),
      );

      // Case 1: Mismatched flag (`flagA` in callee Sel vs `flagB ? null : text!` in caller).
      {
        final em = Emitter(page, Tokens(), options: const Options(plain: true, states: false));
        final iFlag = Lit('false');
        final iText = Lit("'a'");
        final innerBody = Sel('alt', iFlag, Call('SizedBox'), Call('Text', pos: [iText]));

        final oFlagA = Lit('false');
        final oFlagB = Lit('false');
        final oText = Lit("'a'");
        final outerBody = Call(
          '_Inner',
          named: {
            'data': RecordX([
              ('alt', oFlagA),
              ('text', Sel('', oFlagB, const Lit('null'), oText)),
            ]),
          },
        );
        final root = Call(
          'Column',
          named: {
            'children': ListX([
              Call(
                '_Outer',
                named: {
                  'data': RecordX([
                    ('flagA', const Lit('false')),
                    ('flagB', const Lit('false')),
                    ('text', const Lit("'Hi'")),
                  ]),
                },
              ),
              Call(
                '_Outer',
                named: {
                  'data': RecordX([
                    ('flagA', const Lit('true')),
                    ('flagB', const Lit('true')),
                    ('text', const Lit('null')),
                  ]),
                },
              ),
            ]),
          },
        );

        final res = em.inlineAndPruneDefsForTest(
          root: root,
          defs: [
            (
              name: '_Inner',
              params: [('data', '({bool alt, String? text})')],
              recordFields: {
                'data': [('alt', 'bool', 'alt'), ('text', 'String?', 'text')],
              },
              body: innerBody,
              subst: {
                iFlag: const Param('data.alt'),
                iText: Then(const Param('data.text'), '!'),
              },
            ),
            (
              name: '_Outer',
              params: [('data', '({bool flagA, bool flagB, String? text})')],
              recordFields: {
                'data': [('flagA', 'bool', 'alt'), ('flagB', 'bool', 'alt'), ('text', 'String?', 'text')],
              },
              body: outerBody,
              subst: {
                oFlagA: const Param('data.flagA'),
                oFlagB: const Param('data.flagB'),
                oText: Then(const Param('data.text'), '!'),
              },
            ),
          ],
        );

        // Must NOT inline `_Inner` and drop `!` into `Text((data.flagB ? null : data.text!))`!
        expect(res.defs.containsKey('_Inner'), isTrue);
        expect(res.defs['_Inner']!, contains('Text(data.text!)'));
        expect(res.defs['_Outer']!, isNot(contains('Text((data.flagB ? null')));
      }

      // Case 2: Direct nullable caller parameter (`String? text` without `!`) passed to callee's `text!`.
      {
        final em = Emitter(page, Tokens(), options: const Options(plain: true, states: false));
        final iFlag = Lit('false');
        final iText = Lit("'a'");
        final innerBody = Sel('alt', iFlag, Call('SizedBox'), Call('Text', pos: [iText]));

        final oFlag = Lit('false');
        final oText = Lit("'a'");
        final outerBody = Call(
          '_Inner',
          named: {
            'data': RecordX([
              ('alt', oFlag),
              ('text', oText), // mapped to nullable `Param('data.text')` WITHOUT `!`
            ]),
          },
        );
        final root = Call(
          'Column',
          named: {
            'children': ListX([
              Call(
                '_Outer',
                named: {
                  'data': RecordX([
                    ('alt', const Lit('false')),
                    ('text', const Lit("'Hi'")),
                  ]),
                },
              ),
              Call(
                '_Outer',
                named: {
                  'data': RecordX([
                    ('alt', const Lit('true')),
                    ('text', const Lit('null')),
                  ]),
                },
              ),
            ]),
          },
        );

        final res = em.inlineAndPruneDefsForTest(
          root: root,
          defs: [
            (
              name: '_Inner',
              params: [('data', '({bool alt, String? text})')],
              recordFields: {
                'data': [('alt', 'bool', 'alt'), ('text', 'String?', 'text')],
              },
              body: innerBody,
              subst: {
                iFlag: const Param('data.alt'),
                iText: Then(const Param('data.text'), '!'),
              },
            ),
            (
              name: '_Outer',
              params: [('data', '({bool alt, String? text})')],
              recordFields: {
                'data': [('alt', 'bool', 'alt'), ('text', 'String?', 'text')],
              },
              body: outerBody,
              subst: {
                oFlag: const Param('data.alt'),
                oText: const Param('data.text'),
              },
            ),
          ],
        );

        // Must NOT inline `_Inner` and emit `Text(data.text)` (missing `!`)!
        expect(res.defs.containsKey('_Inner'), isTrue);
        expect(res.defs['_Inner']!, contains('Text(data.text!)'));
      }

      // Case 3: Negated flag (`!flag`) + 3-level nested forwarding (`_Outer` -> `_Mid` -> `_Inner`)
      // resolves cleanly across multiple inlining passes.
      {
        final em = Emitter(page, Tokens(), options: const Options(plain: true, states: false));
        final iFlag = Lit('false');
        final iText = Lit("'a'");
        final innerBody = Sel('alt', iFlag, Call('Text', pos: [iText]), Call('SizedBox'));

        final mFlag = Lit('false');
        final mText = Lit("'a'");
        final midBody = Call(
          '_Inner',
          named: {
            'data': RecordX([
              ('active', Sel('', mFlag, const Lit('false'), const Lit('true'))), // `!data.alt`
              ('text', Sel('', mFlag, const Lit('null'), mText)), // `data.alt ? null : data.text!`
            ]),
          },
        );

        final oFlag = Lit('false');
        final oText = Lit("'a'");
        final outerBody = Call(
          '_Mid',
          named: {
            'data': RecordX([
              ('alt', oFlag),
              ('text', Sel('', oFlag, const Lit('null'), oText)),
            ]),
          },
        );
        final root = Call(
          'Column',
          named: {
            'children': ListX([
              Call(
                '_Outer',
                named: {
                  'data': RecordX([
                    ('alt', const Lit('false')),
                    ('text', const Lit("'Hi'")),
                  ]),
                },
              ),
              Call(
                '_Outer',
                named: {
                  'data': RecordX([
                    ('alt', const Lit('true')),
                    ('text', const Lit('null')),
                  ]),
                },
              ),
            ]),
          },
        );

        final res = em.inlineAndPruneDefsForTest(
          root: root,
          defs: [
            (
              name: '_Inner',
              params: [('data', '({bool active, String? text})')],
              recordFields: {
                'data': [('active', 'bool', 'active'), ('text', 'String?', 'text')],
              },
              body: innerBody,
              subst: {
                iFlag: const Param('data.active'),
                iText: Then(const Param('data.text'), '!'),
              },
            ),
            (
              name: '_Mid',
              params: [('data', '({bool alt, String? text})')],
              recordFields: {
                'data': [('alt', 'bool', 'alt'), ('text', 'String?', 'text')],
              },
              body: midBody,
              subst: {
                mFlag: const Param('data.alt'),
                mText: Then(const Param('data.text'), '!'),
              },
            ),
            (
              name: '_Outer',
              params: [('data', '({bool alt, String? text})')],
              recordFields: {
                'data': [('alt', 'bool', 'alt'), ('text', 'String?', 'text')],
              },
              body: outerBody,
              subst: {
                oFlag: const Param('data.alt'),
                oText: Then(const Param('data.text'), '!'),
              },
            ),
          ],
        );

        expect(res.defs.containsKey('_Inner'), isFalse);
        expect(res.defs.containsKey('_Mid'), isFalse);
        final outerSrc = res.defs['_Outer']!;
        expect(outerSrc, isNot(contains('? null :')));
        expect(outerSrc, contains('Text(data.text!)'));
      }

      // Case 4: `Pick` containing a `null` arm passed to a non-null `!` slot must not inline.
      {
        final tokens = Tokens();
        final em = Emitter(page, tokens, options: const Options(plain: true, states: false));
        final iFlag = Lit('false');
        final iText = Lit("'a'");
        final innerBody = Sel('alt', iFlag, Call('SizedBox'), Call('Text', pos: [iText]));
        final root = Call(
          '_Inner',
          named: {
            'data': RecordX([
              ('alt', const Lit('false')),
              ('text', Pick(const [(0, Lit('null')), (640, Lit("'ok'"))], tokens)),
            ]),
          },
        );
        final res = em.inlineAndPruneDefsForTest(
          root: root,
          defs: [
            (
              name: '_Inner',
              params: [('data', '({bool alt, String? text})')],
              recordFields: {
                'data': [('alt', 'bool', 'alt'), ('text', 'String?', 'text')],
              },
              body: innerBody,
              subst: {
                iFlag: const Param('data.alt'),
                iText: Then(const Param('data.text'), '!'),
              },
            ),
          ],
        );
        expect(res.defs.containsKey('_Inner'), isTrue);
        expect(res.defs['_Inner']!, contains('Text(data.text!)'));
      }
    });

    test('path-sensitive Sel pruning collapses redundant inner Sel in normal mode and preserves referenceOnly output', () {
      final page = Page.fromJson(
        {
          'viewport': {'width': 320, 'height': 600},
          'fonts': const [],
          'root': _el('div', id: 'r', kids: const []),
        },
        id: 'prune_ref_only',
        resources: const PageResources(fonts: []),
      );

      ({String root, Map<String, String> defs}) run({required bool referenceOnly}) {
        final em = Emitter(page, Tokens(), options: Options(plain: true, states: false, referenceOnly: referenceOnly));
        final f = Lit('false');
        final t = Lit("'a'");
        final body = Sel(
          'alt',
          f,
          Call('SizedBox'),
          Call('Text', pos: [Sel('', f, const Lit('null'), t)]),
        );
        return em.inlineAndPruneDefsForTest(
          root: Call('_Card', named: {'alt': const Lit('false'), 'text': const Lit("'Hi'")}),
          defs: [
            (
              name: '_Card',
              params: [('alt', 'bool'), ('text', 'String?')],
              recordFields: const {},
              body: body,
              subst: {f: const Param('alt'), t: Then(const Param('text'), '!')},
            ),
          ],
        );
      }

      final normal = run(referenceOnly: false);
      expect(normal.defs['_Card']!, contains('Text(text!)'));
      expect(normal.defs['_Card']!, isNot(contains('? null :')));

      final refOnly = run(referenceOnly: true);
      expect(refOnly.defs['_Card']!, contains('? null :'));
    });
  });
}
