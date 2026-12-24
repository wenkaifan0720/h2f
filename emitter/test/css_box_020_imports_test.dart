/// css_box 0.2 splits its widgets over two libraries. Every file h2f writes
/// imports `css_box.dart` and `legacy.dart` each only when it names one of that
/// library's symbols, so no output has an unused or a missing import.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:h2f/h2f.dart';
import 'package:h2f/src/defaults.dart' show cssBoxImportsFor, stripDartStringsAndComments;
import 'package:h2f/src/pipeline/pipeline.dart';
import 'package:test/test.dart';

const _core = "import 'package:css_box/css_box.dart';";
const _legacy = "import 'package:css_box/legacy.dart';";

final _flutter347 = Platform.environment['H2F_FLUTTER'] ?? 'flutter';

const _textStyle = {
  'font-family': 'Inter',
  'font-size': '14px',
  'line-height': '20px',
  'color': 'rgb(20, 20, 20)',
};

Map<String, Object?> _el(
  String id,
  Map<String, String> style, {
  String tag = 'div',
  Map<String, String>? attrs,
  Map<String, String>? text,
  List<Object> kids = const [],
}) => {
  'id': id,
  'tag': tag,
  'attrs': ?attrs,
  'style': {'display': 'block', ...style},
  'text': ?text,
  'children': [
    for (final k in kids) k is String ? {'text': k} : k,
  ],
};

Map<String, Object?> _p(String id, String text) => _el(id, {}, tag: 'p', text: _textStyle, kids: [text]);

Page _page(String id, List<Object> kids, {List<Map<String, Object?>> fonts = const []}) => Page.fromJson({
  'viewport': {'width': 390, 'height': 844},
  if (fonts.isNotEmpty) 'fonts': fonts,
  'root': _el('body', {}, tag: 'body', kids: kids),
}, id: id);

/// A wrapping flex line and a grid: css_box's core only.
List<Object> _responsive() => [
  _el('bar', {'display': 'flex', 'flex-wrap': 'wrap', 'column-gap': '12px'}, tag: 'nav', kids: [
    _el('overview', {'flex-grow': '2', 'flex-basis': '0px', 'padding-left': '8px'}, kids: [_p('ot', 'Overview')]),
    _el('settings', {'flex-shrink': '3', 'width': '220px'}, kids: [_p('st', 'Settings')]),
  ]),
  _el('grid', {'display': 'grid', 'grid-template-columns': 'repeat(auto-fit, minmax(160px, 1fr))'}, tag: 'section', kids: [
    for (var i = 0; i < 3; i++)
      _el('cell$i', {'grid-column-start': i == 0 ? 'span 2' : 'auto'}, kids: [_p('ct$i', 'Cell $i')]),
  ]),
];

/// Two floated boxes and no text beside them: legacy only.
List<Object> _floatedBoxes() => [
  _el('shelf', {'display': 'flow-root'}, kids: [
    _el('left', {'float': 'left', 'width': '120px', 'height': '60px', 'background-color': 'rgb(237, 241, 248)'}),
    _el('right', {'float': 'right', 'width': '80px', 'height': '60px', 'background-color': 'rgb(20, 90, 200)'}),
  ]),
];

/// A paragraph with a padded inline box, set round a float: `FloatText` and
/// `InlineFrameSpan` from legacy, `edgeSpan` from the core.
List<Object> _floatedStory() => [
  _el('story', {'display': 'flow-root'}, tag: 'article', attrs: {'class': 'story'}, kids: [
    _el(
      'quote',
      {'float': 'left', 'width': '120px', 'margin-right': '16px', 'background-color': 'rgb(237, 241, 248)'},
      tag: 'aside',
      kids: [_p('qt', 'Quote')],
    ),
    _el('copy', {}, tag: 'p', text: _textStyle, kids: [
      'Copy that runs round the box with ',
      _el(
        'mark',
        {
          'display': 'inline',
          'background-color': 'rgb(254, 240, 138)',
          'padding-left': '4px',
          'padding-right': '4px',
        },
        tag: 'span',
        text: _textStyle,
        kids: ['a highlight'],
      ),
      ' in it, over a few lines of text.',
    ]),
  ]),
];

