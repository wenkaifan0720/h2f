/// Stage 3 Box Tree IR, Builder, and Validator (`E/p0/BOX-IR.md`).
///
/// Builds an immutable, validated box graph from `Stage2Document` (or via the
/// v2.5 adapter from legacy `Page` for Milestone 2 parity) with explicit
/// `BoxId`s, exhaustive 11-kind discriminants, `AxisSize`, `Owns`, `Variant`s,
/// `rowUses`, and zero pixel sampling.
library;

import '../page.dart';
import 'stage2_ir.dart';

const boxIrSchemaVersion = 'h2f.box-ir/0.1';

/// Exhaustive 11 structural box kinds (`E/p0/BOX-IR.md#exhaustive-stage-4-dispatch`).
enum BoxKind {
  viewportRoot, // 1: Viewport/canvas & document root
  principalBlock, // 2a: Principal block / anonymous block
  principalInline, // 2b: Principal inline / anonymous inline
  textRun, // 3: Text, generated text, atomic inline, forced break
  flexOrGrid, // 4: Flex or grid container
  tablePart, // 5: Table wrapper, grid, caption, colgroup/col, rowgroup/row, cell
  rubyPart, // 6: Ruby container & base/annotation containers/items
  listMarker, // 7: List container/item and marker
  multicolPart, // 8: Multicol context, column set/spanner, fragmentation boundary
  replacedMedia, // 9: Replaced, intrinsic media, SVG/MathML, form control, UA-rendered
  decoratingParticipant, // 10: Float, positioned anchor, OOF object, scroll, top-layer
  nonBoxOrExtension, // 11: No principal box (display:none/contents), paint-only range, open/extension
}

/// Formatting context algorithm established by a container.
enum FormattingAlgorithm {
  viewport,
  block,
  inline,
  flex,
  grid,
  table,
  ruby,
  multicol,
  replaced,
  none,
}

/// Symbolic definiteness fact (never inferred from Flutter BoxConstraints.maxWidth).
sealed class DefiniteFact {
  const DefiniteFact();
}

class KnownDefinite extends DefiniteFact {
  const KnownDefinite({required this.isDefinite, required this.ruleId});
  final bool isDefinite;
  final String ruleId;
}

class ConditionalDefinite extends DefiniteFact {
  const ConditionalDefinite({required this.conditionId, required this.yes, required this.no});
  final String conditionId;
  final DefiniteFact yes;
  final DefiniteFact no;
}

class QueryDefinite extends DefiniteFact {
  const QueryDefinite({required this.requestId, required this.matrixRow});
  final String requestId;
  final String matrixRow;
}

/// Symbolic size specification for one logical axis (`E/p0/BOX-IR.md`).
class AxisSize {
  const AxisSize({
    required this.preferred,
    required this.min,
    required this.max,
    required this.boxSizing,
    required this.definite,
    this.preferredPx,
    this.percentBasis,
    this.aspectRatio,
  });

  final String preferred;
  final String min;
  final String max;
  final String boxSizing;
  final DefiniteFact definite;
  final double? preferredPx;
  final String? percentBasis;
  final String? aspectRatio;
}

/// Ownership edges kept independent of `formatParent` (`E/p0/BOX-IR.md`).
class BoxOwns {
  const BoxOwns({
    required this.formatParent,
    required this.participatesIn,
    required this.establishes,
    required this.normalCB,
    required this.absCB,
    required this.fixedCB,
    required this.semanticOwner,
    this.scrollOwner,
    this.clipOwner,
    this.transformOwner,
    this.stackOwner,
  });

  final String? formatParent;
  final String? participatesIn;
  final List<String> establishes;
  final String normalCB;
  final String absCB;
  final String fixedCB;
  final String? scrollOwner;
  final String? clipOwner;
  final String? transformOwner;
  final String? stackOwner;
  final String semanticOwner;
}

/// Provenance of a Stage 3 box back to Stage 2 source.
class BoxOrigin {
  const BoxOrigin({
    required this.kind,
    required this.sourceNodeId,
    this.pseudoName,
    this.utf16Range,
    this.sourceSpan,
    this.generationRule,
  });

  final String kind; // 'element' | 'pseudo' | 'text' | 'generated' | 'viewport'
  final String sourceNodeId;
  final String? pseudoName;
  final (int, int)? utf16Range;
  final SourceSpan? sourceSpan;
  final String? generationRule;
}

/// Matrix row exercise attached to a box or source node.
class BoxRowUse {
  const BoxRowUse({required this.rowId, required this.origin, required this.affectedField});

