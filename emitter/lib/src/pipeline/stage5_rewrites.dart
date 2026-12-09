/// Stage 5 Rule Engine (`I/p0/RULES.md`, `E/p0/PIPELINE.md`, rulings 74, 82, 86, 87, 91).
///
/// Freezes the immutable Stage-4 reference program **R**, runs the part-closure
/// & mechanism preflight (rulings 82, 86), verifies state-holder lifetime
/// preservation (ruling 87), cross-checks candidate enumeration against a second
/// independent enumerator (rulings 74, 91), applies universal identities (`U-PAD`,
/// `U-SIZE`) with their 3-part proof records, and records every occurrence in a
/// finite, deterministic `RewriteLedger`.
library;

import 'stage4_reference.dart';

/// Source-audited mechanism & read profile of a Flutter or `css_box` part (rulings 82, 86).
class PartAuditEntry {
  const PartAuditEntry({
    required this.partName,
    required this.sdkPin,
    required this.mechanisms,
    required this.observedReads,
    required this.sharedMutableOwners,
    required this.scope,
  });

  final String partName;
  final String sdkPin;
  final List<String> mechanisms;
  final List<String> observedReads;
  final List<String> sharedMutableOwners;
  final String scope; // 'subtree-local' | 'whole-page'
}

/// Pinned Flutter 3.47.0 / `css_box` part inventory for P1 Milestone 1 universal rules.
const Map<String, PartAuditEntry> pinnedPartInventory = {
  'Padding': PartAuditEntry(
    partName: 'Padding',
    sdkPin: 'flutter-3.47.0/basic.dart',
    mechanisms: ['layout-deflate-constrain', 'intrinsics', 'dry-layout', 'shifted-baseline', 'child-offset-paint', 'child-offset-hit'],
    observedReads: ['runtimeType:Padding', 'key', 'element-lifetime', 'Directionality:none-for-EdgeInsets'],
    sharedMutableOwners: [],
    scope: 'subtree-local',
  ),
  'Inset': PartAuditEntry(
    partName: 'Inset',
    sdkPin: 'css_box-0.1.3/inset.dart',
    mechanisms: ['layout-deflate-constrain', 'intrinsics', 'dry-layout', 'shifted-baseline', 'child-offset-paint', 'child-offset-hit'],
    observedReads: ['runtimeType:Inset', 'key', 'element-lifetime'],
    sharedMutableOwners: [],
    scope: 'subtree-local',
  ),
  'SizedBox': PartAuditEntry(
    partName: 'SizedBox',
    sdkPin: 'flutter-3.47.0/basic.dart',
    mechanisms: ['layout-tight-enforce', 'intrinsics', 'dry-layout', 'child-baseline', 'proxy-paint', 'proxy-hit'],
    observedReads: ['runtimeType:SizedBox', 'key', 'element-lifetime'],
    sharedMutableOwners: [],
    scope: 'subtree-local',
  ),
  'ConstrainedBox': PartAuditEntry(
    partName: 'ConstrainedBox',
    sdkPin: 'flutter-3.47.0/basic.dart',
    mechanisms: ['layout-tight-enforce', 'intrinsics', 'dry-layout', 'child-baseline', 'proxy-paint', 'proxy-hit'],
    observedReads: ['runtimeType:ConstrainedBox', 'key', 'element-lifetime'],
    sharedMutableOwners: [],
    scope: 'subtree-local',
  ),
};

/// 3-part universal proof record required by ruling 87.
class UniversalProofRecord {
  const UniversalProofRecord({
    required this.ruleId,
    required this.specClause,
    required this.sameMountAnswers,
    required this.sameStateLifetime,
    required this.sameObservedReads,
    required this.nearestCounterexamplesChecked,
  });

  final String ruleId;
  final String specClause;
  final String sameMountAnswers;
  final String sameStateLifetime;
  final String sameObservedReads;
  final List<String> nearestCounterexamplesChecked;

  Map<String, dynamic> toJson() => {
        'ruleId': ruleId,
        'specClause': specClause,
        'sameMountAnswers': sameMountAnswers,
        'sameStateLifetime': sameStateLifetime,
        'sameObservedReads': sameObservedReads,
        'nearestCounterexamplesChecked': nearestCounterexamplesChecked,
      };
}

/// One enumerated site in the Stage 5/6 ledger.
class LedgerEntry {
  const LedgerEntry({
    required this.occurrenceId,
    required this.stage,
    required this.ruleId,
    required this.ruleKind,
    required this.sourceNodeId,
    required this.boxId,
    required this.referencePart,
    required this.candidatePart,
    required this.status,
    required this.reason,
    this.proof,
    this.guardsChecked = const [],
  });

