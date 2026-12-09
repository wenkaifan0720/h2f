/// Stage 7 Structure & The Two Mandatory Oracles (`E/p0/SHAPE.md`, `E/p0/TESTS-structure.md`).
///
/// Extracts only source-justified abstractions:
/// - Invariant CSS custom properties (`--*`) -> source-named Dart `const` tokens
///   (zero used invariant variables -> emit NO token file).
/// - Source-proven contiguous sibling repeats -> typed `RepeatLoopIr` + data list.
/// - Named nontrivial closed subtrees -> private parameterless section widgets.
/// - Zero value-derived, position-derived, or numerically-suffixed names.
///
/// Runs both independent oracles on EVERY conversion:
/// 1. `SourceOracle`: independently verifies every authored identifier, token, and repeat witness against Stage 2.
/// 2. `ExpansionOracle`: independently expands all loops and section calls back into Stage 6 IR and checks
///    exact typed structural equality (`structuralEquals`) against the immutable Stage 6 root.
library;

import 'stage2_ir.dart';
import 'stage4_reference.dart';
import 'stage6_simplify.dart';

/// Dart reserved & contextual keywords rejected as unprefixed identifiers (`E/p0/SHAPE.md`).
const Set<String> dartReservedKeywords = {
  'abstract', 'as', 'assert', 'async', 'await', 'base', 'break', 'case', 'catch', 'class',
  'const', 'continue', 'covariant', 'default', 'deferred', 'do', 'dynamic', 'else', 'enum',
  'export', 'extends', 'extension', 'external', 'factory', 'false', 'final', 'finally', 'for',
  'Function', 'get', 'hide', 'if', 'implements', 'import', 'in', 'interface', 'is', 'late',
  'library', 'mixin', 'new', 'null', 'of', 'on', 'operator', 'part', 'required', 'rethrow',
  'return', 'sealed', 'set', 'show', 'static', 'super', 'switch', 'sync', 'this', 'throw',
  'true', 'try', 'type', 'typedef', 'var', 'void', 'when', 'while', 'with', 'yield',
};

const Set<String> _anonymousTags = {'div', 'span'};
const Set<String> _semanticTags = {
  'header', 'nav', 'main', 'section', 'article', 'aside', 'footer', 'figure', 'figcaption',
  'form', 'fieldset', 'dialog', 'details', 'summary', 'ul', 'ol', 'li', 'table', 'button',
  'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'p', 'a', 'label', 'blockquote', 'code', 'pre',
};

/// Provenance category of an emitted identifier (`E/p0/SHAPE.md`).
enum NameCategory { layer, cssClass, id, variable, accessibility, tag, screenPath, scaffold }

class AuthoredIdentifier {
  const AuthoredIdentifier({
    required this.dartName,
    required this.sourceSpelling,
    required this.category,
    required this.sourceNodeId,
    this.sourceSpan,
  });

  final String dartName;
  final String sourceSpelling;
  final NameCategory category;
  final String sourceNodeId;
  final SourceSpan? sourceSpan;

  Map<String, dynamic> toJson() => {
        'dartName': dartName,
        'sourceSpelling': sourceSpelling,
        'category': category.name,
        'sourceNodeId': sourceNodeId,
        if (sourceSpan != null) 'sourceSpan': sourceSpan!.toJson(),
      };
}

/// Source-named Dart `const` token promoted ONLY from an invariant, used CSS custom property.
class TokenDecl {
  const TokenDecl({
    required this.dartName,
    required this.cssVarName,
    required this.bindingId,
    required this.argb,
    required this.sourceNodeId,
    required this.sourceSpan,
  });

  final String dartName;
  final String cssVarName;
  final String bindingId;
  final int argb;
  final String sourceNodeId;
  final SourceSpan sourceSpan;

  Map<String, dynamic> toJson() => {
        'dartName': dartName,
        'cssVarName': cssVarName,
        'bindingId': bindingId,
        'argb': '0x${argb.toRadixString(16).padLeft(8, '0').toUpperCase()}',
        'sourceNodeId': sourceNodeId,
        'sourceSpan': sourceSpan.toJson(),
      };
}

