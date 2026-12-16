import 'dart:convert';
import 'dart:io';

import 'package:h2f/src/pipeline/pipeline.dart';
import 'package:test/test.dart';

final _flutter347 = Platform.environment['H2F_FLUTTER'] ?? 'flutter';
final _dart347 = Platform.environment['H2F_DART'] ?? 'dart';

/// Run Stages 1-2 via `bun h2f/reader/src/stage2/cli.ts` and return the parsed `Stage2Document`.
Stage2Document _runStage2(String htmlContent, Directory tmp, {String fileName = 'thread.html'}) {
  final htmlFile = File('${tmp.path}/$fileName')..writeAsStringSync(htmlContent);
  final s2Dir = Directory('${tmp.path}/stage2_${fileName.replaceAll('.', '_')}')..createSync(recursive: true);
  final readerCli = Directory('../reader/src/stage2').absolute.path;
  final r = Process.runSync('bun', ['$readerCli/cli.ts', htmlFile.absolute.path, '-o', s2Dir.path]);
  if (r.exitCode != 0) {
    fail('Stage 2 CLI failed (${r.exitCode}): ${r.stderr}');
  }
  return Stage2Document.readFiles('${s2Dir.path}/styled-source.json', '${s2Dir.path}/defaults.json');
}

void main() {
  test('staged printer reports unsupported media with its source node', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_staged_media_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final output = runPipelineFromStage2(
      _runStage2('<!doctype html><body><img src="picture:logo"></body>', tmp),
      screenStem: 'art',
      packageName: 'art_pkg',
    );
    final decisions = output.printedPackage.conversionReport['capabilityDecisions'] as List;
    expect(
      decisions,
      contains(
        predicate((d) => d is Map && d['nodeId'] != null && d['feature'] == 'provisional' && d['status'] == 'rejected'),
      ),
    );
  });

  test('staged printer identifies unsupported conditions by source id', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_staged_condition_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final base = runPipelineFromStage2(
      _runStage2('<!doctype html><body>Label</body>', tmp),
      screenStem: 'label',
      packageName: 'label_pkg',
    ).structuredProgram;
    final node = InlineFlowIr(
      provenance: base.root.provenance,
      text: 'Label',
      fontSize: 14,
      lineHeight: 20,
      color: const ConditionalColor(
        fallback: LiteralColor(0xff000000),
        branches: [(UnsupportedCond(condId: 'unknown', kind: 'test'), LiteralColor(0xffffffff))],
      ),
    );
    final result = Stage8Printer.printPackage(
      StructuredProgram(
        root: node,
        simplifyResult: base.simplifyResult,
        screenClassName: base.screenClassName,
        screenFileStem: base.screenFileStem,
        tokens: base.tokens,
        sections: base.sections,
        repeatWitnesses: base.repeatWitnesses,
        authoredIdentifiers: base.authoredIdentifiers,
        sourceOracle: base.sourceOracle,
        expansionOracle: base.expansionOracle,
        lintCounts: base.lintCounts,
      ),
      packageName: 'label_pkg',
    );
    final decision = (result.conversionReport['capabilityDecisions'] as List).single as Map;
    expect(decision['nodeId'], node.provenance.sourceNodeId);
    expect(decision['feature'], 'condition:unknown');
    expect(decision['status'], 'rejected');
  });

  test('Milestone 1 Thread: all 8 stages end-to-end, universal rules, both oracles, Flutter 3.47 analyze & mount', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_m1_thread_');
    try {
      const html = '''<!doctype html>
<html lang="en">
<head>
<style>
:root { --accent: #1d4ed8; }
.card { background-color: #f8fafc; }
.inset { padding: 16px; }
.spacer { width: 24px; height: 24px; }
.greeting { color: var(--accent); font-size: 16px; }
@media (min-width: 600px) {
  .card { background-color: #e2e8f0; }
}
</style>
</head>
<body>
  <section class="card">
    <div class="inset">
      <p class="greeting">Hello &amp; welcome</p>
      <div class="spacer"></div>
    </div>
  </section>
</body>
</html>''';

      final s2 = _runStage2(html, tmp);

      // 1. Run with rewrites ON.
      final outOn = runPipelineFromStage2(
        s2,
        screenStem: 'thread',
        packageName: 'thread_pkg',
        rewriteOptions: const RewriteOptions(enabled: true),
      );

      // Stage 3 validation & boxes.
      expect(BoxIrValidator.validate(outOn.boxDocument), isEmpty);
      expect(outOn.boxDocument.boxes.length, greaterThanOrEqualTo(6));

      // Stage 5: enumerators agree, lifetime check passes, U-PAD and U-SIZE both apply!
      expect(outOn.rewriteResult.enumeratorAgreement, isTrue);
      expect(outOn.rewriteResult.enumeratorDiffCount, 0);
      expect(outOn.rewriteResult.lifetimeCheckPassed, isTrue);
      final appliedRules = outOn.rewriteResult.ledger.where((e) => e.status == 'applied').map((e) => e.ruleId).toSet();
      expect(appliedRules, containsAll(['U-PAD', 'U-SIZE']));

      // Stage 6: idempotence verified.
      expect(outOn.simplifyResult.idempotent, isTrue);

      // Stage 7: both Source Oracle and Expansion Oracle pass with zero lint errors.
      expect(outOn.structuredProgram.sourceOracle.passed, isTrue, reason: '${outOn.structuredProgram.sourceOracle.errors}');
      expect(outOn.structuredProgram.expansionOracle.passed, isTrue, reason: '${outOn.structuredProgram.expansionOracle.errors}');
      expect(outOn.structuredProgram.lintCounts.allZero, isTrue);
      expect(outOn.structuredProgram.tokens.map((t) => t.dartName), ['accent']);
      expect(outOn.structuredProgram.sections.map((s) => s.className), ['_Card']);

      // Stage 8: inspect printed Dart code (no local paths, no timestamps, no provenance comments).
      final screenDart = outOn.printedPackage.files['lib/src/thread.dart']!;
      final tokensDart = outOn.printedPackage.files['lib/src/tokens.dart']!;
      expect(tokensDart, contains('const Color accent = Color(0xFF1D4ED8);'));
      expect(screenDart, contains('class ThreadScreen extends StatelessWidget'));
      expect(screenDart, contains('class _Card extends StatelessWidget'));
      expect(screenDart, contains('final width = MediaQuery.sizeOf(context).width;'));
      expect(screenDart, contains('width >= 600'));
      expect(screenDart, contains('Padding('));
      expect(screenDart, contains('const SizedBox(width: 24, height: 24)'));
      expect(screenDart, contains("InlineText('Hello & welcome')"));
      expect(screenDart, contains('color: accent'));
      expect(screenDart, isNot(contains('/Users/')));
      expect(screenDart, isNot(contains('//')));

      // 2. Run with rewrites OFF: Padding and SizedBox must NOT be rewritten from Inset / ConstrainedBox.
      final outOff = runPipelineFromStage2(
        s2,
        screenStem: 'thread',
        packageName: 'thread_pkg',
        rewriteOptions: const RewriteOptions(enabled: false),
      );
      final offDart = outOff.printedPackage.files['lib/src/thread.dart']!;
      expect(offDart, contains('Inset('));
      expect(offDart, contains('ConstrainedBox(constraints: BoxConstraints.tightFor(width: 24, height: 24))'));
      expect(offDart, isNot(contains('Padding(')));

      // 3. Determinism: write two clean packages and assert byte-for-byte identity.
      final pkgDirA = '${tmp.path}/pkg_a';
      final pkgDirB = '${tmp.path}/pkg_b';
      Stage8Printer.writeAtomic(outOn.printedPackage, pkgDirA);
      final outOn2 = runPipelineFromStage2(
        s2,
        screenStem: 'thread',
        packageName: 'thread_pkg',
        rewriteOptions: const RewriteOptions(enabled: true),
      );
      Stage8Printer.writeAtomic(outOn2.printedPackage, pkgDirB);
      for (final rel in ['lib/src/thread.dart', 'lib/src/tokens.dart', 'conversion-report.json', 'side-map.json']) {
        expect(File('$pkgDirA/$rel').readAsStringSync(), File('$pkgDirB/$rel').readAsStringSync(), reason: 'non-deterministic $rel');
      }

      // 4. Report & side-map sanity.
      final report = jsonDecode(File('$pkgDirA/conversion-report.json').readAsStringSync()) as Map<String, dynamic>;
      expect((report['usedMatrixRows'] as List).isNotEmpty, isTrue);
      expect((report['rewriteAndSimplifyLedger'] as List).length, greaterThanOrEqualTo(2));
      expect((report['structure'] as Map)['lintCounts']['allZero'], isTrue);

      // 5. Real Flutter 3.47.0 pub get + strict dart analyze + live widget test across the @media breakpoint!
      File('$pkgDirA/test/thread_widget_test.dart')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('''
import 'package:css_box/css_box.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thread_pkg/thread_pkg.dart';

void main() {
  testWidgets('ThreadScreen mounts and switches @media (min-width: 600px) background', (tester) async {
    Future<Color?> mountAt(double width) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(size: Size(width, 844)),
            child: const ThreadScreen(),
          ),
        ),
      );
      final bg = tester.widget<SnappedBackground>(find.byType(SnappedBackground));
      return (bg.decoration as BoxDecoration).color;
    }

    expect(await mountAt(390), const Color(0xFFF8FAFC));
    expect(await mountAt(600), const Color(0xFFE2E8F0));
    expect(find.byType(Padding), findsOneWidget);
    expect(find.byType(SizedBox), findsOneWidget);
  });
}
''');
      // Add flutter_test dev_dependency so the live widget test executes under Flutter 3.47.0.
      File('$pkgDirA/pubspec.yaml').writeAsStringSync('''
${File('$pkgDirA/pubspec.yaml').readAsStringSync()}dev_dependencies:
  flutter_test:
    sdk: flutter
''');

      final pubGet = Process.runSync(_flutter347, ['pub', 'get'], workingDirectory: pkgDirA);
      expect(pubGet.exitCode, 0, reason: 'flutter pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}');

      final analyze = Process.runSync(_dart347, ['analyze'], workingDirectory: pkgDirA);
      expect(analyze.exitCode, 0, reason: 'dart analyze failed:\n${analyze.stdout}\n${analyze.stderr}');

      final widgetTest = Process.runSync(_flutter347, ['test'], workingDirectory: pkgDirA);
      expect(widgetTest.exitCode, 0, reason: 'flutter test failed:\n${widgetTest.stdout}\n${widgetTest.stderr}');
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('Stage 7 repeats + zero-variable page emits NO tokens.dart and passes both oracles', () {
    final tmp = Directory.systemTemp.createTempSync('h2f_m1_repeat_');
    try {
      const html = '''<!doctype html>
<html lang="en">
<head>
<style>
.chip { padding: 8px; }
</style>
</head>
<body>
  <div class="tags">
    <p class="chip">Alpha</p>
    <p class="chip">Beta</p>
    <p class="chip">Gamma</p>
  </div>
</body>
</html>''';

      final s2 = _runStage2(html, tmp, fileName: 'tags.html');
      final out = runPipelineFromStage2(
        s2,
        screenStem: 'tags',
        packageName: 'tags_pkg',
      );

      // Zero CSS variables -> NO tokens.dart file emitted (`E/p0/SHAPE.md`).
      expect(out.printedPackage.files.containsKey('lib/src/tokens.dart'), isFalse);

      // Contiguous sibling repeat detected on source tree & verified by BOTH oracles.
      expect(out.structuredProgram.repeatWitnesses.length, 1);
      expect(out.structuredProgram.repeatWitnesses.first.values, ['Alpha', 'Beta', 'Gamma']);
      expect(out.structuredProgram.sourceOracle.passed, isTrue, reason: '${out.structuredProgram.sourceOracle.errors}');
      expect(out.structuredProgram.expansionOracle.passed, isTrue, reason: '${out.structuredProgram.expansionOracle.errors}');
      expect(out.structuredProgram.lintCounts.allZero, isTrue);

      final dart = out.printedPackage.files['lib/src/tags.dart']!;
      expect(dart, contains('const List<String> _chipItems = ['));
      expect(dart, contains('for (final text in _chipItems)'));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });
}
