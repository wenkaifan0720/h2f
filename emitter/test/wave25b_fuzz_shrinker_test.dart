/// Wave 25B unit & integration tests for:
/// - `resolveFuzzSeed` / `deriveHarnessSeed` (`H2F_FUZZ_SEED` override & random seed logging)
/// - `shrinkNodeTree` / `shrinkPageJson` / `shrinkHtmlSections` (delta-debugging + style pruning + child hoisting)
/// - 3-text-scale (`1.0`, `1.3`, `1.5`) matrix & positive broken-control detection (`__control_row_overflow`, `__control_col_overflow`)
/// - Standalone CLI runner `dart run tool/fuzz_search.dart --seed 2501 --pages 4`
library;

import 'dart:convert';
import 'dart:io';

import 'package:h2f/h2f.dart';
import 'package:test/test.dart';

import 'fuzz_search_support.dart';

String get _flutter => Platform.environment['H2F_FLUTTER'] ?? 'flutter';

String get _dart => Platform.resolvedExecutable;

bool _treeHasStyleEntry(Object? node, String key, String value) {
  if (node is! Map) return false;
  final style = node['style'];
  if (style is Map && style[key] == value) return true;
  final children = node['children'];
  if (children is List) {
    for (final c in children) {
      if (_treeHasStyleEntry(c, key, value)) return true;
    }
  }
  return false;
}

bool _treeHasNodeId(Object? node, String id) {
  if (node is! Map) return false;
  if (node['id'] == id) return true;
  final children = node['children'];
  if (children is List) {
    for (final c in children) {
      if (_treeHasNodeId(c, id)) return true;
    }
  }
  return false;
}

Map<String, dynamic>? _findFirstStyleMap(Object? node) {
  if (node is! Map) return null;
  final style = node['style'];
  if (style is Map && style.isNotEmpty) return Map<String, dynamic>.from(style);
  final children = node['children'];
  if (children is List) {
    for (final c in children) {
      final found = _findFirstStyleMap(c);
      if (found != null) return found;
    }
  }
  return null;
}

Map<String, dynamic> _build20SectionIrTree({
  int failingSection = 13,
  String failingProp = 'grid-column',
  String failingVal = 'span 99',
}) {
  final sections = <Map<String, dynamic>>[];
  for (var i = 0; i < 20; i++) {
    final isTarget = i == failingSection;
    sections.add(<String, dynamic>{
      'id': 'sec_$i',
      'tag': 'section',
      'style': <String, dynamic>{'display': 'flex', 'padding-top': '8px'},
      'children': <dynamic>[
        <String, dynamic>{
          'id': 'hdr_$i',
          'tag': 'div',
          'style': <String, dynamic>{'color': 'rgb(15, 23, 42)', 'font-size': '14px'},
          'children': <dynamic>[
            <String, dynamic>{'text': 'Header $i'},
          ],
        },
        <String, dynamic>{
          'id': 'leaf_$i',
          'tag': 'div',
          'style': <String, dynamic>{
            'padding-top': '10px',
            'padding-bottom': '10px',
            'margin-left': '4px',
            'background-color': 'rgb(255, 255, 255)',
            if (isTarget) failingProp: failingVal,
            'opacity': '0.95',
            'border-top-left-radius': '8px',
            'letter-spacing': '0.5px',
            'z-index': '2',
            'cursor': 'pointer',
          },
          'children': <dynamic>[
            <String, dynamic>{'text': 'Body $i'},
          ],
        },
      ],
    });
  }
  return <String, dynamic>{
    'id': 'root_body',
    'tag': 'body',
    'style': <String, dynamic>{'display': 'flex', 'flex-direction': 'column'},
    'children': sections,
  };
}

