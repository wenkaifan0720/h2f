import 'package:h2f/src/pipeline/comparator.dart';
import 'package:test/test.dart';

void main() {
  const view = ViewSpec(physicalWidth: 780, physicalHeight: 1688, dprNum: 2, dprDen: 1);

  const box0 = BoxObservation(
    boxId: 'n1/block',
    parentBoxId: 'viewport/root',
    x: 0,
    y: 0,
    width: 390,
    height: 120,
    baseline: 18,
    clipId: 'clip0',
  );
  const box1 = BoxObservation(
    boxId: 'n2/text',
    parentBoxId: 'n1/block',
    x: 16,
    y: 16,
    width: 120,
    height: 20,
    baseline: 15,
    clipId: null,
  );
  const glyph0 = GlyphRunObservation(
    boxId: 'n2/text',
    charCount: 11,
    fontFamily: 'Helvetica',
    fontSize: 16,
    lineIndex: 0,
  );
  const sem0 = SemanticsObservation(nodeId: 'n3', role: 'link', label: 'Details', focusable: true);
  const sem1 = SemanticsObservation(nodeId: 'n4', role: 'button', label: 'Copy', focusable: true);
  const eff0 = ActionEffectRecord(
    effectId: 'eff0',
    kind: EffectKind.navigate,
    sourceNodeId: 'n3',
    targetUrl: 'https://example.test/next',
    targetContext: '_blank',
    referrerPolicy: 'no-referrer',
    downloadName: null,
    method: 'GET',
    payloadEntries: [('q', '1')],
    preventedReason: null,
  );
  const eff1 = ActionEffectRecord(
    effectId: 'eff1',
    kind: EffectKind.clipboardCopy,
    sourceNodeId: 'n4',
    targetUrl: null,
    targetContext: null,
    referrerPolicy: null,
    downloadName: null,
    method: null,
    payloadEntries: [('text/plain', 'copied')],
    preventedReason: null,
  );

  const roster = ComparisonRoster(
    owedBoxIds: ['n1/block', 'n2/text'],
    owedGlyphCharsByBoxId: {'n2/text': 11},
    owedSemanticsIds: ['n3', 'n4'],
    owedEffectsByStep: {
      0: [EffectKind.navigate],
      1: [EffectKind.clipboardCopy],
    },
    owedFontSizes: [16],
  );

  const step0 = SequenceStepRecord(
    stepIndex: 0,
    inputLabel: 'click-link',
    stateBeforeDigest: 'st0',
    stateAfterDigest: 'st1',
    boxes: [box0, box1],
    glyphRuns: [glyph0],
    semantics: [sem0, sem1],
    effects: [eff0],
    scalerFontSizes: [16],
  );
  const step1 = SequenceStepRecord(
    stepIndex: 1,
    inputLabel: 'copy-selection',
    stateBeforeDigest: 'st1',
    stateAfterDigest: 'st2',
    boxes: [box0, box1],
    glyphRuns: [glyph0],
    semantics: [sem0, sem1],
    effects: [eff1],
    scalerFontSizes: [16],
  );

  const baseRef = SequenceRecord(programId: 'ref-v1', view: view, declaredStepCount: 2, steps: [step0, step1]);
  const baseCand = SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [step0, step1]);
  const baseBudget = PixelBudgetObservation(
    changedFraction: 0.001,
    meanError: 0.1 / 255.0,
    rasterWidth: 780,
    rasterHeight: 1688,
  );

  test('Clean baseline comparison passes with all channels and rational DPR equivalence', () {
    final rationalEqCand = SequenceRecord(
      programId: 'cand-v1',
      view: const ViewSpec(physicalWidth: 780, physicalHeight: 1688, dprNum: 4, dprDen: 2),
      declaredStepCount: 2,
      steps: [step0, step1],
    );
    final v = ComparisonJudge.compare(
      roster: roster,
      reference: baseRef,
      candidate: rationalEqCand,
      pixelBudget: baseBudget,
    );
    expect(v.passed, isTrue, reason: '${v.rejections}');
  });

  test('Ruling 89 generated mutation test: every registered schema field x operator rejects', () {
    // Helper to build a mutated candidate (and optional mutated ref/budget) per (recordType, field, op).
    final cases = <(String, SequenceRecord, SequenceRecord, PixelBudgetObservation)>[
      // ViewSpec
      ('ViewSpec.physicalWidth.change', baseRef, SequenceRecord(programId: 'cand-v1', view: const ViewSpec(physicalWidth: 781, physicalHeight: 1688, dprNum: 2, dprDen: 1), declaredStepCount: 2, steps: [step0, step1]), baseBudget),
      ('ViewSpec.physicalWidth.zero', baseRef, SequenceRecord(programId: 'cand-v1', view: const ViewSpec(physicalWidth: 0, physicalHeight: 1688, dprNum: 2, dprDen: 1), declaredStepCount: 2, steps: [step0, step1]), baseBudget),
      ('ViewSpec.physicalHeight.change', baseRef, SequenceRecord(programId: 'cand-v1', view: const ViewSpec(physicalWidth: 780, physicalHeight: 1689, dprNum: 2, dprDen: 1), declaredStepCount: 2, steps: [step0, step1]), baseBudget),
      ('ViewSpec.physicalHeight.zero', baseRef, SequenceRecord(programId: 'cand-v1', view: const ViewSpec(physicalWidth: 780, physicalHeight: 0, dprNum: 2, dprDen: 1), declaredStepCount: 2, steps: [step0, step1]), baseBudget),
      ('ViewSpec.dprNum.change', baseRef, SequenceRecord(programId: 'cand-v1', view: const ViewSpec(physicalWidth: 780, physicalHeight: 1688, dprNum: 3, dprDen: 1), declaredStepCount: 2, steps: [step0, step1]), baseBudget),
      ('ViewSpec.dprNum.zero', baseRef, SequenceRecord(programId: 'cand-v1', view: const ViewSpec(physicalWidth: 780, physicalHeight: 1688, dprNum: 0, dprDen: 1), declaredStepCount: 2, steps: [step0, step1]), baseBudget),
      ('ViewSpec.dprDen.change', baseRef, SequenceRecord(programId: 'cand-v1', view: const ViewSpec(physicalWidth: 780, physicalHeight: 1688, dprNum: 2, dprDen: 3), declaredStepCount: 2, steps: [step0, step1]), baseBudget),
      ('ViewSpec.dprDen.zero', baseRef, SequenceRecord(programId: 'cand-v1', view: const ViewSpec(physicalWidth: 780, physicalHeight: 1688, dprNum: 2, dprDen: 0), declaredStepCount: 2, steps: [step0, step1]), baseBudget),

      // SequenceRecord
      ('SequenceRecord.programId.change-same-as-ref', baseRef, SequenceRecord(programId: 'ref-v1', view: view, declaredStepCount: 2, steps: [step0, step1]), baseBudget),
      ('SequenceRecord.programId.empty', baseRef, SequenceRecord(programId: '', view: view, declaredStepCount: 2, steps: [step0, step1]), baseBudget),
      ('SequenceRecord.declaredStepCount.truncate', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 1, steps: [step0, step1]), baseBudget),
      ('SequenceRecord.declaredStepCount.add', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 3, steps: [step0, step1]), baseBudget),
      ('SequenceRecord.steps.truncate', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [step0]), baseBudget),
      ('SequenceRecord.steps.reorder', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [step1, step0]), baseBudget),
      ('SequenceRecord.steps.repeat', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [step0, step0]), baseBudget),

      // SequenceStepRecord
      ('SequenceStepRecord.inputLabel.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'other', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('SequenceStepRecord.stateBeforeDigest.break-link', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [step0, const SequenceStepRecord(stepIndex: 1, inputLabel: 'copy-selection', stateBeforeDigest: 'BROKEN', stateAfterDigest: 'st2', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff1], scalerFontSizes: [16])]), baseBudget),
      ('SequenceStepRecord.stateBeforeDigest.empty', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: '', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('SequenceStepRecord.stateAfterDigest.break-link', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'BROKEN', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('SequenceStepRecord.stateAfterDigest.empty', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [step0, const SequenceStepRecord(stepIndex: 1, inputLabel: 'copy-selection', stateBeforeDigest: 'st1', stateAfterDigest: '', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff1], scalerFontSizes: [16])]), baseBudget),

      // Boxes + dual-side drop (ruling 88)
      ('SequenceStepRecord.boxes.drop', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('SequenceStepRecord.boxes.add', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1, BoxObservation(boxId: 'extra', parentBoxId: 'n1/block', x: 0, y: 0, width: 1, height: 1, baseline: null, clipId: null)], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('SequenceStepRecord.boxes.repeat', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('SequenceStepRecord.boxes.dual-side-drop',
        SequenceRecord(programId: 'ref-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]),
        SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]),
        baseBudget),

      // BoxObservation fields
      ('BoxObservation.parentBoxId.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, BoxObservation(boxId: 'n2/text', parentBoxId: 'WRONG', x: 16, y: 16, width: 120, height: 20, baseline: 15, clipId: null)], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('BoxObservation.x.change-over-tol', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, BoxObservation(boxId: 'n2/text', parentBoxId: 'n1/block', x: 16.6, y: 16, width: 120, height: 20, baseline: 15, clipId: null)], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('BoxObservation.y.change-over-tol', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, BoxObservation(boxId: 'n2/text', parentBoxId: 'n1/block', x: 16, y: 16.6, width: 120, height: 20, baseline: 15, clipId: null)], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('BoxObservation.width.change-over-tol', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, BoxObservation(boxId: 'n2/text', parentBoxId: 'n1/block', x: 16, y: 16, width: 120.6, height: 20, baseline: 15, clipId: null)], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('BoxObservation.height.change-over-tol', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, BoxObservation(boxId: 'n2/text', parentBoxId: 'n1/block', x: 16, y: 16, width: 120, height: 20.6, baseline: 15, clipId: null)], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('BoxObservation.baseline.drop-null', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, BoxObservation(boxId: 'n2/text', parentBoxId: 'n1/block', x: 16, y: 16, width: 120, height: 20, baseline: null, clipId: null)], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('BoxObservation.baseline.change-over-tol', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, BoxObservation(boxId: 'n2/text', parentBoxId: 'n1/block', x: 16, y: 16, width: 120, height: 20, baseline: 15.6, clipId: null)], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('BoxObservation.clipId.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [BoxObservation(boxId: 'n1/block', parentBoxId: 'viewport/root', x: 0, y: 0, width: 390, height: 120, baseline: 18, clipId: 'clip1'), box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),

      // GlyphRuns + dual-side drop/change
      ('SequenceStepRecord.glyphRuns.drop', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('SequenceStepRecord.glyphRuns.add', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0, glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('SequenceStepRecord.glyphRuns.dual-side-drop',
        SequenceRecord(programId: 'ref-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]),
        SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]),
        baseBudget),
      ('GlyphRunObservation.charCount.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [GlyphRunObservation(boxId: 'n2/text', charCount: 10, fontFamily: 'Helvetica', fontSize: 16, lineIndex: 0)], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('GlyphRunObservation.charCount.dual-side-change',
        SequenceRecord(programId: 'ref-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [GlyphRunObservation(boxId: 'n2/text', charCount: 9, fontFamily: 'Helvetica', fontSize: 16, lineIndex: 0)], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]),
        SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [GlyphRunObservation(boxId: 'n2/text', charCount: 9, fontFamily: 'Helvetica', fontSize: 16, lineIndex: 0)], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]),
        baseBudget),
      ('GlyphRunObservation.fontFamily.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [GlyphRunObservation(boxId: 'n2/text', charCount: 11, fontFamily: 'Arial', fontSize: 16, lineIndex: 0)], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('GlyphRunObservation.fontSize.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [GlyphRunObservation(boxId: 'n2/text', charCount: 11, fontFamily: 'Helvetica', fontSize: 15, lineIndex: 0)], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('GlyphRunObservation.lineIndex.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [GlyphRunObservation(boxId: 'n2/text', charCount: 11, fontFamily: 'Helvetica', fontSize: 16, lineIndex: 1)], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),

      // Semantics + dual-side drop
      ('SequenceStepRecord.semantics.drop', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('SequenceStepRecord.semantics.reorder', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem1, sem0], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('SequenceStepRecord.semantics.dual-side-drop',
        SequenceRecord(programId: 'ref-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0], effects: [eff0], scalerFontSizes: [16]), step1]),
        SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0], effects: [eff0], scalerFontSizes: [16]), step1]),
        baseBudget),
      ('SemanticsObservation.role.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [SemanticsObservation(nodeId: 'n3', role: 'button', label: 'Details', focusable: true), sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('SemanticsObservation.label.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [SemanticsObservation(nodeId: 'n3', role: 'link', label: 'Other', focusable: true), sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),
      ('SemanticsObservation.focusable.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [SemanticsObservation(nodeId: 'n3', role: 'link', label: 'Details', focusable: false), sem1], effects: [eff0], scalerFontSizes: [16]), step1]), baseBudget),

      // Effects + dual-side drop (ruling 72, 88)
      ('SequenceStepRecord.effects.drop', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [], scalerFontSizes: [16]), step1]), baseBudget),
      ('SequenceStepRecord.effects.add', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0, eff1], scalerFontSizes: [16]), step1]), baseBudget),
      ('SequenceStepRecord.effects.dual-side-drop',
        SequenceRecord(programId: 'ref-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [], scalerFontSizes: [16]), step1]),
        SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [], scalerFontSizes: [16]), step1]),
        baseBudget),
      ('ActionEffectRecord.kind.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [ActionEffectRecord(effectId: 'eff0', kind: EffectKind.download, sourceNodeId: 'n3', targetUrl: 'https://example.test/next', targetContext: '_blank', referrerPolicy: 'no-referrer', downloadName: null, method: 'GET', payloadEntries: [('q', '1')], preventedReason: null)], scalerFontSizes: [16]), step1]), baseBudget),
      ('ActionEffectRecord.targetContext.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [ActionEffectRecord(effectId: 'eff0', kind: EffectKind.navigate, sourceNodeId: 'n3', targetUrl: 'https://example.test/next', targetContext: '_self', referrerPolicy: 'no-referrer', downloadName: null, method: 'GET', payloadEntries: [('q', '1')], preventedReason: null)], scalerFontSizes: [16]), step1]), baseBudget),
      ('ActionEffectRecord.referrerPolicy.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [ActionEffectRecord(effectId: 'eff0', kind: EffectKind.navigate, sourceNodeId: 'n3', targetUrl: 'https://example.test/next', targetContext: '_blank', referrerPolicy: 'origin', downloadName: null, method: 'GET', payloadEntries: [('q', '1')], preventedReason: null)], scalerFontSizes: [16]), step1]), baseBudget),
      ('ActionEffectRecord.downloadName.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [ActionEffectRecord(effectId: 'eff0', kind: EffectKind.navigate, sourceNodeId: 'n3', targetUrl: 'https://example.test/next', targetContext: '_blank', referrerPolicy: 'no-referrer', downloadName: 'file.pdf', method: 'GET', payloadEntries: [('q', '1')], preventedReason: null)], scalerFontSizes: [16]), step1]), baseBudget),
      ('ActionEffectRecord.payloadEntries.change', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [ActionEffectRecord(effectId: 'eff0', kind: EffectKind.navigate, sourceNodeId: 'n3', targetUrl: 'https://example.test/next', targetContext: '_blank', referrerPolicy: 'no-referrer', downloadName: null, method: 'GET', payloadEntries: [('q', '2')], preventedReason: null)], scalerFontSizes: [16]), step1]), baseBudget),

      // Scaler font sizes + dual-side drop
      ('SequenceStepRecord.scalerFontSizes.drop', baseRef, SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: []), step1]), baseBudget),
      ('SequenceStepRecord.scalerFontSizes.dual-side-drop',
        SequenceRecord(programId: 'ref-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: []), step1]),
        SequenceRecord(programId: 'cand-v1', view: view, declaredStepCount: 2, steps: [const SequenceStepRecord(stepIndex: 0, inputLabel: 'click-link', stateBeforeDigest: 'st0', stateAfterDigest: 'st1', boxes: [box0, box1], glyphRuns: [glyph0], semantics: [sem0, sem1], effects: [eff0], scalerFontSizes: []), step1]),
        baseBudget),

      // PixelBudgetObservation
      ('PixelBudgetObservation.changedFraction.change-over-budget', baseRef, baseCand, const PixelBudgetObservation(changedFraction: 0.006, meanError: 0.1 / 255.0, rasterWidth: 780, rasterHeight: 1688)),
      ('PixelBudgetObservation.meanError.change-over-budget', baseRef, baseCand, const PixelBudgetObservation(changedFraction: 0.001, meanError: 0.6 / 255.0, rasterWidth: 780, rasterHeight: 1688)),
      ('PixelBudgetObservation.rasterWidth.change', baseRef, baseCand, const PixelBudgetObservation(changedFraction: 0.001, meanError: 0.1 / 255.0, rasterWidth: 781, rasterHeight: 1688)),
      ('PixelBudgetObservation.rasterHeight.change', baseRef, baseCand, const PixelBudgetObservation(changedFraction: 0.001, meanError: 0.1 / 255.0, rasterWidth: 780, rasterHeight: 1689)),
    ];

    // Verify 100% coverage of every (recordType, field, operator) in comparatorSchemaRegistry.
    final registeredKeys = <String>{
      for (final spec in comparatorSchemaRegistry)
        for (final op in spec.operators) '${spec.recordType}.${spec.fieldName}.$op',
    };
    final testedKeys = {for (final c in cases) c.$1};
    expect(registeredKeys.difference(testedKeys), isEmpty, reason: 'Uncovered schema field x operator pairs');

    for (final (label, r, c, b) in cases) {
      final v = ComparisonJudge.compare(roster: roster, reference: r, candidate: c, pixelBudget: b);
      expect(v.passed, isFalse, reason: 'Mutation $label unexpectedly PASSED comparator!');
      expect(v.rejections, isNotEmpty, reason: 'Mutation $label had empty rejections');
    }
  });
}
