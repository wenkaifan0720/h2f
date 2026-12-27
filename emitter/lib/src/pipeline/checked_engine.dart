/// Stage 5 Checked-Candidate Engine: Finite Ledger, Batched Rollback,
/// Cold-Cache Final Replay, and Reverse-Order Pixel-Budget Retirement
/// (`I/p0/TESTS.md`, `E/p0/PIPELINE.md`, `P1.md` milestone 3 & 4, rulings 60-62, 74, 88, 89, 91, 93).
library;

import 'comparator.dart';

/// One applied, declined, shadowed, or reverted site recorded by [CheckedRuleEngine].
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
    this.guardsChecked = const [],
  });

  final String occurrenceId;
  final int stage;
  final String ruleId;
  final String ruleKind;
  final String sourceNodeId;
  final String boxId;
  final String referencePart;
  final String candidatePart;
  final String status;
  final String reason;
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
  };
}

/// A checked candidate site in the finite Stage-5 ledger (ordered outermost context -> source order -> rule ID).
class CheckedCandidateSite {
  const CheckedCandidateSite({
    required this.siteId,
    required this.ruleId,
    required this.sourceNodeId,
    required this.boxId,
    required this.referencePart,
    required this.candidatePart,
    required this.overlapsWith,
    required this.partGatePassed,
    required this.lifetimePassed,
  });

  final String siteId;
  final String ruleId;
  final String sourceNodeId;
  final String boxId;
  final String referencePart;
  final String candidatePart;

  /// Site IDs whose write footprint overlaps this site (first eligible wins; others are `shadowed`).
  final Set<String> overlapsWith;
  final bool partGatePassed;
  final bool lifetimePassed;
}

/// Evaluation outcome of running a composed set of active candidate site IDs through the comparator.
class TrialEvaluation {
  const TrialEvaluation({
    required this.verdict,
    required this.blamedSiteIds,
    required this.unlocatedPixelBudgetOnly,
    required this.visitedTuples,
    required this.domainComplete,
  });

  final ComparisonVerdict verdict;

  /// Sites blamed for localized geometry/baseline/glyph/semantics/action failures.
  final Set<String> blamedSiteIds;

  /// True when every localized channel passed and ONLY the composed whole-frame pixel budget failed.
  final bool unlocatedPixelBudgetOnly;

  /// Concrete input tuples verified in this trial (`complete` vs `sampled`, ruling 62).
  final int visitedTuples;
  final bool domainComplete;
}

typedef TrialRunner = TrialEvaluation Function(Set<String> activeSiteIds, {required bool coldCache});

class CheckedEngineResult {
  const CheckedEngineResult({
    required this.acceptedSiteIds,
    required this.rejectedSiteIds,
    required this.shadowedSiteIds,
    required this.retiredAtCapSiteIds,
    required this.retiredByPixelBudgetSiteIds,
    required this.retiredThatPassAloneCount,
    required this.trialAttemptsUsed,
    required this.finalReplayAttemptsUsed,
    required this.domainCoverageLabel,
    required this.visitedTuples,
    required this.ledgerEntries,
  });

  final Set<String> acceptedSiteIds;
  final Set<String> rejectedSiteIds;
  final Set<String> shadowedSiteIds;
  final Set<String> retiredAtCapSiteIds;
  final Set<String> retiredByPixelBudgetSiteIds;

  /// Ruling 93: count of candidates retired by reverse-order budget settlement that pass when tried alone.
  final int retiredThatPassAloneCount;
  final int trialAttemptsUsed;
  final int finalReplayAttemptsUsed;
  final String domainCoverageLabel; // 'complete on the domain' | 'sampled' | 'reference-only'
  final int visitedTuples;
  final List<LedgerEntry> ledgerEntries;
}