  final String rowId;
  final String origin;
  final String affectedField;

  Map<String, dynamic> toJson() => {
        'rowId': rowId,
        'origin': origin,
        'affectedField': affectedField,
      };
}

/// Symbolic physical padding specification (retained for Stage 4 & Stage 5 U-PAD).
class PhysicalEdges {
  const PhysicalEdges({
    required this.top,
    required this.right,
    required this.bottom,
    required this.left,
    required this.allFixedNonNegativePx,
  });

  final double top;
  final double right;
  final double bottom;
  final double left;
  final bool allFixedNonNegativePx;

  bool get isZero => top == 0 && right == 0 && bottom == 0 && left == 0;
}

/// Conditional property alternative kept symbolically from Stage 2.
class ConditionalProperty {
  const ConditionalProperty({
    required this.property,
    required this.candidates,
  });

  final String property;
  final List<Stage2Candidate> candidates;
}

/// One Stage 3 box record.
class BoxNode {
  const BoxNode({
    required this.id,
    required this.origin,
    required this.presentWhen,
    required this.kind,
    required this.innerAlgorithm,
    required this.roles,
    required this.styleRef,
    required this.inlineSize,
    required this.blockSize,
    required this.padding,
    required this.margins,
    required this.owns,
    required this.childBoxIds,
    required this.conditionalProperties,
    required this.rowUses,
    this.text,
    this.textIntervals = const [],
  });

  final String id;
  final BoxOrigin origin;
  final String presentWhen;
  final BoxKind kind;
  final FormattingAlgorithm innerAlgorithm;
  final List<String> roles;
  final String styleRef;
  final AxisSize inlineSize;
  final AxisSize blockSize;
  final PhysicalEdges padding;
  final PhysicalEdges margins;
  final BoxOwns owns;
  final List<String> childBoxIds;
  final List<ConditionalProperty> conditionalProperties;
  final List<BoxRowUse> rowUses;
  final String? text;
  final List<TextInterval> textIntervals;
}

class FormattingContext {
  const FormattingContext({
    required this.id,
    required this.establishingBoxId,
    required this.algorithm,
    required this.parentContextId,
    required this.participants,
  });

  final String id;
  final String establishingBoxId;
  final FormattingAlgorithm algorithm;
  final String? parentContextId;
  final List<String> participants;
}

class BoxDocument {
  BoxDocument({
    required this.schemaVersion,
    required this.stage2,
    required this.rootBoxId,
    required this.boxes,
    required this.contexts,
    required this.sourceIndex,
    required this.suppressedRowUses,
  })  : boxById = {for (final b in boxes) b.id: b},
        contextById = {for (final c in contexts) c.id: c};

  final String schemaVersion;
  final Stage2Document stage2;
  final String rootBoxId;
  final List<BoxNode> boxes;
  final List<FormattingContext> contexts;

  /// Maps every Stage 2 source node / pseudo ID to 0, 1, or many BoxIds.
  final Map<String, List<String>> sourceIndex;

  /// Row uses retained on nodes that generated no principal box (display:none, head, etc.).
  final List<BoxRowUse> suppressedRowUses;

  final Map<String, BoxNode> boxById;
  final Map<String, FormattingContext> contextById;
}

class BoxValidationError {
  const BoxValidationError(this.rule, this.message);
  final String rule;
  final String message;

  @override
  String toString() => '[$rule] $message';
}

double? _parsePx(String css) {
  final m = RegExp(r'^(-?(?:\d+\.?\d*|\.\d+))px$').firstMatch(css.trim());
  if (m != null) return double.tryParse(m.group(1)!);
  if (css.trim() == '0') return 0.0;
  return null;
}

PhysicalEdges _readEdges(Stage2Document doc, String origin, String prefix) {
  final sides = ['top', 'right', 'bottom', 'left'];
  final vals = <double>[];
  var allFixed = true;
  for (final s in sides) {
    final prop = '$prefix-$s';
    if (doc.hasConditionalCandidates(origin, prop)) {
      allFixed = false;
    }
    final raw = doc.staticProperty(origin, prop);
    final px = _parsePx(raw);
    if (px == null || px < 0 || !px.isFinite) {
      allFixed = false;
      vals.add(px ?? 0.0);
    } else {
      vals.add(px);
    }
  }
  return PhysicalEdges(
    top: vals[0],
    right: vals[1],
    bottom: vals[2],
    left: vals[3],
    allFixedNonNegativePx: allFixed,
  );
}