/// Witness proving a contiguous repeat directly on the Stage 2 source tree.
class RepeatWitness {
  const RepeatWitness({
    required this.witnessId,
    required this.parentSourceNodeId,
    required this.memberSourceNodeIds,
    required this.dataConstName,
    required this.itemParamName,
    required this.values,
  });

  final String witnessId;
  final String parentSourceNodeId;
  final List<String> memberSourceNodeIds;
  final String dataConstName;
  final String itemParamName;
  final List<String> values;

  Map<String, dynamic> toJson() => {
        'witnessId': witnessId,
        'parentSourceNodeId': parentSourceNodeId,
        'memberSourceNodeIds': memberSourceNodeIds,
        'dataConstName': dataConstName,
        'itemParamName': itemParamName,
        'values': values,
      };
}

/// Private parameterless widget extracted at a named source section.
class SectionDecl {
  const SectionDecl({
    required this.className,
    required this.sourceNodeId,
    required this.identifier,
    required this.body,
  });

  final String className;
  final String sourceNodeId;
  final AuthoredIdentifier identifier;
  final IrNode body;
}

/// Zero-gate contractual lint counts (`E/p0/SHAPE.md#lint-and-evidence`).
class StructureLintCounts {
  const StructureLintCounts({
    required this.fabricatedIdentifiers,
    required this.positionIdentifiers,
    required this.unresolvedCollisions,
    required this.unsupportedTokenPromotions,
    required this.unjustifiedOrUnusedInputs,
    required this.unprovedGroups,
    required this.expansionMismatches,
  });

  final int fabricatedIdentifiers;
  final int positionIdentifiers;
  final int unresolvedCollisions;
  final int unsupportedTokenPromotions;
  final int unjustifiedOrUnusedInputs;
  final int unprovedGroups;
  final int expansionMismatches;

  bool get allZero =>
      fabricatedIdentifiers == 0 &&
      positionIdentifiers == 0 &&
      unresolvedCollisions == 0 &&
      unsupportedTokenPromotions == 0 &&
      unjustifiedOrUnusedInputs == 0 &&
      unprovedGroups == 0 &&
      expansionMismatches == 0;

  Map<String, dynamic> toJson() => {
        'fabricatedIdentifiers': fabricatedIdentifiers,
        'positionIdentifiers': positionIdentifiers,
        'unresolvedCollisions': unresolvedCollisions,
        'unsupportedTokenPromotions': unsupportedTokenPromotions,
        'unjustifiedOrUnusedInputs': unjustifiedOrUnusedInputs,
        'unprovedGroups': unprovedGroups,
        'expansionMismatches': expansionMismatches,
        'allZero': allZero,
      };
}

class OracleCheckResult {
  const OracleCheckResult({required this.passed, required this.errors});
  final bool passed;
  final List<String> errors;

  Map<String, dynamic> toJson() => {'passed': passed, 'errors': errors};
}

class StructuredProgram {
  const StructuredProgram({
    required this.simplifyResult,
    required this.screenClassName,
    required this.screenFileStem,
    required this.root,
    required this.tokens,
    required this.sections,
    required this.repeatWitnesses,
    required this.authoredIdentifiers,
    required this.sourceOracle,
    required this.expansionOracle,
    required this.lintCounts,
  });

  final SimplifyResult simplifyResult;
  final String screenClassName;
  final String screenFileStem;
  final IrNode root;
  final List<TokenDecl> tokens;
  final List<SectionDecl> sections;
  final List<RepeatWitness> repeatWitnesses;
  final List<AuthoredIdentifier> authoredIdentifiers;
  final OracleCheckResult sourceOracle;
  final OracleCheckResult expansionOracle;
  final StructureLintCounts lintCounts;
}