class CheckedRuleEngine {
  /// Execute the finite Stage-5 checked-candidate protocol:
  /// 1. Filter by part-closure (rulings 82/86), lifetime (ruling 87), and non-overlapping footprint (`shadowed`).
  /// 2. Batched trials up to [maxTrialAttempts] (v1 default = 4: 1 initial batch + up to 3 rollback passes).
  ///    Unlocated whole-frame pixel-budget excess is deferred to step 3.
  /// 3. Final cold-cache replay over the intersected common domain. If ONLY whole-frame pixel budget fails,
  ///    retire the last still-active candidate in **reverse public ledger order** (ruling 93), up to
  ///    [maxFinalReplays].
  /// 4. At any cap, revert all unverified candidates back to the immutable reference **R**.
  static CheckedEngineResult run({
    required List<CheckedCandidateSite> orderedLedger,
    required TrialRunner runner,
    int maxTrialAttempts = 4,
    int maxFinalReplays = 4,
    bool isolateByFamily = false,
  }) {
    final eligible = <CheckedCandidateSite>[];
    final rejected = <String>{};
    final shadowed = <String>{};
    final retiredAtCap = <String>{};
    final retiredPixel = <String>{};
    final reasonBySite = <String, String>{};
    final siteById = {for (final s in orderedLedger) s.siteId: s};

    // 1. Preflight gates (part-closure, lifetime) & overlap shadowing in public ledger order.
    final activeIds = <String>[];
    for (final site in orderedLedger) {
      if (!site.partGatePassed) {
        rejected.add(site.siteId);
        reasonBySite[site.siteId] = 'ruling-82:part-gate-blocked';
        continue;
      }
      if (!site.lifetimePassed) {
        rejected.add(site.siteId);
        reasonBySite[site.siteId] = 'ruling-87:lifetime-blocked';
        continue;
      }
      eligible.add(site);
    }

    List<String> selectCompatible(Set<String> excluded) {
      shadowed.clear();
      final picked = <String>[];
      final pickedSet = <String>{};
      for (final s in eligible) {
        if (excluded.contains(s.siteId)) continue;
        if (s.overlapsWith.any(pickedSet.contains)) {
          shadowed.add(s.siteId);
          reasonBySite[s.siteId] = 'shadowed-by-earlier-ledger-entry';
          continue;
        }
        picked.add(s.siteId);
        pickedSet.add(s.siteId);
      }
      return picked;
    }

    // 2. Batched localized trials (cap = maxTrialAttempts).
    var trialAttempts = 0;
    var batchSettled = false;
    var lastEval = const TrialEvaluation(
      verdict: ComparisonVerdict(passed: true, rejections: []),
      blamedSiteIds: {},
      unlocatedPixelBudgetOnly: false,
      visitedTuples: 0,
      domainComplete: true,
    );

    activeIds
      ..clear()
      ..addAll(selectCompatible(rejected));

    while (activeIds.isNotEmpty && trialAttempts < maxTrialAttempts) {
      trialAttempts++;
      lastEval = runner(activeIds.toSet(), coldCache: false);
      if (lastEval.verdict.passed) {
        batchSettled = true;
        break;
      }
      if (lastEval.unlocatedPixelBudgetOnly) {
        // Optional deterministic family-bisection before final replay when many sites are active.
        if (isolateByFamily && activeIds.length > maxFinalReplays) {
          final families = <String, List<String>>{};
          for (final id in activeIds) {
            families.putIfAbsent(siteById[id]!.ruleId, () => []).add(id);
          }
          if (families.length >= 2) {
            // Test each rule family in deterministic order; reject families that fail alone.
            final failingFams = <String>{};
            for (final entry in families.entries) {
              final fEval = runner(entry.value.toSet(), coldCache: false);
              if (!fEval.verdict.passed) {
                failingFams.add(entry.key);
                for (final sid in entry.value) {
                  rejected.add(sid);
                  reasonBySite[sid] = 'family-isolated-rejected:${fEval.verdict.rejections.join(',')}';
                }
              }
            }
            if (failingFams.isNotEmpty) {
              activeIds
                ..clear()
                ..addAll(selectCompatible(rejected));
              continue;
            }
            // Every family passes alone, yet their composition exceeds the whole-frame
            // pixel budget: greedily compose families (structural layout & paint first,
            // raster/text last) so innocent families stay accepted instead of hitting
            // the final-replay cap.
            const familyPriority = ['C-COL', 'C-FLEX', 'C-GRID', 'C-RATIO', 'C-CLIP', 'C-DECOR', 'C-IMAGE', 'C-TEXT'];
            final orderedFams = families.keys.toList()
              ..sort((a, b) {
                final ia = familyPriority.indexOf(a);
                final ib = familyPriority.indexOf(b);
                final pa = ia < 0 ? 99 : ia;
                final pb = ib < 0 ? 99 : ib;
                return pa != pb ? pa.compareTo(pb) : a.compareTo(b);
              });
            final kept = <String>[];
            final droppedFams = <String>{};
            for (final fam in orderedFams) {
              final cand = [...kept, ...families[fam]!];
              if (kept.isEmpty) {
                kept.addAll(families[fam]!);
                continue;
              }
              final cEval = runner(cand.toSet(), coldCache: false);
              if (cEval.verdict.passed) {
                kept.addAll(families[fam]!);
              } else {
                droppedFams.add(fam);
                for (final sid in families[fam]!) {
                  rejected.add(sid);
                  reasonBySite[sid] = 'family-budget-rejected:${cEval.verdict.rejections.join(',')}';
                }
              }
            }
            if (droppedFams.isNotEmpty) {
              activeIds
                ..clear()
                ..addAll(selectCompatible(rejected));
              continue;
            }
          }
        }
        batchSettled = true;
        break;
      }
      // Localized failure: permanently reject blamed sites (or bisect if opaque & isolateByFamily enabled).
      final activeSet = activeIds.toSet();
      final directBlamed = lastEval.blamedSiteIds.intersection(activeSet);
      if (isolateByFamily && (directBlamed.isEmpty || directBlamed.length == activeSet.length) && activeIds.length > 1) {
        // Deterministic midpoint split to isolate failing half without discarding innocent sites.
        final mid = activeIds.length ~/ 2;
        final left = activeIds.sublist(0, mid);
        final right = activeIds.sublist(mid);
        final leftEval = runner(left.toSet(), coldCache: false);
        final rightEval = runner(right.toSet(), coldCache: false);
        if (leftEval.verdict.passed && !rightEval.verdict.passed) {
          for (final id in right) {
            rejected.add(id);
            reasonBySite[id] = 'bisect-rejected:${rightEval.verdict.rejections.join(',')}';
          }
          activeIds
            ..clear()
            ..addAll(selectCompatible(rejected));
          continue;
        }
        if (rightEval.verdict.passed && !leftEval.verdict.passed) {
          for (final id in left) {
            rejected.add(id);
            reasonBySite[id] = 'bisect-rejected:${leftEval.verdict.rejections.join(',')}';
          }
          activeIds
            ..clear()
            ..addAll(selectCompatible(rejected));
          continue;
        }
      }
      final toRevert = directBlamed.isEmpty ? activeSet : directBlamed;
      for (final id in toRevert) {
        rejected.add(id);
        reasonBySite[id] = 'comparator-rejected:${lastEval.verdict.rejections.join(',')}';
      }
      activeIds
        ..clear()
        ..addAll(selectCompatible(rejected));
    }

    if (activeIds.isNotEmpty && !batchSettled) {
      // Trial cap reached without settling: retire all remaining unverified sites to reference R.
      for (final id in activeIds) {
        retiredAtCap.add(id);
        reasonBySite[id] = 'retired-at-trial-cap($maxTrialAttempts)';
      }
      activeIds.clear();
    }

    // 3. Final cold-cache replay + reverse-ledger pixel-budget retirement (ruling 93).
    var finalReplays = 0;
    var finalPassed = activeIds.isEmpty;
    while (activeIds.isNotEmpty && finalReplays < maxFinalReplays) {
      finalReplays++;
      lastEval = runner(activeIds.toSet(), coldCache: true);
      if (lastEval.verdict.passed) {
        finalPassed = true;
        break;
      }
      if (lastEval.unlocatedPixelBudgetOnly) {
        // Retire the LAST still-active candidate in reverse public ledger order (ruling 93).
        final victim = activeIds.removeLast();
        retiredPixel.add(victim);
        reasonBySite[victim] = 'retired-whole-frame-pixel-budget-reverse-order';
        continue;
      }
      // Unexpected cold-cache localized failure: revert blamed (or all) to reference R.
      final toRevert = lastEval.blamedSiteIds.isEmpty ? activeIds.toSet() : lastEval.blamedSiteIds.intersection(activeIds.toSet());
      for (final id in toRevert) {
        rejected.add(id);
        reasonBySite[id] = 'cold-cache-rejected:${lastEval.verdict.rejections.join(',')}';
      }
      activeIds.removeWhere(toRevert.contains);
    }

    if (activeIds.isNotEmpty && !finalPassed) {
      for (final id in activeIds) {
        retiredAtCap.add(id);
        reasonBySite[id] = 'retired-at-final-replay-cap($maxFinalReplays)';
      }
      activeIds.clear();
    }

    // Ruling 93: count how many pixel-budget-retired candidates pass when evaluated alone.
    var retiredPassAlone = 0;
    for (final id in retiredPixel) {
      final solo = runner({id}, coldCache: true);
      if (solo.verdict.passed) retiredPassAlone++;
    }

    final accepted = activeIds.toSet();
    final entries = <LedgerEntry>[];
    for (final site in orderedLedger) {
      final status = accepted.contains(site.siteId)
          ? 'applied'
          : shadowed.contains(site.siteId)
              ? 'shadowed'
              : (retiredAtCap.contains(site.siteId) || retiredPixel.contains(site.siteId))
                  ? 'reverted'
                  : 'declined';
      entries.add(
        LedgerEntry(
          occurrenceId: site.siteId,
          stage: 5,
          ruleId: site.ruleId,
          ruleKind: 'checked',
          sourceNodeId: site.sourceNodeId,
          boxId: site.boxId,
          referencePart: site.referencePart,
          candidatePart: site.candidatePart,
          status: status,
          reason: reasonBySite[site.siteId] ?? (status == 'applied' ? 'verified-by-cold-cache-comparator' : 'unverified'),
        ),
      );
    }

    final coverage = accepted.isEmpty
        ? 'reference-only'
        : (lastEval.domainComplete ? 'complete on the domain' : 'sampled');

    return CheckedEngineResult(
      acceptedSiteIds: Set.unmodifiable(accepted),
      rejectedSiteIds: Set.unmodifiable(rejected),
      shadowedSiteIds: Set.unmodifiable(shadowed),
      retiredAtCapSiteIds: Set.unmodifiable(retiredAtCap),
      retiredByPixelBudgetSiteIds: Set.unmodifiable(retiredPixel),
      retiredThatPassAloneCount: retiredPassAlone,
      trialAttemptsUsed: trialAttempts,
      finalReplayAttemptsUsed: finalReplays,
      domainCoverageLabel: coverage,
      visitedTuples: lastEval.visitedTuples,
      ledgerEntries: List.unmodifiable(entries),
    );
  }
}