AxisSize _readAxisSize(Stage2Document doc, String origin, String axisProp, String minProp, String maxProp) {
  final pref = doc.staticProperty(origin, axisProp);
  final minV = doc.staticProperty(origin, minProp);
  final maxV = doc.staticProperty(origin, maxProp);
  final sizing = doc.staticProperty(origin, 'box-sizing');
  final px = _parsePx(pref);
  final isDef = px != null && px >= 0 && !doc.hasConditionalCandidates(origin, axisProp);
  return AxisSize(
    preferred: pref,
    min: minV,
    max: maxV,
    boxSizing: sizing.isEmpty ? 'content-box' : sizing,
    definite: KnownDefinite(
      isDefinite: isDef,
      ruleId: isDef ? 'css-sizing-3:definite-length' : 'css-sizing-3:auto-or-conditional',
    ),
    preferredPx: px,
    percentBasis: pref.endsWith('%') ? (axisProp == 'width' ? 'containing-block-inline' : 'containing-block-block') : null,
  );
}

(BoxKind, FormattingAlgorithm) _classifyDisplay(String display, String? tagName) {
  final d = display.trim().toLowerCase();
  if (tagName == 'img' || tagName == 'svg' || tagName == 'canvas' || tagName == 'video' || tagName == 'input' || tagName == 'button') {
    return (BoxKind.replacedMedia, FormattingAlgorithm.replaced);
  }
  switch (d) {
    case 'none':
    case 'contents':
      return (BoxKind.nonBoxOrExtension, FormattingAlgorithm.none);
    case 'flex':
    case 'inline-flex':
      return (BoxKind.flexOrGrid, FormattingAlgorithm.flex);
    case 'grid':
    case 'inline-grid':
      return (BoxKind.flexOrGrid, FormattingAlgorithm.grid);
    case 'table':
    case 'inline-table':
    case 'table-row':
    case 'table-cell':
    case 'table-row-group':
    case 'table-header-group':
    case 'table-footer-group':
    case 'table-caption':
    case 'table-column':
    case 'table-column-group':
      return (BoxKind.tablePart, FormattingAlgorithm.table);
    case 'ruby':
    case 'ruby-base':
    case 'ruby-text':
    case 'ruby-base-container':
    case 'ruby-text-container':
      return (BoxKind.rubyPart, FormattingAlgorithm.ruby);
    case 'list-item':
      return (BoxKind.listMarker, FormattingAlgorithm.block);
    case 'inline':
    case 'inline-block':
      return (BoxKind.principalInline, d == 'inline-block' ? FormattingAlgorithm.block : FormattingAlgorithm.inline);
    default:
      return (BoxKind.principalBlock, FormattingAlgorithm.block);
  }
}