/// `column-count: 2` over blocks that do not break: legacy only.
List<Object> _columns() => [
  _el('columns', {'column-count': '2', 'column-gap': '20px'}, kids: [
    for (var i = 0; i < 4; i++)
      _el('piece$i', {'break-inside': 'avoid', 'margin-bottom': '8px'}, kids: [_p('pt$i', 'Piece $i')]),
  ]),
];

List<Object> _painted() => [
  _el(
    'hero',
    {'background-color': 'rgb(10, 20, 30)', 'padding-top': '12px', 'padding-left': '12px'},
    kids: [_p('ht', 'Painted')],
  ),
];

/// Text that only spells css_box names.
List<Object> _stock() => [_p('only', 'Sticky Tracks, FloatFlow and MultiColumn')];

/// The smallest SFNT with metrics: `head` and `hhea`.
File _font(Directory dir) {
  const headOff = 44, hheaOff = 100;
  final b = ByteData(hheaOff + 36)
    ..setUint32(0, 0x00010000)
    ..setUint16(4, 2)
    ..setUint32(12, 0x68656164)
    ..setUint32(20, headOff)
    ..setUint32(24, 54)
    ..setUint32(28, 0x68686561)
    ..setUint32(36, hheaOff)
    ..setUint32(40, 36)
    ..setUint16(headOff + 18, 1000)
    ..setInt16(hheaOff + 4, 920)
    ..setInt16(hheaOff + 6, -240);
  return File('${dir.path}/Metric.ttf')..writeAsBytesSync(b.buffer.asUint8List());
}

List<String> _imports(String code) => [
  for (final line in code.split('\n'))
    if (line.startsWith('import ') && line.contains('package:css_box/')) line,
];

/// The names a library's own code uses, its imports, strings and comments aside.
Set<String> _names(String code) => {
  for (final m in RegExp(r'(?<![.\w])[A-Za-z]\w*').allMatches(stripDartStringsAndComments(code))) m[0]!,
};