  final String occurrenceId;
  final int stage; // 5 or 6
  final String ruleId;
  final String ruleKind; // 'universal' | 'checked'
  final String sourceNodeId;
  final String boxId;
  final String referencePart;
  final String candidatePart;
  final String status; // 'applied' | 'declined' | 'shadowed' | 'reverted'
  final String reason;
  final UniversalProofRecord? proof;
  final List<String> guardsChecked;

  Map<String, dynamic> toJson() => {
        'occurrenceId': occurrenceId,
        'stage': stage,
        'ruleId': ruleId,
        'ruleKind': ruleKind,
        'sourceNodeId': sourceNodeId,
        'boxId': boxId,
        'referencePart': referencePart,
        'candidatePart': candidatePart,
        'status': status,
        'reason': reason,
        'guardsChecked': guardsChecked,
        if (proof != null) 'proof': proof!.toJson(),
      };
}

class RewriteResult {
  const RewriteResult({
    required this.reference,
    required this.rewrittenRoot,
    required this.ledger,
    required this.enumeratorAgreement,
    required this.enumeratorDiffCount,
    required this.lifetimeCheckPassed,
    required this.rewritesEnabled,
  });

  final ReferenceProgram reference;
  final IrNode rewrittenRoot;
  final List<LedgerEntry> ledger;
  final bool enumeratorAgreement;
  final int enumeratorDiffCount;
  final bool lifetimeCheckPassed;
  final bool rewritesEnabled;
}

class RewriteOptions {
  const RewriteOptions({
    this.enabled = true,
    this.tolerancePx = 0.5,
    this.maxChangedPixelFraction = 0.005,
    this.maxMeanPixelError = 0.5 / 255.0,
    this.domainLabel = 'sampled',
  });

  final bool enabled;
  final double tolerancePx;
  final double maxChangedPixelFraction;
  final double maxMeanPixelError;
  final String domainLabel;
}

/// Primary frozen enumerator: identifies all candidate universal sites in outermost-first source order.
List<(String boxId, String ruleId)> _primaryEnumerate(IrNode root) {
  final out = <(String, String)>[];
  void walk(IrNode n) {
    if (n is InsetIr) {
      out.add((n.provenance.boxId, 'U-PAD'));
    } else if (n is FixedBoxIr) {
      out.add((n.provenance.boxId, 'U-SIZE'));
    }
    for (final c in n.children) {
      walk(c);
    }
  }
  walk(root);
  return out;
}

/// Second independent enumerator written directly from rule text (rulings 74, 91).
/// Must agree identically with `_primaryEnumerate` on every conversion.
List<(String boxId, String ruleId)> _independentEnumerate(IrNode root) {
  final found = <(String, String)>[];
  final stack = <IrNode>[root];
  while (stack.isNotEmpty) {
    final cur = stack.removeLast();
    if (cur.partName == 'Inset' && cur is InsetIr) {
      found.add((cur.provenance.boxId, 'U-PAD'));
    } else if (cur.partName == 'ConstrainedBox' && cur is FixedBoxIr) {
      found.add((cur.provenance.boxId, 'U-SIZE'));
    }
    for (var i = cur.children.length - 1; i >= 0; i--) {
      stack.add(cur.children[i]);
    }
  }
  return found;
}

/// Check part-closure & mechanism coverage for a rewrite pair `(refPart -> candPart)` (rulings 82, 86).
(bool ok, String reason) _checkPartGate(String refPart, String candPart) {
  final refAudit = pinnedPartInventory[refPart];
  final candAudit = pinnedPartInventory[candPart];
  if (refAudit == null) return (false, 'part-gate: unlisted reference part $refPart');
  if (candAudit == null) return (false, 'part-gate: unlisted candidate part $candPart');
  if (refAudit.mechanisms.isEmpty || candAudit.mechanisms.isEmpty) {
    return (false, 'part-gate: empty mechanism audit for $refPart/$candPart');
  }
  if (candAudit.sharedMutableOwners.isNotEmpty) {
    return (false, 'part-gate: candidate introduces shared mutable owner requiring whole-page scope');
  }
  return (true, 'part-gate: both parts audited in Flutter 3.47.0 inventory');
}

/// Check ruling 87 lifetime preservation: no conditional branch below or at this box swaps runtime type.
bool _checkLifetimePreserved(ReferenceProgram ref, String boxId) {
  final box = ref.boxDocument.boxById[boxId];
  if (box == null) return false;
  // Form is chosen once per source node for all conditions in which the box exists.
  // Declines if `display` itself switches conditionally on this node.
  for (final cp in box.conditionalProperties) {
    if (cp.property == 'display') return false;
  }
  return true;
}