/// Builds a validated `BoxDocument` from Stage 2 (`h2f.styled-source/0.2`).
class BoxIrBuilder {
  static BoxDocument fromStage2(Stage2Document doc) {
    final boxes = <BoxNode>[];
    final contexts = <FormattingContext>[];
    final sourceIndex = <String, List<String>>{
      for (final n in doc.nodes) n.id: <String>[],
      for (final p in doc.pseudos) p.id: <String>[],
    };
    final suppressedRowUses = <BoxRowUse>[];
    final childrenByBoxId = <String, List<String>>{};
    final participantsByCtx = <String, List<String>>{};

    const viewportBoxId = 'viewport/root';
    const viewportCtxId = 'ctx/viewport';
    childrenByBoxId[viewportBoxId] = [];
    participantsByCtx[viewportCtxId] = [];

    // Helper: collect all conditional properties present on an origin.
    List<ConditionalProperty> condPropsOf(String origin) {
      final st = doc.styleByOrigin[origin];
      if (st == null) return const [];
      final out = <ConditionalProperty>[];
      for (final e in st.properties.entries) {
        if (e.key.startsWith('--')) continue;
        if (e.value.any((c) => c.when != 'always')) {
          out.add(ConditionalProperty(property: e.key, candidates: e.value));
        }
      }
      return out;
    }

    // Helper: collect rowUses for an origin from Stage 2 style candidates.
    List<BoxRowUse> rowUsesOf(String origin) {
      final st = doc.styleByOrigin[origin];
      if (st == null) return const [];
      final out = <BoxRowUse>[];
      for (final e in st.properties.entries) {
        for (final c in e.value) {
          for (final rid in c.rowIds) {
            out.add(BoxRowUse(rowId: rid, origin: origin, affectedField: e.key));
          }
        }
      }
      return out;
    }

    void visit(
      String nodeId, {
      required String parentBoxId,
      required String parentCtxId,
      required String normalCB,
      required String absCB,
      required String styleOrigin,
    }) {
      final node = doc.nodeById[nodeId];
      if (node == null) return;

      if (node.kind == 'document' || node.kind == 'doctype' || node.kind == 'comment') {
        for (final ch in node.composedChildren) {
          visit(
            ch,
            parentBoxId: parentBoxId,
            parentCtxId: parentCtxId,
            normalCB: normalCB,
            absCB: absCB,
            styleOrigin: styleOrigin,
          );
        }
        return;
      }

      if (node.kind == 'text') {
        final rawText = node.text ?? '';
        final wsCollapse = doc.staticProperty(styleOrigin, 'white-space-collapse');
        final whiteSpace = doc.staticProperty(styleOrigin, 'white-space');
        final collapses = wsCollapse == 'collapse' || (wsCollapse.isEmpty && (whiteSpace == 'normal' || whiteSpace == 'nowrap' || whiteSpace.isEmpty));
        if (rawText.trim().isEmpty && collapses) {
          // Isolated inter-block whitespace collapses to zero boxes; record empty sourceIndex entry.
          return;
        }
        final boxId = '$nodeId/text';
        sourceIndex[nodeId]!.add(boxId);
        childrenByBoxId[parentBoxId]!.add(boxId);
        participantsByCtx[parentCtxId]!.add(boxId);
        childrenByBoxId[boxId] = [];

        final utf16Len = rawText.length;
        boxes.add(
          BoxNode(
            id: boxId,
            origin: BoxOrigin(
              kind: 'text',
              sourceNodeId: nodeId,
              utf16Range: (0, utf16Len),
              sourceSpan: node.originSpan,
            ),
            presentWhen: 'always',
            kind: BoxKind.textRun,
            innerAlgorithm: FormattingAlgorithm.inline,
            roles: const ['text-run'],
            styleRef: styleOrigin,
            inlineSize: const AxisSize(
              preferred: 'auto',
              min: '0px',
              max: 'none',
              boxSizing: 'content-box',
              definite: KnownDefinite(isDefinite: false, ruleId: 'css-inline-3:text-run'),
            ),
            blockSize: const AxisSize(
              preferred: 'auto',
              min: '0px',
              max: 'none',
              boxSizing: 'content-box',
              definite: KnownDefinite(isDefinite: false, ruleId: 'css-inline-3:text-run'),
            ),
            padding: const PhysicalEdges(top: 0, right: 0, bottom: 0, left: 0, allFixedNonNegativePx: true),
            margins: const PhysicalEdges(top: 0, right: 0, bottom: 0, left: 0, allFixedNonNegativePx: true),
            owns: BoxOwns(
              formatParent: parentBoxId,
              participatesIn: parentCtxId,
              establishes: const [],
              normalCB: normalCB,
              absCB: absCB,
              fixedCB: viewportBoxId,
              semanticOwner: styleOrigin,
            ),
            childBoxIds: const [],
            conditionalProperties: const [],
            rowUses: [BoxRowUse(rowId: 'css-inline-3:text-run', origin: nodeId, affectedField: 'text')],
            text: rawText,
            textIntervals: node.textMap,
          ),
        );
        return;
      }

      // Element node
      final display = doc.staticProperty(nodeId, 'display');
      if (display == 'none' || node.name == 'head' || node.name == 'style' || node.name == 'script' || node.name == 'title' || node.name == 'meta' || node.name == 'link') {
        suppressedRowUses.addAll(rowUsesOf(nodeId));
        return;
      }
      if (display == 'contents') {
        // CSS Display 3 §2.2: element generates no principal box; children remain in parent formatting context.
        suppressedRowUses.add(BoxRowUse(rowId: 'css-display-3:contents', origin: nodeId, affectedField: 'display'));
        for (final ch in node.composedChildren) {
          visit(
            ch,
            parentBoxId: parentBoxId,
            parentCtxId: parentCtxId,
            normalCB: normalCB,
            absCB: absCB,
            styleOrigin: nodeId,
          );
        }
        return;
      }

      final position = doc.staticProperty(nodeId, 'position');
      final isPositioned = position == 'relative' || position == 'absolute' || position == 'fixed' || position == 'sticky';
      final isOof = position == 'absolute' || position == 'fixed';
      final (baseKind, alg) = _classifyDisplay(display, node.name);
      final kind = isOof ? BoxKind.decoratingParticipant : baseKind;

      final roleSuffix = switch (kind) {
        BoxKind.principalBlock => 'block',
        BoxKind.principalInline => 'inline',
        BoxKind.flexOrGrid => alg == FormattingAlgorithm.flex ? 'flex' : 'grid',
        BoxKind.tablePart => 'table',
        BoxKind.rubyPart => 'ruby',
        BoxKind.listMarker => 'list-item',
        BoxKind.multicolPart => 'multicol',
        BoxKind.replacedMedia => 'replaced',
        BoxKind.decoratingParticipant => position,
        _ => 'box',
      };
      final boxId = '$nodeId/$roleSuffix';
      sourceIndex[nodeId]!.add(boxId);
      childrenByBoxId[parentBoxId]!.add(boxId);
      participantsByCtx[parentCtxId]!.add(boxId);
      childrenByBoxId[boxId] = [];

      final establishes = <String>[];
      var childCtxId = parentCtxId;
      if (alg != FormattingAlgorithm.inline && alg != FormattingAlgorithm.none) {
        childCtxId = 'ctx/$boxId';
        establishes.add(childCtxId);
        participantsByCtx[childCtxId] = [];
      }

      final nextNormalCB = (kind == BoxKind.principalBlock || kind == BoxKind.flexOrGrid || kind == BoxKind.tablePart) ? boxId : normalCB;
      final nextAbsCB = isPositioned ? boxId : absCB;

      // Instantiate ::before pseudo if present.
      for (final p in doc.pseudos) {
        if (p.origin == nodeId && p.slot == 'before') {
          final pBoxId = '${p.id}/inline';
          sourceIndex[p.id]!.add(pBoxId);
          childrenByBoxId[boxId]!.add(pBoxId);
          participantsByCtx[childCtxId]!.add(pBoxId);
          childrenByBoxId[pBoxId] = [];
          final pText = p.contentValueIds.map((vid) => doc.staticLiteralOfValue(vid) ?? '').join();
          boxes.add(
            BoxNode(
              id: pBoxId,
              origin: BoxOrigin(kind: 'pseudo', sourceNodeId: nodeId, pseudoName: p.name),
              presentWhen: p.eligible,
              kind: BoxKind.textRun,
              innerAlgorithm: FormattingAlgorithm.inline,
              roles: const ['pseudo-before', 'text-run'],
              styleRef: p.id,
              inlineSize: _readAxisSize(doc, p.id, 'width', 'min-width', 'max-width'),
              blockSize: _readAxisSize(doc, p.id, 'height', 'min-height', 'max-height'),
              padding: _readEdges(doc, p.id, 'padding'),
              margins: _readEdges(doc, p.id, 'margin'),
              owns: BoxOwns(
                formatParent: boxId,
                participatesIn: childCtxId,
                establishes: const [],
                normalCB: nextNormalCB,
                absCB: nextAbsCB,
                fixedCB: viewportBoxId,
                semanticOwner: nodeId,
              ),
              childBoxIds: const [],
              conditionalProperties: condPropsOf(p.id),
              rowUses: rowUsesOf(p.id),
              text: pText,
            ),
          );
        }
      }

      // Recurse into composed children.
      for (final ch in node.composedChildren) {
        visit(
          ch,
          parentBoxId: boxId,
          parentCtxId: childCtxId,
          normalCB: nextNormalCB,
          absCB: nextAbsCB,
          styleOrigin: nodeId,
        );
      }

      // Instantiate ::after pseudo if present.
      for (final p in doc.pseudos) {
        if (p.origin == nodeId && p.slot == 'after') {
          final pBoxId = '${p.id}/inline';
          sourceIndex[p.id]!.add(pBoxId);
          childrenByBoxId[boxId]!.add(pBoxId);
          participantsByCtx[childCtxId]!.add(pBoxId);
          childrenByBoxId[pBoxId] = [];
          final pText = p.contentValueIds.map((vid) => doc.staticLiteralOfValue(vid) ?? '').join();
          boxes.add(
            BoxNode(
              id: pBoxId,
              origin: BoxOrigin(kind: 'pseudo', sourceNodeId: nodeId, pseudoName: p.name),
              presentWhen: p.eligible,
              kind: BoxKind.textRun,
              innerAlgorithm: FormattingAlgorithm.inline,
              roles: const ['pseudo-after', 'text-run'],
              styleRef: p.id,
              inlineSize: _readAxisSize(doc, p.id, 'width', 'min-width', 'max-width'),
              blockSize: _readAxisSize(doc, p.id, 'height', 'min-height', 'max-height'),
              padding: _readEdges(doc, p.id, 'padding'),
              margins: _readEdges(doc, p.id, 'margin'),
              owns: BoxOwns(
                formatParent: boxId,
                participatesIn: childCtxId,
                establishes: const [],
                normalCB: nextNormalCB,
                absCB: nextAbsCB,
                fixedCB: viewportBoxId,
                semanticOwner: nodeId,
              ),
              childBoxIds: const [],
              conditionalProperties: condPropsOf(p.id),
              rowUses: rowUsesOf(p.id),
              text: pText,
            ),
          );
        }
      }

      if (establishes.isNotEmpty) {
        contexts.add(
          FormattingContext(
            id: childCtxId,
            establishingBoxId: boxId,
            algorithm: alg,
            parentContextId: parentCtxId,
            participants: List.unmodifiable(participantsByCtx[childCtxId]!),
          ),
        );
      }

      final rUses = [
        BoxRowUse(rowId: 'css-display-3:$roleSuffix', origin: nodeId, affectedField: 'display'),
        ...rowUsesOf(nodeId),
      ];

      boxes.add(
        BoxNode(
          id: boxId,
          origin: BoxOrigin(
            kind: 'element',
            sourceNodeId: nodeId,
            sourceSpan: node.originSpan,
          ),
          presentWhen: 'always',
          kind: kind,
          innerAlgorithm: alg,
          roles: [roleSuffix],
          styleRef: nodeId,
          inlineSize: _readAxisSize(doc, nodeId, 'width', 'min-width', 'max-width'),
          blockSize: _readAxisSize(doc, nodeId, 'height', 'min-height', 'max-height'),
          padding: _readEdges(doc, nodeId, 'padding'),
          margins: _readEdges(doc, nodeId, 'margin'),
          owns: BoxOwns(
            formatParent: parentBoxId,
            participatesIn: parentCtxId,
            establishes: List.unmodifiable(establishes),
            normalCB: normalCB,
            absCB: absCB,
            fixedCB: viewportBoxId,
            semanticOwner: nodeId,
          ),
          childBoxIds: List.unmodifiable(childrenByBoxId[boxId]!),
          conditionalProperties: condPropsOf(nodeId),
          rowUses: rUses,
        ),
      );
    }

    visit(
      doc.documentId,
      parentBoxId: viewportBoxId,
      parentCtxId: viewportCtxId,
      normalCB: viewportBoxId,
      absCB: viewportBoxId,
      styleOrigin: doc.documentId,
    );

    contexts.insert(
      0,
      FormattingContext(
        id: viewportCtxId,
        establishingBoxId: viewportBoxId,
        algorithm: FormattingAlgorithm.viewport,
        parentContextId: null,
        participants: List.unmodifiable(participantsByCtx[viewportCtxId]!),
      ),
    );

    final viewportBox = BoxNode(
      id: viewportBoxId,
      origin: BoxOrigin(kind: 'viewport', sourceNodeId: doc.documentId),
      presentWhen: 'always',
      kind: BoxKind.viewportRoot,
      innerAlgorithm: FormattingAlgorithm.viewport,
      roles: const ['viewport-root'],
      styleRef: doc.documentId,
      inlineSize: const AxisSize(
        preferred: '100%',
        min: '0px',
        max: 'none',
        boxSizing: 'border-box',
        definite: KnownDefinite(isDefinite: true, ruleId: 'css-display-3:icb'),
      ),
      blockSize: const AxisSize(
        preferred: 'auto',
        min: '0px',
        max: 'none',
        boxSizing: 'border-box',
        definite: KnownDefinite(isDefinite: false, ruleId: 'css-display-3:icb'),
      ),
      padding: const PhysicalEdges(top: 0, right: 0, bottom: 0, left: 0, allFixedNonNegativePx: true),
      margins: const PhysicalEdges(top: 0, right: 0, bottom: 0, left: 0, allFixedNonNegativePx: true),
      owns: const BoxOwns(
        formatParent: null,
        participatesIn: null,
        establishes: [viewportCtxId],
        normalCB: viewportBoxId,
        absCB: viewportBoxId,
        fixedCB: viewportBoxId,
        semanticOwner: 'viewport',
      ),
      childBoxIds: List.unmodifiable(childrenByBoxId[viewportBoxId]!),
      conditionalProperties: const [],
      rowUses: const [BoxRowUse(rowId: 'css-display-3:icb', origin: 'viewport', affectedField: 'viewport')],
    );

    // Order boxes top-down starting with viewportRoot.
    final orderedBoxes = [viewportBox, ...boxes.reversed];

    return BoxDocument(
      schemaVersion: boxIrSchemaVersion,
      stage2: doc,
      rootBoxId: viewportBoxId,
      boxes: List.unmodifiable(orderedBoxes),
      contexts: List.unmodifiable(contexts),
      sourceIndex: Map<String, List<String>>.unmodifiable({
        for (final e in sourceIndex.entries) e.key: List<String>.unmodifiable(e.value),
      }),
      suppressedRowUses: List.unmodifiable(suppressedRowUses),
    );
  }