String _toCamel(String raw, {required bool upperFirst}) {
  final parts = raw
      .replaceFirst(RegExp(r'^--+'), '')
      .split(RegExp(r'[^a-zA-Z0-9]+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '';
  final buf = StringBuffer();
  for (var i = 0; i < parts.length; i++) {
    final p = parts[i];
    final lower = p.toLowerCase();
    if (i == 0 && !upperFirst) {
      buf.write(lower);
    } else {
      buf.write(lower[0].toUpperCase());
      buf.write(lower.substring(1));
    }
  }
  final out = buf.toString();
  if (out.isEmpty || RegExp(r'^[0-9]').hasMatch(out)) return '';
  if (dartReservedKeywords.contains(out)) return '';
  return out;
}

String _toSnake(String raw) {
  final parts = raw
      .replaceFirst(RegExp(r'^--+'), '')
      .split(RegExp(r'[^a-zA-Z0-9]+'))
      .where((p) => p.isNotEmpty)
      .map((p) => p.toLowerCase())
      .toList();
  if (parts.isEmpty) return 'screen';
  final out = parts.join('_');
  return RegExp(r'^[0-9]').hasMatch(out) ? 'page_$out' : out;
}

/// Extract source-derived name following `E/p0/SHAPE.md` strict priority:
/// class -> id -> aria-label/alt/title -> semantic tag (anonymous div/span -> null).
(String spelling, NameCategory cat)? _sourceNameOfNode(Stage2Node node) {
  if (node.kind != 'element') return null;
  final cls = node.attr('class')?.trim();
  if (cls != null && cls.isNotEmpty) {
    final tokens = cls.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isNotEmpty) return (tokens.first, NameCategory.cssClass);
  }
  final id = node.attr('id')?.trim();
  if (id != null && id.isNotEmpty) return (id, NameCategory.id);
  for (final a in const ['aria-label', 'alt', 'title']) {
    final v = node.attr(a)?.trim();
    if (v != null && v.isNotEmpty) return (v, NameCategory.accessibility);
  }
  final tag = node.name?.toLowerCase();
  if (tag != null && !_anonymousTags.contains(tag) && _semanticTags.contains(tag)) {
    return (tag, NameCategory.tag);
  }
  return null;
}

/// Compute structural skeleton signature of a Stage 2 element subtree (ignoring leaf text literals).
String _sourceSkeleton(Stage2Document s2, String nodeId) {
  final n = s2.nodeById[nodeId];
  if (n == null) return '';
  if (n.kind == 'text') return '#text';
  if (n.kind != 'element') return '#${n.kind}';
  final attrs = [
    for (final a in n.attributes) '${a.name}=${a.value}',
  ]..sort();
  final kids = [
    for (final c in n.composedChildren)
      if (s2.nodeById[c]?.kind != 'text' || (s2.nodeById[c]?.text?.trim().isNotEmpty ?? false))
        _sourceSkeleton(s2, c),
  ];
  return '<${n.namespace}:${n.name}[${attrs.join(',')}]>(${kids.join(',')})';
}

/// Count nontrivial descendant IR nodes.
int _irNodeCount(IrNode n) {
  var c = 1;
  for (final ch in n.children) {
    c += _irNodeCount(ch);
  }
  return c;
}

/// Collect all `VarColor` binding IDs actually referenced in a Stage 6 IR tree.
Map<String, VarColor> _usedVarColors(IrNode root) {
  final out = <String, VarColor>{};
  void visitColor(ColorExpr c) {
    if (c is VarColor) {
      out[c.bindingId] = c;
    } else if (c is ConditionalColor) {
      for (final b in c.branches) {
        visitColor(b.$2);
      }
      visitColor(c.fallback);
    }
  }

  void walk(IrNode n) {
    if (n is SnappedBackgroundIr) visitColor(n.color);
    if (n is InlineFlowIr) visitColor(n.color);
    for (final ch in n.children) {
      walk(ch);
    }
  }

  walk(root);
  return out;
}

/// Replace an `InlineFlowIr`'s text with a parameter reference inside a repeat template.
IrNode? _parameterizeSingleText(IrNode node, String paramName) {
  if (node is InlineFlowIr) {
    return InlineFlowIr(
      provenance: node.provenance,
      text: node.text,
      fontSize: node.fontSize,
      lineHeight: node.lineHeight,
      color: node.color,
      fontWeight: node.fontWeight,
      textParamName: paramName,
    );
  }
  if (node is PaddingIr) {
    final c = _parameterizeSingleText(node.child, paramName);
    return c == null
        ? null
        : PaddingIr(provenance: node.provenance, top: node.top, right: node.right, bottom: node.bottom, left: node.left, child: c);
  }
  if (node is InsetIr) {
    final c = _parameterizeSingleText(node.child, paramName);
    return c == null
        ? null
        : InsetIr(
            provenance: node.provenance,
            top: node.top,
            right: node.right,
            bottom: node.bottom,
            left: node.left,
            allFixedNonNegativePx: node.allFixedNonNegativePx,
            hasExtraOwnerOrPaint: node.hasExtraOwnerOrPaint,
            child: c,
          );
  }
  if (node is SnappedBackgroundIr) {
    final c = _parameterizeSingleText(node.child, paramName);
    return c == null ? null : SnappedBackgroundIr(provenance: node.provenance, color: node.color, child: c);
  }
  return null;
}

String? _extractSingleText(IrNode node) {
  if (node is InlineFlowIr) return node.text;
  if (node.children.length == 1) return _extractSingleText(node.children.first);
  return null;
}

class Structurer {
  static StructuredProgram run(SimplifyResult s6, {required String screenStem}) {
    final s2 = s6.rewriteResult.reference.boxDocument.stage2;
    final usedNames = <String>{};
    final authoredIds = <AuthoredIdentifier>[];

    final cleanStem = _toSnake(screenStem);
    final rawClass = _toCamel(cleanStem, upperFirst: true);
    final screenClass = rawClass.isEmpty ? 'ScreenPage' : '${rawClass}Screen';
    usedNames.add(screenClass);
    authoredIds.add(
      AuthoredIdentifier(
        dartName: screenClass,
        sourceSpelling: screenStem,
        category: NameCategory.screenPath,
        sourceNodeId: s2.documentId,
      ),
    );

    // 1. Classify CSS variable bindings: promote ONLY invariant, single-definition, used bindings.
    final usedVars = _usedVarColors(s6.simplifiedRoot);
    final bindingsByName = <String, List<Stage2Binding>>{};
    for (final b in s2.bindings) {
      bindingsByName.putIfAbsent(b.name, () => []).add(b);
    }

    final tokens = <TokenDecl>[];
    for (final entry in usedVars.entries) {
      final b = s2.bindingById[entry.key];
      if (b == null) continue;
      final sameNameBindings = bindingsByName[b.name] ?? const [];
      // Must be single invariant definition across the document (`E/p0/SHAPE.md#css-variables`).
      if (sameNameBindings.length != 1 || b.condition != 'always' || b.failure != null) continue;
      final dartName = _toCamel(b.name, upperFirst: false);
      if (dartName.isEmpty || !usedNames.add(dartName)) continue;
      final decl = s2.declarationById[b.declaration];
      final span = decl?.span ?? const SourceSpan(resource: 'src', start: 0, end: 0);
      tokens.add(
        TokenDecl(
          dartName: dartName,
          cssVarName: b.name,
          bindingId: b.id,
          argb: entry.value.resolvedArgb,
          sourceNodeId: b.element,
          sourceSpan: span,
        ),
      );
      authoredIds.add(
        AuthoredIdentifier(
          dartName: dartName,
          sourceSpelling: b.name,
          category: NameCategory.variable,
          sourceNodeId: b.element,
          sourceSpan: span,
        ),
      );
    }

    // 2. Source-tree contiguous repeat detection (bottom-up on FlexLineIr children).
    final repeatWitnesses = <RepeatWitness>[];
    var witnessSeq = 0;

    IrNode detectRepeats(IrNode node) {
      if (node is DocumentExtentIr) {
        return DocumentExtentIr(provenance: node.provenance, child: detectRepeats(node.child));
      }
      if (node is PaddingIr) {
        return PaddingIr(provenance: node.provenance, top: node.top, right: node.right, bottom: node.bottom, left: node.left, child: detectRepeats(node.child));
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
          child: detectRepeats(node.child),
        );
      }
      if (node is SnappedBackgroundIr) {
        return SnappedBackgroundIr(provenance: node.provenance, color: node.color, child: detectRepeats(node.child));
      }
      if (node is FixedBoxIr) {
        return FixedBoxIr(
          provenance: node.provenance,
          width: node.width,
          height: node.height,
          bothFiniteNonNegative: node.bothFiniteNonNegative,
          hasExtraCssBoxSemantics: node.hasExtraCssBoxSemantics,
          child: node.child == null ? null : detectRepeats(node.child!),
        );
      }
      if (node is SizedBoxIr) {
        return SizedBoxIr(
          provenance: node.provenance,
          width: node.width,
          height: node.height,
          omitNullDims: node.omitNullDims,
          child: node.child == null ? null : detectRepeats(node.child!),
        );
      }
      if (node is FlexLineIr) {
        final processed = [for (final item in node.items) detectRepeats(item)];
        final outItems = <IrNode>[];
        var i = 0;
        while (i < processed.length) {
          final first = processed[i];
          final firstNode = s2.nodeById[first.provenance.sourceNodeId];
          final firstSkel = firstNode != null && firstNode.kind == 'element'
              ? _sourceSkeleton(s2, firstNode.id)
              : '';
          if (firstSkel.isEmpty) {
            outItems.add(first);
            i++;
            continue;
          }
          var j = i + 1;
          while (j < processed.length) {
            final cand = processed[j];
            final candNode = s2.nodeById[cand.provenance.sourceNodeId];
            if (candNode == null || candNode.kind != 'element' || candNode.parent != firstNode!.parent) break;
            if (_sourceSkeleton(s2, candNode.id) != firstSkel) break;
            j++;
          }
          if (j - i >= 2) {
            final group = processed.sublist(i, j);
            final texts = [for (final g in group) _extractSingleText(g)];
            final allHaveText = texts.every((t) => t != null);
            final distinctCount = texts.whereType<String>().toSet().length;
            if (allHaveText && distinctCount >= 2) {
              final paramName = 'text';
              final tmpl = _parameterizeSingleText(group.first, paramName);
              final allMatchTemplate = tmpl != null &&
                  group.every((g) {
                    final gParam = _parameterizeSingleText(g, paramName);
                    if (gParam == null) return false;
                    // Compare parameterized IR with normalized text literal.
                    return _substituteTextParam(tmpl, _extractSingleText(g)!).structuralEquals(g);
                  });
              final nameInfo = _sourceNameOfNode(firstNode!);
              final baseCamel = nameInfo != null ? _toCamel(nameInfo.$1, upperFirst: false) : '';
              final dataName = baseCamel.isNotEmpty ? '_${baseCamel}Items' : '';
              if (allMatchTemplate && dataName.isNotEmpty && usedNames.add(dataName)) {
                final wid = 'repeat_${witnessSeq++}';
                final memberIds = [for (final g in group) g.provenance.sourceNodeId];
                final vals = texts.cast<String>();
                repeatWitnesses.add(
                  RepeatWitness(
                    witnessId: wid,
                    parentSourceNodeId: firstNode.parent ?? node.provenance.sourceNodeId,
                    memberSourceNodeIds: memberIds,
                    dataConstName: dataName,
                    itemParamName: paramName,
                    values: vals,
                  ),
                );
                authoredIds.add(
                  AuthoredIdentifier(
                    dartName: dataName,
                    sourceSpelling: nameInfo!.$1,
                    category: nameInfo.$2,
                    sourceNodeId: firstNode.id,
                    sourceSpan: firstNode.originSpan,
                  ),
                );
                outItems.add(
                  RepeatLoopIr(
                    provenance: first.provenance,
                    witnessId: wid,
                    dataConstName: dataName,
                    itemParamName: paramName,
                    itemValues: vals,
                    template: tmpl,
                  ),
                );
                i = j;
                continue;
              }
            }
          }
          outItems.add(first);
          i++;
        }
        return FlexLineIr(provenance: node.provenance, direction: node.direction, items: outItems);
      }
      return node;
    }

    final afterRepeats = detectRepeats(s6.simplifiedRoot);

    // 3. Section cuts: extract private parameterless widget for named nontrivial closed subtrees.
    final sections = <SectionDecl>[];
    IrNode cutSections(IrNode node, {required int depth}) {
      if (node is DocumentExtentIr) {
        return DocumentExtentIr(provenance: node.provenance, child: cutSections(node.child, depth: depth + 1));
      }
      // Extract a named top-level section (e.g., <section class="card">) if nontrivial (>= 3 IR nodes).
      final srcNode = s2.nodeById[node.provenance.sourceNodeId];
      if (depth >= 1 && srcNode != null && srcNode.kind == 'element' && _irNodeCount(node) >= 3) {
        final tag = srcNode.name?.toLowerCase();
        if (tag != 'html' && tag != 'body') {
          final nameInfo = _sourceNameOfNode(srcNode);
          if (nameInfo != null) {
            final camel = _toCamel(nameInfo.$1, upperFirst: true);
            final privName = camel.isNotEmpty ? '_$camel' : '';
            if (privName.isNotEmpty && usedNames.add(privName)) {
              final idRec = AuthoredIdentifier(
                dartName: privName,
                sourceSpelling: nameInfo.$1,
                category: nameInfo.$2,
                sourceNodeId: srcNode.id,
                sourceSpan: srcNode.originSpan,
              );
              authoredIds.add(idRec);
              sections.add(
                SectionDecl(
                  className: privName,
                  sourceNodeId: srcNode.id,
                  identifier: idRec,
                  body: node,
                ),
              );
              return SectionCallIr(provenance: node.provenance, sectionClassName: privName);
            }
          }
        }
      }
      return node;
    }

    final structuredRoot = cutSections(afterRepeats, depth: 0);

    // 4. Run BOTH independent mandatory oracles.
    final srcOracle = SourceOracle.verify(
      stage2: s2,
      tokens: tokens,
      repeatWitnesses: repeatWitnesses,
      authoredIdentifiers: authoredIds,
    );
    final expOracle = ExpansionOracle.verify(
      structuredRoot: structuredRoot,
      sections: sections,
      stage6Root: s6.simplifiedRoot,
    );

    final lintCounts = StructureLintCounts(
      fabricatedIdentifiers: srcOracle.errors.where((e) => e.startsWith('fabricated:')).length,
      positionIdentifiers: srcOracle.errors.where((e) => e.startsWith('position:')).length,
      unresolvedCollisions: srcOracle.errors.where((e) => e.startsWith('collision:')).length,
      unsupportedTokenPromotions: srcOracle.errors.where((e) => e.startsWith('token:')).length,
      unjustifiedOrUnusedInputs: srcOracle.errors.where((e) => e.startsWith('input:')).length,
      unprovedGroups: srcOracle.errors.where((e) => e.startsWith('repeat:')).length,
      expansionMismatches: expOracle.passed ? 0 : expOracle.errors.length,
    );

    // Fail-closed rollback (`E/p0/SHAPE.md`): if either oracle fails, revert to unmerged Stage 6 root.
    if (!srcOracle.passed || !expOracle.passed) {
      final fallbackExp = ExpansionOracle.verify(
        structuredRoot: s6.simplifiedRoot,
        sections: const [],
        stage6Root: s6.simplifiedRoot,
      );
      return StructuredProgram(
        simplifyResult: s6,
        screenClassName: screenClass,
        screenFileStem: cleanStem,
        root: s6.simplifiedRoot,
        tokens: const [],
        sections: const [],
        repeatWitnesses: const [],
        authoredIdentifiers: authoredIds.where((a) => a.category == NameCategory.screenPath).toList(),
        sourceOracle: srcOracle,
        expansionOracle: fallbackExp,
        lintCounts: lintCounts,
      );
    }

    return StructuredProgram(
      simplifyResult: s6,
      screenClassName: screenClass,
      screenFileStem: cleanStem,
      root: structuredRoot,
      tokens: List.unmodifiable(tokens),
      sections: List.unmodifiable(sections),
      repeatWitnesses: List.unmodifiable(repeatWitnesses),
      authoredIdentifiers: List.unmodifiable(authoredIds),
      sourceOracle: srcOracle,
      expansionOracle: expOracle,
      lintCounts: lintCounts,
    );
  }
}

