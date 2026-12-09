/// Stage 4 Reference Lowering (`I/p0/REFERENCE.md`, `E/p0/BOX-IR.md`).
///
/// Lowers a validated Stage 3 `BoxDocument` into an immutable, typed Flutter
/// widget IR (`ReferenceProgram`) using `css_box` consumers exclusively
/// (rewrites off), preserving symbolic conditions, CSS variable bindings,
/// source/box provenance, and every exercised matrix row.
library;

import '../css/color.dart' as css_color;
import 'stage2_ir.dart';
import 'stage3_box_ir.dart';

/// Typed symbolic condition expression preserved from Stage 2.
sealed class CondExpr {
  const CondExpr();
  Map<String, dynamic> toJson();
}

class AlwaysCond extends CondExpr {
  const AlwaysCond();
  @override
  Map<String, dynamic> toJson() => const {'kind': 'always'};
  @override
  bool operator ==(Object other) => other is AlwaysCond;
  @override
  int get hashCode => 1;
}

class MediaWidthCond extends CondExpr {
  const MediaWidthCond({required this.op, required this.px, required this.condId});
  final String op; // '>=' | '>' | '<=' | '<' | '='
  final double px;
  final String condId;

  @override
  Map<String, dynamic> toJson() => {'kind': 'media-width', 'op': op, 'px': px, 'condId': condId};

  @override
  bool operator ==(Object other) => other is MediaWidthCond && other.op == op && other.px == px;

  @override
  int get hashCode => Object.hash('media-width', op, px);
}

class MediaHeightCond extends CondExpr {
  const MediaHeightCond({required this.op, required this.px, required this.condId});
  final String op;
  final double px;
  final String condId;

  @override
  Map<String, dynamic> toJson() => {'kind': 'media-height', 'op': op, 'px': px, 'condId': condId};

  @override
  bool operator ==(Object other) => other is MediaHeightCond && other.op == op && other.px == px;

  @override
  int get hashCode => Object.hash('media-height', op, px);
}

class ColorSchemeCond extends CondExpr {
  const ColorSchemeCond({required this.scheme, required this.condId});
  final String scheme; // 'dark' | 'light'
  final String condId;

  @override
  Map<String, dynamic> toJson() => {'kind': 'color-scheme', 'scheme': scheme, 'condId': condId};

  @override
  bool operator ==(Object other) => other is ColorSchemeCond && other.scheme == scheme;

  @override
  int get hashCode => Object.hash('color-scheme', scheme);
}

class AllCond extends CondExpr {
  const AllCond(this.operands);
  final List<CondExpr> operands;

  @override
  Map<String, dynamic> toJson() => {'kind': 'all', 'operands': [for (final o in operands) o.toJson()]};