  /// v2.5 adapter: construct a minimal Stage 2 + Stage 3 BoxDocument from a frozen legacy `Page`.
  /// Used for Milestone 2 parity while the primary path consumes `Stage2Document` directly.
  static BoxDocument fromLegacyPage(Page page) {
    final nodes = <Stage2Node>[];
    final styles = <Stage2Style>[];
    final values = <Stage2Value>[];
    final decls = <Stage2Declaration>[];
    const zeroSpan = SourceSpan(resource: 'v25', start: 0, end: 0);

    var seq = 0;
    String visitLegacy(Node n, String? parentId) {
      final id = (n.id == null || n.id!.isEmpty) ? 'v25_n${seq++}' : n.id!;
      final childIds = <String>[];
      for (final ch in n.kids) {
        if (ch is Node) {
          childIds.add(visitLegacy(ch, id));
        } else if (ch is Run) {
          final tid = '${id}_t${seq++}';
          nodes.add(
            Stage2Node(
              id: tid,
              kind: 'text',
              treeScope: 'light',
              parent: id,
              children: const [],
              composedParent: id,
              composedChildren: const [],
              originKind: 'source',
              originSpan: zeroSpan,
              text: ch.text,
              textMap: [TextInterval(utf16Start: 0, utf16End: ch.text.length, source: zeroSpan)],
            ),
          );
          childIds.add(tid);
        }
      }
      nodes.add(
        Stage2Node(
          id: id,
          kind: 'element',
          treeScope: 'light',
          parent: parentId,
          children: childIds,
          composedParent: parentId,
          composedChildren: childIds,
          originKind: 'source',
          originSpan: zeroSpan,
          namespace: 'http://www.w3.org/1999/xhtml',
          name: n.tag,
          attributes: [
            for (final e in n.attrs.entries) Stage2Attribute(namespace: null, name: e.key, value: e.value, span: zeroSpan),
          ],
        ),
      );
      final props = <String, List<Stage2Candidate>>{};
      for (final e in n.style.entries) {
        final vid = 'v${values.length}';
        values.add(Stage2Value(id: vid, dimension: 'other', percentageBasis: null, kind: 'literal', rawExpr: {'kind': 'literal', 'css': e.value}));
        final did = 'd${decls.length}';
        decls.add(Stage2Declaration(id: did, sheet: 'v25', rule: 'v25', span: zeroSpan, property: e.key, when: 'always', expandedFrom: null));
        props[e.key] = [
          Stage2Candidate(when: 'always', declaration: did, specified: vid, computed: vid, bindings: const [], rowIds: ['css-syntax:${e.key}']),
        ];
      }
      styles.add(Stage2Style(origin: id, inheritFrom: parentId, properties: props));
      return id;
    }

    final rootElId = visitLegacy(page.root, 'doc');
    nodes.insert(
      0,
      Stage2Node(
        id: 'doc',
        kind: 'document',
        treeScope: 'light',
        parent: null,
        children: [rootElId],
        composedParent: null,
        composedChildren: [rootElId],
        originKind: 'source',
        originSpan: zeroSpan,
      ),
    );

    final s2 = Stage2Document(
      format: stage2SupportedFormat,
      documentId: 'doc',
      language: 'en',
      documentMode: 'no-quirks',
      resources: [Stage2Resource(id: 'v25', uri: page.source, sha256: null, mediaType: 'application/json', state: 'ready')],
      nodes: nodes,
      declarations: decls,
      conditions: const [
        Stage2Condition(id: 'always', kind: 'constant', rawTest: {'kind': 'constant', 'value': true}, span: null, reads: []),
      ],
      values: values,
      styles: styles,
      bindings: const [],
      pseudos: const [],
      provisionalUses: const [],
      defaults: const {
        'display': CssDefault(initial: 'inline', inherits: false),
        'color': CssDefault(initial: 'rgb(0, 0, 0)', inherits: true),
        'font-size': CssDefault(initial: '16px', inherits: true),
        'white-space': CssDefault(initial: 'normal', inherits: true),
      },
    );
    return fromStage2(s2);
  }
}