/// The Dart libraries under [dir] by path, each with the text of its parts.
Map<String, String> _libraries(Directory dir) {
  final files = {
    for (final f in dir.listSync(recursive: true).whereType<File>())
      if (f.path.endsWith('.dart')) f.path.substring(dir.path.length + 1).replaceAll(r'\', '/'): f.readAsStringSync(),
  };
  return {
    for (final MapEntry(key: path, value: code) in files.entries)
      if (!RegExp(r'^part of ', multiLine: true).hasMatch(code))
        path: [
          code,
          for (final m in RegExp(r"^part '([^']+)';", multiLine: true).allMatches(code))
            files[Uri.parse(path).resolve(m[1]!).path]!,
        ].join('\n'),
  };
}

/// Emits [pages] and checks each library imports what it names and no more.
Map<String, String> _emit(List<Page> pages, Options options) {
  final dir = Directory.systemTemp.createTempSync('h2f_css_box_020_');
  addTearDown(() => dir.deleteSync(recursive: true));
  emitPages(pages, dir.path, options);
  final libraries = _libraries(dir);
  for (final MapEntry(key: path, value: code) in libraries.entries) {
    final names = _names(code);
    expect(_imports(code), [
      if (names.any(cssBoxCoreNames.contains)) _core,
      if (names.any(cssBoxLegacyNames.contains)) _legacy,
    ], reason: path);
  }
  return libraries;
}

void main() {
  group('css_box name sets', () {
    test('legacy.dart has the 12 symbols that left css_box.dart, and the sets do not overlap', () {
      expect(cssBoxLegacyNames, {
        'DocumentExtent',
        'FloatClear',
        'FloatFlow',
        'FloatSide',
        'FloatSlot',
        'FloatText',
        'FloatWidth',
        'InlineFrameSpan',
        'MultiColumn',
        'SnappedBackground',
        'SnappedClipRRect',
        'SnappedPicture',
      });
      expect(cssBoxCoreNames, hasLength(73));
      expect(cssBoxCoreNames, containsAll(const ['CssBackdropFilter', 'LayeredDecoration']));
      expect(cssBoxCoreNames.intersection(cssBoxLegacyNames), isEmpty);
      expect(cssBoxNames, {...cssBoxCoreNames, ...cssBoxLegacyNames});
    });

    test('cssBoxImportsFor gives neither, either or both imports, css_box.dart first', () {
      expect(cssBoxImportsFor('Column(children: [Text(title)])'), isEmpty);
      expect(cssBoxImportsFor('FlexLine(children: [])'), [_core]);
      expect(cssBoxImportsFor('CssBackdropFilter(sigma: 12, child: a)'), [_core]);
      expect(cssBoxImportsFor('DecoratedBox(decoration: LayeredDecoration([]))'), [_core]);
      expect(cssBoxImportsFor('MultiColumn(children: [])'), [_legacy]);
      expect(cssBoxImportsFor('FloatFlow(children: [LineBox(child: a)])'), [_core, _legacy]);
    });

    test('cssBoxImportsFor skips strings, comments, members and longer names', () {
      expect(cssBoxImportsFor("Text('FloatFlow and Tracks') // SnappedBackground, Inset"), isEmpty);
      expect(cssBoxImportsFor('/* FlexLine */ styles.Sticky, theme.MultiColumn'), isEmpty);
      expect(cssBoxImportsFor('MyFlexLine(), FloatFlowCard()'), isEmpty);
    });
  });

  group('screens', () {
    for (final splitStyles in [false, true]) {
      final options = Options(splitStyles: splitStyles);
      final how = splitStyles ? 'split styles' : 'one file';

      test('a responsive page imports css_box.dart only ($how)', () {
        final libs = _emit([_page('home', _responsive())], options);
        expect(libs['home.dart'], allOf(contains('FlexLine('), contains('Tracks(')));
        expect(_imports(libs['home.dart']!), [_core]);
        expect(libs.values.expand(_imports), isNot(contains(_legacy)));
      });

      test('float: left alone imports legacy.dart only ($how)', () {
        final libs = _emit([_page('shelf', _floatedBoxes())], options);
        expect(libs['shelf.dart'], contains('FloatFlow('));
        expect(_imports(libs['shelf.dart']!), [_legacy]);
      });

      test('column-count: 2 imports legacy.dart only ($how)', () {
        final libs = _emit([_page('news', _columns())], options);
        expect(libs['news.dart'], contains('MultiColumn('));
        expect(_imports(libs['news.dart']!), [_legacy]);
      });

      test('text round a float imports both, in order ($how)', () {
        final libs = _emit([_page('story', _floatedStory())], options);
        expect(libs['story.dart'], allOf(contains('FloatText('), contains('InlineFrameSpan('), contains('edgeSpan(')));
        expect(_imports(libs['story.dart']!), [_core, _legacy]);
      });

      test('text that spells css_box names imports neither ($how)', () {
        final libs = _emit([_page('stock', _stock())], options);
        expect(libs.values.expand(_imports), isEmpty);
      });
    }

    test('referenceOnly imports legacy.dart for SnappedBackground', () {
      final libs = _emit([_page('hero', _painted())], const Options(referenceOnly: true));
      expect(libs['hero.dart'], contains('SnappedBackground('));
      expect(_imports(libs['hero.dart']!), [_core, _legacy]);
    });
  });

  test('split sections: the screen imports for its parts, which import nothing', () {
    final dir = Directory.systemTemp.createTempSync('h2f_css_box_020_parts_');
    addTearDown(() => dir.deleteSync(recursive: true));
    Map<String, Object?> news(int i) => _el(
      'news$i',
      {'column-count': '2', 'column-gap': '20px'},
      tag: 'section',
      attrs: {'class': 'news'},
      kids: [
        for (var j = 0; j < 2; j++)
          _el('n$i$j', {'break-inside': 'avoid', 'margin-bottom': '8px'}, kids: [_p('nt$i$j', 'Piece $i $j')]),
      ],
    );
    Map<String, Object?> shelf(int i) => _el(
      'shelf$i',
      {'display': 'flow-root'},
      tag: 'article',
      attrs: {'class': 'shelf'},
      kids: [
        _el('cover$i', {'float': 'left', 'width': '120px', 'height': '60px', 'background-color': 'rgb(9, 9, 9)'}),
        _p('caption$i', 'Shelf $i'),
      ],
    );
    final emitted = emitPages(
      [
        _page('long', [news(0), news(1), shelf(0), shelf(1)]),
      ],
      dir.path,
      const Options(splitStyles: true, splitSections: true),
    );
    final parts = emitted.emitters.single.partFiles.values.join('\n');
    final entry = File('${dir.path}/${emitted.emitters.single.relativePath}').readAsStringSync();
    expect(parts, allOf(contains('MultiColumn('), contains('FloatFlow(')));
    expect(_imports(parts), isEmpty);
    expect(_names(entry).intersection(cssBoxNames), isEmpty);
    expect(_imports(entry), [_legacy]);
  });

  group('shared files', () {
    test('components.dart imports for the components, not the screens', () {
      final libs = _emit(
        [
          _page('one', [..._floatedStory(), ..._responsive()]),
          _page('two', _floatedStory()),
        ],
        const Options(splitStyles: true),
      );
      expect(_imports(libs['components.dart']!), [_core, _legacy]);
      expect(_imports(libs['one.dart']!), [_core]);
      expect(_imports(libs['two.dart']!), isEmpty);
    });

    test('components.dart imports legacy.dart alone for a shared float', () {
      final shelf = [
        _el('shelf', {'display': 'flow-root'}, tag: 'article', attrs: {'class': 'shelf'}, kids: [
          _el('cover', {'float': 'left', 'width': '120px', 'height': '60px', 'background-color': 'rgb(9, 9, 9)'}),
          _p('caption', 'Shelf'),
        ]),
      ];
      final libs = _emit([_page('one', shelf), _page('two', shelf)], const Options(splitStyles: true));
      expect(_imports(libs['components.dart']!), [_legacy]);
    });

    test('a page and shared styles import css_box.dart for InlineFont only', () {
      const options = Options(referenceOnly: true, splitStyles: true);
      final one = _emit([_page('hero', _painted())], options);
      expect(one['hero_styles.dart'], contains('InlineFont('));
      expect(_imports(one['hero_styles.dart']!), [_core]);

      final two = _emit([_page('hero', _painted()), _page('news', _columns())], options);
      expect(two['shared_styles.dart'], contains('InlineFont('));
      expect(_imports(two['shared_styles.dart']!), [_core]);
    });

    test('tokens.dart imports css_box.dart for FaceMetrics only', () {
      final dir = Directory.systemTemp.createTempSync('h2f_css_box_020_font_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final fonts = [
        {'family': 'Inter', 'file': _font(dir).path, 'weight': '400', 'style': 'normal'},
      ];
      final libs = _emit(
        [_page('hero', _painted(), fonts: fonts)],
        const Options(referenceOnly: true, sourceShapeOnly: false),
      );
      expect(libs['tokens.dart'], contains('FaceMetrics('));
      expect(_imports(libs['tokens.dart']!), [_core]);

      final stock = _emit([_page('stock', _stock())], const Options());
      expect(_imports(stock['tokens.dart']!), isEmpty);
    });
  });

  group('stage 8 printer', () {
    late StructuredProgram base;

    setUpAll(() {
      final dir = Directory.systemTemp.createTempSync('h2f_css_box_020_stage8_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final html = File('${dir.path}/label.html')..writeAsStringSync('<!doctype html><body>Label</body>');
      final cli = Directory('../reader/src/stage2/cli.ts').absolute.path;
      final r = Process.runSync('bun', [cli, html.path, '-o', dir.path]);
      if (r.exitCode != 0) fail('Stage 2 CLI failed (${r.exitCode}): ${r.stderr}');
      base = runPipelineFromStage2(
        Stage2Document.readFiles('${dir.path}/styled-source.json', '${dir.path}/defaults.json'),
        screenStem: 'label',
        packageName: 'label_pkg',
      ).structuredProgram;
    });

    PrintedPackage print(IrNode root) => Stage8Printer.printPackage(
      StructuredProgram(
        root: root,
        simplifyResult: base.simplifyResult,
        screenClassName: base.screenClassName,
        screenFileStem: base.screenFileStem,
        tokens: const [],
        sections: const [],
        repeatWitnesses: const [],
        authoredIdentifiers: base.authoredIdentifiers,
        sourceOracle: base.sourceOracle,
        expansionOracle: base.expansionOracle,
        lintCounts: base.lintCounts,
      ),
      packageName: 'label_pkg',
    );

    test('imports what the printed tree names', () {
      final at = base.root.provenance;
      final leaf = SizedBoxIr(provenance: at, width: 24, height: 24);
      final line = FlexLineIr(provenance: at, direction: 'vertical', items: [leaf]);
      SnappedBackgroundIr painted(IrNode child) =>
          SnappedBackgroundIr(provenance: at, color: const LiteralColor(0xFF102030), child: child);
      List<String> imports(IrNode root) => _imports(print(root).files['lib/src/label.dart']!);

      expect(imports(leaf), isEmpty);
      // An empty provisional node counts as css_box but prints a SizedBox.
      expect(imports(ProvisionalIr(provenance: at, reason: 'open row', items: const [])), isEmpty);
      expect(imports(line), [_core]);
      expect(imports(DocumentExtentIr(provenance: at, child: painted(leaf))), [_legacy]);
      expect(imports(DocumentExtentIr(provenance: at, child: painted(line))), [_core, _legacy]);
    });

    test('depends on css_box ^0.2.5', () {
      expect(print(base.root).files['pubspec.yaml'], contains('  css_box: ^0.2.5\n'));
    });
  });

  test('writePackage depends on css_box ^0.2.5, for legacy.dart alone too, and passes flutter analyze', () {
    expect(cssBoxVersion, '^0.2.5');
    final tmp = Directory.systemTemp.createTempSync('h2f_css_box_020_live_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final legacyOnly = '${tmp.path}/legacy_only';
    writePackage([_page('news', _columns())], legacyOnly, name: 'legacy_only');
    expect(File('$legacyOnly/pubspec.yaml').readAsStringSync(), contains('  css_box: ^0.2.5\n'));

    final stock = '${tmp.path}/stock';
    writePackage([_page('stock', _stock())], stock, name: 'stock_only');
    expect(File('$stock/pubspec.yaml').readAsStringSync(), isNot(contains('css_box')));

    List<Page> pages() => [
      _page('home', _responsive()),
      _page('shelf', _floatedBoxes()),
      _page('news', _columns()),
      _page('story', _floatedStory()),
      _page('hero', _painted()),
      _page('stock', _stock()),
    ];
    final cases = {
      legacyOnly: null,
      '${tmp.path}/plain': const Options(splitStyles: true, splitSections: true),
      '${tmp.path}/reference': const Options(referenceOnly: true),
    };
    for (final MapEntry(key: out, value: options) in cases.entries) {
      if (options != null) writePackage(pages(), out, name: out.split('/').last, options: options);
      final get = Process.runSync(_flutter347, ['pub', 'get'], workingDirectory: out);
      expect(get.exitCode, 0, reason: 'flutter pub get in $out:\n${get.stdout}\n${get.stderr}');
      final analyze = Process.runSync(_flutter347, [
        'analyze',
        '--no-pub',
        '--fatal-infos',
        '--fatal-warnings',
      ], workingDirectory: out);
      expect(analyze.exitCode, 0, reason: 'flutter analyze in $out:\n${analyze.stdout}\n${analyze.stderr}');
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
