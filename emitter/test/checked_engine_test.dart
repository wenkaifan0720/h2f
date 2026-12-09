import 'package:h2f/src/pipeline/checked_engine.dart';
import 'package:h2f/src/pipeline/comparator.dart';
import 'package:test/test.dart';

void main() {
  CheckedCandidateSite site(String id, String rule, {Set<String> overlaps = const {}, bool gate = true, bool life = true}) =>
      CheckedCandidateSite(
        siteId: id,
        ruleId: rule,
        sourceNodeId: 'n_$id',
        boxId: 'b_$id',
        referencePart: 'InlineFlow',
        candidatePart: 'Text',
        overlapsWith: overlaps,
        partGatePassed: gate,
        lifetimePassed: life,
      );

  test('P1 M3/M4 Path 1 & 2: accepts verified candidate and rejects blamed candidate with rollback', () {
    final ledger = [
      site('s1', 'C-TEXT'),
      site('s2', 'C-TEXT'),
      site('s3', 'C-DECOR', gate: false), // blocked by ruling 82 part-gate
    ];

    final res = CheckedRuleEngine.run(
      orderedLedger: ledger,
      runner: (active, {required coldCache}) {
        if (active.contains('s2')) {
          return const TrialEvaluation(
            verdict: ComparisonVerdict(passed: false, rejections: ['step-0:box-b_s2-height-tolerance']),
            blamedSiteIds: {'s2'},
            unlocatedPixelBudgetOnly: false,
            visitedTuples: 1425,
            domainComplete: false,
          );
        }
        return const TrialEvaluation(
          verdict: ComparisonVerdict(passed: true, rejections: []),
          blamedSiteIds: {},
          unlocatedPixelBudgetOnly: false,
          visitedTuples: 1425,
          domainComplete: false,
        );
      },
    );

    expect(res.acceptedSiteIds, {'s1'});
    expect(res.rejectedSiteIds, {'s2', 's3'});
    expect(res.domainCoverageLabel, 'sampled');
    expect(res.visitedTuples, 1425);
    expect(res.finalReplayAttemptsUsed, 1);
  });

  test('P1 M3/M4 Path 3: reverse-ledger pixel-budget retirement counts solo-passing victims (ruling 93)', () {
    final ledger = [site('s1', 'C-TEXT'), site('s2', 'C-DECOR'), site('s3', 'C-DECOR')];

    final res = CheckedRuleEngine.run(
      orderedLedger: ledger,
      runner: (active, {required coldCache}) {
        // Each site passes alone, but composing >= 2 sites exceeds the composed whole-frame pixel budget.
        if (active.length >= 2) {
          return const TrialEvaluation(
            verdict: ComparisonVerdict(passed: false, rejections: ['pixel-budget:exceeded']),
            blamedSiteIds: {},
            unlocatedPixelBudgetOnly: true,
            visitedTuples: 9603,
            domainComplete: true,
          );
        }
        return const TrialEvaluation(
          verdict: ComparisonVerdict(passed: true, rejections: []),
          blamedSiteIds: {},
          unlocatedPixelBudgetOnly: false,
          visitedTuples: 9603,
          domainComplete: true,
        );
      },
    );

    // Must retire s3 first, then s2 in reverse ledger order, leaving s1 accepted.
    expect(res.acceptedSiteIds, {'s1'});
    expect(res.retiredByPixelBudgetSiteIds, {'s3', 's2'});
    expect(res.retiredThatPassAloneCount, 2);
    expect(res.domainCoverageLabel, 'complete on the domain');
  });

  test('Retires entire unverified batch back to reference R when trial cap is reached', () {
    final ledger = [site('s1', 'C-TEXT'), site('s2', 'C-TEXT'), site('s3', 'C-TEXT')];
    var step = 0;
    final res = CheckedRuleEngine.run(
      orderedLedger: ledger,
      maxTrialAttempts: 2,
      runner: (active, {required coldCache}) {
        step++;
        return TrialEvaluation(
          verdict: const ComparisonVerdict(passed: false, rejections: ['step-0:box-mismatch']),
          blamedSiteIds: {active.first},
          unlocatedPixelBudgetOnly: false,
          visitedTuples: 100,
          domainComplete: false,
        );
      },
    );

    expect(step, 2);
    expect(res.acceptedSiteIds, isEmpty);
    expect(res.retiredAtCapSiteIds, {'s3'});
    expect(res.domainCoverageLabel, 'reference-only');
  });

  test('isolateByFamily isolates failing rule family on whole-frame pixel budget instead of discarding clean families', () {
    final ledger = [
      site('f1', 'C-FLEX'),
      site('f2', 'C-FLEX'),
      site('c1', 'C-COL'),
      site('c2', 'C-COL'),
      site('t1', 'C-TEXT'),
      site('t2', 'C-TEXT'),
    ];
    final res = CheckedRuleEngine.run(
      orderedLedger: ledger,
      maxTrialAttempts: 4,
      maxFinalReplays: 2,
      isolateByFamily: true,
      runner: (active, {required coldCache}) {
        final hasText = active.contains('t1') || active.contains('t2');
        return TrialEvaluation(
          verdict: ComparisonVerdict(passed: !hasText, rejections: hasText ? ['pixel-budget'] : const []),
          blamedSiteIds: const {},
          unlocatedPixelBudgetOnly: hasText,
          visitedTuples: 18,
          domainComplete: false,
        );
      },
    );

    expect(res.acceptedSiteIds, {'f1', 'f2', 'c1', 'c2'});
    expect(res.rejectedSiteIds, {'t1', 't2'});
    expect(res.retiredAtCapSiteIds, isEmpty);
    expect(res.domainCoverageLabel, 'sampled');
  });
}
