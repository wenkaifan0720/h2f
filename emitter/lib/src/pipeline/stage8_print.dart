/// Stage 8 Typed Dart Printer, Packager, Conversion Report, and Side Map
/// (`E/p0/PIPELINE.md`, `E/p0/RUNTIME.md`, `E/p0/SHAPE.md`, `E/p0/TESTS-structure.md`).
///
/// Guarantees:
/// - Zero machine-local paths, timestamps, or provenance comments in `.dart` files.
/// - Zero empty `tokens.dart` file when no invariant CSS variables are used.
/// - Shared viewport queries hoisted (`final width = MediaQuery.sizeOf(context).width`).
/// - Typed optional action callback (`H2fActionHandler`) for links/forms (Decision 9).
/// - Deterministic `conversion-report.json` and `side-map.json` alongside the package.
library;

import 'dart:convert';
import 'dart:io';

import '../target_capabilities.dart';
import 'stage2_ir.dart';
import 'stage4_reference.dart';
import 'stage5_rewrites.dart';
import 'stage7_structure.dart';

class SideMapEntry {
  const SideMapEntry({
    required this.dartSymbol,
    required this.kind,
    required this.file,
    required this.sourceNodeId,
    this.boxId,
    this.ruleId,
    this.witnessId,
    this.category,
    this.sourceSpan,
  });

  final String dartSymbol;
  final String kind;
  final String file;
  final String sourceNodeId;
  final String? boxId;
  final String? ruleId;
  final String? witnessId;
  final String? category;
  final SourceSpan? sourceSpan;

  Map<String, dynamic> toJson() => {
        'dartSymbol': dartSymbol,
        'kind': kind,
        'file': file,
        'sourceNodeId': sourceNodeId,
        if (boxId != null) 'boxId': boxId,
        if (ruleId != null) 'ruleId': ruleId,
        if (witnessId != null) 'witnessId': witnessId,
        if (category != null) 'category': category,
        if (sourceSpan != null) 'sourceSpan': sourceSpan!.toJson(),
      };
}

class PrintedPackage {
  const PrintedPackage({
    required this.files,
    required this.conversionReport,
    required this.sideMap,
  });

  /// Relative path -> file contents (all LF).
  final Map<String, String> files;
  final Map<String, dynamic> conversionReport;
  final Map<String, dynamic> sideMap;
}

String _escapeDartString(String s) {
  final buf = StringBuffer("'");
  for (final cu in s.codeUnits) {
    switch (cu) {
      case 0x27:
        buf.write(r"\'");
      case 0x5C:
        buf.write(r'\\');
      case 0x24:
        buf.write(r'\$');
      case 0x0A:
        buf.write(r'\n');
      case 0x0D:
        buf.write(r'\r');
      case 0x09:
        buf.write(r'\t');
      default:
        buf.writeCharCode(cu);
    }
  }
  buf.write("'");
  return buf.toString();
}

String _fmtNum(double v) {
  if (v == v.roundToDouble()) return v.toInt().toString();
  var s = v.toStringAsFixed(4);
  s = s.replaceFirst(RegExp(r'0+$'), '');
  s = s.replaceFirst(RegExp(r'\.$'), '');
  return s;
}

String _fmtColorArgb(int argb) => 'Color(0x${argb.toRadixString(16).padLeft(8, '0').toUpperCase()})';

bool _treeUsesMediaWidth(IrNode node) {
  bool condUses(CondExpr c) {
    if (c is MediaWidthCond) return true;
    if (c is AllCond) return c.operands.any(condUses);
    return false;
  }

  bool colorUses(ColorExpr c) {
    if (c is ConditionalColor) return c.branches.any((b) => condUses(b.$1) || colorUses(b.$2)) || colorUses(c.fallback);
    return false;
  }

  if (node is SnappedBackgroundIr && colorUses(node.color)) return true;
  if (node is InlineFlowIr && colorUses(node.color)) return true;
  return node.children.any(_treeUsesMediaWidth);
}