IrNode _substituteTextParam(IrNode node, String value) {
  if (node is InlineFlowIr && node.textParamName != null) {
    return InlineFlowIr(
      provenance: node.provenance,
      text: value,
      fontSize: node.fontSize,
      lineHeight: node.lineHeight,
      color: node.color,
      fontWeight: node.fontWeight,
      textParamName: null,
    );
  }
  if (node is DocumentExtentIr) {
    return DocumentExtentIr(provenance: node.provenance, child: _substituteTextParam(node.child, value));
  }
  if (node is FlexLineIr) {
    return FlexLineIr(
      provenance: node.provenance,
      direction: node.direction,
      items: [for (final c in node.items) _substituteTextParam(c, value)],
    );
  }
  if (node is PaddingIr) {
    return PaddingIr(
      provenance: node.provenance,
      top: node.top,
      right: node.right,
      bottom: node.bottom,
      left: node.left,
      child: _substituteTextParam(node.child, value),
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
      child: _substituteTextParam(node.child, value),
    );
  }
  if (node is SnappedBackgroundIr) {
    return SnappedBackgroundIr(
      provenance: node.provenance,
      color: node.color,
      child: _substituteTextParam(node.child, value),
    );
  }
  if (node is FixedBoxIr) {
    return FixedBoxIr(
      provenance: node.provenance,
      width: node.width,
      height: node.height,
      bothFiniteNonNegative: node.bothFiniteNonNegative,
      hasExtraCssBoxSemantics: node.hasExtraCssBoxSemantics,
      child: node.child == null ? null : _substituteTextParam(node.child!, value),
    );
  }
  if (node is SizedBoxIr) {
    return SizedBoxIr(
      provenance: node.provenance,
      width: node.width,
      height: node.height,
      omitNullDims: node.omitNullDims,
      child: node.child == null ? null : _substituteTextParam(node.child!, value),
    );
  }
  return node;
}

