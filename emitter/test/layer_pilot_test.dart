/// P1 Layer Pilot Tests (P1.md: Stage 1-2 cascade pilots, Stage 3 box-tree
/// pilot rows, Stage 4 flexbox §9 reference pilot rows, and PROCESS.md
/// change-file/case-diff gate).
library;

import 'dart:io';

import 'package:h2f/src/pipeline/pipeline.dart';
import 'package:test/test.dart';

import '../tool/change_check.dart';

Stage2Document _stage2FromHtml(String htmlContent, Directory tmp, String name) {
  final htmlFile = File('${tmp.path}/$name.html')..writeAsStringSync(htmlContent);
  final outDir = Directory('${tmp.path}/s2_$name')..createSync(recursive: true);
  final readerCli = Directory('../reader/src/stage2').absolute.path;
  final r = Process.runSync('bun', ['$readerCli/cli.ts', htmlFile.absolute.path, '-o', outDir.path]);
  if (r.exitCode != 0) {
    fail('Stage 2 CLI failed (${r.exitCode}): ${r.stderr}');
  }
  return Stage2Document.readFiles('${outDir.path}/styled-source.json', '${outDir.path}/defaults.json');
}

void main() {
  late Directory tmp;

  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('h2f_layer_pilots_');
  });

  tearDownAll(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('Stage 1-3 Cascade & Box-Tree pilot cases', () {
    test('classifies core CSS display kinds and passes 8-rule BoxIrValidator', () {
      const html = '''<!doctype html>
<html><head><style>
.blk { display: block; }
.flx { display: flex; flex-direction: row; }
.grd { display: grid; }
.tbl { display: table; }
.inl { display: inline; }
.abs { position: absolute; top: 4px; left: 8px; }
</style></head>
<body>
  <div class="blk">
    <div class="flx"><span>A</span></div>
    <div class="grd"><span>B</span></div>
    <table class="tbl"><tr><td>C</td></tr></table>
    <img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" width="10" height="10">
    <span class="inl">inline text</span>
    <div class="abs">overlay</div>
  </div>
</body></html>''';

      final s2 = _stage2FromHtml(html, tmp, 'box_kinds');
      final doc = BoxIrBuilder.fromStage2(s2);
      final errors = BoxIrValidator.validate(doc);
      expect(errors, isEmpty, reason: errors.map((e) => e.message).join('; '));

      final kinds = doc.boxes.map((b) => b.kind).toSet();
      expect(kinds, containsAll([
        BoxKind.viewportRoot,
        BoxKind.principalBlock,
        BoxKind.flexOrGrid,
        BoxKind.tablePart,
        BoxKind.replacedMedia,
        BoxKind.principalInline,
        BoxKind.decoratingParticipant,
        BoxKind.textRun,
      ]));
    });
  });

  group('Stage 4 Flexbox §9 Reference pilot cases', () {
    test('lowers flex row/column/justify/align/gap to reference FlexLine + FlexCell without shortcuts', () {
      const html = '''<!doctype html>
<html><head><style>
.row { display: flex; flex-direction: row; justify-content: space-between; align-items: center; gap: 12px; }
.grow { flex: 1 0 100px; }
.fixed { flex: 0 0 80px; }
</style></head>
<body>
  <div class="row">
    <div class="grow">One</div>
    <div class="fixed">Two</div>
  </div>
</body></html>''';

      final s2 = _stage2FromHtml(html, tmp, 'flex_sec9');
      final boxDoc = BoxIrBuilder.fromStage2(s2);
      expect(BoxIrValidator.validate(boxDoc), isEmpty);

      final ref = ReferenceLowerer.lower(boxDoc);
      bool hasWidget(IrNode node, String kind) =>
          node.partName == kind || node.children.any((c) => hasWidget(c, kind));

      expect(hasWidget(ref.root, 'FlexLine'), isTrue);
      expect(hasWidget(ref.root, 'Row'), isFalse, reason: 'Stage 4 reference must never emit Row shortcuts');
    });
  });

  group('PROCESS.md change_check validator & per-case diff', () {
    test('accepts all five approved change kinds including frame and cases', () {
      for (final kind in const ['row', 'rule', 'shape', 'frame', 'cases']) {
        final doc = <String, dynamic>{
          'kind': kind,
          'ids': ['css-flexbox-1/sec-9'],
          if (kind == 'frame') 'layerTest': 'test/layer_pilot_test.dart',
          'hashes': {'matrix': 'abc123', 'cases': 'def456', 'pins': '7890ab'},
          'suites': [
            {'name': 'layer-pilots', 'gained': ['c1'], 'lost': const [], 'missing': const []},
          ],
        };
        expect(validateChange(doc), isEmpty, reason: 'kind=$kind should validate');
      }
    });

    test('rejects lost or missing base cases even when other cases gained', () {
      final diff = diffCases(
        {
          'c1': {'passed': true},
          'c2': {'passed': true},
          'c3': {'passed': false, 'error': 1.0},
        },
        {
          'c1': {'passed': false},
          'c3': {'passed': true},
          'c4': {'passed': true},
        },
      );
      expect(diff.passed, isFalse);
      expect(diff.lost, ['c1']);
      expect(diff.missing, ['c2']);
      expect(diff.gained, containsAll(['c3', 'c4']));

      final errs = validateChange({
        'kind': 'row',
        'ids': ['css-flexbox-1/sec-9'],
        'hashes': {'matrix': 'a', 'cases': 'b', 'pins': 'c'},
        'suites': [
          {'name': 'pilots', 'gained': diff.gained, 'lost': diff.lost, 'missing': diff.missing},
        ],
      });
      expect(errs, isNotEmpty);
    });
  });
}
