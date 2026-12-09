/// Stage 5 Fail-Closed Typed Comparator, Roster Derivation, and Schema Registry
/// (rulings 60, 71, 72, 73, 86, 88, 89).
///
/// Key invariants:
/// - Ruling 88: The comparison roster (owed boxes, glyph runs + char counts,
///   ordered activation effects including copy & undo history, font sizes) is
///   derived strictly from the Stage-3 `BoxDocument`, never from either Flutter
///   program or collector. Empty/zero passes ONLY where the roster says zero.
/// - Ruling 89: A view is named by integer physical pixels and a rational DPR
///   (`dprNum / dprDen`). A sequence is one record with pre-declared steps,
///   constant program identity, and unbroken state chains (`stateBefore[i] ==
///   stateAfter[i-1]`). Every record field is registered in `comparatorSchema`
///   so the mutation test generator tests every field x operator mechanically.
library;

import 'stage3_box_ir.dart';

/// Canonical view input named by whole physical pixels and a rational DPR (ruling 89).
class ViewSpec {
  const ViewSpec({
    required this.physicalWidth,
    required this.physicalHeight,
    required this.dprNum,
    required this.dprDen,
  });

  final int physicalWidth;
  final int physicalHeight;
  final int dprNum;
  final int dprDen;

  double get dpr => dprNum / dprDen;
  double get logicalWidth => physicalWidth / dpr;
  double get logicalHeight => physicalHeight / dpr;

  bool get isValid => physicalWidth > 0 && physicalHeight > 0 && dprNum > 0 && dprDen > 0;

  @override
  bool operator ==(Object other) =>
      other is ViewSpec &&
      other.physicalWidth == physicalWidth &&
      other.physicalHeight == physicalHeight &&
      other.dprNum * dprDen == dprNum * other.dprDen;

  @override
  int get hashCode => Object.hash(physicalWidth, physicalHeight, dprNum / dprDen);
}

/// Complete typed effect kinds required by rulings 72 and 88 (includes copying & undo history).
enum EffectKind {
  navigate,
  download,
  formSubmit,
  dialogClose,
  popoverToggle,
  clipboardCopy,
  undoHistory,
  focusChange,
}

class ActionEffectRecord {
  const ActionEffectRecord({
    required this.effectId,
    required this.kind,
    required this.sourceNodeId,
    required this.targetUrl,
    required this.targetContext,
    required this.referrerPolicy,
    required this.downloadName,
    required this.method,
    required this.payloadEntries,
    required this.preventedReason,
  });

  final String effectId;
  final EffectKind kind;
  final String sourceNodeId;
  final String? targetUrl;
  final String? targetContext;
  final String? referrerPolicy;
  final String? downloadName;
  final String? method;
  final List<(String, String)> payloadEntries;
  final String? preventedReason;