/// Independent Oracle 1: re-reads Stage 2 source to verify all authored identifiers, tokens, and repeat groups.
class SourceOracle {
  static OracleCheckResult verify({
    required Stage2Document stage2,
    required List<TokenDecl> tokens,
    required List<RepeatWitness> repeatWitnesses,
    required List<AuthoredIdentifier> authoredIdentifiers,
  }) {
    final errors = <String>[];

    // Check identifier provenance and reject numeric collision suffixes / value-named tokens.
    final seenDartNames = <String>{};
    for (final id in authoredIdentifiers) {
      if (!seenDartNames.add(id.dartName)) {
        errors.add('collision: duplicate Dart identifier ${id.dartName}');
      }
      if (id.sourceSpelling.trim().isEmpty) {
        errors.add('fabricated: identifier ${id.dartName} has empty source spelling');
      }
      if (id.category != NameCategory.screenPath && id.category != NameCategory.scaffold) {
        if (!stage2.nodeById.containsKey(id.sourceNodeId)) {
          errors.add('fabricated: identifier ${id.dartName} references missing source node ${id.sourceNodeId}');
        }
      }
      if (RegExp(r'^c[0-9a-f]{6}$').hasMatch(id.dartName) || RegExp(r'^(text|item|box)\d+$').hasMatch(id.dartName)) {
        errors.add('position: identifier ${id.dartName} looks value- or position-derived');
      }
    }

    // Check every promoted token exists as an invariant CSS custom property in Stage 2.
    for (final tok in tokens) {
      final b = stage2.bindingById[tok.bindingId];
      if (b == null || b.name != tok.cssVarName) {
        errors.add('token: ${tok.dartName} has no matching Stage 2 binding ${tok.bindingId}');
      } else {
        if (b.condition != 'always') {
          errors.add('token: ${tok.dartName} promoted from conditional binding ${b.id}');
        }
        final sameName = stage2.bindings.where((x) => x.name == tok.cssVarName).length;
        if (sameName != 1) {
          errors.add('token: ${tok.dartName} promoted despite $sameName redeclarations of ${tok.cssVarName}');
        }
        if (b.uses.isEmpty) {
          errors.add('token: ${tok.dartName} has zero Stage 2 uses');
        }
      }
    }

    // Check every repeat witness directly on Stage 2 source tree.
    for (final rw in repeatWitnesses) {
      if (rw.memberSourceNodeIds.length < 2) {
        errors.add('repeat: ${rw.witnessId} has fewer than 2 members');
        continue;
      }
      if (rw.values.toSet().length < 2) {
        errors.add('input: ${rw.witnessId} parameter ${rw.itemParamName} has fewer than 2 distinct values');
      }
      final parent = stage2.nodeById[rw.parentSourceNodeId];
      if (parent == null) {
        errors.add('repeat: ${rw.witnessId} missing parent node ${rw.parentSourceNodeId}');
        continue;
      }
      final firstSkel = _sourceSkeleton(stage2, rw.memberSourceNodeIds.first);
      for (final mid in rw.memberSourceNodeIds) {
        final mNode = stage2.nodeById[mid];
        if (mNode == null || mNode.parent != parent.id) {
          errors.add('repeat: ${rw.witnessId} member $mid is not a child of ${parent.id}');
        } else if (_sourceSkeleton(stage2, mid) != firstSkel) {
          errors.add('repeat: ${rw.witnessId} member $mid skeleton differs from ${rw.memberSourceNodeIds.first}');
        }
      }
    }

    return OracleCheckResult(passed: errors.isEmpty, errors: List.unmodifiable(errors));
  }
}