  @override
  bool operator ==(Object other) {
    if (other is! AllCond || other.operands.length != operands.length) return false;
    for (var i = 0; i < operands.length; i++) {
      if (operands[i] != other.operands[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(['all', ...operands]);
}

class UnsupportedCond extends CondExpr {
  const UnsupportedCond({required this.condId, required this.kind});
  final String condId;
  final String kind;

  @override
  Map<String, dynamic> toJson() => {'kind': 'unsupported', 'condId': condId, 'rawKind': kind};

  @override
  bool operator ==(Object other) => other is UnsupportedCond && other.condId == condId && other.kind == kind;

  @override
  int get hashCode => Object.hash('unsupported', condId, kind);
}

/// Typed color expression preserving CSS variable bindings & symbolic conditions.
sealed class ColorExpr {
  const ColorExpr();
}

class LiteralColor extends ColorExpr {
  const LiteralColor(this.argb);
  final int argb;

  @override
  bool operator ==(Object other) => other is LiteralColor && other.argb == argb;

  @override
  int get hashCode => argb.hashCode;
}

class VarColor extends ColorExpr {
  const VarColor({required this.bindingId, required this.cssVarName, required this.resolvedArgb});
  final String bindingId;
  final String cssVarName;
  final int resolvedArgb;

  @override
  bool operator ==(Object other) =>
      other is VarColor &&
      other.bindingId == bindingId &&
      other.cssVarName == cssVarName &&
      other.resolvedArgb == resolvedArgb;

  @override
  int get hashCode => Object.hash(bindingId, cssVarName, resolvedArgb);
}

class ConditionalColor extends ColorExpr {
  const ConditionalColor({required this.branches, required this.fallback});
  final List<(CondExpr, ColorExpr)> branches;
  final ColorExpr fallback;

  @override
  bool operator ==(Object other) {
    if (other is! ConditionalColor || other.fallback != fallback || other.branches.length != branches.length) {
      return false;
    }
    for (var i = 0; i < branches.length; i++) {
      if (branches[i].$1 != other.branches[i].$1 || branches[i].$2 != other.branches[i].$2) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(fallback, Object.hashAll(branches));
}

/// Provenance attached to every typed IR node.
class IrProvenance {
  const IrProvenance({
    required this.sourceNodeId,
    required this.boxId,
    required this.rowId,
    required this.specClause,
    this.ruleId,
    this.sourceSpan,
  });

  final String sourceNodeId;
  final String boxId;
  final String rowId;
  final String specClause;
  final String? ruleId;
  final SourceSpan? sourceSpan;

  IrProvenance withRule(String newRuleId) => IrProvenance(
        sourceNodeId: sourceNodeId,
        boxId: boxId,
        rowId: rowId,
        specClause: specClause,
        ruleId: newRuleId,
        sourceSpan: sourceSpan,
      );
}

/// Immutable typed widget IR shared across Stages 4, 5, 6, 7, and 8.
sealed class IrNode {
  const IrNode(this.provenance);
  final IrProvenance provenance;

  /// Flutter / css_box widget part name for Stage 5 part-closure & metrics.
  String get partName;

  /// Whether this node is a `css_box` reference widget (vs standard Flutter).
  bool get isCssBox;

  List<IrNode> get children;

  /// Exact typed structural equality (used by Stage 7's Expansion Oracle).
  /// Ignores provenance/formatting differences; compares opcode, parameters, and ordered children.
  bool structuralEquals(IrNode other);
}

class DocumentExtentIr extends IrNode {
  const DocumentExtentIr({required IrProvenance provenance, required this.child}) : super(provenance);
  final IrNode child;

  @override
  String get partName => 'DocumentExtent';
  @override
  bool get isCssBox => true;
  @override
  List<IrNode> get children => [child];

  @override
  bool structuralEquals(IrNode other) => other is DocumentExtentIr && child.structuralEquals(other.child);
}

class FlexLineIr extends IrNode {
  const FlexLineIr({
    required IrProvenance provenance,
    required this.direction,
    required this.items,
  }) : super(provenance);

  final String direction; // 'vertical' | 'horizontal'
  final List<IrNode> items;

  @override
  String get partName => 'FlexLine';
  @override
  bool get isCssBox => true;
  @override
  List<IrNode> get children => items;

  @override
  bool structuralEquals(IrNode other) {
    if (other is! FlexLineIr || other.direction != direction || other.items.length != items.length) return false;
    for (var i = 0; i < items.length; i++) {
      if (!items[i].structuralEquals(other.items[i])) return false;
    }
    return true;
  }
}

class InsetIr extends IrNode {
  const InsetIr({
    required IrProvenance provenance,
    required this.top,
    required this.right,
    required this.bottom,
    required this.left,
    required this.allFixedNonNegativePx,
    required this.hasExtraOwnerOrPaint,
    required this.child,
  }) : super(provenance);

  final double top;
  final double right;
  final double bottom;
  final double left;
  final bool allFixedNonNegativePx;
  final bool hasExtraOwnerOrPaint;
  final IrNode child;

  @override
  String get partName => 'Inset';
  @override
  bool get isCssBox => true;
  @override
  List<IrNode> get children => [child];

  @override
  bool structuralEquals(IrNode other) =>
      other is InsetIr &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom &&
      other.left == left &&
      child.structuralEquals(other.child);
}

/// Reference fixed-size container lowered from CSS width/height (`css-sizing-3`).
/// Eligible for Stage 5 universal rule `U-SIZE` -> `SizedBox` only when
/// both axes are finite nonnegative lengths and no CSS margin/padding/border/paint applies.
class FixedBoxIr extends IrNode {
  const FixedBoxIr({
    required IrProvenance provenance,
    required this.width,
    required this.height,
    required this.bothFiniteNonNegative,
    required this.hasExtraCssBoxSemantics,
    this.child,
  }) : super(provenance);

  final double? width;
  final double? height;
  final bool bothFiniteNonNegative;
  final bool hasExtraCssBoxSemantics;
  final IrNode? child;

  @override
  String get partName => 'ConstrainedBox';
  @override
  bool get isCssBox => false;
  @override
  List<IrNode> get children => child == null ? const [] : [child!];

  @override
  bool structuralEquals(IrNode other) =>
      other is FixedBoxIr &&
      other.width == width &&
      other.height == height &&
      ((child == null && other.child == null) ||
          (child != null && other.child != null && child!.structuralEquals(other.child!)));
}

class SnappedBackgroundIr extends IrNode {
  const SnappedBackgroundIr({
    required IrProvenance provenance,
    required this.color,
    required this.child,
  }) : super(provenance);

  final ColorExpr color;
  final IrNode child;

  @override
  String get partName => 'SnappedBackground';
  @override
  bool get isCssBox => true;
  @override
  List<IrNode> get children => [child];

  @override
  bool structuralEquals(IrNode other) =>
      other is SnappedBackgroundIr && other.color == color && child.structuralEquals(other.child);
}

class InlineFlowIr extends IrNode {
  const InlineFlowIr({
    required IrProvenance provenance,
    required this.text,
    required this.fontSize,
    required this.lineHeight,
    required this.color,
    this.fontWeight,
    this.textParamName,
  }) : super(provenance);

  final String text;
  final double fontSize;
  final double lineHeight;
  final ColorExpr color;
  final int? fontWeight;

  /// When non-null inside a Stage 7 repeat template, this text node reads a typed loop parameter.
  final String? textParamName;

  @override
  String get partName => 'InlineFlow';
  @override
  bool get isCssBox => true;
  @override
  List<IrNode> get children => const [];

  @override
  bool structuralEquals(IrNode other) =>
      other is InlineFlowIr &&
      other.text == text &&
      other.fontSize == fontSize &&
      other.lineHeight == lineHeight &&
      other.color == color &&
      other.fontWeight == fontWeight &&
      other.textParamName == textParamName;
}

/// Standard Flutter `Padding` produced ONLY by Stage 5 rule `U-PAD` (`I/p0/RULES.md`).
class PaddingIr extends IrNode {
  const PaddingIr({
    required IrProvenance provenance,
    required this.top,
    required this.right,
    required this.bottom,
    required this.left,
    required this.child,
  }) : super(provenance);

  final double top;
  final double right;
  final double bottom;
  final double left;
  final IrNode child;

  @override
  String get partName => 'Padding';
  @override
  bool get isCssBox => false;
  @override
  List<IrNode> get children => [child];

  @override
  bool structuralEquals(IrNode other) =>
      other is PaddingIr &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom &&
      other.left == left &&
      child.structuralEquals(other.child);
}

/// Standard Flutter `SizedBox` produced ONLY by Stage 5 rule `U-SIZE` (`I/p0/RULES.md`)
/// or as an empty leaf box.
class SizedBoxIr extends IrNode {
  const SizedBoxIr({
    required IrProvenance provenance,
    this.width,
    this.height,
    this.child,
    this.omitNullDims = false,
  }) : super(provenance);

  final double? width;
  final double? height;
  final IrNode? child;
  final bool omitNullDims;

  @override
  String get partName => 'SizedBox';
  @override
  bool get isCssBox => false;
  @override
  List<IrNode> get children => child == null ? const [] : [child!];

  @override
  bool structuralEquals(IrNode other) =>
      other is SizedBoxIr &&
      other.width == width &&
      other.height == height &&
      ((child == null && other.child == null) ||
          (child != null && other.child != null && child!.structuralEquals(other.child!)));
}

/// Provisional fallback consumer for open / unimplemented matrix rows (`I/p0/REFERENCE.md`).
class ProvisionalIr extends IrNode {
  const ProvisionalIr({
    required IrProvenance provenance,
    required this.reason,
    required this.items,
  }) : super(provenance);

  final String reason;
  final List<IrNode> items;

  @override
  String get partName => 'FlexLine';
  @override
  bool get isCssBox => true;
  @override
  List<IrNode> get children => items;

  @override
  bool structuralEquals(IrNode other) {
    if (other is! ProvisionalIr || other.reason != reason || other.items.length != items.length) return false;
    for (var i = 0; i < items.length; i++) {
      if (!items[i].structuralEquals(other.items[i])) return false;
    }
    return true;
  }
}

/// Stage 7 structured loop over a source-proven repeated sibling run.
class RepeatLoopIr extends IrNode {
  const RepeatLoopIr({
    required IrProvenance provenance,
    required this.witnessId,
    required this.dataConstName,
    required this.itemParamName,
    required this.itemValues,
    required this.template,
  }) : super(provenance);

  final String witnessId;
  final String dataConstName;
  final String itemParamName;
  final List<String> itemValues;
  final IrNode template;

  @override
  String get partName => 'RepeatLoop';
  @override
  bool get isCssBox => false;
  @override
  List<IrNode> get children => [template];

  @override
  bool structuralEquals(IrNode other) =>
      other is RepeatLoopIr &&
      other.witnessId == witnessId &&
      other.itemValues.length == itemValues.length &&
      template.structuralEquals(other.template);
}

/// Stage 7 private parameterless section widget invocation.
class SectionCallIr extends IrNode {
  const SectionCallIr({
    required IrProvenance provenance,
    required this.sectionClassName,
  }) : super(provenance);

  final String sectionClassName;

  @override
  String get partName => sectionClassName;
  @override
  bool get isCssBox => false;
  @override
  List<IrNode> get children => const [];

  @override
  bool structuralEquals(IrNode other) => other is SectionCallIr && other.sectionClassName == sectionClassName;
}

/// One exercised matrix row recorded during lowering (`PROCESS.md#when-a-conversion-has-used-a-row`).
class UsedMatrixRow {
  const UsedMatrixRow({
    required this.rowId,
    required this.status,
    required this.consumerClassification,
    required this.origin,
    required this.field,
    this.sourceSpan,
    this.provisionalFallback,
  });

  final String rowId;
  final String status; // 'exact' | 'open' | 'untested' | 'approximate' | 'not applicable'
  final String consumerClassification; // 'observed' | 'consumer, not observed' | 'no consumer'
  final String origin;
  final String field;
  final SourceSpan? sourceSpan;
  final String? provisionalFallback;

  Map<String, dynamic> toJson() => {
        'rowId': rowId,
        'status': status,
        'consumerClassification': consumerClassification,
        'origin': origin,
        'field': field,
        if (sourceSpan != null) 'sourceSpan': sourceSpan!.toJson(),
        if (provisionalFallback != null) 'provisionalFallback': provisionalFallback,
      };
}

/// Complete Stage 4 output: immutable reference widget tree **R** + exercised rows.
class ReferenceProgram {
  const ReferenceProgram({
    required this.boxDocument,
    required this.root,
    required this.usedRows,
  });

  final BoxDocument boxDocument;
  final IrNode root;
  final List<UsedMatrixRow> usedRows;
}

int? _parseColorArgb(String css) {
  final trimmed = css.trim();
  if (trimmed.isEmpty || trimmed == 'transparent') return null;
  final argb = css_color.parseCssColor(trimmed);
  if (argb == null) return null;
  if (((argb >> 24) & 0xFF) == 0) return null;
  return argb;
}

double _parseFontSizePx(String css) {
  final m = RegExp(r'^(-?(?:\d+\.?\d*|\.\d+))px$').firstMatch(css.trim());
  if (m != null) return double.tryParse(m.group(1)!) ?? 16.0;
  return 16.0;
}

double _parseLineHeightPx(String css, double fontSize) {
  final t = css.trim();
  if (t.isEmpty || t == 'normal') return (fontSize * 1.2).roundToDouble();
  final px = RegExp(r'^(\d+\.?\d*)px$').firstMatch(t);
  if (px != null) return double.tryParse(px.group(1)!) ?? fontSize * 1.2;
  final mult = RegExp(r'^(\d+\.?\d*)$').firstMatch(t);
  if (mult != null) return fontSize * (double.tryParse(mult.group(1)!) ?? 1.2);
  return fontSize * 1.2;
}

int? _parseFontWeight(String css) {
  final t = css.trim().toLowerCase();
  if (t == 'bold') return 700;
  if (t == 'normal' || t.isEmpty) return null;
  final n = int.tryParse(t);
  if (n != null && n >= 100 && n <= 900 && n != 400) return n;
  return null;
}

CondExpr _lowerCondition(Stage2Document doc, String condId) {
  if (condId == 'always') return const AlwaysCond();
  final rec = doc.conditionById[condId];
  if (rec == null) return UnsupportedCond(condId: condId, kind: 'missing');
  switch (rec.kind) {
    case 'constant':
      return rec.rawTest['value'] == true ? const AlwaysCond() : UnsupportedCond(condId: condId, kind: 'constant-false');
    case 'media':
      final feat = rec.rawTest['feature'] as String? ?? '';
      final op = rec.rawTest['comparison'] as String? ?? '=';
      final opId = rec.rawTest['operand'] as String?;
      final opCss = opId != null ? doc.staticLiteralOfValue(opId) : null;
      if (feat == 'width' && opCss != null) {
        final px = RegExp(r'^(\d+\.?\d*)(px|em|rem)?$').firstMatch(opCss.trim());
        if (px != null) {
          var v = double.parse(px.group(1)!);
          if (px.group(2) == 'em' || px.group(2) == 'rem') v *= 16.0;
          return MediaWidthCond(op: op, px: v, condId: condId);
        }
      }
      if (feat == 'height' && opCss != null) {
        final px = RegExp(r'^(\d+\.?\d*)(px|em|rem)?$').firstMatch(opCss.trim());
        if (px != null) {
          var v = double.parse(px.group(1)!);
          if (px.group(2) == 'em' || px.group(2) == 'rem') v *= 16.0;
          return MediaHeightCond(op: op, px: v, condId: condId);
        }
      }
      if (feat == 'prefers-color-scheme' && opCss != null) {
        return ColorSchemeCond(scheme: opCss.trim().toLowerCase(), condId: condId);
      }
      return UnsupportedCond(condId: condId, kind: 'media:$feat');
    case 'all':
      final ops = [for (final id in (rec.rawTest['operands'] as List)) _lowerCondition(doc, id as String)];
      return AllCond(ops);
    default:
      return UnsupportedCond(condId: condId, kind: rec.kind);
  }
}

ColorExpr? _lowerColorProperty(Stage2Document doc, String origin, String prop, {int? defaultArgb}) {
  final cands = doc.candidatesFor(origin, prop);
  if (cands.isEmpty) {
    return defaultArgb != null ? LiteralColor(defaultArgb) : null;
  }

  ColorExpr? exprOf(Stage2Candidate c) {
    final val = doc.valueById[c.computed];
    if (val != null && val.kind == 'variable' && val.variableBindingId != null) {
      final b = doc.bindingById[val.variableBindingId!];
      final lit = doc.staticLiteralOfValue(c.computed);
      final argb = lit != null ? _parseColorArgb(lit) : null;
      if (b != null && argb != null) {
        return VarColor(bindingId: b.id, cssVarName: b.name, resolvedArgb: argb);
      }
    }
    final lit = doc.staticLiteralOfValue(c.computed);
    if (lit == null) return null;
    final argb = _parseColorArgb(lit);
    return argb == null ? null : LiteralColor(argb);
  }

  final conditionalBranches = <(CondExpr, ColorExpr)>[];
  ColorExpr? base;
  for (final c in cands) {
    final ce = exprOf(c);
    if (ce == null) continue;
    if (c.when == 'always') {
      base ??= ce;
      break;
    } else {
      conditionalBranches.add((_lowerCondition(doc, c.when), ce));
    }
  }
  base ??= defaultArgb != null ? LiteralColor(defaultArgb) : null;
  if (conditionalBranches.isEmpty) return base;
  return ConditionalColor(
    branches: conditionalBranches,
    fallback: base ?? const LiteralColor(0x00000000),
  );
}

/// Lowers Stage 3 `BoxDocument` into Stage 4 `ReferenceProgram` (rewrites off).
class ReferenceLowerer {
  static ReferenceProgram lower(BoxDocument boxDoc) {
    final s2 = boxDoc.stage2;
    final usedRows = <UsedMatrixRow>[];
    final seenRowKeys = <String>{};

    void recordRow({
      required String rowId,
      required String status,
      required String classification,
      required String origin,
      required String field,
      SourceSpan? span,
      String? fallback,
    }) {
      final key = '$rowId|$origin|$field';
      if (!seenRowKeys.add(key)) return;
      usedRows.add(
        UsedMatrixRow(
          rowId: rowId,
          status: status,
          consumerClassification: classification,
          origin: origin,
          field: field,
          sourceSpan: span,
          provisionalFallback: fallback,
        ),
      );
    }

    // Record suppressed Stage 2/3 row uses so conversion reports are never silent.
    for (final u in boxDoc.suppressedRowUses) {
      recordRow(
        rowId: u.rowId,
        status: 'untested',
        classification: 'no consumer',
        origin: u.origin,
        field: u.affectedField,
      );
    }

    IrNode lowerBox(BoxNode box) {
      for (final ru in box.rowUses) {
        recordRow(
          rowId: ru.rowId,
          status: 'untested',
          classification: 'consumer, not observed',
          origin: ru.origin,
          field: ru.affectedField,
          span: box.origin.sourceSpan,
        );
      }

      // Exhaustive 11-kind Stage-4 dispatch (`E/p0/BOX-IR.md#exhaustive-stage-4-dispatch`).
      switch (box.kind) {
        case BoxKind.viewportRoot:
          recordRow(
            rowId: 'css-display-3:icb',
            status: 'untested',
            classification: 'consumer, not observed',
            origin: box.origin.sourceNodeId,
            field: 'viewport',
          );
          final kids = [for (final cid in box.childBoxIds) lowerBox(boxDoc.boxById[cid]!)];
          final body = kids.length == 1
              ? kids.first
              : FlexLineIr(
                  provenance: IrProvenance(
                    sourceNodeId: box.origin.sourceNodeId,
                    boxId: box.id,
                    rowId: 'css-display-3:icb',
                    specClause: 'CSS Display 3 §2',
                  ),
                  direction: 'vertical',
                  items: kids,
                );
          return DocumentExtentIr(
            provenance: IrProvenance(
              sourceNodeId: box.origin.sourceNodeId,
              boxId: box.id,
              rowId: 'css-display-3:icb',
              specClause: 'CSS Overflow 3 §2.2',
            ),
            child: body,
          );

        case BoxKind.textRun:
          recordRow(
            rowId: 'css-inline-3:text-run',
            status: 'untested',
            classification: 'consumer, not observed',
            origin: box.origin.sourceNodeId,
            field: 'text',
            span: box.origin.sourceSpan,
          );
          final fontSize = _parseFontSizePx(s2.staticProperty(box.styleRef, 'font-size'));
          final lineHeight = _parseLineHeightPx(s2.staticProperty(box.styleRef, 'line-height'), fontSize);
          final color = _lowerColorProperty(s2, box.styleRef, 'color', defaultArgb: 0xFF000000)!;
          final weight = _parseFontWeight(s2.staticProperty(box.styleRef, 'font-weight'));
          return InlineFlowIr(
            provenance: IrProvenance(
              sourceNodeId: box.origin.sourceNodeId,
              boxId: box.id,
              rowId: 'css-inline-3:text-run',
              specClause: 'CSS Inline 3 §2',
              sourceSpan: box.origin.sourceSpan,
            ),
            text: box.text ?? '',
            fontSize: fontSize,
            lineHeight: lineHeight,
            color: color,
            fontWeight: weight,
          );

        case BoxKind.principalBlock:
        case BoxKind.principalInline:
        case BoxKind.flexOrGrid:
          return _lowerContainerBox(box, boxDoc, s2, lowerBox, recordRow);

        case BoxKind.tablePart:
        case BoxKind.rubyPart:
        case BoxKind.listMarker:
        case BoxKind.multicolPart:
        case BoxKind.replacedMedia:
        case BoxKind.decoratingParticipant:
        case BoxKind.nonBoxOrExtension:
          final rowId = 'stage4:provisional:${box.kind.name}';
          recordRow(
            rowId: rowId,
            status: 'open',
            classification: 'no consumer',
            origin: box.origin.sourceNodeId,
            field: box.kind.name,
            span: box.origin.sourceSpan,
            fallback: 'provisional-vertical-stack',
          );
          final kids = [for (final cid in box.childBoxIds) lowerBox(boxDoc.boxById[cid]!)];
          return ProvisionalIr(
            provenance: IrProvenance(
              sourceNodeId: box.origin.sourceNodeId,
              boxId: box.id,
              rowId: rowId,
              specClause: 'P0 REFERENCE.md provisional dispatch',
              sourceSpan: box.origin.sourceSpan,
            ),
            reason: 'Open Stage-4 consumer for ${box.kind.name}',
            items: kids,
          );
      }
    }

    final rootIr = lowerBox(boxDoc.boxById[boxDoc.rootBoxId]!);
    return ReferenceProgram(
      boxDocument: boxDoc,
      root: rootIr,
      usedRows: List.unmodifiable(usedRows),
    );
  }

  static IrNode _lowerContainerBox(
    BoxNode box,
    BoxDocument boxDoc,
    Stage2Document s2,
    IrNode Function(BoxNode) lowerChild,
    void Function({
      required String rowId,
      required String status,
      required String classification,
      required String origin,
      required String field,
      SourceSpan? span,
      String? fallback,
    }) recordRow,
  ) {
    final kids = [for (final cid in box.childBoxIds) lowerChild(boxDoc.boxById[cid]!)];

    final bgColor = _lowerColorProperty(s2, box.styleRef, 'background-color');
    final hasBg = bgColor != null;
    final hasBorder = _hasVisibleBorder(s2, box.styleRef);
    final hasPad = !box.padding.isZero;
    final hasMargin = !box.margins.isZero;
    final wDef = box.inlineSize.definite is KnownDefinite && (box.inlineSize.definite as KnownDefinite).isDefinite;
    final hDef = box.blockSize.definite is KnownDefinite && (box.blockSize.definite as KnownDefinite).isDefinite;
    final hasFixedTwoAxis = wDef && hDef && box.inlineSize.preferredPx != null && box.blockSize.preferredPx != null;

    final prov = IrProvenance(
      sourceNodeId: box.origin.sourceNodeId,
      boxId: box.id,
      rowId: box.innerAlgorithm == FormattingAlgorithm.flex
          ? 'css-flexbox-1:flex-container'
          : 'css-display-3:block-container',
      specClause: box.innerAlgorithm == FormattingAlgorithm.flex ? 'CSS Flexbox 1 §9' : 'CSS Display 3 §2.1',
      sourceSpan: box.origin.sourceSpan,
    );

    final direction = (box.innerAlgorithm == FormattingAlgorithm.flex &&
            s2.staticProperty(box.styleRef, 'flex-direction') != 'column')
        ? 'horizontal'
        : 'vertical';

    IrNode core;
    if (kids.isEmpty) {
      if (hasFixedTwoAxis) {
        recordRow(
          rowId: 'css-sizing-3:fixed-size',
          status: 'untested',
          classification: 'consumer, not observed',
          origin: box.origin.sourceNodeId,
          field: 'width/height',
          span: box.origin.sourceSpan,
        );
        core = FixedBoxIr(
          provenance: IrProvenance(
            sourceNodeId: box.origin.sourceNodeId,
            boxId: box.id,
            rowId: 'css-sizing-3:fixed-size',
            specClause: 'CSS Sizing 3 §5',
            sourceSpan: box.origin.sourceSpan,
          ),
          width: box.inlineSize.preferredPx,
          height: box.blockSize.preferredPx,
          bothFiniteNonNegative: box.inlineSize.preferredPx! >= 0 && box.blockSize.preferredPx! >= 0,
          hasExtraCssBoxSemantics: hasBg || hasBorder || hasPad || hasMargin,
        );
      } else {
        core = SizedBoxIr(provenance: prov, width: 0, height: 0);
      }
    } else if (kids.length == 1 && box.innerAlgorithm != FormattingAlgorithm.flex) {
      core = kids.first;
    } else {
      core = FlexLineIr(provenance: prov, direction: direction, items: kids);
    }

    // Wrap fixed two-axis size around non-empty child if specified.
    if (kids.isNotEmpty && hasFixedTwoAxis) {
      recordRow(
        rowId: 'css-sizing-3:fixed-size',
        status: 'untested',
        classification: 'consumer, not observed',
        origin: box.origin.sourceNodeId,
        field: 'width/height',
        span: box.origin.sourceSpan,
      );
      core = FixedBoxIr(
        provenance: IrProvenance(
          sourceNodeId: box.origin.sourceNodeId,
          boxId: box.id,
          rowId: 'css-sizing-3:fixed-size',
          specClause: 'CSS Sizing 3 §5',
          sourceSpan: box.origin.sourceSpan,
        ),
        width: box.inlineSize.preferredPx,
        height: box.blockSize.preferredPx,
        bothFiniteNonNegative: box.inlineSize.preferredPx! >= 0 && box.blockSize.preferredPx! >= 0,
        hasExtraCssBoxSemantics: hasBg || hasBorder || hasPad || hasMargin,
        child: core,
      );
    }

    // Wrap physical padding in reference `Inset` (candidate for Stage 5 U-PAD).
    if (hasPad) {
      recordRow(
        rowId: 'css-box-4:padding',
        status: 'untested',
        classification: 'consumer, not observed',
        origin: box.origin.sourceNodeId,
        field: 'padding',
        span: box.origin.sourceSpan,
      );
      core = InsetIr(
        provenance: IrProvenance(
          sourceNodeId: box.origin.sourceNodeId,
          boxId: box.id,
          rowId: 'css-box-4:padding',
          specClause: 'CSS Box Model 4 §4',
          sourceSpan: box.origin.sourceSpan,
        ),
        top: box.padding.top,
        right: box.padding.right,
        bottom: box.padding.bottom,
        left: box.padding.left,
        allFixedNonNegativePx: box.padding.allFixedNonNegativePx,
        hasExtraOwnerOrPaint: hasBg || hasBorder || hasMargin,
        child: core,
      );
    }

    // Wrap background in reference `SnappedBackground`.
    if (hasBg) {
      recordRow(
        rowId: 'css-backgrounds-3:background-color',
        status: 'untested',
        classification: 'consumer, not observed',
        origin: box.origin.sourceNodeId,
        field: 'background-color',
        span: box.origin.sourceSpan,
      );
      core = SnappedBackgroundIr(
        provenance: IrProvenance(
          sourceNodeId: box.origin.sourceNodeId,
          boxId: box.id,
          rowId: 'css-backgrounds-3:background-color',
          specClause: 'CSS Backgrounds 3 §3.2',
          sourceSpan: box.origin.sourceSpan,
        ),
        color: bgColor,
        child: core,
      );
    }

    return core;
  }

  static bool _hasVisibleBorder(Stage2Document s2, String origin) {
    for (final side in const ['top', 'right', 'bottom', 'left']) {
      final style = s2.staticProperty(origin, 'border-$side-style');
      if (style.isNotEmpty && style != 'none' && style != 'hidden') return true;
    }
    return false;
  }
}
