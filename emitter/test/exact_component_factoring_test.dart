/// Comprehensive unit tests for exact intra-screen and cross-screen
/// structural anti-unification (component factoring).
library;

import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';
String get _dart => Platform.resolvedExecutable;

Map<String, dynamic> _el(
  String tag, {
  required String id,
  String? name,
  Map<String, String>? attrs,
  Map<String, String>? style,
  Map<String, String>? text,
  String? svg,
  Map<String, dynamic>? states,
  List<dynamic>? kids,
}) => {
  'id': id,
  'tag': tag,
  if (name != null) 'name': name,
  if (attrs != null) 'attrs': attrs,
  'style': style ?? const {'display': 'block'},
  if (text != null) 'text': text,
  if (svg != null) 'svg': svg,
  if (states != null) 'states': states,
  if (kids != null) 'children': [for (final k in kids) k is String ? {'text': k} : k],
};

String _emitSingle(
  Map<String, dynamic> root, {
  String id = 'demo',
  Map<String, List<String>>? stateIndex,
  Map<String, String>? tokensMap,
  Options options = const Options(plain: true, sourceShapeOnly: true, states: false, foldRepeats: true),
}) {
  final page = Page.fromJson(
    {
      'viewport': {'width': 390, 'height': 844},
      'fonts': const [],
      if (tokensMap != null) 'tokens': tokensMap,
      if (stateIndex != null) 'stateIndex': stateIndex,
      'root': root,
    },
    id: id,
  );
  final tokens = Tokens();
  final em = Emitter(page, tokens, options: options);
  em.lower();
  em.render();
  tokens.frozen = true;
  return em.render();
}