String _build20SectionHtml({int failingSection = 14, String failingDecl = 'grid-column: span 99'}) {
  final sections = StringBuffer();
  for (var i = 0; i < 20; i++) {
    final styleDecls = <String>[
      'padding: 10px',
      'margin: 4px',
      'background: #ffffff',
      'opacity: 0.95',
      if (i == failingSection) failingDecl,
      'border-radius: 8px',
      'letter-spacing: 0.5px',
      'z-index: 2',
      'cursor: pointer',
    ].join('; ');
    sections.writeln('''
  <section id="sec_$i" class="card">
    <div id="hdr_$i">Header $i</div>
    <div id="leaf_$i" style="$styleDecls">Body $i</div>
  </section>''');
  }

  return '''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<style>
.unused-a { color: red; padding: 4px; }
.card { background: #fff; border: 1px solid #ccc; }
.unused-b { margin: 8px; }
</style>
</head>
<body>
<main class="stack">
$sections</main>
</body>
</html>
''';
}

void main() {
  group('Seed resolution & derivation', () {
    test('returns defaultSeed unchanged when env var is unset or empty', () {
      final logs = <String>[];
      expect(resolveFuzzSeed(0x14A0004, environment: const {}, harnessTag: 'h4', log: logs.add), 0x14A0004);
      expect(
        resolveFuzzSeed(0x19A006D, environment: const {'H2F_FUZZ_SEED': '   '}, harnessTag: 'h6_d', log: logs.add),
        0x19A006D,
      );
      expect(logs, isEmpty);
    });

    test('parses decimal and 0x hex overrides and mixes per harnessTag', () {
      final logs = <String>[];
      expect(resolveFuzzSeed(1, environment: const {'H2F_FUZZ_SEED': '42'}, log: logs.add), 42);
      expect(resolveFuzzSeed(1, environment: const {'H2F_FUZZ_SEED': '0x14A0004'}, log: logs.add), 0x14A0004);
      expect(resolveFuzzSeed(1, environment: const {'H2F_FUZZ_SEED': '0X19a006d'}, log: logs.add), 0x19A006D);

      final sA = resolveFuzzSeed(1, environment: const {'H2F_FUZZ_SEED': '42'}, harnessTag: 'h6_d', log: logs.add);
      final sB = resolveFuzzSeed(1, environment: const {'H2F_FUZZ_SEED': '42'}, harnessTag: 'h6_e', log: logs.add);
      final sA2 = resolveFuzzSeed(1, environment: const {'H2F_FUZZ_SEED': '42'}, harnessTag: 'h6_d', log: logs.add);
      expect(sA, equals(sA2));
      expect(sA, isNot(equals(sB)));
      expect(sA, equals(deriveHarnessSeed(42, 'h6_d')));
      expect(sB, equals(deriveHarnessSeed(42, 'h6_e')));
      expect(sA, greaterThan(0));
      expect(sA, lessThanOrEqualTo(0x7FFFFFFF));
    });

    test('random mode derives fresh non-negative 31-bit seeds and logs repro command', () {
      final logs = <String>[];
      final seen = <int>{};
      for (var i = 0; i < 6; i++) {
        final s = resolveFuzzSeed(
          0x1234,
          environment: const {'H2F_FUZZ_SEED': 'random'},
          harnessTag: 'h6_overflow',
          log: logs.add,
        );
        expect(s, greaterThan(0));
        expect(s, lessThanOrEqualTo(0x7FFFFFFF));
        seen.add(s);
      }
      expect(seen.length, greaterThanOrEqualTo(5));
      expect(logs.every((l) => l.contains('reproduce with H2F_FUZZ_SEED=')), isTrue);
    });

    test('rejects invalid seed values loudly', () {
      expect(
        () => resolveFuzzSeed(1, environment: const {'H2F_FUZZ_SEED': 'not_a_seed'}, log: (_) {}),
        throwsFormatException,
      );
      expect(() => resolveFuzzSeed(1, environment: const {'H2F_FUZZ_SEED': '-5'}, log: (_) {}), throwsFormatException);
    });
  });

  group('Automatic minimal shrinker (IR Node trees & HTML sections)', () {
    test('shrinkNodeTree reduces a 20-section/61-node tree + 8 irrelevant styles to <= 2 nodes and 1 property in < 50 steps', () {
      final tree = _build20SectionIrTree();
      expect(countNodeTreeElements(tree), 61); // 1 root + 20 sections + 40 children

      // Case 1: Predicate does not require <body> wrapper -> hoists down to 1 node!
      final hoisted = shrinkNodeTree(tree, (cand) => _treeHasStyleEntry(cand, 'grid-column', 'span 99'));
      expect(hoisted.originalSize, 61);
      expect(hoisted.shrunkSize, 1);
      expect(hoisted.steps, lessThan(50));
      expect(hoisted.minimalValue['id'], 'leaf_13');
      expect((hoisted.minimalValue['style'] as Map).keys.toList(), ['grid-column']);
      expect((hoisted.minimalValue['style'] as Map)['grid-column'], 'span 99');

      // Case 2: Predicate requires root tag == 'body' -> reduces to 2 nodes (body -> leaf_13) with 1 property!
      final withRoot = shrinkNodeTree(
        tree,
        (cand) => cand['tag'] == 'body' && _treeHasStyleEntry(cand, 'grid-column', 'span 99'),
      );
      expect(withRoot.originalSize, 61);
      expect(withRoot.shrunkSize, 2);
      expect(withRoot.steps, lessThan(50));
      expect(withRoot.minimalValue['tag'], 'body');
      expect((withRoot.minimalValue['style'] as Map), isEmpty);
      final survivingStyle = _findFirstStyleMap(withRoot.minimalValue);
      expect(survivingStyle, {'grid-column': 'span 99'});
    });

    test('shrinkNodeTree ddmin isolates 2-element pairwise interactions across 20 sections', () {
      final tree = _build20SectionIrTree();
      final res = shrinkNodeTree(tree, (cand) => _treeHasNodeId(cand, 'leaf_3') && _treeHasNodeId(cand, 'leaf_17'));
      expect(res.shrunkSize, 3); // body + leaf_3 + leaf_17 (both intermediate sections hoisted!)
      expect(_treeHasNodeId(res.minimalValue, 'leaf_3'), isTrue);
      expect(_treeHasNodeId(res.minimalValue, 'leaf_17'), isTrue);
      expect(_treeHasNodeId(res.minimalValue, 'leaf_0'), isFalse);
      expect(_treeHasNodeId(res.minimalValue, 'leaf_10'), isFalse);
    });

    test('shrinkNodeTree enforces step budget and handles non-failing trees cleanly', () {
      final tree = _build20SectionIrTree();
      final capped = shrinkNodeTree(tree, (cand) => _treeHasStyleEntry(cand, 'grid-column', 'span 99'), maxSteps: 5);
      expect(capped.steps, lessThanOrEqualTo(5));
      expect(capped.budgetExhausted, isTrue);

      final nonFailing = shrinkNodeTree(tree, (_) => false);
      expect(nonFailing.steps, 1);
      expect(nonFailing.shrunkSize, nonFailing.originalSize);
    });

    test('shrinkPageJson prunes dangling stateIndex, openers, and closers IDs', () {
      final pageJson = <String, dynamic>{
        'format': 'h2f.page/2',
        'viewport': <String, dynamic>{'width': 390, 'height': 844},
        'stateIndex': <String, dynamic>{
          'leaf_0:hover': <String>['leaf_0'],
          'leaf_13:hover': <String>['leaf_13'],
        },
        'openers': <String, dynamic>{
          'sec_1:open': <String>['hdr_1'],
          'leaf_13:open': <String>['leaf_13'],
        },
        'closers': <String, dynamic>{
          'sec_2:open': <String>['hdr_2'],
        },
        'root': _build20SectionIrTree(),
      };

      final res = shrinkPageJson(pageJson, (cand) => _treeHasStyleEntry(cand['root'], 'grid-column', 'span 99'));
      expect(res.shrunkSize, 1);
      expect(res.minimalValue['stateIndex'], {
        'leaf_13:hover': ['leaf_13'],
      });
      expect(res.minimalValue['openers'], {
        'leaf_13:open': ['leaf_13'],
      });
      expect(res.minimalValue['closers'], isEmpty);
    });

    test('shrinkHtmlSections reduces a 20-section/61-element HTML page + 8 irrelevant styles to <= 2 elements in < 50 steps', () {
      final html = _build20SectionHtml();
      expect(countHtmlElements(html), 61); // main + 20 sections + 40 divs

      final res = shrinkHtmlSections(html, (cand) => cand.contains('grid-column: span 99'));
      expect(res.originalSize, 61);
      expect(res.shrunkSize, lessThanOrEqualTo(2));
      expect(res.steps, lessThan(50));
      expect(res.minimalValue, contains('grid-column: span 99'));
      expect(res.minimalValue, isNot(contains('padding: 10px')));
      expect(res.minimalValue, isNot(contains('margin: 4px')));
      expect(res.minimalValue, isNot(contains('opacity: 0.95')));
      expect(res.minimalValue, isNot(contains('border-radius: 8px')));
      expect(res.minimalValue, isNot(contains('letter-spacing: 0.5px')));
      expect(res.minimalValue, isNot(contains('z-index: 2')));
      expect(res.minimalValue, isNot(contains('cursor: pointer')));
      expect(res.minimalValue, isNot(contains('sec_0')));
      expect(res.minimalValue, isNot(contains('.unused-a')));
    });

    test('runWithIrShrinkOnFailure reports seed and minimal IR repro when action throws', () {
      final tmp = Directory.systemTemp.createTempSync('h2f_w25b_irfail_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final pageDir = Directory('${tmp.path}/ir/bad_page')..createSync(recursive: true);
      final badIr = <String, dynamic>{
        'format': 'h2f.page/2',
        'viewport': <String, dynamic>{'width': 390, 'height': 844},
        'fonts': const <Object>[],
        'root': <String, dynamic>{
          'id': 'b',
          'tag': 'body',
          'style': <String, dynamic>{'display': 'block'},
          'children': <dynamic>[
            for (var i = 0; i < 6; i++)
              <String, dynamic>{
                'id': 'n_$i',
                'tag': 'div',
                'style': <String, dynamic>{'display': 'block', 'padding-top': '4px'},
                if (i == 4)
                  'ranges': <dynamic>[
                    <String, dynamic>{'min': 'not_a_number', 'style': <String, dynamic>{}},
                  ],
              },
          ],
        },
      };
      File('${pageDir.path}/page.json').writeAsStringSync(jsonEncode(badIr));

      expect(
        () => runWithIrShrinkOnFailure<void>(
          harnessName: 'UnitHarness',
          seed: 998877,
          pageIds: const ['bad_page'],
          irDir: '${tmp.path}/ir',
          options: const Options(plain: true, verifyIr: true),
          action: () => throw StateError('synthetic emit failure'),
        ),
        throwsA(
          isA<StateError>()
              .having((e) => e.message, 'message', contains('seed=998877'))
              .having((e) => e.message, 'message', contains('H2F_FUZZ_SEED=998877'))
              .having((e) => e.message, 'message', contains('synthetic emit failure'))
              .having((e) => e.message, 'message', contains('Minimal IR repro for page "bad_page" (7 -> 1 nodes'))
              .having((e) => e.message, 'message', contains('"id": "n_4"')),
        ),
      );
    });
  });

  group('3-Text-Scale Matrix & Positive Broken-Control Detection', () {
    test('defaultFuzzTextScales covers 1.0x, 1.3x, 1.5x and builds full viewport x scale matrix', () {
      expect(defaultFuzzTextScales, const [1.0, 1.3, 1.5]);
      final matrix = buildViewportScaleMatrix(viewports: const [(320, 568), (390, 844), (820, 900)]);
      expect(matrix, hasLength(9));
      for (final scale in const [1.0, 1.3, 1.5]) {
        expect(matrix.where((c) => c.$3 == scale), hasLength(3));
      }
    });

    test('live overflow harness catches both __control_row_overflow and __control_col_overflow at 1.0x/1.3x/1.5x and flags real screen overflows', () async {
      final tmp = Directory.systemTemp.createTempSync('h2f_w25b_controls_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final cleanPage = Page.fromJson(
        <String, dynamic>{
          'format': 'h2f.page/2',
          'viewport': <String, dynamic>{'width': 390, 'height': 844},
          'fonts': const <Object>[],
          'root': <String, dynamic>{
            'id': 'b',
            'tag': 'body',
            'style': <String, dynamic>{'display': 'flex', 'flex-direction': 'column', 'padding-top': '8px'},
            'children': <dynamic>[
              <String, dynamic>{
                'id': 't',
                'tag': 'p',
                'style': <String, dynamic>{'display': 'block'},
                'text': <String, dynamic>{'font-size': '14px', 'line-height': '20px', 'color': 'rgb(15, 23, 42)'},
                'children': <dynamic>[
                  <String, dynamic>{'text': 'Clean screen'},
                ],
              },
            ],
          },
        },
        id: 'clean_page',
        resources: const PageResources(fonts: []),
      );

      final pkgDir = Directory('${tmp.path}/ctrl_pkg')..createSync(recursive: true);
      final converted = writePackage(
        [cleanPage],
        pkgDir.path,
        name: 'ctrl_pkg',
        options: const Options(plain: true, verifyIr: true),
      );
      final screenClass = converted.emitted.emitters.single.screenClass;

      final configs = buildViewportScaleMatrix(
        viewports: const [(320, 568), (390, 844)],
        scales: defaultFuzzTextScales,
      );

      // 1. Passing test: both broken controls caught at all 6 (width, height, scale) configs + clean screen passes.
      final passTest = File('${pkgDir.path}/test/pass_controls_test.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          generateLiveOverflowTestSource(
            harnessName: 'w25b_pass',
            packageName: 'ctrl_pkg',
            screenClassesById: {'clean_page': screenClass},
            configs: configs,
            seedLabel: 'seed=2501',
          ),
        );

      // 2. Failing test: inject a broken screen widget to prove real overflows produce parseable FUZZ_FAIL output.
      final failSource =
          generateLiveOverflowTestSource(
            harnessName: 'w25b_fail',
            packageName: 'ctrl_pkg',
            screenClassesById: {'clean_page': screenClass},
            configs: const [(320, 568, 1.5)],
            seedLabel: 'seed=2501',
          ).replaceFirst(
            "    'clean_page': () => const $screenClass(),",
            "    'clean_page': () => const $screenClass(),\n"
                "    'broken_screen': _controlRowOverflow,",
          );
      final failTest = File('${pkgDir.path}/test/fail_detect_test.dart')..writeAsStringSync(failSource);

      var pub = await Process.run(_flutter, ['pub', 'get', '--offline'], workingDirectory: pkgDir.path);
      if (pub.exitCode != 0) {
        pub = await Process.run(_flutter, ['pub', 'get'], workingDirectory: pkgDir.path);
      }
      expect(pub.exitCode, 0, reason: 'flutter pub get failed:\n${pub.stdout}\n${pub.stderr}');

      final passRun = await Process.run(_flutter, ['test', '--no-pub', passTest.path], workingDirectory: pkgDir.path);
      expect(passRun.exitCode, 0, reason: 'positive control harness failed:\n${passRun.stdout}\n${passRun.stderr}');

      final failRun = await Process.run(_flutter, ['test', '--no-pub', failTest.path], workingDirectory: pkgDir.path);
      expect(failRun.exitCode, isNot(0), reason: 'broken screen should have been caught by live overflow harness');
      final parsed = parseLiveOverflowFailures('${failRun.stdout}\n${failRun.stderr}');
      expect(parsed, isNotEmpty);
      expect(parsed.first.screenId, 'broken_screen');
      expect(parsed.first.width, 320);
      expect(parsed.first.scale, 1.5);
      expect(parsed.first.message.toLowerCase(), contains('overflowed'));
    }, timeout: const Timeout(Duration(minutes: 4)));
  });

  group('CLI fuzz_search runner', () {
    test('dart run tool/fuzz_search.dart --seed 2501 --pages 4 exits 0', () async {
      final res = await Process.run(_dart, [
        'run',
        'tool/fuzz_search.dart',
        '--seed',
        '2501',
        '--pages',
        '4',
      ], workingDirectory: Directory.current.path);
      expect(
        res.exitCode,
        0,
        reason: 'fuzz_search CLI failed (${res.exitCode}):\nstdout:\n${res.stdout}\nstderr:\n${res.stderr}',
      );
      expect('${res.stdout}', contains('PASS: seed=2501'));
      expect('${res.stdout}', contains('verifyIr=ok'));
      expect('${res.stdout}', contains('analyze=ok'));
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}
