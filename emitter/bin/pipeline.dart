/// P1 8-stage pipeline CLI:
/// `dart run h2f:pipeline <page.html> -o <outDir> [--name <package>] [--css-box <path>] [--no-rewrites]`
library;

import 'dart:io';
import 'dart:isolate';

import 'package:h2f/src/pipeline/pipeline.dart';

Future<void> main(List<String> args) async {
  String? htmlPath;
  String? outDir;
  String? packageName;
  String? cssBoxPath;
  var rewrites = true;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '-o' || '--out':
        outDir = args[++i];
      case '--name':
        packageName = args[++i];
      case '--css-box':
        cssBoxPath = args[++i];
      case '--no-rewrites':
        rewrites = false;
      case '-h' || '--help':
        stdout.writeln(_usage);
        return;
      default:
        htmlPath ??= args[i];
    }
  }

  if (htmlPath == null || outDir == null) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  final emitterDir = File.fromUri(Isolate.resolvePackageUriSync(Uri.parse('package:h2f/h2f.dart'))!).parent.parent;
  final stage2Cli = '${emitterDir.parent.path}/reader/src/stage2/cli.ts';
  cssBoxPath ??= '${emitterDir.parent.path}/third_party/css_box';

  final tmp = Directory.systemTemp.createTempSync('h2f_p1_stage2_');
  try {
    // Stages 1-2: HTML/CSS -> styled-source.json + defaults.json.
    final r = await Process.run('bun', [stage2Cli, File(htmlPath).absolute.path, '-o', tmp.path]);
    if (r.exitCode != 0) {
      stderr.writeln('Stage 1-2 reader failed (${r.exitCode}):\n${r.stderr}');
      exitCode = 1;
      return;
    }

    final stage2 = Stage2Document.readFiles('${tmp.path}/styled-source.json', '${tmp.path}/defaults.json');
    final stem = File(htmlPath).uri.pathSegments.last.replaceAll(RegExp(r'\.html?$'), '');
    final pkgName = packageName ?? stem.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_').toLowerCase();

    final output = runPipelineFromStage2(
      stage2,
      screenStem: stem,
      packageName: pkgName,
      cssBoxPath: Directory(cssBoxPath).absolute.path,
      rewriteOptions: RewriteOptions(enabled: rewrites),
    );

    Stage8Printer.writeAtomic(output.printedPackage, Directory(outDir).absolute.path);
    final metrics = output.printedPackage.conversionReport['metrics'] as Map<String, dynamic>;
    stdout.writeln(
      'h2f P1 pipeline -> $outDir: '
      '${output.boxDocument.boxes.length} boxes, '
      '${output.rewriteResult.ledger.where((e) => e.status == 'applied').length} rules applied, '
      '${metrics['standardWidgets']}/${metrics['totalWidgets']} standard widgets, '
      '${metrics['dartLines']} Dart lines, '
      'oracles=${output.structuredProgram.sourceOracle.passed && output.structuredProgram.expansionOracle.passed}',
    );
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

const _usage =
    'dart run h2f:pipeline <page.html> -o <outDir> [--name <package>] [--css-box <path>] [--no-rewrites]';
