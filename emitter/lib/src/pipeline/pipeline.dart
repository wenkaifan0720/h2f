/// Unified Stages 3–8 pipeline entry point for P1 (`P1.md`, `E/p0/MIGRATION.md`).
library;

import 'stage2_ir.dart';
import 'stage3_box_ir.dart';
import 'stage4_reference.dart';
import 'stage5_rewrites.dart';
import 'stage6_simplify.dart';
import 'stage7_structure.dart';
import 'stage8_print.dart';

export 'checked_engine.dart';
export 'comparator.dart';
export 'stage2_ir.dart';
export 'stage3_box_ir.dart';
export 'stage4_reference.dart';
export 'stage5_rewrites.dart';
export 'stage6_simplify.dart';
export 'stage7_structure.dart';
export 'stage8_print.dart';

class PipelineOutput {
  const PipelineOutput({
    required this.stage2,
    required this.boxDocument,
    required this.referenceProgram,
    required this.rewriteResult,
    required this.simplifyResult,
    required this.structuredProgram,
    required this.printedPackage,
  });

  final Stage2Document stage2;
  final BoxDocument boxDocument;
  final ReferenceProgram referenceProgram;
  final RewriteResult rewriteResult;
  final SimplifyResult simplifyResult;
  final StructuredProgram structuredProgram;
  final PrintedPackage printedPackage;
}

/// Run Stages 3 -> 4 -> 5 -> 6 -> 7 -> 8 on a Stage 2 document.
/// Throws [StateError] if Stage 3 validation fails.
PipelineOutput runPipelineFromStage2(
  Stage2Document stage2, {
  required String screenStem,
  required String packageName,
  String? cssBoxPath,
  RewriteOptions rewriteOptions = const RewriteOptions(),
}) {
  // Stage 3: Box IR + validation.
  final boxDoc = BoxIrBuilder.fromStage2(stage2);
  final errors = BoxIrValidator.validate(boxDoc);
  if (errors.isNotEmpty) {
    throw StateError('Stage 3 Box IR validation failed:\n${errors.join('\n')}');
  }

  // Stage 4: Reference lowering (css_box, rewrites off).
  final refProg = ReferenceLowerer.lower(boxDoc);

  // Stage 5: Rewrite engine (part gate, lifetime check, second enumerator, U-PAD/U-SIZE).
  final rw = RewriteEngine.run(refProg, options: rewriteOptions);

  // Stage 6: Shared-table simplifier + idempotence check.
  final s6 = Simplifier.run(rw);

  // Stage 7: Structure + independent Source & Expansion oracles.
  final s7 = Structurer.run(s6, screenStem: screenStem);

  // Stage 8: Typed Dart printer, conversion report, side map.
  final pkg = Stage8Printer.printPackage(
    s7,
    packageName: packageName,
    cssBoxPath: cssBoxPath,
    rewriteOptions: rewriteOptions,
  );

  return PipelineOutput(
    stage2: stage2,
    boxDocument: boxDoc,
    referenceProgram: refProg,
    rewriteResult: rw,
    simplifyResult: s6,
    structuredProgram: s7,
    printedPackage: pkg,
  );
}