/// Helper: constructs an anonymous utility-styled card (`>= 4` UI widgets)
/// with bounded scalar differences (`title`, `subtitle`, `accentColor`).
Map<String, dynamic> _anonStatCard(String id, String title, String value, String accentRgb) => _el(
  'div',
  id: id,
  attrs: const {'class': 'flex flex-col p-4 rounded-xl'},
  style: const {
    'display': 'flex',
    'flex-direction': 'column',
    'padding-top': '12px',
    'padding-right': '14px',
    'padding-bottom': '12px',
    'padding-left': '14px',
    'background-color': 'rgb(255, 255, 255)',
    'border-top-left-radius': '12px',
    'border-top-right-radius': '12px',
    'border-bottom-right-radius': '12px',
    'border-bottom-left-radius': '12px',
    'row-gap': '6px',
  },
  kids: [
    _el(
      'div',
      id: '${id}_hdr',
      style: const {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center', 'column-gap': '8px'},
      kids: [
        _el(
          'div',
          id: '${id}_dot',
          style: {
            'display': 'block',
            'width': '10px',
            'height': '10px',
            'border-top-left-radius': '5px',
            'border-top-right-radius': '5px',
            'border-bottom-right-radius': '5px',
            'border-bottom-left-radius': '5px',
            'background-color': accentRgb,
          },
        ),
        _el(
          'span',
          id: '${id}_lbl',
          style: const {'display': 'block'},
          text: const {'font-size': '13px', 'color': 'rgb(90, 96, 110)'},
          kids: [title],
        ),
      ],
    ),
    _el(
      'span',
      id: '${id}_val',
      style: const {'display': 'block'},
      text: const {'font-size': '22px', 'font-weight': '700', 'color': 'rgb(16, 20, 28)'},
      kids: [value],
    ),
  ],
);

void main() {
  group('Exact intra-screen structural anti-unification', () {
    test('factors >= 3 anonymous repeated sibling cards with typed String and Color params, skips 2', () {
      Map<String, dynamic> pageWith(int count) => _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
        kids: [
          for (var i = 0; i < count; i++)
            _anonStatCard(
              'c$i',
              ['Steps', 'Calories', 'Sleep'][i],
              ['8,420', '1,840', '7h 30m'][i],
              ['rgb(37, 99, 235)', 'rgb(22, 163, 74)', 'rgb(147, 51, 234)'][i],
            ),
        ],
      );

      final tmp = Directory.systemTemp.createTempSync('repeat_schema_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final manifest = emitPages(
        [
          Page.fromJson({'root': pageWith(3)}, id: 'stats'),
        ],
        tmp.path,
        const Options(states: false, foldRepeats: true),
      ).manifest;
      final table = manifest.repeatTables.single;
      expect(table.rows.first.values, contains('Steps'));
      expect(table.params.map((p) => p.semanticRole), containsAll(['text', 'color']));
      expect(table.rows.first.values, contains(0xFF2563EB));
      expect(() => table.rows.first.clear(), throwsUnsupportedError);
      expect(manifest.declarations.any((d) => d.kind == 'record_table' && d.isConst && d.hasColor), isTrue);

      // Only 2 anonymous uses: must NOT invent a widget class.
      final dart2 = _emitSingle(pageWith(2));
      expect(RegExp(r'\bclass _\w+ extends StatelessWidget').hasMatch(dart2), isFalse, reason: dart2);

      // 3 anonymous uses: extracts a clean parameterized widget with <= 5 params
      // and zero numbered class/param names.
      final dart3 = _emitSingle(pageWith(3));
      expect(RegExp(r'\bclass _\w+ extends StatelessWidget').hasMatch(dart3), isTrue, reason: dart3);
      expect(dart3, contains('final Color '));
      expect(dart3, contains('final String '));
      expect(RegExp(r'\bclass _[A-Za-z]+\d+\b').hasMatch(dart3), isFalse);
      expect(RegExp(r'\bfinal \S+ [a-z]+\d+;').hasMatch(dart3), isFalse);
      // Every extracted widget must have <= 5 required params.
      for (final m in RegExp(r'class (_\w+) extends StatelessWidget\s*\{([\s\S]*?)Widget build\(').allMatches(dart3)) {
        final params = RegExp(r'\brequired this\.').allMatches(m[2]!).length;
        expect(params, lessThanOrEqualTo(5), reason: 'Too many params on ${m[1]}:\n${m[0]}');
        expect(params, 3, reason: 'Expected 3 typed params (color + 2 strings) on ${m[1]}:\n${m[0]}');
      }
    });

    test('factors repeated IconSlot rows and percentage-positioned progress bars with double params', () {
      Map<String, dynamic> progressRow(String id, String icon, String name, String leftPct, String widthPct) => _el(
        'div',
        id: id,
        attrs: const {'class': 'flex flex-col p-3'},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '10px',
          'padding-bottom': '10px',
          'row-gap': '8px',
        },
        kids: [
          _el(
            'div',
            id: '${id}_top',
            style: const {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center', 'column-gap': '8px'},
            kids: [
              _el(
                'icon',
                id: '${id}_ico',
                attrs: {'name': icon},
                style: const {'display': 'block', 'width': '18px', 'height': '18px'},
              ),
              _el(
                'span',
                id: '${id}_name',
                style: const {'display': 'block'},
                text: const {'font-size': '14px', 'font-weight': '600', 'color': 'rgb(20, 20, 24)'},
                kids: [name],
              ),
            ],
          ),
          _el(
            'div',
            id: '${id}_track',
            style: const {
              'display': 'block',
              'position': 'relative',
              'width': '300px',
              'height': '8px',
              'background-color': 'rgb(230, 232, 236)',
              'border-top-left-radius': '4px',
              'border-top-right-radius': '4px',
              'border-bottom-right-radius': '4px',
              'border-bottom-left-radius': '4px',
            },
            kids: [
              _el(
                'div',
                id: '${id}_bar',
                style: {
                  'display': 'block',
                  'position': 'absolute',
                  'left': leftPct,
                  'top': '0px',
                  'width': widthPct,
                  'height': '8px',
                  'background-color': 'rgb(59, 130, 246)',
                  'border-top-left-radius': '4px',
                  'border-top-right-radius': '4px',
                  'border-bottom-right-radius': '4px',
                  'border-bottom-left-radius': '4px',
                },
              ),
            ],
          ),
        ],
      );

      final root = _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column'},
        kids: [
          progressRow('r1', 'bag', 'Groceries', '10%', '45%'),
          progressRow('r2', 'cup', 'Coffee', '20%', '35%'),
          progressRow('r3', 'house', 'Rent', '5%', '75%'),
          progressRow('r4', 'route', 'Transit', '15%', '25%'),
        ],
      );

      final dart = _emitSingle(root);
      // Should extract a single widget taking icon, text, leftFraction, widthFraction (4 params).
      expect(dart, contains('IconSlot('));
      expect(dart, contains('final double leftFraction;'));
      expect(dart, contains('final double widthFraction;'));
      expect(dart, contains('final String icon;'));
      expect(dart, contains("'bag'"));
      expect(dart, contains("'route'"));
      expect('LayoutBuilder('.allMatches(dart).length, 1, reason: 'Bar track should be factored once:\n$dart');
    });

    test('enforces <= 5 parameter cap on mega-cards while still factoring inner sub-components', () {
      Map<String, dynamic> megaCard(String id, int idx) => _el(
        'article',
        id: id,
        attrs: const {'class': 'mega-card'},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '12px',
          'padding-bottom': '12px',
          'background-color': 'rgb(255, 255, 255)',
          'row-gap': '6px',
        },
        kids: [
          for (var f = 0; f < 7; f++)
            _el(
              'p',
              id: '${id}_f$f',
              style: const {'display': 'block'},
              text: const {'font-size': '13px', 'color': 'rgb(20, 20, 24)'},
              kids: ['Card $idx Field $f'],
            ),
          // Inner 2-param repeated stat block inside each mega-card.
          _anonStatCard('${id}_in', 'Metric $idx', '${idx * 10}%', 'rgb(${20 + idx * 40}, 100, 200)'),
        ],
      );

      final root = _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column'},
        kids: [megaCard('m1', 1), megaCard('m2', 2), megaCard('m3', 3)],
      );

      final dart = _emitSingle(root);
      // MegaCard has 7+ varying fields -> MUST NOT become a >5-param widget!
      expect(dart, isNot(contains('class _MegaCard ')));
      for (final m in RegExp(r'class (_\w+) extends StatelessWidget\s*\{([\s\S]*?)Widget build\(').allMatches(dart)) {
        final params = RegExp(r'\brequired this\.').allMatches(m[2]!).length;
        expect(params, lessThanOrEqualTo(5), reason: '${m[1]} exceeded 5-param cap:\n${m[0]}');
      }
      // Inner 3-param stat card STILL extracts cleanly bottom-up!
      expect(RegExp(r'\bclass _\w+ extends StatelessWidget').hasMatch(dart), isTrue, reason: dart);
    });

    test('never extracts trivial leaves or folds bare Text siblings with varying styles into record loops', () {
      final root = _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column'},
        kids: [
          _el(
            'div',
            id: 't1',
            style: const {'display': 'block'},
            text: const {'font-size': '14px', 'font-weight': '400', 'color': 'rgb(10, 10, 10)'},
            kids: const ['Alpha'],
          ),
          _el(
            'div',
            id: 't2',
            style: const {'display': 'block'},
            text: const {'font-size': '16px', 'font-weight': '600', 'color': 'rgb(20, 20, 20)'},
            kids: const ['Beta'],
          ),
          _el(
            'div',
            id: 't3',
            style: const {'display': 'block'},
            text: const {'font-size': '18px', 'font-weight': '700', 'color': 'rgb(30, 30, 30)'},
            kids: const ['Gamma'],
          ),
        ],
      );

      final dart = _emitSingle(root);
      expect(RegExp(r'\bclass _\w+ extends StatelessWidget').hasMatch(dart), isFalse, reason: dart);
      expect(dart, isNot(contains('for (final ')), reason: 'Bare Texts with distinct TextStyles must not become a record loop:\n$dart');
    });

    test('never unifies subtrees with differing clipping or layout semantics and never extracts ParentDataWidget roots', () {
      Map<String, dynamic> flexBox(String id, String title, String sub, {required bool clips}) => _el(
        'div',
        id: id,
        attrs: const {'class': 'flex-tile'},
        style: {
          'display': 'flex',
          'flex-direction': 'column',
          'flex-grow': '1',
          'flex-basis': '0px',
          'padding-top': '8px',
          'padding-bottom': '8px',
          'background-color': 'rgb(245, 246, 248)',
          'border-top-left-radius': '10px',
          'border-top-right-radius': '10px',
          'border-bottom-right-radius': '10px',
          'border-bottom-left-radius': '10px',
          if (clips) 'overflow': 'hidden',
        },
        kids: [
          _el(
            'span',
            id: '${id}_a',
            style: const {'display': 'block'},
            text: const {'font-size': '14px', 'color': 'rgb(20, 20, 20)'},
            kids: [title],
          ),
          _el(
            'span',
            id: '${id}_b',
            style: const {'display': 'block'},
            text: const {'font-size': '12px', 'color': 'rgb(100, 100, 100)'},
            kids: [sub],
          ),
        ],
      );

      final root = _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'row', 'width': '360px'},
        kids: [
          flexBox('b1', 'One', 'First', clips: true),
          flexBox('b2', 'Two', 'Second', clips: true),
          flexBox('b3', 'Three', 'Third', clips: false),
        ],
      );

      final dart = _emitSingle(root);
      // Clipped (b1, b2) and unclipped (b3) MUST NOT unify into a single widget
      // without clipping parity; and NO extracted widget may return Expanded/Flexible/FlexCell
      // (directly, via `return const ...`, or via a hoisted local variable)!
      const parentDataRoots = {
        'Expanded',
        'Flexible',
        'Spacer',
        'Positioned',
        'Positioned.fill',
        'FlexCell',
        'TrackCell',
        'TableCell',
        'FloatSlot',
      };
      for (final m in RegExp(r'Widget build\(BuildContext context\)\s*\{([^}]*)\}').allMatches(dart)) {
        final body = m[1]!;
        final retCtor = RegExp(r'return\s+(?:const\s+)?([A-Za-z_.]+)\(').firstMatch(body);
        if (retCtor != null) {
          expect(
            parentDataRoots,
            isNot(contains(retCtor[1])),
            reason: 'ParentDataWidget ${retCtor[1]} must never be the root of an extracted widget:\n$dart',
          );
        }
        final retVar = RegExp(r'return\s+([a-z_][A-Za-z0-9_]*)\s*;').firstMatch(body);
        if (retVar != null) {
          final vName = RegExp.escape(retVar[1]!);
          final declCtor = RegExp('final\\s+$vName\\s*=\\s*(?:const\\s+)?([A-Za-z_.]+)\\(').firstMatch(body);
          if (declCtor != null) {
            expect(
              parentDataRoots,
              isNot(contains(declCtor[1])),
              reason: 'ParentDataWidget ${declCtor[1]} returned via local ${retVar[1]}:\n$dart',
            );
          }
        }
      }
      // Clipped pair (`b1`, `b2`) has its own clipBehavior/ClipRRect while unclipped `b3` ('Three') stays separate.
      expect(dart, contains("'Three'"));
      expect(dart.contains('ClipRRect(') || dart.contains('clipBehavior:'), isTrue, reason: dart);
      expect(RegExp(r'_FlexTile\([^)]*Three').hasMatch(dart), isFalse, reason: 'Unclipped b3 must not call clipped _FlexTile:\n$dart');
    });

    test('bottom-up nested repeats compose inner widgets cleanly inside outer widgets', () {
      Map<String, dynamic> badge(String id, String label, String color) => _el(
        'div',
        id: id,
        attrs: const {'class': 'metric-pill'},
        style: {
          'display': 'flex',
          'flex-direction': 'row',
          'padding-left': '8px',
          'padding-right': '8px',
          'padding-top': '4px',
          'padding-bottom': '4px',
          'background-color': color,
          'border-top-left-radius': '999px',
          'border-top-right-radius': '999px',
          'border-bottom-right-radius': '999px',
          'border-bottom-left-radius': '999px',
          'column-gap': '6px',
        },
        kids: [
          _el(
            'span',
            id: '${id}_k',
            style: const {'display': 'block'},
            text: const {'font-size': '11px', 'color': 'rgb(255, 255, 255)'},
            kids: const ['KPI'],
          ),
          _el(
            'span',
            id: '${id}_v',
            style: const {'display': 'block'},
            text: const {'font-size': '11px', 'font-weight': '700', 'color': 'rgb(255, 255, 255)'},
            kids: [label],
          ),
        ],
      );

      Map<String, dynamic> sectionCard(String id, String heading, String m1, String m2) => _el(
        'article',
        id: id,
        attrs: const {'class': 'summary-card'},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '12px',
          'padding-bottom': '12px',
          'padding-left': '12px',
          'padding-right': '12px',
          'background-color': 'rgb(255, 255, 255)',
          'row-gap': '8px',
        },
        kids: [
          _el(
            'h3',
            id: '${id}_h',
            style: const {'display': 'block'},
            text: const {'font-size': '15px', 'font-weight': '600', 'color': 'rgb(15, 23, 42)'},
            kids: [heading],
          ),
          _el(
            'div',
            id: '${id}_row',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '8px'},
            kids: [
              badge('${id}_b1', m1, 'rgb(37, 99, 235)'),
              badge('${id}_b2', m2, 'rgb(22, 163, 74)'),
            ],
          ),
        ],
      );

      final root = _el(
        'body',
        id: 'root',
        style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
        kids: [
          sectionCard('s1', 'Revenue', '+\$12k', '98%'),
          sectionCard('s2', 'Retention', '+4.2%', '94%'),
          sectionCard('s3', 'Latency', '24ms', '99.9%'),
        ],
      );

      final dart = _emitSingle(root);
      expect(dart, contains('class _MetricPill extends StatelessWidget'));
      expect(dart, contains('class _SummaryCard extends StatelessWidget'));
      // Outer _SummaryCard must compose inner _MetricPill bottom-up!
      final cardDef = RegExp(r'class _SummaryCard extends StatelessWidget[\s\S]*?\n\}').firstMatch(dart)![0]!;
      expect(cardDef, contains('_MetricPill('));
      // Every declared parameter must be referenced in its build() method.
      final buildBody = cardDef.substring(cardDef.indexOf('Widget build('));
      for (final pm in RegExp(r'required this\.([A-Za-z_]\w*)').allMatches(cardDef)) {
        expect(RegExp('\\b${RegExp.escape(pm[1]!)}\\b').hasMatch(buildBody), isTrue);
      }
    });
  });

  group('Cross-screen AST anti-unification (components.dart)', () {
    const wifiSvg =
        '<svg width="16" height="16" viewBox="0 0 16 16" xmlns="http://www.w3.org/2000/svg"><circle cx="8" cy="8" r="6" fill="#111"/></svg>';
    const bellSvg =
        '<svg width="16" height="16" viewBox="0 0 16 16" xmlns="http://www.w3.org/2000/svg"><rect x="3" y="3" width="10" height="10" fill="#2563eb"/></svg>';

    Map<String, dynamic> appHeader(String id, String screenTitle, {String iconName = 'bell'}) => _el(
      'div',
      id: id,
      name: 'Top Header',
      style: const {
        'display': 'flex',
        'flex-direction': 'row',
        'justify-content': 'space-between',
        'align-items': 'center',
        'padding-left': '16px',
        'padding-right': '16px',
        'padding-top': '12px',
        'padding-bottom': '12px',
        'background-color': 'rgb(255, 255, 255)',
      },
      kids: [
        _el(
          'div',
          id: '${id}_left',
          style: const {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center', 'column-gap': '8px'},
          kids: [
            _el(
              'svg',
              id: '${id}_logo',
              svg: wifiSvg,
              style: const {'display': 'block', 'width': '16px', 'height': '16px'},
            ),
            _el(
              'span',
              id: '${id}_title',
              style: const {'display': 'block'},
              text: const {'font-size': '18px', 'font-weight': '700', 'color': 'rgb(17, 24, 39)'},
              kids: [screenTitle],
            ),
          ],
        ),
        _el(
          'div',
          id: '${id}_right',
          style: const {'display': 'flex', 'flex-direction': 'row', 'align-items': 'center', 'column-gap': '8px'},
          kids: [
            _el(
              'icon',
              id: '${id}_ic',
              attrs: {'name': iconName},
              style: const {'display': 'block', 'width': '18px', 'height': '18px'},
            ),
            _el(
              'svg',
              id: '${id}_bell',
              svg: bellSvg,
              style: const {'display': 'block', 'width': '16px', 'height': '16px'},
            ),
          ],
        ),
      ],
    );

    test('reserved host names apply before promotion and manifest retains every icon use', () {
      final tmp = Directory.systemTemp.createTempSync('reserved_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      Page page(String id) => Page.fromJson({
        'root': _el(
          'body',
          id: 'root',
          kids: [
            appHeader('header', 'Heading $id', iconName: id)
              ..['name'] = 'Barcode'
              ..['children'].add(_el(
                'img',
                id: 'map',
                attrs: {'src': 'picture:map-$id'},
                style: const {'width': '64px', 'height': '64px', 'object-fit': 'cover'},
              )),
            _el('icon', id: 'fixed', attrs: {'name': id}, style: const {'width': '20px', 'height': '20px'}),
            _el('span', id: 'end', kids: ['Footer $id']),
          ],
        ),
      }, id: id);
      const reserved = {'Barcode', 'BarcodeWidget', 'Episode', 'Account', 'AppIcon', 'MapPlate'};
      final result = emitPages(
        [page('home'), page('search')],
        tmp.path,
        const Options(
          reservedNames: reserved,
          states: false,
          splitStyles: true,
          foldRepeats: true,
        ).withKeyedFamilies({'Face'}),
      );
      final m = result.manifest;
      expect(m.components, isNotEmpty);
      expect(m.components.map((c) => c.name).toSet().intersection(reserved), isEmpty);
      final card = m.components.singleWhere((c) => c.params.any((p) => p.semanticRole == 'picture'));
      expect(card.params.any((p) => p.semanticRole == 'icon'), isTrue);
      expect(card.screenIds, unorderedEquals(['home', 'search']));
      expect(card.iconNames, containsAll(['home', 'search']));
      expect(card.pictureIds, containsAll(['map-home', 'map-search']));
      expect(card.glyphKeys, isNotEmpty);
      expect(
        m.pictures.where((u) => u.dynamic && u.phase == 'postFactor' && u.kind == 'map').map((u) => u.id),
        containsAll(['map-home', 'map-search']),
      );
      expect(
        m.icons.where((u) => u.dynamic && u.phase == 'postFactor').map((u) => u.name),
        containsAll(['home', 'search']),
      );
      expect(m.icons.where((u) => u.nodeId == 'fixed' && u.dynamic), isEmpty);
      expect(m.screens.every((s) => s.componentDeps.contains(card.name)), isTrue);
      expect(m.declarations.any((d) => d.name == card.name && d.module == 'components.dart'), isTrue);
      expect(m.runtimeCapabilities.usesPlaceholders, isTrue);
    });

    test('skip promotion of interactive descendants by default including original click handlers', () {
      final tmp = Directory.systemTemp.createTempSync('interactive_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      // Titles alike in length, so that a narrow window wraps both or neither.
      for (final tag in ['button', 'input', 'textarea', 'select', 'a', 'div']) {
        Page page(String id) => Page.fromJson({
          'root': _el(
            'body',
            id: 'root',
            kids: [
              appHeader('header', 'Title $id', iconName: id)
                ..['children'].add(
                  _el(
                    tag,
                    id: 'action',
                    attrs: {if (tag == 'a') 'href': '/go', if (tag == 'div') 'onclick': 'submit()'},
                    kids: const ['Go'],
                  ),
                ),
              _el('span', id: 'end', kids: ['Footer $id']),
            ],
          ),
        }, id: id);
        final m = emitPages([page('home'), page('mail')], tmp.path, const Options(states: false)).manifest;
        expect(m.components.any((c) => c.hasInteractiveControls), isFalse, reason: tag);
        expect(m.components.map((c) => c.name), isNot(contains('TopHeader')), reason: tag);
        if (tag == 'div') {
          final shared = emitPages(
            [page('home'), page('mail')],
            tmp.path,
            const Options(states: false, factorInteractiveComponents: true),
          ).manifest;
          expect(shared.components.any((c) => c.hasInteractiveControls && c.controlTags.contains('div')), isTrue);
        }
      }
    });

    test(
      'promotes single-per-screen headers and unifies screen-local _Def + single Ref cleanly with dart analyze PASS',
      () {
        // Screen 1 has TopHeader (1x) + 3 _anonStatCards (extracted into a screen-local _Def).
        final p1 = Page.fromJson({
          'viewport': {'width': 390, 'height': 844},
          'fonts': const [],
          'root': _el(
            'body',
            id: 'r1',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
            text: const {'font-size': '13px', 'color': 'rgb(90, 96, 110)'},
            kids: [
              appHeader('h1', 'Overview', iconName: 'home'),
              _anonStatCard('s1_a', 'Steps', '8,420', 'rgb(37, 99, 235)'),
              _anonStatCard('s1_b', 'Calories', '1,840', 'rgb(22, 163, 74)'),
              _anonStatCard('s1_c', 'Sleep', '7h 30m', 'rgb(147, 51, 234)'),
            ],
          ),
        },
        id: 'overview',
      );
      // Screen 2 has TopHeader (1x, different title & icon) + ONLY ONE _anonStatCard (unextracted Ref!).
      final p2 = Page.fromJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'fonts': const [],
          'root': _el(
            'body',
            id: 'r2',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
            text: const {'font-size': '13px', 'color': 'rgb(90, 96, 110)'},
            kids: [
              appHeader('h2', 'Activity', iconName: 'activity'),
              _anonStatCard('s2_a', 'Active Min', '48m', 'rgb(234, 88, 12)'),
              _el(
                'p',
                id: 'r2_foot',
                style: const {'display': 'block'},
                text: const {'font-size': '13px', 'color': 'rgb(90, 96, 110)'},
                kids: const ['Daily summary'],
              ),
              _el(
                'p',
                id: 'r2_foot2',
                style: const {'display': 'block'},
                text: const {'font-size': '13px', 'color': 'rgb(90, 96, 110)'},
                kids: const ['Updated now'],
              ),
            ],
          ),
        },
        id: 'activity',
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_cross_ast_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      writePackage(
        [p1, p2],
        tmp.path,
        name: 'cross_factoring_pkg',
        options: const Options(
          plain: true,
          sourceShapeOnly: true,
          states: false,
          splitStyles: true,
          foldRepeats: true,
        ),
      );

      final compSrc = File('${tmp.path}/lib/src/components.dart').readAsStringSync();
      final sharedStylesSrc = File('${tmp.path}/lib/src/shared_styles.dart').readAsStringSync();
      final p1Src = File('${tmp.path}/lib/src/overview.dart').readAsStringSync();
      final p2Src = File('${tmp.path}/lib/src/activity.dart').readAsStringSync();

      // 1) TopHeader promoted to public StatelessWidget with super.key, taking only differing (text, icon).
      expect(compSrc, contains('class TopHeader extends StatelessWidget'));
      expect(compSrc, contains('super.key'));
      expect(compSrc, contains('IconSlot('));
      // 2) Invariant SVGs inside TopHeader promoted into shared_styles.dart (zero duplication).
      expect(sharedStylesSrc, contains('circle cx="8"'));
      expect(sharedStylesSrc, contains('rect x="3"'));
      // 3) placeholders.dart MUST be written even though ALL IconSlot uses live in components.dart!
      expect(File('${tmp.path}/lib/src/placeholders.dart').existsSync(), isTrue);
      // 4) Screen 1's _Def and Screen 2's single unextracted Ref unified into one public component!
      expect(p1Src, isNot(contains('class _')));
      expect(p2Src, isNot(contains('class _')));
      expect(p1Src, contains('TopHeader('));
      expect(p2Src, contains('TopHeader('));

      // 5) Real `flutter pub get` + `dart analyze --fatal-infos --fatal-warnings` MUST pass with 0 issues!
      var pub = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: tmp.path);
      if (pub.exitCode != 0) {
        pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: tmp.path);
      }
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final an = Process.runSync(
        _dart,
        ['analyze', '--fatal-infos', '--fatal-warnings', 'lib/'],
        workingDirectory: tmp.path,
      );
      expect(an.exitCode, 0, reason: 'dart analyze failed on cross-screen package:\n${an.stdout}\n${an.stderr}\n\ncomponents.dart:\n$compSrc');
    });

    test('enforces <= 5 param cap cross-screen and preserves const vs non-const safety under dark mode', () {
      Map<String, dynamic> sixFieldCard(String id, int idx) => _el(
        'div',
        id: id,
        name: 'Detail Panel',
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '12px',
          'padding-bottom': '12px',
          'background-color': 'rgb(255, 255, 255)',
          'row-gap': '6px',
        },
        kids: [
          for (var f = 0; f < 6; f++)
            _el(
              'span',
              id: '${id}_f$f',
              style: const {'display': 'block'},
              text: const {'font-size': '14px', 'color': 'rgb(20, 20, 24)'},
              kids: ['Screen $idx Field $f'],
            ),
        ],
      );

      // Dark-mode varying card (const on one site, dynamic context.isDark on another).
      Map<String, dynamic> themeCard(String id, String title, String value, String lightBg, String darkBg) => _el(
        'div',
        id: id,
        attrs: const {'class': 'theme-tile'},
        style: {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '10px',
          'padding-bottom': '10px',
          'background-color': lightBg,
          'row-gap': '4px',
        },
        states: {
          'scheme:dark': {
            'style': {'background-color': darkBg},
          },
        },
        kids: [
          _el('span', id: '${id}_t', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(90, 90, 100)'}, kids: [title]),
          _el('span', id: '${id}_v', style: const {'display': 'block'}, text: const {'font-size': '18px', 'font-weight': '700', 'color': 'rgb(15, 20, 30)'}, kids: [value]),
        ],
      );

      final p1 = Page.fromJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'fonts': const [],
          'stateIndex': {
            'scheme:dark': ['t1', 't2', 't3'],
          },
          'root': _el(
            'body',
            id: 'r1',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '10px'},
            kids: [
              sixFieldCard('big1', 1),
              themeCard('t1', 'CPU', '24%', 'rgb(240, 245, 255)', 'rgb(20, 28, 45)'),
              themeCard('t2', 'MEM', '61%', 'rgb(240, 255, 245)', 'rgb(20, 45, 28)'),
              themeCard('t3', 'NET', '12ms', 'rgb(255, 245, 240)', 'rgb(45, 28, 20)'),
            ],
          ),
        },
        id: 'screen_one',
      );
      final p2 = Page.fromJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'fonts': const [],
          'root': _el(
            'body',
            id: 'r2',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '10px'},
            kids: [sixFieldCard('big2', 2)],
          ),
        },
        id: 'screen_two',
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_cross_cap_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      writePackage(
        [p1, p2],
        tmp.path,
        name: 'cross_cap_pkg',
        options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true, foldRepeats: true),
      );

      // 6-field DetailPanel must NEVER be promoted into components.dart!
      final compFile = File('${tmp.path}/lib/src/components.dart');
      if (compFile.existsSync()) {
        expect(compFile.readAsStringSync(), isNot(contains('class DetailPanel')));
      }
      // Emitted package with dark-mode dynamic color params MUST pass `dart analyze --fatal-infos --fatal-warnings`!
      var pub = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: tmp.path);
      if (pub.exitCode != 0) {
        pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: tmp.path);
      }
      expect(pub.exitCode, 0, reason: '${pub.stdout}\n${pub.stderr}');
      final an = Process.runSync(
        _dart,
        ['analyze', '--fatal-infos', '--fatal-warnings', 'lib/'],
        workingDirectory: tmp.path,
      );
      expect(an.exitCode, 0, reason: '${an.stdout}\n${an.stderr}');
    });

    test('preserves invariant SVGs privately in components.dart when splitStyles is false and guards CSS token clashes', () {
      // Screens 1 & 2 agree on --accent=#2563eb (so AppTokens.accent = 0xFF2563EB).
      // Screens 3 & 4 override --accent=#dc2626 and share a card using var(--accent).
      // Cross-screen factoring must NEVER substitute AppTokens.accent (blue) into the red card!
      Map<String, dynamic> accentCard(String id, String label, String rgb) => _el(
        'div',
        id: id,
        name: 'Banner Box',
        style: {
          'display': 'flex',
          'flex-direction': 'row',
          'padding-left': '12px',
          'padding-right': '12px',
          'padding-top': '10px',
          'padding-bottom': '10px',
          'background-color': rgb,
          'column-gap': '8px',
        },
        kids: [
          _el('svg', id: '${id}_s', svg: wifiSvg, style: const {'display': 'block', 'width': '16px', 'height': '16px'}),
          _el(
            'span',
            id: '${id}_t1',
            style: const {'display': 'block'},
            text: const {'font-size': '14px', 'color': 'rgb(255, 255, 255)'},
            kids: [label],
          ),
          _el(
            'span',
            id: '${id}_t2',
            style: const {'display': 'block'},
            text: const {'font-size': '12px', 'color': 'rgb(220, 220, 220)'},
            kids: const ['Status'],
          ),
        ],
      );

      Map<String, dynamic> pageJson(String tokenHex, Map<String, dynamic> child, {bool bindVar = false}) {
        if (bindVar) {
          child['vars'] = {'background-color': '--accent'};
        }
        return {
          'viewport': {'width': 390, 'height': 844},
          'fonts': const [],
          'tokens': {'--accent': tokenHex},
          'root': _el('body', id: 'root', style: const {'display': 'flex', 'flex-direction': 'column'}, kids: [child]),
        };
      }

      final pages = [
        Page.fromJson(pageJson('#2563eb', accentCard('b1', 'Blue A', 'rgb(37, 99, 235)'), bindVar: true), id: 'blue_one'),
        Page.fromJson(pageJson('#2563eb', accentCard('b2', 'Blue B', 'rgb(37, 99, 235)'), bindVar: true), id: 'blue_two'),
        Page.fromJson(pageJson('#dc2626', accentCard('r1', 'Red A', 'rgb(220, 38, 38)'), bindVar: true), id: 'red_one'),
        Page.fromJson(pageJson('#dc2626', accentCard('r2', 'Red B', 'rgb(220, 38, 38)'), bindVar: true), id: 'red_two'),
      ];

      final tmp = Directory.systemTemp.createTempSync('h2f_cross_nosplit_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      emitPages(
        pages,
        tmp.path,
        const Options(plain: true, sourceShapeOnly: true, states: false, splitStyles: false, foldRepeats: true),
      );

      final compSrc = File('${tmp.path}/components.dart').readAsStringSync();
      final red1Src = File('${tmp.path}/red_one.dart').readAsStringSync();
      final red2Src = File('${tmp.path}/red_two.dart').readAsStringSync();
      // Blue screens share BannerBox with private `_compSvg0` (splitStyles: false).
      expect(compSrc, contains('const _compSvg0 = '));
      expect(compSrc, isNot(contains('_svg0')));
      // Red screens MUST retain their red color (0xFFDC2626) and NEVER emit AppTokens.accent (blue)!
      expect(red1Src, contains('0xFFDC2626'));
      expect(red2Src, contains('0xFFDC2626'));
      expect(red1Src, isNot(contains('AppTokens.accent')));
    });

    test('keeps interactive hover/focus states independent and never leaks private state into components.dart', () {
      Map<String, dynamic> hoverCard(String id, String label) => _el(
        'div',
        id: id,
        attrs: const {'class': 'action-tile'},
        style: const {
          'display': 'flex',
          'flex-direction': 'row',
          'padding-left': '12px',
          'padding-right': '12px',
          'padding-top': '10px',
          'padding-bottom': '10px',
          'background-color': 'rgb(255, 255, 255)',
          'column-gap': '8px',
        },
        states: {
          '$id:hover': {
            'style': {'background-color': 'rgb(240, 244, 255)'},
          },
        },
        kids: [
          _el('span', id: '${id}_l', style: const {'display': 'block'}, text: const {'font-size': '14px', 'color': 'rgb(20, 20, 24)'}, kids: [label]),
          _el('span', id: '${id}_r', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(100, 100, 100)'}, kids: const ['>']),
        ],
      );

      final page = Page.fromJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'fonts': const [],
          'stateIndex': {
            'a1:hover': ['a1'],
            'a2:hover': ['a2'],
            'a3:hover': ['a3'],
          },
          'root': _el(
            'body',
            id: 'root',
            style: const {'display': 'flex', 'flex-direction': 'column'},
            kids: [
              hoverCard('a1', 'Account'),
              hoverCard('a2', 'Billing'),
              hoverCard('a3', 'Security'),
            ],
          ),
        },
        id: 'settings',
      );

      final tokens = Tokens();
      final em = Emitter(page, tokens, options: const Options(plain: true, sourceShapeOnly: true, states: true, foldRepeats: true));
      em.lower();
      em.render();
      tokens.frozen = true;
      final dart = em.render();

      // Extracted interactive widget has its own per-instance hover state, zero
      // leaked StateOwner/ownerId params, and only 1 content param (text) folded into a data table.
      expect(dart, contains('class _ActionTile extends StatefulWidget'));
      expect(dart, contains('var _hovered = false;'));
      expect(RegExp(r'final String \w+Id;').hasMatch(dart), isFalse);
      expect(dart, contains("const _actionTiles = <String>['Account', 'Billing', 'Security',];"));
    });
  });

  group('Review regressions (live Flutter analyzer + widget tests)', () {
    void runPubAnalyzeAndTest(Directory pkgDir, String testFileName, String testSource) {
      File('${pkgDir.path}/test/$testFileName').writeAsStringSync(testSource);
      var pub = Process.runSync(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir.path);
      if (pub.exitCode != 0) {
        pub = Process.runSync(_flutter, ['pub', 'get'], workingDirectory: pkgDir.path);
      }
      expect(pub.exitCode, 0, reason: 'flutter pub get failed:\n${pub.stdout}\n${pub.stderr}');
      final an = Process.runSync(
        _dart,
        ['analyze', '--fatal-infos', '--fatal-warnings', 'lib/', 'test/$testFileName'],
        workingDirectory: pkgDir.path,
      );
      expect(an.exitCode, 0, reason: 'dart analyze failed:\n${an.stdout}\n${an.stderr}');
      final ft = Process.runSync(_flutter, ['test', '--no-pub', 'test/$testFileName'], workingDirectory: pkgDir.path);
      expect(ft.exitCode, 0, reason: 'flutter test failed:\n${ft.stdout}\n${ft.stderr}');
    }

    int ctorParamCountExcludingKey(String src, String className) {
      final m = RegExp('(?:const\\s+)?${RegExp.escape(className)}\\s*\\(([^)]*)\\)').firstMatch(src);
      if (m == null) return 0;
      final raw = m[1]!.replaceAll('{', '').replaceAll('}', '').replaceAll('[', '').replaceAll(']', '');
      var count = 0;
      for (final part in raw.split(',')) {
        final p = part.trim();
        if (p.isEmpty || p.contains('super.key') || RegExp(r'\bkey\b').hasMatch(p)) continue;
        count++;
      }
      return count;
    }

    test('P0 #1: shared palette never overrides per-screen themed colors in light or dark mode (splitStyles true/false)', () {
      for (final splitStyles in [true, false]) {
        Page themedPage(String id, String varName, String lightRgb, String darkRgb, String label) {
          final card = _el(
            'div',
            id: '${id}_card',
            name: 'Accent Card',
            style: {
              'display': 'flex',
              'flex-direction': 'column',
              'padding-top': '12px',
              'padding-bottom': '12px',
              'padding-left': '14px',
              'padding-right': '14px',
              'background-color': lightRgb,
              'row-gap': '6px',
            },
            states: {
              'scheme:dark': {
                'style': {'background-color': darkRgb},
              },
            },
            kids: [
              _el('span', id: '${id}_t1', style: const {'display': 'block'}, text: const {'font-size': '16px', 'color': 'rgb(255, 255, 255)'}, kids: [label]),
              _el('span', id: '${id}_t2', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(230, 230, 230)'}, kids: const ['Metric']),
              _el('span', id: '${id}_t3', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(210, 210, 210)'}, kids: const ['Active']),
            ],
          );
          card['vars'] = {'background-color': varName};
          return Page.fromJson(
            {
              'viewport': {'width': 390, 'height': 844},
              'fonts': const [],
              'tokens': {varName: lightRgb},
              'darkTokens': {varName: darkRgb},
              'stateIndex': {
                'scheme:dark': ['${id}_card'],
              },
              'root': _el('body', id: '${id}_root', style: const {'display': 'flex', 'flex-direction': 'column'}, kids: [card]),
            },
            id: id,
          );
        }

        final pages = [
          themedPage('red_one', '--accent', 'rgb(255, 0, 0)', 'rgb(128, 0, 0)', 'Red One'),
          themedPage('red_two', '--accent', 'rgb(255, 0, 0)', 'rgb(128, 0, 0)', 'Red Two'),
          themedPage('blue_three', '--ocean', 'rgb(0, 0, 255)', 'rgb(0, 0, 128)', 'Blue Three'),
        ];
        final tmp = Directory.systemTemp.createTempSync('h2f_p0_palette_${splitStyles}_');
        addTearDown(() => tmp.deleteSync(recursive: true));
        writePackage(
          pages,
          tmp.path,
          name: 'palette_pkg',
          options: Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: splitStyles, foldRepeats: true),
        );

        final compSrc = File('${tmp.path}/lib/src/components.dart').readAsStringSync();
        expect(compSrc, contains('class AccentCard extends StatelessWidget'));
        expect(compSrc, contains('context.isDark'));
        expect(compSrc, isNot(contains('AppColors.of(context)')));

        runPubAnalyzeAndTest(
          tmp,
          'palette_live_test.dart',
          '''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:palette_pkg/palette_pkg.dart';

Color? _cardColor(WidgetTester tester) {
  for (final e in tester.allWidgets) {
    if (e is Container && e.color != null) return e.color;
    if (e is Container && e.decoration is BoxDecoration) {
      final c = (e.decoration! as BoxDecoration).color;
      if (c != null) return c;
    }
    if (e is DecoratedBox && e.decoration is BoxDecoration) {
      final c = (e.decoration as BoxDecoration).color;
      if (c != null) return c;
    }
    if (e is ColoredBox) return e.color;
  }
  return null;
}

Widget _wrap(Widget child, Brightness b) => MediaQuery(
      data: MediaQueryData(size: const Size(390, 844), platformBrightness: b),
      child: Directionality(textDirection: TextDirection.ltr, child: child),
    );

void main() {
  testWidgets('red --accent screens and blue --ocean screen keep exact light and dark colors', (tester) async {
    await tester.pumpWidget(_wrap(const RedOne(), Brightness.light));
    expect(_cardColor(tester), const Color(0xFFFF0000));
    await tester.pumpWidget(_wrap(const RedOne(), Brightness.dark));
    expect(_cardColor(tester), const Color(0xFF800000));

    await tester.pumpWidget(_wrap(const BlueThree(), Brightness.light));
    expect(_cardColor(tester), const Color(0xFF0000FF));
    await tester.pumpWidget(_wrap(const BlueThree(), Brightness.dark));
    expect(_cardColor(tester), const Color(0xFF000080));
  });
}
''',
        );
      }
    });

    test('P0 #2: cross-screen promotion never lets ForX loop binders shadow widget fields', () {
      Page loopPage(String id, String suffix) => Page.fromJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'fonts': const [],
          'root': _el(
            'body',
            id: '${id}_root',
            style: const {'display': 'flex', 'flex-direction': 'column'},
            kids: [
              _el(
                'section',
                id: '${id}_list',
                name: 'Summary List',
                style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '6px', 'padding-top': '8px'},
                kids: [
                  for (var i = 0; i < 3; i++)
                    _el(
                      'div',
                      id: '${id}_row$i',
                      style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '4px'},
                      kids: [
                        _el('span', id: '${id}_a$i', style: const {'display': 'block'}, text: const {'font-size': '14px', 'color': 'rgb(20, 20, 20)'}, kids: ['row$i']),
                        _el('strong', id: '${id}_b$i', style: const {'display': 'block'}, text: const {'font-size': '14px', 'font-weight': '700', 'color': 'rgb(20, 20, 20)'}, kids: [suffix]),
                      ],
                    ),
                ],
              ),
            ],
          ),
        },
        id: id,
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_p0_shadow_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      writePackage(
        [loopPage('first_screen', 'first'), loopPage('second_screen', 'second')],
        tmp.path,
        name: 'shadow_pkg',
        options: const Options(plain: true, sourceShapeOnly: true, states: false, splitStyles: true, foldRepeats: true),
      );

      final compSrc = File('${tmp.path}/lib/src/components.dart').readAsStringSync();
      expect(compSrc, contains('/// Summary List.\nclass Section extends StatelessWidget'));
      expect(compSrc, contains('for (final text in '));
      expect(compSrc, isNot(contains('final String text;')));

      runPubAnalyzeAndTest(
        tmp,
        'loop_shadow_live_test.dart',
        '''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadow_pkg/shadow_pkg.dart';

Widget _wrap(Widget child) => MediaQuery(
      data: const MediaQueryData(size: Size(390, 844)),
      child: Directionality(textDirection: TextDirection.ltr, child: child),
    );

void main() {
  testWidgets('loop binder does not shadow promoted field text', (tester) async {
    await tester.pumpWidget(_wrap(const FirstScreen()));
    expect(find.text('row0'), findsOneWidget);
    expect(find.text('row1'), findsOneWidget);
    expect(find.text('row2'), findsOneWidget);
    expect(find.text('first'), findsNWidgets(3));

    await tester.pumpWidget(_wrap(const SecondScreen()));
    expect(find.text('row0'), findsOneWidget);
    expect(find.text('second'), findsNWidgets(3));
  });
}
''',
      );
    });

    test('P0 #3, P0 #4, P1 #7, P1 #9: SDK symbol collisions, _wordJoiner slash labels, slotLoop free vars, and inherited Widget/Object member field names', () {
      const collidingClasses = ['hero', 'form', 'banner', 'page', 'title', 'action', 'icon', 'semantics', 'checkbox', 'radio'];

      Map<String, dynamic> fourWidgetBlock(String id, String cls, String heading, String body) => _el(
        'section',
        id: id,
        attrs: {'class': cls},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '10px',
          'padding-bottom': '10px',
          'background-color': 'rgb(245, 247, 250)',
          'row-gap': '4px',
        },
        kids: [
          _el('span', id: '${id}_1', style: const {'display': 'block'}, text: const {'font-size': '15px', 'color': 'rgb(15, 23, 42)'}, kids: [heading]),
          _el('span', id: '${id}_2', style: const {'display': 'block'}, text: const {'font-size': '13px', 'color': 'rgb(71, 85, 105)'}, kids: [body]),
          _el('span', id: '${id}_3', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: const ['and/or']),
        ],
      );

      Map<String, dynamic> memberCollisionCard(String id, String v1, String v2, String v3) => _el(
        'div',
        id: id,
        name: 'Member Card',
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '8px',
          'background-color': 'rgb(255, 255, 255)',
          'row-gap': '4px',
        },
        kids: [
          _el('span', id: '${id}_ce', name: 'Create Element', style: const {'display': 'block'}, text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: [v1]),
          _el('span', id: '${id}_dfp', name: 'Debug Fill Properties', style: const {'display': 'block'}, text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: [v2]),
          _el('span', id: '${id}_nsm', name: 'No Such Method', style: const {'display': 'block'}, text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: [v3]),
        ],
      );

      Map<String, dynamic> slottedLoopSection(String id) => {
        'id': '${id}_slot_wrap',
        'tag': 'div',
        'slotLoop': {'var': 'i', 'count': '3'},
        'style': const {'display': 'flex', 'flex-direction': 'column', 'padding-top': '6px', 'background-color': 'rgb(240, 240, 245)'},
        'children': [
          _el(
            'div',
            id: '${id}_slot_panel',
            name: 'Loop Panel',
            style: const {'display': 'flex', 'flex-direction': 'row', 'column-gap': '6px', 'padding-top': '4px'},
            kids: [
              _el('span', id: '${id}_sp1', style: const {'display': 'block'}, text: const {'font-size': '13px', 'color': 'rgb(20, 20, 20)'}, kids: const ['Index']),
              _el('span', id: '${id}_sp2', style: const {'display': 'block'}, text: const {'font-size': '13px', 'color': 'rgb(20, 20, 20)'}, kids: const ['Row']),
              {
                'id': '${id}_sp_expr',
                'tag': 'div',
                'slotExpr': 'Text(i.toString())',
                'style': const {'display': 'block'},
                'children': const [],
              },
            ],
          ),
        ],
      };

      Page makeScreen(String id, int idx) => Page.fromJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'fonts': const [],
          'root': _el(
            'body',
            id: '${id}_root',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '6px'},
            kids: [
              for (final cls in collidingClasses)
                fourWidgetBlock('${id}_$cls', cls, '${cls}_h$idx', '${cls}_b$idx'),
              memberCollisionCard('${id}_mc', 'Create Element $idx', 'Debug Fill Properties $idx', 'No Such Method $idx'),
              slottedLoopSection(id),
            ],
          ),
        },
        id: id,
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_p0_sdk_slot_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      writePackage(
        [makeScreen('alpha_page', 1), makeScreen('beta_page', 2)],
        tmp.path,
        name: 'sdk_slot_pkg',
        options: const Options(plain: true, sourceShapeOnly: true, states: false, splitStyles: true, foldRepeats: true),
      );

      final compSrc = File('${tmp.path}/lib/src/components.dart').readAsStringSync();
      // None of the Flutter SDK names may be declared unqualified in components.dart!
      for (final forbidden in const ['Hero', 'Form', 'Banner', 'Page', 'Title', 'Action', 'Icon', 'Semantics', 'Checkbox', 'Radio']) {
        expect(RegExp('\\bclass\\s+$forbidden\\s+extends\\b').hasMatch(compSrc), isFalse, reason: 'Colliding class $forbidden in:\n$compSrc');
      }
      // `_wordJoiner` must be declared in components.dart if referenced!
      if (compSrc.contains('_wordJoiner')) {
        expect(compSrc, contains('const _wordJoiner ='));
      }
      // LoopPanel with `Text(i.toString())` must NOT escape its enclosing `for (var i = ...)` loop!
      expect(compSrc, isNot(contains('i.toString()')));

      runPubAnalyzeAndTest(
        tmp,
        'sdk_slot_live_test.dart',
        '''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sdk_slot_pkg/sdk_slot_pkg.dart';

void main() {
  testWidgets('zero SDK ambiguity, _wordJoiner renders, slotLoop renders 0/1/2, and member names compile', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(390, 2000)),
        child: Directionality(textDirection: TextDirection.ltr, child: SingleChildScrollView(child: AlphaPage())),
      ),
    );
    expect(find.text('hero_h1'), findsOneWidget);
    expect(find.text('and/\\u2060or'), findsWidgets);
    expect(find.text('Create Element 1'), findsOneWidget);
    expect(find.text('Debug Fill Properties 1'), findsOneWidget);
    expect(find.text('No Such Method 1'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
  });
}
''',
      );
    });

    test('P1 #5 & P1 #6: nested promoted links keep callbacks and promoted HtmlSelect opens in bare host (app + web modes)', () {
      Map<String, dynamic> selectEl(String id) => {
        'id': id,
        'tag': 'select',
        'name': 'Plan Select',
        'style': const {
          'display': 'block',
          'width': '200px',
          'height': '36px',
          'padding-left': '10px',
          'padding-right': '10px',
          'background-color': 'rgb(248, 250, 252)',
        },
        'text': const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'},
        'control': const {
          'kind': 'select',
          'value': 'free',
          'selectedLabel': 'Free',
          'options': [
            {'label': 'Free', 'value': 'free', 'selected': true},
            {'label': 'Pro', 'value': 'pro', 'selected': false},
          ],
        },
        'children': const [],
      };

      Map<String, dynamic> nestedLinkSection(String id, String heading, String linkLabel, String href) => _el(
        'section',
        id: '${id}_outer',
        name: 'Promo Section',
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '12px',
          'padding-bottom': '12px',
          'padding-left': '14px',
          'padding-right': '14px',
          'background-color': 'rgb(255, 255, 255)',
          'row-gap': '6px',
        },
        kids: [
          _el('span', id: '${id}_h', style: const {'display': 'block'}, text: const {'font-size': '16px', 'color': 'rgb(15, 23, 42)'}, kids: [heading]),
          _el('span', id: '${id}_s', style: const {'display': 'block'}, text: const {'font-size': '13px', 'color': 'rgb(100, 116, 139)'}, kids: const ['Learn more below']),
          _el(
            'a',
            id: '${id}_link',
            name: 'Action Link',
            attrs: {'href': href},
            style: const {
              'display': 'flex',
              'flex-direction': 'row',
              'padding-top': '8px',
              'padding-bottom': '8px',
              'padding-left': '12px',
              'padding-right': '12px',
              'background-color': 'rgb(37, 99, 235)',
              'column-gap': '6px',
            },
            kids: [
              _el('span', id: '${id}_lt', style: const {'display': 'block'}, text: const {'font-size': '14px', 'color': 'rgb(255, 255, 255)'}, kids: [linkLabel]),
              _el('span', id: '${id}_la', style: const {'display': 'block'}, text: const {'font-size': '14px', 'color': 'rgb(255, 255, 255)'}, kids: const ['->']),
            ],
          ),
        ],
      );

      Page buildPage(String id, String heading, String linkLabel, String href) => Page.fromJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'fonts': const [],
          'root': _el(
            'body',
            id: '${id}_root',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '12px'},
            kids: [
              nestedLinkSection(id, heading, linkLabel, href),
              _el(
                'div',
                id: '${id}_picker_card',
                name: 'Plan Picker',
                style: const {'display': 'flex', 'flex-direction': 'column', 'padding-top': '8px', 'row-gap': '6px', 'background-color': 'rgb(248, 250, 252)'},
                kids: [
                  _el('span', id: '${id}_pl1', style: const {'display': 'block'}, text: const {'font-size': '13px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Plan']),
                  _el('span', id: '${id}_pl2', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: const ['Tier']),
                  selectEl('${id}_sel'),
                ],
              ),
            ],
          ),
        },
        id: id,
      );

      // 1) App-scaffold mode (`webLinks: false`): nested RouteScope/onNavigate + standalone FormOverlay for HtmlSelect!
      {
        final tmp = Directory.systemTemp.createTempSync('h2f_p1_app_nav_select_');
        addTearDown(() => tmp.deleteSync(recursive: true));
        writePackage(
          [
            buildPage('home', 'Home Banner', 'Go Pricing', '/pricing'),
            buildPage('pricing', 'Pricing Banner', 'Go Home', '/home'),
          ],
          tmp.path,
          name: 'app_nav_select_pkg',
          options: const Options(
            factorInteractiveComponents: true,
            plain: true,
            sourceShapeOnly: true,
            states: false,
            splitStyles: true,
            foldRepeats: true,
            webLinks: false,
          ),
        );

        final compSrc = File('${tmp.path}/lib/src/components.dart').readAsStringSync();
        final homeSrc = File('${tmp.path}/lib/src/home.dart').readAsStringSync();
        expect(compSrc, contains('class ActionLink extends StatelessWidget'));
        expect(compSrc, contains('/// Promo Section.\nclass Section extends StatelessWidget'));
        expect(compSrc, contains('/// Plan Picker.'));
        expect(compSrc, contains('HtmlSelect('));
        expect(compSrc, contains("import 'package:css_box/runtime.dart';"));
        expect(compSrc, isNot(contains("import 'form_controls.dart';")));
        expect(homeSrc, contains('Section('));
        expect(homeSrc, isNot(contains('RouteScope.go(')));
        expect(homeSrc, isNot(contains('HtmlSelect(')));
        expect(homeSrc, contains('onNavigate'));
        expect(homeSrc, contains('RouteScope('));
        expect(homeSrc, contains('FormOverlay('));

        runPubAnalyzeAndTest(
          tmp,
          'app_nav_select_test.dart',
          '''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_nav_select_pkg/app_nav_select_pkg.dart';

void main() {
  testWidgets('nested promoted link fires onNavigate and promoted HtmlSelect opens Pro in bare host', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    String? navigated;
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        builder: (context, _) => Home(onNavigate: (r) => navigated = r),
      ),
    );
    await tester.tap(find.text('Go Pricing'));
    await tester.pumpAndSettle();
    expect(navigated, '/pricing');

    expect(find.text('Pro'), findsNothing);
    await tester.tap(find.text('Free').first);
    await tester.pumpAndSettle();
    expect(find.text('Pro'), findsOneWidget);
  });
}
''',
        );
      }

      // 2) Web mode (`webLinks: true`): nested HtmlRequestScope/onRequest + consistent html_request.dart runtime for HtmlSelect!
      {
        final tmp = Directory.systemTemp.createTempSync('h2f_p1_web_req_select_');
        addTearDown(() => tmp.deleteSync(recursive: true));
        writePackage(
          [
            buildPage('home', 'Home Banner', 'Go Pricing', 'https://example.com/pricing'),
            buildPage('pricing', 'Pricing Banner', 'Go Home', 'https://example.com/home'),
          ],
          tmp.path,
          name: 'web_req_select_pkg',
          options: const Options(
            factorInteractiveComponents: true,
            plain: true,
            sourceShapeOnly: true,
            states: false,
            splitStyles: true,
            foldRepeats: true,
            webLinks: true,
          ),
        );

        final compSrc = File('${tmp.path}/lib/src/components.dart').readAsStringSync();
        final homeSrc = File('${tmp.path}/lib/src/home.dart').readAsStringSync();
        expect(compSrc, contains('class ActionLink extends StatelessWidget'));
        expect(compSrc, contains('/// Promo Section.\nclass Section extends StatelessWidget'));
        expect(compSrc, contains('/// Plan Picker.'));
        expect(compSrc, contains('HtmlSelect('));
        expect(compSrc, contains("import 'package:css_box/runtime.dart';"));
        expect(compSrc, isNot(contains("import 'html_request.dart';")));
        expect(compSrc, isNot(contains("import 'form_controls.dart';")));
        expect(homeSrc, contains('Section('));
        expect(homeSrc, isNot(contains('HtmlLink(')));
        expect(homeSrc, isNot(contains('HtmlSelect(')));
        expect(homeSrc, contains('onRequest'));
        expect(homeSrc, contains('HtmlRequestScope('));

        runPubAnalyzeAndTest(
          tmp,
          'web_req_select_test.dart',
          '''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web_req_select_pkg/web_req_select_pkg.dart';

void main() {
  testWidgets('nested promoted link fires onRequest and promoted HtmlSelect opens Pro in bare host (web mode)', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    HtmlRequest? req;
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFFFFFFFF),
        builder: (context, _) => Home(onRequest: (r) => req = r),
      ),
    );
    await tester.tap(find.text('Go Pricing'));
    await tester.pumpAndSettle();
    expect(req?.uri, 'https://example.com/pricing');

    expect(find.text('Pro'), findsNothing);
    await tester.tap(find.text('Free').first);
    await tester.pumpAndSettle();
    expect(find.text('Pro'), findsOneWidget);
  });
}
''',
        );
      }
    });

    test('P1 #8: 5 varying labels under shared hover owner never produce 6-parameter widgets (private or promoted)', () {
      Map<String, dynamic> statusTile(String id, int idx, String ownerId) => _el(
        'div',
        id: id,
        attrs: const {'class': 'status-tile'},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '8px',
          'padding-bottom': '8px',
          'background-color': 'rgb(255, 255, 255)',
          'row-gap': '3px',
        },
        states: {
          '$ownerId:hover': {
            'style': {'background-color': 'rgb(230, 240, 255)'},
          },
        },
        kids: [
          for (var f = 0; f < 5; f++)
            _el(
              'span',
              id: '${id}_f$f',
              style: const {'display': 'block'},
              text: const {'font-size': '13px', 'color': 'rgb(20, 24, 30)'},
              kids: ['Tile $idx Field $f'],
            ),
        ],
      );

      Page hoverPage(String id, int offset) => Page.fromJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'fonts': const [],
          'stateIndex': {
            '${id}_panel:hover': ['${id}_t1', '${id}_t2', '${id}_t3'],
          },
          'root': _el(
            'body',
            id: '${id}_root',
            style: const {'display': 'flex', 'flex-direction': 'column'},
            kids: [
              _el(
                'div',
                id: '${id}_panel',
                attrs: const {'class': 'hover-panel'},
                style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px'},
                kids: [
                  statusTile('${id}_t1', offset + 1, '${id}_panel'),
                  statusTile('${id}_t2', offset + 2, '${id}_panel'),
                  statusTile('${id}_t3', offset + 3, '${id}_panel'),
                ],
              ),
            ],
          ),
        },
        id: id,
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_p1_hover_arity_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      writePackage(
        [hoverPage('status_a', 0), hoverPage('status_b', 10)],
        tmp.path,
        name: 'hover_arity_pkg',
        options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true, foldRepeats: true),
      );

      // Check EVERY generated StatelessWidget / StatefulWidget class in lib/src/ has <= 5 constructor params!
      final srcDir = Directory('${tmp.path}/lib/src');
      for (final f in srcDir.listSync().whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final txt = f.readAsStringSync();
        for (final m in RegExp(r'class\s+(_?[A-Z][A-Za-z0-9_]*)\s+extends\s+(?:StatelessWidget|StatefulWidget)\b').allMatches(txt)) {
          final cls = m[1]!;
          final count = ctorParamCountExcludingKey(txt, cls);
          expect(count, lessThanOrEqualTo(5), reason: 'Widget $cls in ${f.path} exceeded 5 params ($count):\n$txt');
        }
      }

      runPubAnalyzeAndTest(
        tmp,
        'hover_arity_live_test.dart',
        '''
import 'dart:ui';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hover_arity_pkg/hover_arity_pkg.dart';

void main() {
  testWidgets('5-label tiles under shared hover owner render and respond to hover', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(390, 844)),
        child: Directionality(textDirection: TextDirection.ltr, child: StatusA()),
      ),
    );
    expect(find.text('Tile 1 Field 0'), findsOneWidget);
    expect(find.text('Tile 3 Field 4'), findsOneWidget);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.text('Tile 1 Field 0')));
    await tester.pumpAndSettle();

    final hasHoveredColor = tester.allWidgets.any((w) {
      if (w is Container && w.color == const Color(0xFFE6F0FF)) return true;
      if (w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).color == const Color(0xFFE6F0FF)) return true;
      if (w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == const Color(0xFFE6F0FF)) return true;
      return w is ColoredBox && w.color == const Color(0xFFE6F0FF);
    });
    expect(hasHoveredColor, isTrue);
  });
}
''',
      );
    });

    test('Re-review P0 #3: transitive Flutter re-exports (Alignment, TextSpan, Axis, Key) never collide on AST or stateful Pass-3 promotion', () {
      Map<String, dynamic> simpleBlock(String id, String cls, String title, String sub, {required int extraSpans}) => _el(
        'section',
        id: id,
        attrs: {'class': cls},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '10px',
          'padding-bottom': '10px',
          'background-color': 'rgb(245, 247, 250)',
          'row-gap': '4px',
        },
        kids: [
          _el('span', id: '${id}_1', style: const {'display': 'block'}, text: const {'font-size': '15px', 'color': 'rgb(15, 23, 42)'}, kids: [title]),
          _el('span', id: '${id}_2', style: const {'display': 'block'}, text: const {'font-size': '13px', 'color': 'rgb(71, 85, 105)'}, kids: [sub]),
          for (var s = 0; s < extraSpans; s++)
            _el('span', id: '${id}_m$s', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: ['Meta $s']),
        ],
      );

      // Uses inline bold text so the emitted component calls Flutter's `TextSpan(...)` inside its own body!
      Map<String, dynamic> richTextSpanBlock(String id, String prefix, String boldWord) => _el(
        'section',
        id: id,
        attrs: const {'class': 'textSpan'},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '10px',
          'padding-bottom': '10px',
          'background-color': 'rgb(255, 255, 255)',
          'row-gap': '4px',
        },
        kids: [
          _el(
            'p',
            id: '${id}_p',
            style: const {'display': 'block'},
            text: const {'font-size': '14px', 'color': 'rgb(20, 20, 24)'},
            kids: [
              '$prefix ',
              _el('strong', id: '${id}_b', style: const {'display': 'inline'}, text: const {'font-size': '14px', 'font-weight': '700', 'color': 'rgb(20, 20, 24)'}, kids: [boldWord]),
            ],
          ),
          _el('span', id: '${id}_s1', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(90, 90, 100)'}, kids: const ['Sub']),
          _el('span', id: '${id}_s2', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(90, 90, 100)'}, kids: const ['Foot']),
        ],
      );

      // 3 self-hovering blocks on each screen -> stateful Pass-3 promotion (`SharedComponents.freeze`)!
      Map<String, dynamic> hoverAxisBlock(String id, String label) => _el(
        'section',
        id: id,
        attrs: const {'class': 'axis'},
        style: const {
          'display': 'flex',
          'flex-direction': 'row',
          'padding-top': '8px',
          'padding-bottom': '8px',
          'background-color': 'rgb(255, 255, 255)',
          'column-gap': '6px',
        },
        states: {
          '$id:hover': {
            'style': {'background-color': 'rgb(235, 242, 255)'},
          },
        },
        kids: [
          _el('span', id: '${id}_l', style: const {'display': 'block'}, text: const {'font-size': '14px', 'color': 'rgb(20, 20, 24)'}, kids: [label]),
          _el('span', id: '${id}_r', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(90, 90, 100)'}, kids: const ['>']),
        ],
      );

      Page makePage(String id, int idx) => Page.fromJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'fonts': const [],
          'stateIndex': {
            '${id}_ax1:hover': ['${id}_ax1'],
            '${id}_ax2:hover': ['${id}_ax2'],
            '${id}_ax3:hover': ['${id}_ax3'],
          },
          'root': _el(
            'body',
            id: '${id}_root',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px'},
            kids: [
              simpleBlock('${id}_al', 'alignment', 'Align $idx', 'Sub $idx', extraSpans: 1),
              simpleBlock('${id}_ky', 'key', 'Key $idx', 'Sub $idx', extraSpans: 2),
              richTextSpanBlock('${id}_ts', 'Hello', 'World $idx'),
              hoverAxisBlock('${id}_ax1', 'Axis A'),
              hoverAxisBlock('${id}_ax2', 'Axis B'),
              hoverAxisBlock('${id}_ax3', 'Axis C'),
            ],
          ),
        },
        id: id,
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_p0_reexports_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      writePackage(
        [makePage('first', 1), makePage('second', 2)],
        tmp.path,
        name: 'reexports_pkg',
        options: const Options(plain: true, sourceShapeOnly: true, states: true, splitStyles: true, foldRepeats: true),
      );

      final compSrc = File('${tmp.path}/lib/src/components.dart').readAsStringSync();
      for (final forbidden in const ['Alignment', 'TextSpan', 'Axis', 'Key']) {
        expect(
          RegExp('\\bclass\\s+$forbidden\\s+extends\\b').hasMatch(compSrc),
          isFalse,
          reason: 'Transitive Flutter re-export $forbidden collided in:\n$compSrc',
        );
      }
      expect(compSrc, contains('class AlignmentWidget extends StatelessWidget'));
      expect(compSrc, contains('class TextSpanWidget extends StatelessWidget'));
      expect(compSrc, contains('class KeyWidget extends StatelessWidget'));
      expect(compSrc, contains('class AxisWidget extends StatefulWidget'));

      runPubAnalyzeAndTest(
        tmp,
        'reexports_live_test.dart',
        '''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reexports_pkg/reexports_pkg.dart';

void main() {
  testWidgets('Alignment, TextSpan, Axis, Key promotions compile and render cleanly', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(390, 1200)),
        child: Directionality(textDirection: TextDirection.ltr, child: SingleChildScrollView(child: First())),
      ),
    );
    expect(find.text('Align 1'), findsOneWidget);
    expect(find.text('Key 1'), findsOneWidget);
    expect(find.textContaining('World 1'), findsOneWidget);
    expect(find.text('Axis A'), findsOneWidget);
  });
}
''',
      );
    });

    test('Re-review P1 & P2: CSS-derived PromoHtmlLink/CustomHtmlTextInput avoid false runtime imports and literal \${_wordJoiner} avoids unused helper', () {
      Map<String, dynamic> plainBlock(String id, String cls, String heading, String body, {required int extraSpans}) => _el(
        'section',
        id: id,
        attrs: {'class': cls},
        style: const {
          'display': 'flex',
          'flex-direction': 'column',
          'padding-top': '10px',
          'padding-bottom': '10px',
          'background-color': 'rgb(255, 255, 255)',
          'row-gap': '4px',
        },
        kids: [
          _el('span', id: '${id}_1', style: const {'display': 'block'}, text: const {'font-size': '15px', 'color': 'rgb(15, 23, 42)'}, kids: [heading]),
          _el('span', id: '${id}_2', style: const {'display': 'block'}, text: const {'font-size': '13px', 'color': 'rgb(71, 85, 105)'}, kids: [body]),
          for (var s = 0; s < extraSpans; s++)
            _el('span', id: '${id}_e$s', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: ['Plain $s']),
        ],
      );

      Page makePage(String id, int idx) => Page.fromJson(
        {
          'viewport': {'width': 390, 'height': 844},
          'fonts': const [],
          'root': _el(
            'body',
            id: '${id}_root',
            style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px'},
            kids: [
              plainBlock('${id}_phl', 'promo-html-link', 'Promo $idx', 'Body $idx', extraSpans: 1),
              plainBlock('${id}_chti', 'custom-html-text-input', 'Custom $idx', 'Input $idx', extraSpans: 2),
              plainBlock('${id}_lit', 'literal-note', 'Note $idx', r'literal ${_wordJoiner} text', extraSpans: 3),
            ],
          ),
        },
        id: id,
      );

      final tmp = Directory.systemTemp.createTempSync('h2f_p1_wholeword_lit_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      writePackage(
        [makePage('first', 1), makePage('second', 2)],
        tmp.path,
        name: 'wholeword_lit_pkg',
        options: const Options(plain: true, sourceShapeOnly: true, states: false, splitStyles: true, foldRepeats: true, webLinks: false),
      );

      final compSrc = File('${tmp.path}/lib/src/components.dart').readAsStringSync();
      final firstSrc = File('${tmp.path}/lib/src/first.dart').readAsStringSync();
      expect(compSrc, contains('class PromoHtmlLink extends StatelessWidget'));
      expect(compSrc, contains('class CustomHtmlTextInput extends StatelessWidget'));
      expect(compSrc, contains('class LiteralNote extends StatelessWidget'));
      // Zero false runtime files, imports, or scopes!
      expect(File('${tmp.path}/lib/src/html_request.dart').existsSync(), isFalse);
      expect(File('${tmp.path}/lib/src/form_controls.dart').existsSync(), isFalse);
      expect(File('${tmp.path}/lib/src/navigation.dart').existsSync(), isFalse);
      expect(firstSrc, isNot(contains('HtmlRequestScope')));
      expect(firstSrc, isNot(contains('FormOverlay')));
      expect(firstSrc, isNot(contains('onRequest')));
      // Escaped literal `\${_wordJoiner}` must NOT emit an unused `const _wordJoiner` declaration!
      expect(compSrc, isNot(contains('const _wordJoiner =')));
      expect(firstSrc, isNot(contains('const _wordJoiner =')));

      runPubAnalyzeAndTest(
        tmp,
        'wholeword_lit_live_test.dart',
        '''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wholeword_lit_pkg/wholeword_lit_pkg.dart';

void main() {
  testWidgets('PromoHtmlLink, CustomHtmlTextInput, and literal wordJoiner text compile cleanly and render verbatim', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(390, 1200)),
        child: Directionality(textDirection: TextDirection.ltr, child: SingleChildScrollView(child: First())),
      ),
    );
    expect(find.text('Promo 1'), findsOneWidget);
    expect(find.text('Custom 1'), findsOneWidget);
    expect(find.text(r'literal \${_wordJoiner} text'), findsOneWidget);
  });
}
''',
      );

      // Also verify exact CSS class names `html-checkbox`, `html-radio`, `html-date-picker-icon`
      // cannot claim reserved runtime names in EITHER `webLinks: false` or `webLinks: true` mode.
      for (final webLinks in [false, true]) {
        Page makeExactRuntimePage(String id, int idx) => Page.fromJson(
          {
            'viewport': {'width': 390, 'height': 844},
            'fonts': const [],
            'root': _el(
              'body',
              id: '${id}_root',
              style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px'},
              kids: [
                plainBlock('${id}_hc', 'html-checkbox', 'Cb $idx', 'Body $idx', extraSpans: 1),
                plainBlock('${id}_hr', 'html-radio', 'Rd $idx', 'Body $idx', extraSpans: 2),
                plainBlock('${id}_hd', 'html-date-picker-icon', 'Dt $idx', 'Body $idx', extraSpans: 3),
              ],
            ),
          },
          id: id,
        );
        final modeDir = Directory.systemTemp.createTempSync('h2f_p1_exact_rt_${webLinks ? 'web' : 'app'}_');
        addTearDown(() => modeDir.deleteSync(recursive: true));
        writePackage(
          [makeExactRuntimePage('first', 1), makeExactRuntimePage('second', 2)],
          modeDir.path,
          name: 'exact_rt_${webLinks ? 'web' : 'app'}_pkg',
          options: Options(plain: true, sourceShapeOnly: true, states: false, splitStyles: true, foldRepeats: true, webLinks: webLinks),
        );
        final rtComp = File('${modeDir.path}/lib/src/components.dart').readAsStringSync();
        final rtFirst = File('${modeDir.path}/lib/src/first.dart').readAsStringSync();
        expect(rtComp, isNot(contains('class HtmlCheckbox ')));
        expect(rtComp, isNot(contains('class HtmlRadio ')));
        expect(rtComp, isNot(contains('class HtmlDatePickerIcon ')));
        expect(File('${modeDir.path}/lib/src/form_controls.dart').existsSync(), isFalse);
        expect(File('${modeDir.path}/lib/src/html_request.dart').existsSync(), isFalse);
        expect(rtFirst, isNot(contains('HtmlRequestScope')));
        expect(rtFirst, isNot(contains('onRequest')));
        runPubAnalyzeAndTest(
          modeDir,
          'exact_rt_live_test.dart',
          '''
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:exact_rt_${webLinks ? 'web' : 'app'}_pkg/exact_rt_${webLinks ? 'web' : 'app'}_pkg.dart';

void main() {
  testWidgets('reserved runtime CSS class names promote safely', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(390, 1200)),
        child: Directionality(textDirection: TextDirection.ltr, child: SingleChildScrollView(child: First())),
      ),
    );
    expect(find.text('Cb 1'), findsOneWidget);
    expect(find.text('Rd 1'), findsOneWidget);
    expect(find.text('Dt 1'), findsOneWidget);
  });
}
''',
        );
      }

      // Track 1 x Track 3 integration: promoted HtmlDateField cards + direct HtmlDateField
      // must NOT emit an unused placeholders.dart import (from `icon:` named param) and must
      // share ONE consistent runtime (`form_controls.dart` in app mode, `html_request.dart` in web mode).
      for (final webLinks in [false, true]) {
        Map<String, dynamic> dateCard(String id, String title) => _el(
          'section',
          id: id,
          attrs: const {'class': 'date-card'},
          style: const {
            'display': 'flex',
            'flex-direction': 'column',
            'padding-top': '10px',
            'padding-bottom': '10px',
            'background-color': 'rgb(255, 255, 255)',
            'row-gap': '6px',
          },
          kids: [
            _el('span', id: '${id}_t', style: const {'display': 'block'}, text: const {'font-size': '14px', 'color': 'rgb(15, 23, 42)'}, kids: [title]),
            {
              'id': '${id}_d',
              'tag': 'input',
              'attrs': const {'type': 'date', 'value': '2026-01-15'},
              'control': const {'kind': 'date', 'value': '2026-01-15', 'disabled': false},
              'style': const {'display': 'block', 'width': '160px', 'height': '32px', 'font-size': '13px', 'line-height': '20px'},
              'text': const {'font-size': '13px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
            },
            _el('span', id: '${id}_s', style: const {'display': 'block'}, text: const {'font-size': '12px', 'color': 'rgb(100, 116, 139)'}, kids: const ['Scheduled']),
            _el('span', id: '${id}_z', style: const {'display': 'block'}, text: const {'font-size': '11px', 'color': 'rgb(148, 163, 184)'}, kids: const ['UTC']),
          ],
        );
        Page makeDatePage(String id, int idx, {bool withDirect = false}) => Page.fromJson(
          {
            'viewport': {'width': 390, 'height': 844},
            'fonts': const [],
            'root': _el(
              'body',
              id: '${id}_root',
              style: const {'display': 'flex', 'flex-direction': 'column', 'row-gap': '8px'},
              text: const {'font-size': '16px', 'color': 'rgb(15, 23, 42)'},
              kids: [
                _el('span', id: '${id}_hdr1', style: const {'display': 'block'}, text: const {'font-size': '16px', 'color': 'rgb(15, 23, 42)'}, kids: ['Page $idx']),
                _el('span', id: '${id}_hdr2', style: const {'display': 'block'}, text: const {'font-size': '16px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Schedule']),
                _el('span', id: '${id}_hdr3', style: const {'display': 'block'}, text: const {'font-size': '16px', 'color': 'rgb(15, 23, 42)'}, kids: const ['Overview']),
                dateCard('${id}_c1', 'Start $idx'),
                if (withDirect)
                  {
                    'id': '${id}_direct',
                    'tag': 'input',
                    'attrs': const {'type': 'date', 'value': '2026-02-14'},
                    'control': const {'kind': 'date', 'value': '2026-02-14', 'disabled': false},
                    'style': const {'display': 'block', 'width': '180px', 'height': '32px', 'font-size': '13px', 'line-height': '20px'},
                    'text': const {'font-size': '13px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
                  },
              ],
            ),
          },
          id: id,
        );
        final modeName = webLinks ? 'web' : 'app';
        final dateDir = Directory.systemTemp.createTempSync('h2f_t1_t3_date_${modeName}_');
        addTearDown(() => dateDir.deleteSync(recursive: true));
        writePackage(
          [makeDatePage('first', 1, withDirect: true), makeDatePage('second', 2)],
          dateDir.path,
          name: 'mixed_date_${modeName}_pkg',
          options: Options(
            factorInteractiveComponents: true,
            plain: true,
            sourceShapeOnly: true,
            states: false,
            splitStyles: true,
            foldRepeats: true,
            webLinks: webLinks,
          ),
        );
        final compSrc = File('${dateDir.path}/lib/src/components.dart').readAsStringSync();
        expect(compSrc, contains('class DateCard extends StatelessWidget'));
        expect(compSrc, contains('HtmlDateField('));
        expect(compSrc, isNot(contains("placeholders.dart';")));
        expect(File('${dateDir.path}/lib/src/placeholders.dart').existsSync(), isFalse);
        expect(compSrc, contains("import 'package:css_box/runtime.dart';"));
        expect(compSrc, isNot(contains("html_request.dart';")));
        expect(compSrc, isNot(contains("form_controls.dart';")));
        expect(File('${dateDir.path}/lib/src/form_controls.dart').existsSync(), isFalse);
        expect(File('${dateDir.path}/lib/src/html_request.dart').existsSync(), isFalse);
        runPubAnalyzeAndTest(
          dateDir,
          'mixed_date_live_test.dart',
          '''
import 'package:css_box/runtime.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixed_date_${modeName}_pkg/mixed_date_${modeName}_pkg.dart';

void main() {
  testWidgets('direct and promoted HtmlDateField share one runtime and pass strict analysis', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(390, 1200)),
        child: Directionality(textDirection: TextDirection.ltr, child: SingleChildScrollView(child: First())),
      ),
    );
    expect(find.byType(HtmlDateField), findsNWidgets(2));
    expect(find.text('Start 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
''',
        );
      }
    });
  });
}