/// Validates all 8 Stage 3 invariants from `E/p0/BOX-IR.md#validation-and-boundary-tests`.
class BoxIrValidator {
  static List<BoxValidationError> validate(BoxDocument doc) {
    final errors = <BoxValidationError>[];

    // 1. Schema version check.
    if (doc.schemaVersion != boxIrSchemaVersion) {
      errors.add(BoxValidationError('schema-version', 'Unsupported Box IR schema version: ${doc.schemaVersion}'));
    }

    // 2. Unique BoxIds and unique ContextIds.
    if (doc.boxById.length != doc.boxes.length) {
      errors.add(const BoxValidationError('unique-witness', 'Duplicate BoxId found in BoxDocument.boxes'));
    }
    if (doc.contextById.length != doc.contexts.length) {
      errors.add(const BoxValidationError('unique-witness', 'Duplicate ContextId found in BoxDocument.contexts'));
    }

    // 3. Root reachability and reference integrity.
    if (!doc.boxById.containsKey(doc.rootBoxId)) {
      errors.add(BoxValidationError('reachable-root', 'Missing rootBoxId ${doc.rootBoxId}'));
      return errors;
    }

    final visited = <String>{};
    final activeStack = <String>{};
    final parentClaims = <String, String>{};

    void walk(String boxId) {
      if (activeStack.contains(boxId)) {
        errors.add(BoxValidationError('acyclic', 'Cycle detected in formatting-child graph at $boxId'));
        return;
      }
      if (!visited.add(boxId)) return;
      activeStack.add(boxId);
      final box = doc.boxById[boxId];
      if (box == null) {
        errors.add(BoxValidationError('ref-integrity', 'Dangling childBoxId $boxId'));
        activeStack.remove(boxId);
        return;
      }

      // Check condition reference integrity.
      if (!doc.stage2.conditionById.containsKey(box.presentWhen)) {
        errors.add(BoxValidationError('ref-integrity', 'Box $boxId references unknown condition ${box.presentWhen}'));
      }

      // Check text UTF-16 interval integrity.
      if (box.kind == BoxKind.textRun && box.text != null && box.textIntervals.isNotEmpty) {
        var cursor = 0;
        for (final iv in box.textIntervals) {
          if (iv.utf16Start != cursor || iv.utf16End < iv.utf16Start) {
            errors.add(BoxValidationError('utf16-range', 'Non-contiguous UTF-16 interval in ${box.id}'));
            break;
          }
          cursor = iv.utf16End;
        }
        if (cursor != box.text!.length) {
          errors.add(BoxValidationError('utf16-range', 'UTF-16 interval end $cursor != text length ${box.text!.length} in ${box.id}'));
        }
      }

      // Check containing block & context references.
      for (final cb in [box.owns.normalCB, box.owns.absCB, box.owns.fixedCB]) {
        if (!doc.boxById.containsKey(cb)) {
          errors.add(BoxValidationError('ref-integrity', 'Box $boxId references unknown containing block $cb'));
        }
      }
      if (box.owns.participatesIn != null && !doc.contextById.containsKey(box.owns.participatesIn)) {
        errors.add(BoxValidationError('ref-integrity', 'Box $boxId participates in unknown context ${box.owns.participatesIn}'));
      }
      for (final ctxId in box.owns.establishes) {
        if (!doc.contextById.containsKey(ctxId)) {
          errors.add(BoxValidationError('ref-integrity', 'Box $boxId establishes unknown context $ctxId'));
        }
      }

      for (final chId in box.childBoxIds) {
        final prevParent = parentClaims[chId];
        if (prevParent != null && prevParent != boxId) {
          errors.add(BoxValidationError('single-owner', 'Box $chId claimed by multiple formatting parents ($prevParent and $boxId)'));
        }
        parentClaims[chId] = boxId;
        walk(chId);
      }

      activeStack.remove(boxId);
    }

    walk(doc.rootBoxId);

    // 4. Every box must be reachable from rootBoxId.
    for (final b in doc.boxes) {
      if (!visited.contains(b.id)) {
        errors.add(BoxValidationError('reachable-root', 'Unreachable box ${b.id}'));
      }
    }

    // 5. Source index entries must point to existing boxes.
    for (final e in doc.sourceIndex.entries) {
      for (final bid in e.value) {
        if (!doc.boxById.containsKey(bid)) {
          errors.add(BoxValidationError('ref-integrity', 'sourceIndex[${e.key}] points to missing box $bid'));
        }
      }
    }

    return errors;
  }
}