/// Independent Oracle 2: symbolically expands Stage 7 loops and section calls back into Stage 6 IR
/// and asserts exact typed structural equality against immutable `stage6Root`.
class ExpansionOracle {
  static OracleCheckResult verify({
    required IrNode structuredRoot,
    required List<SectionDecl> sections,
    required IrNode stage6Root,
  }) {
    final errors = <String>[];
    final sectionMap = {for (final s in sections) s.className: s.body};
    final maxNodes = _irNodeCount(stage6Root) + 1;
    var expandedCount = 0;

    IrNode expandNode(IrNode node, Set<String> activeSections) {
      if (++expandedCount > maxNodes * 4) {
        errors.add('expansion-bound: exceeded streaming node bound');
        return node;
      }
      if (node is SectionCallIr) {
        if (activeSections.contains(node.sectionClassName)) {
          errors.add('cycle: recursive section call ${node.sectionClassName}');
          return node;
        }
        final body = sectionMap[node.sectionClassName];
        if (body == null) {
          errors.add('missing-section: unresolved call ${node.sectionClassName}');
          return node;
        }
        return expandNode(body, {...activeSections, node.sectionClassName});
      }
      if (node is DocumentExtentIr) {
        return DocumentExtentIr(provenance: node.provenance, child: expandNode(node.child, activeSections));
      }
      if (node is PaddingIr) {
        return PaddingIr(
          provenance: node.provenance,
          top: node.top,
          right: node.right,
          bottom: node.bottom,
          left: node.left,
          child: expandNode(node.child, activeSections),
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
          child: expandNode(node.child, activeSections),
        );
      }
      if (node is SnappedBackgroundIr) {
        return SnappedBackgroundIr(
          provenance: node.provenance,
          color: node.color,
          child: expandNode(node.child, activeSections),
        );
      }
      if (node is FixedBoxIr) {
        return FixedBoxIr(
          provenance: node.provenance,
          width: node.width,
          height: node.height,
          bothFiniteNonNegative: node.bothFiniteNonNegative,
          hasExtraCssBoxSemantics: node.hasExtraCssBoxSemantics,
          child: node.child == null ? null : expandNode(node.child!, activeSections),
        );
      }
      if (node is SizedBoxIr) {
        return SizedBoxIr(
          provenance: node.provenance,
          width: node.width,
          height: node.height,
          omitNullDims: node.omitNullDims,
          child: node.child == null ? null : expandNode(node.child!, activeSections),
        );
      }
      if (node is FlexLineIr) {
        final expandedItems = <IrNode>[];
        for (final item in node.items) {
          if (item is RepeatLoopIr) {
            for (final v in item.itemValues) {
              expandedItems.add(expandNode(_substituteTextParam(item.template, v), activeSections));
            }
          } else {
            expandedItems.add(expandNode(item, activeSections));
          }
        }
        return FlexLineIr(provenance: node.provenance, direction: node.direction, items: expandedItems);
      }
      if (node is ProvisionalIr) {
        return ProvisionalIr(
          provenance: node.provenance,
          reason: node.reason,
          items: [for (final c in node.items) expandNode(c, activeSections)],
        );
      }
      return node;
    }

    final expanded = expandNode(structuredRoot, const {});
    if (errors.isEmpty && !expanded.structuralEquals(stage6Root)) {
      errors.add('mismatch: expanded Stage 7 tree is not structurally equal to immutable Stage 6 IR');
    }

    return OracleCheckResult(passed: errors.isEmpty, errors: List.unmodifiable(errors));
  }
}