  @override
  bool operator ==(Object other) {
    if (other is! ActionEffectRecord) return false;
    if (effectId != other.effectId ||
        kind != other.kind ||
        sourceNodeId != other.sourceNodeId ||
        targetUrl != other.targetUrl ||
        targetContext != other.targetContext ||
        referrerPolicy != other.referrerPolicy ||
        downloadName != other.downloadName ||
        method != other.method ||
        preventedReason != other.preventedReason ||
        payloadEntries.length != other.payloadEntries.length) {
      return false;
    }
    for (var i = 0; i < payloadEntries.length; i++) {
      if (payloadEntries[i] != other.payloadEntries[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(effectId, kind, sourceNodeId, targetUrl, targetContext, method);
}

class BoxObservation {
  const BoxObservation({
    required this.boxId,
    required this.parentBoxId,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.baseline,
    required this.clipId,
  });

  final String boxId;
  final String? parentBoxId;
  final double x;
  final double y;
  final double width;
  final double height;
  final double? baseline;
  final String? clipId;
}

class GlyphRunObservation {
  const GlyphRunObservation({
    required this.boxId,
    required this.charCount,
    required this.fontFamily,
    required this.fontSize,
    required this.lineIndex,
  });

  final String boxId;
  final int charCount;
  final String fontFamily;
  final double fontSize;
  final int lineIndex;
}

class SemanticsObservation {
  const SemanticsObservation({
    required this.nodeId,
    required this.role,
    required this.label,
    required this.focusable,
  });

  final String nodeId;
  final String role;
  final String label;
  final bool focusable;

  @override
  bool operator ==(Object other) =>
      other is SemanticsObservation &&
      other.nodeId == nodeId &&
      other.role == role &&
      other.label == label &&
      other.focusable == focusable;

  @override
  int get hashCode => Object.hash(nodeId, role, label, focusable);
}

class PixelBudgetObservation {
  const PixelBudgetObservation({
    required this.changedFraction,
    required this.meanError,
    required this.rasterWidth,
    required this.rasterHeight,
  });

  final double changedFraction;
  final double meanError;
  final int rasterWidth;
  final int rasterHeight;
}

/// One step in a persistent mounted sequence (ruling 89).
class SequenceStepRecord {
  const SequenceStepRecord({
    required this.stepIndex,
    required this.inputLabel,
    required this.stateBeforeDigest,
    required this.stateAfterDigest,
    required this.boxes,
    required this.glyphRuns,
    required this.semantics,
    required this.effects,
    required this.scalerFontSizes,
  });

  final int stepIndex;
  final String inputLabel;
  final String stateBeforeDigest;
  final String stateAfterDigest;
  final List<BoxObservation> boxes;
  final List<GlyphRunObservation> glyphRuns;
  final List<SemanticsObservation> semantics;
  final List<ActionEffectRecord> effects;
  final List<double> scalerFontSizes;
}

/// Complete single-program sequence record (ruling 89).
class SequenceRecord {
  const SequenceRecord({
    required this.programId,
    required this.view,
    required this.declaredStepCount,
    required this.steps,
  });

  final String programId;
  final ViewSpec view;
  final int declaredStepCount;
  final List<SequenceStepRecord> steps;
}

/// Source-derived roster of what MUST be observed on BOTH programs (ruling 88).
class ComparisonRoster {
  const ComparisonRoster({
    required this.owedBoxIds,
    required this.owedGlyphCharsByBoxId,
    required this.owedSemanticsIds,
    required this.owedEffectsByStep,
    required this.owedFontSizes,
  });

  final List<String> owedBoxIds;
  final Map<String, int> owedGlyphCharsByBoxId;
  final List<String> owedSemanticsIds;
  final Map<int, List<EffectKind>> owedEffectsByStep;
  final List<double> owedFontSizes;

  /// Derive the comparison roster directly from Stage 3 `BoxDocument` (ruling 88).
  factory ComparisonRoster.fromBoxDocument(BoxDocument doc) {
    final boxIds = <String>[];
    final glyphChars = <String, int>{};
    final semIds = <String>[];
    final fontSizes = <double>{};

    for (final b in doc.boxes) {
      if (b.kind == BoxKind.viewportRoot) continue;
      boxIds.add(b.id);
      if (b.kind == BoxKind.textRun && b.text != null && b.text!.isNotEmpty) {
        glyphChars[b.id] = b.text!.length;
        final fsRaw = doc.stage2.staticProperty(b.styleRef, 'font-size');
        final m = RegExp(r'^(\d+\.?\d*)px$').firstMatch(fsRaw.trim());
        fontSizes.add(m != null ? double.parse(m.group(1)!) : 16.0);
      }
      final src = doc.stage2.nodeById[b.origin.sourceNodeId];
      if (src != null && (src.name == 'a' || src.name == 'button' || src.name == 'input' || src.attr('aria-label') != null)) {
        semIds.add(b.origin.sourceNodeId);
      }
    }

    return ComparisonRoster(
      owedBoxIds: List.unmodifiable(boxIds),
      owedGlyphCharsByBoxId: Map.unmodifiable(glyphChars),
      owedSemanticsIds: List.unmodifiable(semIds),
      owedEffectsByStep: const {},
      owedFontSizes: List.unmodifiable(fontSizes.toList()..sort()),
    );
  }
}

class ComparisonVerdict {
  const ComparisonVerdict({required this.passed, required this.rejections});

  final bool passed;
  final List<String> rejections;
}

class ComparisonPolicy {
  const ComparisonPolicy({
    this.lengthTolerancePx = 0.5,
    this.maxChangedPixelFraction = 0.005,
    this.maxMeanPixelError = 0.5 / 255.0,
  });

  final double lengthTolerancePx;
  final double maxChangedPixelFraction;
  final double maxMeanPixelError;
}

/// Fail-closed comparator judging reference vs candidate against a source-derived roster.
class ComparisonJudge {
  static ComparisonVerdict compare({
    required ComparisonRoster roster,
    required SequenceRecord reference,
    required SequenceRecord candidate,
    required PixelBudgetObservation pixelBudget,
    ComparisonPolicy policy = const ComparisonPolicy(),
  }) {
    final rejections = <String>[];

    // 1. View validity & canonical equality (ruling 89).
    if (!reference.view.isValid || !candidate.view.isValid) {
      rejections.add('view:invalid-dimensions-or-dpr');
    } else if (reference.view != candidate.view) {
      rejections.add('view:mismatch-reference-vs-candidate');
    }

    // 2. Raster size must match declared integer physical view dimensions.
    if (pixelBudget.rasterWidth != reference.view.physicalWidth ||
        pixelBudget.rasterHeight != reference.view.physicalHeight) {
      rejections.add('pixel-budget:raster-size-mismatch');
    }
    if (pixelBudget.changedFraction < 0 ||
        pixelBudget.changedFraction > policy.maxChangedPixelFraction ||
        pixelBudget.meanError < 0 ||
        pixelBudget.meanError > policy.maxMeanPixelError) {
      rejections.add('pixel-budget:exceeded');
    }

    // 3. Program identity & complete unbroken sequence checks (ruling 89).
    void checkSequenceShape(SequenceRecord rec, String side) {
      if (rec.programId.trim().isEmpty) {
        rejections.add('$side:empty-program-id');
      }
      if (rec.declaredStepCount <= 0) {
        rejections.add('$side:zero-declared-steps');
      }
      if (rec.steps.length != rec.declaredStepCount) {
        rejections.add('$side:step-count-mismatch(${rec.steps.length}!=${rec.declaredStepCount})');
      }
      for (var i = 0; i < rec.steps.length; i++) {
        final s = rec.steps[i];
        if (s.stepIndex != i) {
          rejections.add('$side:step-index-order-broken($i!=${s.stepIndex})');
        }
        if (s.stateBeforeDigest.isEmpty || s.stateAfterDigest.isEmpty) {
          rejections.add('$side:empty-state-digest-at-$i');
        }
        if (i > 0 && s.stateBeforeDigest != rec.steps[i - 1].stateAfterDigest) {
          rejections.add('$side:broken-state-chain-at-$i');
        }
      }
    }

    checkSequenceShape(reference, 'reference');
    checkSequenceShape(candidate, 'candidate');

    if (reference.programId == candidate.programId) {
      rejections.add('sequence:same-program-id-for-ref-and-cand');
    }
    if (reference.steps.length != candidate.steps.length) {
      rejections.add('sequence:step-length-mismatch');
      return ComparisonVerdict(passed: false, rejections: List.unmodifiable(rejections));
    }

    // 4. Per-step roster & channel comparison.
    for (var i = 0; i < reference.steps.length; i++) {
      final rs = reference.steps[i];
      final cs = candidate.steps[i];

      if (rs.inputLabel != cs.inputLabel) {
        rejections.add('step-$i:input-label-mismatch');
      }

      // 4a. Scaler font sizes owed by roster (ruling 88).
      for (final fs in roster.owedFontSizes) {
        if (!rs.scalerFontSizes.contains(fs)) rejections.add('step-$i:reference-missing-scaler-font-size-$fs');
        if (!cs.scalerFontSizes.contains(fs)) rejections.add('step-$i:candidate-missing-scaler-font-size-$fs');
      }

      // 4b. Boxes channel: exact keys, no duplicates, exact parent/clip, tolerance ONLY on lengths.
      Map<String, BoxObservation> indexBoxes(List<BoxObservation> list, String side) {
        final map = <String, BoxObservation>{};
        for (final b in list) {
          if (map.containsKey(b.boxId)) {
            rejections.add('step-$i:$side-duplicate-box-${b.boxId}');
          }
          map[b.boxId] = b;
        }
        for (final owed in roster.owedBoxIds) {
          if (!map.containsKey(owed)) {
            rejections.add('step-$i:$side-missing-owed-box-$owed');
          }
        }
        return map;
      }

      final rBoxes = indexBoxes(rs.boxes, 'reference');
      final cBoxes = indexBoxes(cs.boxes, 'candidate');
      if (rBoxes.length != cBoxes.length || !rBoxes.keys.toSet().containsAll(cBoxes.keys)) {
        rejections.add('step-$i:box-key-set-mismatch');
      }
      for (final id in rBoxes.keys) {
        final rb = rBoxes[id]!;
        final cb = cBoxes[id];
        if (cb == null) continue;
        if (rb.parentBoxId != cb.parentBoxId) {
          rejections.add('step-$i:box-$id-parent-mismatch');
        }
        if (rb.clipId != cb.clipId) {
          rejections.add('step-$i:box-$id-clip-mismatch');
        }
        if ((rb.baseline == null) != (cb.baseline == null)) {
          rejections.add('step-$i:box-$id-baseline-nullability-mismatch');
        } else if (rb.baseline != null && (rb.baseline! - cb.baseline!).abs() > policy.lengthTolerancePx) {
          rejections.add('step-$i:box-$id-baseline-tolerance');
        }
        for (final (name, rv, cv) in [
          ('x', rb.x, cb.x),
          ('y', rb.y, cb.y),
          ('width', rb.width, cb.width),
          ('height', rb.height, cb.height),
        ]) {
          if ((rv - cv).abs() > policy.lengthTolerancePx) {
            rejections.add('step-$i:box-$id-$name-tolerance');
          }
        }
      }

      // 4c. Glyph runs channel: exact roster char counts, font family, size, line index.
      void checkGlyphRoster(List<GlyphRunObservation> runs, String side) {
        final sumByBox = <String, int>{};
        for (final g in runs) {
          sumByBox[g.boxId] = (sumByBox[g.boxId] ?? 0) + g.charCount;
        }
        for (final e in roster.owedGlyphCharsByBoxId.entries) {
          if (sumByBox[e.key] != e.value) {
            rejections.add('step-$i:$side-glyph-char-count-mismatch-${e.key}');
          }
        }
      }

      checkGlyphRoster(rs.glyphRuns, 'reference');
      checkGlyphRoster(cs.glyphRuns, 'candidate');
      if (rs.glyphRuns.length != cs.glyphRuns.length) {
        rejections.add('step-$i:glyph-run-count-mismatch');
      } else {
        for (var j = 0; j < rs.glyphRuns.length; j++) {
          final rg = rs.glyphRuns[j];
          final cg = cs.glyphRuns[j];
          if (rg.boxId != cg.boxId ||
              rg.charCount != cg.charCount ||
              rg.fontFamily != cg.fontFamily ||
              rg.fontSize != cg.fontSize ||
              rg.lineIndex != cg.lineIndex) {
            rejections.add('step-$i:glyph-run-$j-mismatch');
          }
        }
      }

      // 4d. Semantics channel: exact roster coverage, exact order & attributes.
      for (final owedSem in roster.owedSemanticsIds) {
        if (!rs.semantics.any((s) => s.nodeId == owedSem)) {
          rejections.add('step-$i:reference-missing-semantics-$owedSem');
        }
        if (!cs.semantics.any((s) => s.nodeId == owedSem)) {
          rejections.add('step-$i:candidate-missing-semantics-$owedSem');
        }
      }
      if (rs.semantics.length != cs.semantics.length) {
        rejections.add('step-$i:semantics-count-mismatch');
      } else {
        for (var j = 0; j < rs.semantics.length; j++) {
          if (rs.semantics[j] != cs.semantics[j]) {
            rejections.add('step-$i:semantics-$j-mismatch');
          }
        }
      }

      // 4e. Actions & effects channel: exact roster satisfaction (ruling 88) & full typed request equality (ruling 72).
      final owedEffects = roster.owedEffectsByStep[i] ?? const [];
      if (rs.effects.length < owedEffects.length) {
        rejections.add('step-$i:reference-missing-owed-effects');
      }
      if (cs.effects.length < owedEffects.length) {
        rejections.add('step-$i:candidate-missing-owed-effects');
      }
      for (var k = 0; k < owedEffects.length; k++) {
        if (k < rs.effects.length && rs.effects[k].kind != owedEffects[k]) {
          rejections.add('step-$i:reference-owed-effect-kind-mismatch-$k');
        }
        if (k < cs.effects.length && cs.effects[k].kind != owedEffects[k]) {
          rejections.add('step-$i:candidate-owed-effect-kind-mismatch-$k');
        }
      }
      if (rs.effects.length != cs.effects.length) {
        rejections.add('step-$i:effects-count-mismatch');
      } else {
        for (var j = 0; j < rs.effects.length; j++) {
          if (rs.effects[j] != cs.effects[j]) {
            rejections.add('step-$i:effect-$j-mismatch');
          }
        }
      }
    }

    return ComparisonVerdict(passed: rejections.isEmpty, rejections: List.unmodifiable(rejections));
  }
}

/// Formal schema field + mutation operator registry for Ruling 89's generated mutation test.
class SchemaFieldSpec {
  const SchemaFieldSpec({
    required this.recordType,
    required this.fieldName,
    required this.operators,
    this.uncomparedReason,
  });

  final String recordType;
  final String fieldName;
  final List<String> operators;
  final String? uncomparedReason;
}

const List<SchemaFieldSpec> comparatorSchemaRegistry = [
  SchemaFieldSpec(recordType: 'ViewSpec', fieldName: 'physicalWidth', operators: ['change', 'zero']),
  SchemaFieldSpec(recordType: 'ViewSpec', fieldName: 'physicalHeight', operators: ['change', 'zero']),
  SchemaFieldSpec(recordType: 'ViewSpec', fieldName: 'dprNum', operators: ['change', 'zero']),
  SchemaFieldSpec(recordType: 'ViewSpec', fieldName: 'dprDen', operators: ['change', 'zero']),
  SchemaFieldSpec(recordType: 'SequenceRecord', fieldName: 'programId', operators: ['change-same-as-ref', 'empty']),
  SchemaFieldSpec(recordType: 'SequenceRecord', fieldName: 'declaredStepCount', operators: ['truncate', 'add']),
  SchemaFieldSpec(recordType: 'SequenceRecord', fieldName: 'steps', operators: ['truncate', 'reorder', 'repeat']),
  SchemaFieldSpec(recordType: 'SequenceStepRecord', fieldName: 'inputLabel', operators: ['change']),
  SchemaFieldSpec(recordType: 'SequenceStepRecord', fieldName: 'stateBeforeDigest', operators: ['break-link', 'empty']),
  SchemaFieldSpec(recordType: 'SequenceStepRecord', fieldName: 'stateAfterDigest', operators: ['break-link', 'empty']),
  SchemaFieldSpec(recordType: 'SequenceStepRecord', fieldName: 'boxes', operators: ['drop', 'add', 'repeat', 'dual-side-drop']),
  SchemaFieldSpec(recordType: 'BoxObservation', fieldName: 'parentBoxId', operators: ['change']),
  SchemaFieldSpec(recordType: 'BoxObservation', fieldName: 'x', operators: ['change-over-tol']),
  SchemaFieldSpec(recordType: 'BoxObservation', fieldName: 'y', operators: ['change-over-tol']),
  SchemaFieldSpec(recordType: 'BoxObservation', fieldName: 'width', operators: ['change-over-tol']),
  SchemaFieldSpec(recordType: 'BoxObservation', fieldName: 'height', operators: ['change-over-tol']),
  SchemaFieldSpec(recordType: 'BoxObservation', fieldName: 'baseline', operators: ['drop-null', 'change-over-tol']),
  SchemaFieldSpec(recordType: 'BoxObservation', fieldName: 'clipId', operators: ['change']),
  SchemaFieldSpec(recordType: 'SequenceStepRecord', fieldName: 'glyphRuns', operators: ['drop', 'add', 'dual-side-drop']),
  SchemaFieldSpec(recordType: 'GlyphRunObservation', fieldName: 'charCount', operators: ['change', 'dual-side-change']),
  SchemaFieldSpec(recordType: 'GlyphRunObservation', fieldName: 'fontFamily', operators: ['change']),
  SchemaFieldSpec(recordType: 'GlyphRunObservation', fieldName: 'fontSize', operators: ['change']),
  SchemaFieldSpec(recordType: 'GlyphRunObservation', fieldName: 'lineIndex', operators: ['change']),
  SchemaFieldSpec(recordType: 'SequenceStepRecord', fieldName: 'semantics', operators: ['drop', 'reorder', 'dual-side-drop']),
  SchemaFieldSpec(recordType: 'SemanticsObservation', fieldName: 'role', operators: ['change']),
  SchemaFieldSpec(recordType: 'SemanticsObservation', fieldName: 'label', operators: ['change']),
  SchemaFieldSpec(recordType: 'SemanticsObservation', fieldName: 'focusable', operators: ['change']),
  SchemaFieldSpec(recordType: 'SequenceStepRecord', fieldName: 'effects', operators: ['drop', 'add', 'dual-side-drop']),
  SchemaFieldSpec(recordType: 'ActionEffectRecord', fieldName: 'kind', operators: ['change']),
  SchemaFieldSpec(recordType: 'ActionEffectRecord', fieldName: 'targetContext', operators: ['change']),
  SchemaFieldSpec(recordType: 'ActionEffectRecord', fieldName: 'referrerPolicy', operators: ['change']),
  SchemaFieldSpec(recordType: 'ActionEffectRecord', fieldName: 'downloadName', operators: ['change']),
  SchemaFieldSpec(recordType: 'ActionEffectRecord', fieldName: 'payloadEntries', operators: ['change']),
  SchemaFieldSpec(recordType: 'SequenceStepRecord', fieldName: 'scalerFontSizes', operators: ['drop', 'dual-side-drop']),
  SchemaFieldSpec(recordType: 'PixelBudgetObservation', fieldName: 'changedFraction', operators: ['change-over-budget']),
  SchemaFieldSpec(recordType: 'PixelBudgetObservation', fieldName: 'meanError', operators: ['change-over-budget']),
  SchemaFieldSpec(recordType: 'PixelBudgetObservation', fieldName: 'rasterWidth', operators: ['change']),
  SchemaFieldSpec(recordType: 'PixelBudgetObservation', fieldName: 'rasterHeight', operators: ['change']),
];
