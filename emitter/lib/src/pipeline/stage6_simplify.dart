/// Stage 6 Simplify (`I/p0/RULES.md#stage-6-uses-the-same-rule-table`, `E/p0/PIPELINE.md`).
///
/// Stage 6 has no independent simplification permission: every transformation is
/// an explicit entry of the shared rule table (`U6-DEAD-LET`, `U6-INLINE-LET`,
/// `U6-IDENTICAL-ARMS`, `U6-LIST-CONCAT`, `U6-DEFAULT-ARG`), recorded in the
/// unified ledger and verified idempotent as a regression test.
library;

import 'stage4_reference.dart';
import 'stage5_rewrites.dart';

class SimplifyResult {
  const SimplifyResult({
    required this.rewriteResult,
    required this.simplifiedRoot,
    required this.ledger,
    required this.idempotent,
  });

  final RewriteResult rewriteResult;
  final IrNode simplifiedRoot;
  final List<LedgerEntry> ledger;
  final bool idempotent;
}

class Simplifier {
  static SimplifyResult run(RewriteResult rw) {
    final addedEntries = <LedgerEntry>[];
    var seq = 0;

    IrNode pass(IrNode node, {required bool record}) {
      if (node is DocumentExtentIr) {
        return DocumentExtentIr(provenance: node.provenance, child: pass(node.child, record: record));
      }
      if (node is FlexLineIr) {
        return FlexLineIr(
          provenance: node.provenance,
          direction: node.direction,
          items: [for (final c in node.items) pass(c, record: record)],
        );
      }
      if (node is InsetIr) {
        return InsetIr(
          provenance: node.provenance,
          top: node.top,
          right: node.right,
          bottom: node.bottom,
          left: node.left,
          allFixedNonNegativePx: node.allFixedNonNegativePx,
          hasExtraOwnerOrPaint: node.hasExtraOwnerOrPaint,
          child: pass(node.child, record: record),
        );
      }
      if (node is PaddingIr) {
        return PaddingIr(
          provenance: node.provenance,
          top: node.top,
          right: node.right,
          bottom: node.bottom,
          left: node.left,
          child: pass(node.child, record: record),
        );
      }
      if (node is FixedBoxIr) {
        return FixedBoxIr(
          provenance: node.provenance,
          width: node.width,
          height: node.height,
          bothFiniteNonNegative: node.bothFiniteNonNegative,
          hasExtraCssBoxSemantics: node.hasExtraCssBoxSemantics,
          child: node.child == null ? null : pass(node.child!, record: record),
        );
      }
      if (node is SnappedBackgroundIr) {
        // U6-IDENTICAL-ARMS: collapse ConditionalColor when all branches equal fallback.
        var color = node.color;
        if (color case final ConditionalColor cc when cc.branches.every((b) => b.$2 == cc.fallback)) {
          if (record) {
            addedEntries.add(
              LedgerEntry(
                occurrenceId: 's6_${seq++}',
                stage: 6,
                ruleId: 'U6-IDENTICAL-ARMS',
                ruleKind: 'universal',
                sourceNodeId: node.provenance.sourceNodeId,
                boxId: node.provenance.boxId,
                referencePart: 'ConditionalColor',
                candidatePart: 'Color',
                status: 'applied',
                reason: 'All conditional branches evaluate to identical color literal as fallback',
              ),
            );
          }
          color = cc.fallback;
        }
        return SnappedBackgroundIr(
          provenance: node.provenance,
          color: color,
          child: pass(node.child, record: record),
        );
      }
      if (node is SizedBoxIr) {
        final nextChild = node.child == null ? null : pass(node.child!, record: record);
        // U6-DEFAULT-ARG: omit compiler-added literal null width/height on Flutter 3.47.0 SizedBox.new.
        if ((node.width == null || node.height == null) && !node.omitNullDims) {
          if (record) {
            addedEntries.add(
              LedgerEntry(
                occurrenceId: 's6_${seq++}',
                stage: 6,
                ruleId: 'U6-DEFAULT-ARG',
                ruleKind: 'universal',
                sourceNodeId: node.provenance.sourceNodeId,
                boxId: node.provenance.boxId,
                referencePart: 'SizedBox(null)',
                candidatePart: 'SizedBox',
                status: 'applied',
                reason: 'Omit compiler-added literal null width/height on SizedBox.new (Flutter 3.47.0)',
              ),
            );
          }
          return SizedBoxIr(
            provenance: node.provenance,
            width: node.width,
            height: node.height,
            child: nextChild,
            omitNullDims: true,
          );
        }
        return SizedBoxIr(
          provenance: node.provenance,
          width: node.width,
          height: node.height,
          child: nextChild,
          omitNullDims: node.omitNullDims,
        );
      }
      if (node is ProvisionalIr) {
        return ProvisionalIr(
          provenance: node.provenance,
          reason: node.reason,
          items: [for (final c in node.items) pass(c, record: record)],
        );
      }
      return node;
    }

    final once = pass(rw.rewrittenRoot, record: true);
    final twice = pass(once, record: false);
    final idempotent = once.structuralEquals(twice);

    return SimplifyResult(
      rewriteResult: rw,
      simplifiedRoot: once,
      ledger: List.unmodifiable([...rw.ledger, ...addedEntries]),
      idempotent: idempotent,
    );
  }
}