bool _treeUsesMediaHeight(IrNode node) {
  bool condUses(CondExpr c) {
    if (c is MediaHeightCond) return true;
    if (c is AllCond) return c.operands.any(condUses);
    return false;
  }

  bool colorUses(ColorExpr c) {
    if (c is ConditionalColor) return c.branches.any((b) => condUses(b.$1) || colorUses(b.$2)) || colorUses(c.fallback);
    return false;
  }

  if (node is SnappedBackgroundIr && colorUses(node.color)) return true;
  if (node is InlineFlowIr && colorUses(node.color)) return true;
  return node.children.any(_treeUsesMediaHeight);
}

bool _treeUsesCssBox(IrNode node) {
  if (node.isCssBox) return true;
  return node.children.any(_treeUsesCssBox);
}

(int cssBoxCount, int standardCount) _countWidgets(IrNode root, List<SectionDecl> sections) {
  var cssBox = 0;
  var standard = 0;
  void walk(IrNode n) {
    if (n is! SectionCallIr && n is! RepeatLoopIr) {
      if (n.isCssBox) {
        cssBox++;
      } else {
        standard++;
      }
    }
    for (final c in n.children) {
      walk(c);
    }
  }

  walk(root);
  for (final s in sections) {
    walk(s.body);
  }
  return (cssBox, standard);
}