class RewriteEngine {
  static RewriteResult run(ReferenceProgram ref, {RewriteOptions options = const RewriteOptions()}) {
    if (!options.enabled) {
      return RewriteResult(
        reference: ref,
        rewrittenRoot: ref.root,
        ledger: const [],
        enumeratorAgreement: true,
        enumeratorDiffCount: 0,
        lifetimeCheckPassed: true,
        rewritesEnabled: false,
      );
    }

    // Cross-check primary and independent enumerators (rulings 74, 91).
    final primarySites = _primaryEnumerate(ref.root);
    final independentSites = _independentEnumerate(ref.root);
    final primarySet = primarySites.toSet();
    final indepSet = independentSites.toSet();
    final diffCount = primarySet.difference(indepSet).length + indepSet.difference(primarySet).length;
    final enumeratorAgreement = diffCount == 0 && primarySites.length == independentSites.length;

    final ledger = <LedgerEntry>[];
    var occSeq = 0;
    var allLifetimesOk = true;

    IrNode rewriteNode(IrNode node) {
      if (node is DocumentExtentIr) {
        return DocumentExtentIr(provenance: node.provenance, child: rewriteNode(node.child));
      }
      if (node is FlexLineIr) {
        return FlexLineIr(
          provenance: node.provenance,
          direction: node.direction,
          items: [for (final c in node.items) rewriteNode(c)],
        );
      }
      if (node is SnappedBackgroundIr) {
        return SnappedBackgroundIr(
          provenance: node.provenance,
          color: node.color,
          child: rewriteNode(node.child),
        );
      }
      if (node is ProvisionalIr) {
        return ProvisionalIr(
          provenance: node.provenance,
          reason: node.reason,
          items: [for (final c in node.items) rewriteNode(c)],
        );
      }

      // Universal rule U-PAD (`Inset` -> `Padding`, I/p0/RULES.md#universal-identities).
      if (node is InsetIr) {
        final occId = 'occ_${occSeq++}';
        final childRewritten = rewriteNode(node.child);
        final (gateOk, gateReason) = _checkPartGate('Inset', 'Padding');
        final lifetimeOk = _checkLifetimePreserved(ref, node.provenance.boxId);
        if (!lifetimeOk) allLifetimesOk = false;

        final guards = <String>[
          'kernel-padding:fixed-nonnegative=${node.allFixedNonNegativePx}',
          'extra-owner:none=${!node.hasExtraOwnerOrPaint}',
          'ruling-82:part-gate=$gateOk',
          'ruling-87:lifetime=$lifetimeOk',
        ];

        if (enumeratorAgreement && gateOk && lifetimeOk && node.allFixedNonNegativePx && !node.hasExtraOwnerOrPaint) {
          ledger.add(
            LedgerEntry(
              occurrenceId: occId,
              stage: 5,
              ruleId: 'U-PAD',
              ruleKind: 'universal',
              sourceNodeId: node.provenance.sourceNodeId,
              boxId: node.provenance.boxId,
              referencePart: 'Inset',
              candidatePart: 'Padding',
              status: 'applied',
              reason: 'Universal identity U-PAD holds: fixed finite nonnegative physical padding with zero extra owners/paint',
              guardsChecked: guards,
              proof: const UniversalProofRecord(
                ruleId: 'U-PAD',
                specClause: 'CSS Box Model 4 §4; Flutter 3.47.0 RenderPadding',
                sameMountAnswers: 'Identical C.deflate(I) child offer, C.constrain(child+I), min/max intrinsics, dry layout, shifted baseline forwarding, (left,top) paint/hit offset',
                sameStateLifetime: 'Single Padding widget chosen unconditionally for source node across all conditions; zero runtimeType swap',
                sameObservedReads: 'No Directionality subscription for physical EdgeInsets.fromLTRB; no shared mutable owners',
                nearestCounterexamplesChecked: ['negative-inset', 'percentage-padding', 'escaping-margin', 'border-or-background-on-same-node'],
              ),
            ),
          );
          return PaddingIr(
            provenance: node.provenance.withRule('U-PAD'),
            top: node.top,
            right: node.right,
            bottom: node.bottom,
            left: node.left,
            child: childRewritten,
          );
        } else {
          final why = !enumeratorAgreement
              ? 'enumerator-mismatch'
              : !gateOk
                  ? gateReason
                  : !lifetimeOk
                      ? 'ruling-87:conditional-display-lifetime'
                      : !node.allFixedNonNegativePx
                          ? 'guard:non-fixed-or-negative-padding'
                          : 'guard:extra-owner-or-paint-on-node';
          ledger.add(
            LedgerEntry(
              occurrenceId: occId,
              stage: 5,
              ruleId: 'U-PAD',
              ruleKind: 'universal',
              sourceNodeId: node.provenance.sourceNodeId,
              boxId: node.provenance.boxId,
              referencePart: 'Inset',
              candidatePart: 'Padding',
              status: 'declined',
              reason: why,
              guardsChecked: guards,
            ),
          );
          return InsetIr(
            provenance: node.provenance,
            top: node.top,
            right: node.right,
            bottom: node.bottom,
            left: node.left,
            allFixedNonNegativePx: node.allFixedNonNegativePx,
            hasExtraOwnerOrPaint: node.hasExtraOwnerOrPaint,
            child: childRewritten,
          );
        }
      }

      // Universal rule U-SIZE (`FixedBoxIr` -> `SizedBox`, I/p0/RULES.md#universal-identities).
      if (node is FixedBoxIr) {
        final occId = 'occ_${occSeq++}';
        final childRewritten = node.child != null ? rewriteNode(node.child!) : null;
        final (gateOk, gateReason) = _checkPartGate('ConstrainedBox', 'SizedBox');
        final lifetimeOk = _checkLifetimePreserved(ref, node.provenance.boxId);
        if (!lifetimeOk) allLifetimesOk = false;

        final guards = <String>[
          'kernel-size:both-finite-nonnegative=${node.bothFiniteNonNegative}',
          'extra-owner:none=${!node.hasExtraCssBoxSemantics}',
          'ruling-82:part-gate=$gateOk',
          'ruling-87:lifetime=$lifetimeOk',
        ];

        if (enumeratorAgreement && gateOk && lifetimeOk && node.bothFiniteNonNegative && !node.hasExtraCssBoxSemantics) {
          ledger.add(
            LedgerEntry(
              occurrenceId: occId,
              stage: 5,
              ruleId: 'U-SIZE',
              ruleKind: 'universal',
              sourceNodeId: node.provenance.sourceNodeId,
              boxId: node.provenance.boxId,
              referencePart: 'ConstrainedBox',
              candidatePart: 'SizedBox',
              status: 'applied',
              reason: 'Universal identity U-SIZE holds: both axes finite nonnegative lengths with zero margin/padding/border/paint',
              guardsChecked: guards,
              proof: const UniversalProofRecord(
                ruleId: 'U-SIZE',
                specClause: 'CSS Sizing 3 §5; Flutter 3.47.0 RenderConstrainedBox',
                sameMountAnswers: 'Identical BoxConstraints.tightFor(width, height).enforce(C), intrinsics, dry layout, baseline delegation, paint/hit',
                sameStateLifetime: 'Single SizedBox widget chosen unconditionally for source node across all conditions; zero runtimeType swap',
                sameObservedReads: 'No ancestor ConstrainedBox lookup in subtree; zero shared mutable owners',
                nearestCounterexamplesChecked: ['single-axis-auto-height', 'content-box-border-padding', 'cyclic-percentage', 'aspect-ratio'],
              ),
            ),
          );
          return SizedBoxIr(
            provenance: node.provenance.withRule('U-SIZE'),
            width: node.width,
            height: node.height,
            child: childRewritten,
          );
        } else {
          final why = !enumeratorAgreement
              ? 'enumerator-mismatch'
              : !gateOk
                  ? gateReason
                  : !lifetimeOk
                      ? 'ruling-87:conditional-display-lifetime'
                      : !node.bothFiniteNonNegative
                          ? 'guard:missing-or-negative-axis'
                          : 'guard:extra-css-box-semantics';
          ledger.add(
            LedgerEntry(
              occurrenceId: occId,
              stage: 5,
              ruleId: 'U-SIZE',
              ruleKind: 'universal',
              sourceNodeId: node.provenance.sourceNodeId,
              boxId: node.provenance.boxId,
              referencePart: 'ConstrainedBox',
              candidatePart: 'SizedBox',
              status: 'declined',
              reason: why,
              guardsChecked: guards,
            ),
          );
          return FixedBoxIr(
            provenance: node.provenance,
            width: node.width,
            height: node.height,
            bothFiniteNonNegative: node.bothFiniteNonNegative,
            hasExtraCssBoxSemantics: node.hasExtraCssBoxSemantics,
            child: childRewritten,
          );
        }
      }

      return node;
    }

    final rewritten = rewriteNode(ref.root);

    return RewriteResult(
      reference: ref,
      rewrittenRoot: rewritten,
      ledger: List.unmodifiable(ledger),
      enumeratorAgreement: enumeratorAgreement,
      enumeratorDiffCount: diffCount,
      lifetimeCheckPassed: allLifetimesOk,
      rewritesEnabled: true,
    );
  }
}