class Stage8Printer {
  static PrintedPackage printPackage(
    StructuredProgram prog, {
    required String packageName,
    String? cssBoxPath,
    RewriteOptions rewriteOptions = const RewriteOptions(),
  }) {
    final tokenByBinding = {for (final t in prog.tokens) t.bindingId: t.dartName};
    final sideEntries = <SideMapEntry>[];
    final decisions = <CapabilityDecision>[];
    final screenFile = 'lib/src/${prog.screenFileStem}.dart';

    String printCond(CondExpr c, String sourceId, {required bool hoistedWidth, required bool hoistedHeight}) {
      switch (c) {
        case AlwaysCond():
          return 'true';
        case MediaWidthCond():
          final lhs = hoistedWidth ? 'width' : 'MediaQuery.sizeOf(context).width';
          final op = c.op == '=' ? '==' : c.op;
          return '$lhs $op ${_fmtNum(c.px)}';
        case MediaHeightCond():
          final lhs = hoistedHeight ? 'height' : 'MediaQuery.sizeOf(context).height';
          final op = c.op == '=' ? '==' : c.op;
          return '$lhs $op ${_fmtNum(c.px)}';
        case ColorSchemeCond():
          final cmp = c.scheme == 'dark' ? '==' : '!=';
          return 'MediaQuery.platformBrightnessOf(context) $cmp Brightness.dark';
        case AllCond():
          return c.operands
              .map((o) => '(${printCond(o, sourceId, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight)})')
              .join(' && ');
        case UnsupportedCond():
          decisions.add(
            CapabilityDecision(
              sourceId,
              'condition:${c.condId}',
              CapabilityStatus.rejected,
              'Unsupported ${c.kind} condition evaluates to false.',
            ),
          );
          return 'false';
      }
    }

    String printColor(ColorExpr c, String sourceId, {required bool hoistedWidth, required bool hoistedHeight}) {
      switch (c) {
        case LiteralColor():
          return _fmtColorArgb(c.argb);
        case VarColor():
          final tok = tokenByBinding[c.bindingId];
          return tok ?? _fmtColorArgb(c.resolvedArgb);
        case ConditionalColor():
          var expr = printColor(c.fallback, sourceId, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight);
          for (final b in c.branches.reversed) {
            final condStr = printCond(b.$1, sourceId, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight);
            final valStr = printColor(b.$2, sourceId, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight);
            expr = '$condStr ? $valStr : $expr';
          }
          return expr;
      }
    }

    String printEdgeInsets(double t, double r, double b, double l) {
      if (t == r && r == b && b == l) return 'EdgeInsets.all(${_fmtNum(t)})';
      if (t == b && l == r) {
        return 'EdgeInsets.symmetric(horizontal: ${_fmtNum(l)}, vertical: ${_fmtNum(t)})';
      }
      return 'EdgeInsets.fromLTRB(${_fmtNum(l)}, ${_fmtNum(t)}, ${_fmtNum(r)}, ${_fmtNum(b)})';
    }

    String printNode(IrNode node, int indent, {required bool hoistedWidth, required bool hoistedHeight}) {
      final sourceId = node.provenance.sourceNodeId;
      final pad = '  ' * indent;
      final pad2 = '  ' * (indent + 1);

      sideEntries.add(
        SideMapEntry(
          dartSymbol: node.partName,
          kind: 'widget',
          file: screenFile,
          sourceNodeId: node.provenance.sourceNodeId,
          boxId: node.provenance.boxId,
          ruleId: node.provenance.ruleId,
          sourceSpan: node.provenance.sourceSpan,
        ),
      );

      switch (node) {
        case DocumentExtentIr():
          return 'DocumentExtent(\n'
              '${pad2}child: ${printNode(node.child, indent + 1, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight)},\n'
              '$pad)';

        case FlexLineIr():
          final dirArg = node.direction == 'vertical' ? 'direction: Axis.vertical,\n$pad2' : '';
          final kidsBuf = StringBuffer();
          for (final item in node.items) {
            if (item is RepeatLoopIr) {
              sideEntries.add(
                SideMapEntry(
                  dartSymbol: item.dataConstName,
                  kind: 'repeat-loop',
                  file: screenFile,
                  sourceNodeId: item.provenance.sourceNodeId,
                  boxId: item.provenance.boxId,
                  witnessId: item.witnessId,
                  sourceSpan: item.provenance.sourceSpan,
                ),
              );
              kidsBuf.writeln(
                '$pad2  for (final ${item.itemParamName} in ${item.dataConstName})',
              );
              kidsBuf.writeln(
                '$pad2    ${printNode(item.template, indent + 3, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight)},',
              );
            } else {
              kidsBuf.writeln(
                '$pad2  ${printNode(item, indent + 2, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight)},',
              );
            }
          }
          return 'FlexLine(\n'
              '$pad2${dirArg}children: [\n'
              '$kidsBuf'
              '$pad2],\n'
              '$pad)';

        case InsetIr():
          return 'Inset(\n'
              '${pad2}insets: ${printEdgeInsets(node.top, node.right, node.bottom, node.left)},\n'
              '${pad2}child: ${printNode(node.child, indent + 1, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight)},\n'
              '$pad)';

        case PaddingIr():
          return 'Padding(\n'
              '${pad2}padding: ${printEdgeInsets(node.top, node.right, node.bottom, node.left)},\n'
              '${pad2}child: ${printNode(node.child, indent + 1, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight)},\n'
              '$pad)';

        case FixedBoxIr():
          final w = node.width != null ? 'width: ${_fmtNum(node.width!)}' : '';
          final h = node.height != null ? 'height: ${_fmtNum(node.height!)}' : '';
          final dims = [w, h].where((x) => x.isNotEmpty).join(', ');
          if (node.child == null) {
            return 'ConstrainedBox(constraints: BoxConstraints.tightFor($dims))';
          }
          return 'ConstrainedBox(\n'
              '${pad2}constraints: BoxConstraints.tightFor($dims),\n'
              '${pad2}child: ${printNode(node.child!, indent + 1, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight)},\n'
              '$pad)';

        case SizedBoxIr():
          final args = <String>[
            if (node.width != null) 'width: ${_fmtNum(node.width!)}',
            if (node.height != null) 'height: ${_fmtNum(node.height!)}',
          ];
          if (node.child == null) {
            return args.isEmpty ? 'const SizedBox.shrink()' : 'const SizedBox(${args.join(', ')})';
          }
          return 'SizedBox(\n'
              '${args.map((a) => '$pad2$a,\n').join()}'
              '${pad2}child: ${printNode(node.child!, indent + 1, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight)},\n'
              '$pad)';

        case SnappedBackgroundIr():
          final col = printColor(node.color, sourceId, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight);
          return 'SnappedBackground(\n'
              '${pad2}decoration: BoxDecoration(color: $col),\n'
              '${pad2}child: ${printNode(node.child, indent + 1, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight)},\n'
              '$pad)';

        case InlineFlowIr():
          final col = printColor(node.color, sourceId, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight);
          final textArg = node.textParamName ?? _escapeDartString(node.text);
          final ascent = (node.fontSize * 0.8).roundToDouble();
          final descent = (node.fontSize * 0.2).roundToDouble();
          final weightArg = node.fontWeight != null ? ', fontWeight: FontWeight.w${node.fontWeight}' : '';
          return 'InlineFlow(\n'
              '${pad2}font: const InlineFont(size: ${_fmtNum(node.fontSize)}, ascent: ${_fmtNum(ascent)}, descent: ${_fmtNum(descent)}, lineHeight: ${_fmtNum(node.lineHeight)}),\n'
              '${pad2}style: TextStyle(fontSize: ${_fmtNum(node.fontSize)}, color: $col$weightArg),\n'
              '${pad2}children: [InlineText($textArg)],\n'
              '$pad)';

        case SectionCallIr():
          return 'const ${node.sectionClassName}()';

        case RepeatLoopIr():
          decisions.add(
            CapabilityDecision(
              sourceId,
              'repeat',
              CapabilityStatus.fallback,
              'Repeat outside a list is wrapped in a vertical column.',
            ),
          );
          return 'Column(mainAxisSize: MainAxisSize.min, children: [for (final ${node.itemParamName} in ${node.dataConstName}) '
              '${printNode(node.template, indent + 1, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight)}])';

        case ProvisionalIr():
          decisions.add(
            CapabilityDecision(
              sourceId,
              'provisional',
              node.items.isEmpty ? CapabilityStatus.rejected : CapabilityStatus.fallback,
              node.reason,
            ),
          );
          if (node.items.isEmpty) return 'const SizedBox.shrink()';
          return 'FlexLine(\n'
              '${pad2}direction: Axis.vertical,\n'
              '${pad2}children: [\n'
              '${node.items.map((c) => '$pad2  ${printNode(c, indent + 2, hoistedWidth: hoistedWidth, hoistedHeight: hoistedHeight)},\n').join()}'
              '$pad2],\n'
              '$pad)';
      }
    }

    // Build screen file (zero local paths, zero timestamps, zero provenance comments).
    final usesCssBox = _treeUsesCssBox(prog.root) || prog.sections.any((s) => _treeUsesCssBox(s.body));
    final screenBuf = StringBuffer();
    if (usesCssBox) {
      screenBuf.writeln("import 'package:css_box/css_box.dart';");
    }
    screenBuf.writeln("import 'package:flutter/widgets.dart';");
    if (prog.tokens.isNotEmpty) {
      screenBuf.writeln("import 'tokens.dart';");
    }
    screenBuf.writeln();

    // Emit typed data lists for any source-proven repeats.
    for (final rw in prog.repeatWitnesses) {
      screenBuf.writeln('const List<String> ${rw.dataConstName} = [');
      for (final v in rw.values) {
        screenBuf.writeln('  ${_escapeDartString(v)},');
      }
      screenBuf.writeln('];');
      screenBuf.writeln();
    }

    // Main screen widget (with optional typed action handler per Decision 9).
    final rootUsesW = _treeUsesMediaWidth(prog.root);
    final rootUsesH = _treeUsesMediaHeight(prog.root);
    screenBuf.writeln('class ${prog.screenClassName} extends StatelessWidget {');
    screenBuf.writeln('  const ${prog.screenClassName}({super.key, this.onAction});');
    screenBuf.writeln();
    screenBuf.writeln('  final void Function(Map<String, Object?> request)? onAction;');
    screenBuf.writeln();
    screenBuf.writeln('  @override');
    screenBuf.writeln('  Widget build(BuildContext context) {');
    if (rootUsesW) {
      screenBuf.writeln('    final width = MediaQuery.sizeOf(context).width;');
    }
    if (rootUsesH) {
      screenBuf.writeln('    final height = MediaQuery.sizeOf(context).height;');
    }
    screenBuf.writeln(
      '    return ${printNode(prog.root, 2, hoistedWidth: rootUsesW, hoistedHeight: rootUsesH)};',
    );
    screenBuf.writeln('  }');
    screenBuf.writeln('}');

    // Private parameterless section widgets.
    for (final sec in prog.sections) {
      sideEntries.add(
        SideMapEntry(
          dartSymbol: sec.className,
          kind: 'section-widget',
          file: screenFile,
          sourceNodeId: sec.sourceNodeId,
          category: sec.identifier.category.name,
          sourceSpan: sec.identifier.sourceSpan,
        ),
      );
      final secUsesW = _treeUsesMediaWidth(sec.body);
      final secUsesH = _treeUsesMediaHeight(sec.body);
      screenBuf.writeln();
      screenBuf.writeln('class ${sec.className} extends StatelessWidget {');
      screenBuf.writeln('  const ${sec.className}();');
      screenBuf.writeln();
      screenBuf.writeln('  @override');
      screenBuf.writeln('  Widget build(BuildContext context) {');
      if (secUsesW) {
        screenBuf.writeln('    final width = MediaQuery.sizeOf(context).width;');
      }
      if (secUsesH) {
        screenBuf.writeln('    final height = MediaQuery.sizeOf(context).height;');
      }
      screenBuf.writeln(
        '    return ${printNode(sec.body, 2, hoistedWidth: secUsesW, hoistedHeight: secUsesH)};',
      );
      screenBuf.writeln('  }');
      screenBuf.writeln('}');
    }

    final files = <String, String>{
      screenFile: screenBuf.toString(),
    };

    // Emit tokens.dart ONLY when used invariant CSS variables exist (`E/p0/SHAPE.md`).
    if (prog.tokens.isNotEmpty) {
      final tokBuf = StringBuffer();
      tokBuf.writeln("import 'package:flutter/widgets.dart';");
      tokBuf.writeln();
      for (final t in prog.tokens) {
        tokBuf.writeln('const Color ${t.dartName} = ${_fmtColorArgb(t.argb)};');
        sideEntries.add(
          SideMapEntry(
            dartSymbol: t.dartName,
            kind: 'token',
            file: 'lib/src/tokens.dart',
            sourceNodeId: t.sourceNodeId,
            category: NameCategory.variable.name,
            sourceSpan: t.sourceSpan,
          ),
        );
      }
      files['lib/src/tokens.dart'] = tokBuf.toString();
    }

    // Package barrel export.
    files['lib/$packageName.dart'] = "export 'src/${prog.screenFileStem}.dart' show ${prog.screenClassName};\n";

    // pubspec.yaml (with path dependency to css_box when supplied, else pub.dev).
    final cssBoxDep = cssBoxPath != null
        ? '  css_box:\n    path: $cssBoxPath\n'
        : '  css_box: ^0.1.6\n';
    files['pubspec.yaml'] = '''name: $packageName
publish_to: none
environment:
  sdk: ^3.10.0
dependencies:
  flutter:
    sdk: flutter
$cssBoxDep''';

    // Conversion report (`E/p0/PIPELINE.md`, `PROCESS.md`, `P1.md`).
    final s2 = prog.simplifyResult.rewriteResult.reference.boxDocument.stage2;
    final ref = prog.simplifyResult.rewriteResult.reference;
    final rw = prog.simplifyResult.rewriteResult;
    final (cssBoxCount, stdCount) = _countWidgets(prog.root, prog.sections);
    final totalWidgets = cssBoxCount + stdCount;

    final dartLines = files.entries
        .where((e) => e.key.endsWith('.dart'))
        .fold<int>(0, (sum, e) => sum + e.value.split('\n').length - 1);

    final conversionReport = <String, dynamic>{
      'format': 'h2f.conversion-report/0.1',
      'capabilityDecisions': [for (final d in decisions) d.toJson()],
      'pinnedEnvironment': {
        'flutter': '3.47.0',
        'targetBrowser': 'Chrome for Testing 156.0.8078.4',
        'defaultFonts': ['Times', 'Helvetica', 'Courier'],
        'stage2Format': s2.format,
        'boxIrSchema': ref.boxDocument.schemaVersion,
        'sourceResources': [
          for (final r in s2.resources)
            {'id': r.id, 'mediaType': r.mediaType, 'sha256': r.sha256, 'state': r.state},
        ],
      },
      'checkPolicy': {
        'rewritesEnabled': rw.rewritesEnabled,
        'tolerancePx': rewriteOptions.tolerancePx,
        'maxChangedPixelFraction': rewriteOptions.maxChangedPixelFraction,
        'maxMeanPixelError': rewriteOptions.maxMeanPixelError,
        'domain': 'widths 320..1920 @ DPR 1, 2, 3',
        'domainCoverage': rewriteOptions.domainLabel,
        'enumeratorAgreement': rw.enumeratorAgreement,
        'enumeratorDiffCount': rw.enumeratorDiffCount,
        'lifetimeCheckPassed': rw.lifetimeCheckPassed,
        'simplifyIdempotent': prog.simplifyResult.idempotent,
      },
      'usedMatrixRows': [for (final r in ref.usedRows) r.toJson()],
      'rewriteAndSimplifyLedger': [for (final e in prog.simplifyResult.ledger) e.toJson()],
      'structure': {
        'tokensEmitted': [for (final t in prog.tokens) t.toJson()],
        'tokenFileEmitted': prog.tokens.isNotEmpty,
        'repeatWitnesses': [for (final r in prog.repeatWitnesses) r.toJson()],
        'sectionsEmitted': [for (final s in prog.sections) s.className],
        'sourceOracle': prog.sourceOracle.toJson(),
        'expansionOracle': prog.expansionOracle.toJson(),
        'lintCounts': prog.lintCounts.toJson(),
      },
      'metrics': {
        'cssBoxWidgets': cssBoxCount,
        'standardWidgets': stdCount,
        'totalWidgets': totalWidgets,
        'cssBoxShare': totalWidgets == 0 ? 0.0 : cssBoxCount / totalWidgets,
        'standardWidgetShare': totalWidgets == 0 ? 0.0 : stdCount / totalWidgets,
        'dartLines': dartLines,
      },
    };

    final sideMap = <String, dynamic>{
      'format': 'h2f.side-map/0.1',
      'screenFile': screenFile,
      'screenClass': prog.screenClassName,
      'authoredIdentifiers': [for (final a in prog.authoredIdentifiers) a.toJson()],
      'entries': [for (final e in sideEntries) e.toJson()],
    };

    return PrintedPackage(
      files: Map.unmodifiable(files),
      conversionReport: conversionReport,
      sideMap: sideMap,
    );
  }

  /// Atomically write the generated package, conversion report, and side map to [outDir].
  static void writeAtomic(PrintedPackage pkg, String outDir) {
    final target = Directory(outDir);
    target.parent.createSync(recursive: true);
    final stageDir = Directory('${target.path}.staging_${pid}_${DateTime.now().microsecondsSinceEpoch}');
    stageDir.createSync(recursive: true);
    try {
      for (final e in pkg.files.entries) {
        final f = File('${stageDir.path}/${e.key}');
        f.parent.createSync(recursive: true);
        f.writeAsStringSync(e.value);
      }
      File('${stageDir.path}/conversion-report.json').writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(pkg.conversionReport)}\n',
      );
      File('${stageDir.path}/side-map.json').writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(pkg.sideMap)}\n',
      );
      if (target.existsSync()) {
        target.deleteSync(recursive: true);
      }
      stageDir.renameSync(target.path);
    } catch (_) {
      if (stageDir.existsSync()) stageDir.deleteSync(recursive: true);
      rethrow;
    }
  }
}
