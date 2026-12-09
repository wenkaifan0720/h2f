/// Stage 2 immutable Dart representation (`h2f.styled-source/0.2`).
///
/// Consumes `styled-source.json` and `defaults.json` emitted by
/// `h2f/reader/src/stage2/` per `R/p0/STAGE2.md` and `R/p0/stage2.schema.json`.
library;

import 'dart:convert';
import 'dart:io';

const stage2SupportedFormat = 'h2f.styled-source/0.2';

/// Half-open UTF-8 byte range inside a pinned resource.
class SourceSpan {
  const SourceSpan({required this.resource, required this.start, required this.end});

  final String resource;
  final int start;
  final int end;

  factory SourceSpan.fromJson(Map<String, dynamic> j) {
    final b = j['bytes'] as List;
    return SourceSpan(
      resource: j['resource'] as String,
      start: (b[0] as num).toInt(),
      end: (b[1] as num).toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
        'resource': resource,
        'bytes': [start, end],
      };

  @override
  bool operator ==(Object other) =>
      other is SourceSpan && other.resource == resource && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(resource, start, end);
}

class TextInterval {
  const TextInterval({required this.utf16Start, required this.utf16End, required this.source});

  final int utf16Start;
  final int utf16End;
  final SourceSpan source;

  factory TextInterval.fromJson(Map<String, dynamic> j) {
    final u = j['utf16'] as List;
    return TextInterval(
      utf16Start: (u[0] as num).toInt(),
      utf16End: (u[1] as num).toInt(),
      source: SourceSpan.fromJson(j['source'] as Map<String, dynamic>),
    );
  }
}

class Stage2Resource {
  const Stage2Resource({
    required this.id,
    required this.uri,
    required this.sha256,
    required this.mediaType,
    required this.state,
  });

  final String id;
  final String uri;
  final String? sha256;
  final String mediaType;
  final String state;

  factory Stage2Resource.fromJson(Map<String, dynamic> j) => Stage2Resource(
        id: j['id'] as String,
        uri: j['uri'] as String,
        sha256: j['sha256'] as String?,
        mediaType: j['mediaType'] as String,
        state: j['state'] as String,
      );
}

class Stage2Attribute {
  const Stage2Attribute({required this.namespace, required this.name, required this.value, required this.span});

  final String? namespace;
  final String name;
  final String value;
  final SourceSpan span;

  factory Stage2Attribute.fromJson(Map<String, dynamic> j) => Stage2Attribute(
        namespace: j['namespace'] as String?,
        name: j['name'] as String,
        value: j['value'] as String,
        span: SourceSpan.fromJson(j['span'] as Map<String, dynamic>),
      );
}

const _knownNodeKinds = {'document', 'doctype', 'element', 'text', 'comment', 'shadowRoot'};

class Stage2Node {
  const Stage2Node({
    required this.id,
    required this.kind,
    required this.treeScope,
    required this.parent,
    required this.children,
    required this.composedParent,
    required this.composedChildren,
    required this.originKind,
    required this.originSpan,
    this.namespace,
    this.name,
    this.attributes = const [],
    this.text,
    this.textMap = const [],
  });

  final String id;
  final String kind;
  final String treeScope;
  final String? parent;
  final List<String> children;
  final String? composedParent;
  final List<String> composedChildren;
  final String originKind;
  final SourceSpan originSpan;
  final String? namespace;
  final String? name;
  final List<Stage2Attribute> attributes;
  final String? text;
  final List<TextInterval> textMap;

  String? attr(String attrName) {
    for (final a in attributes) {
      if (a.name == attrName) return a.value;
    }
    return null;
  }

  factory Stage2Node.fromJson(Map<String, dynamic> j) {
    final kind = j['kind'] as String;
    if (!_knownNodeKinds.contains(kind)) {
      throw FormatException('Unknown Stage 2 node discriminant: $kind');
    }
    final origin = j['origin'] as Map<String, dynamic>;
    final originKind = origin['kind'] as String;
    final spanJson = (originKind == 'source' ? origin['span'] : origin['anchor']) as Map<String, dynamic>;
    return Stage2Node(
      id: j['id'] as String,
      kind: kind,
      treeScope: j['treeScope'] as String,
      parent: j['parent'] as String?,
      children: [for (final c in (j['children'] as List)) c as String],
      composedParent: j['composedParent'] as String?,
      composedChildren: [for (final c in (j['composedChildren'] as List)) c as String],
      originKind: originKind,
      originSpan: SourceSpan.fromJson(spanJson),
      namespace: j['namespace'] as String?,
      name: j['name'] as String?,
      attributes: [
        for (final a in (j['attributes'] as List? ?? const []))
          Stage2Attribute.fromJson(a as Map<String, dynamic>),
      ],
      text: j['text'] as String?,
      textMap: [
        for (final m in (j['map'] as List? ?? const [])) TextInterval.fromJson(m as Map<String, dynamic>),
      ],
    );
  }
}

const _knownPredicateKinds = {
  'constant',
  'media',
  'container',
  'supports',
  'state',
  'timeline',
  'environment',
  'tree',
  'all',
  'any',
  'negation',
  'layout-eligibility',
};

class Stage2Condition {
  const Stage2Condition({
    required this.id,
    required this.kind,
    required this.rawTest,
    required this.span,
    required this.reads,
  });

  final String id;
  final String kind;
  final Map<String, dynamic> rawTest;
  final SourceSpan? span;
  final List<String> reads;

  factory Stage2Condition.fromJson(Map<String, dynamic> j) {
    final test = j['test'] as Map<String, dynamic>;
    final kind = test['kind'] as String;
    if (!_knownPredicateKinds.contains(kind)) {
      throw FormatException('Unknown Stage 2 predicate discriminant: $kind');
    }
    return Stage2Condition(
      id: j['id'] as String,
      kind: kind,
      rawTest: Map<String, dynamic>.unmodifiable(test),
      span: j['span'] == null ? null : SourceSpan.fromJson(j['span'] as Map<String, dynamic>),
      reads: [for (final r in (j['reads'] as List)) r as String],
    );
  }
}

const _knownValueKinds = {'literal', 'tokens', 'read', 'variable', 'function', 'choice', 'inherit', 'initial'};

class Stage2Value {
  const Stage2Value({
    required this.id,
    required this.dimension,
    required this.percentageBasis,
    required this.kind,
    required this.rawExpr,
  });

  final String id;
  final String dimension;
  final String? percentageBasis;
  final String kind;
  final Map<String, dynamic> rawExpr;

  String? get cssLiteral => (kind == 'literal' || kind == 'tokens') ? rawExpr['css'] as String? : null;
  String? get variableBindingId => kind == 'variable' ? rawExpr['binding'] as String? : null;
  String? get fallbackValueId => rawExpr['fallback'] as String?;

  factory Stage2Value.fromJson(Map<String, dynamic> j) {
    final expr = j['expression'] as Map<String, dynamic>;
    final kind = expr['kind'] as String;
    if (!_knownValueKinds.contains(kind)) {
      throw FormatException('Unknown Stage 2 value expression discriminant: $kind');
    }
    return Stage2Value(
      id: j['id'] as String,
      dimension: j['dimension'] as String,
      percentageBasis: j['percentageBasis'] as String?,
      kind: kind,
      rawExpr: Map<String, dynamic>.unmodifiable(expr),
    );
  }
}

class Stage2Candidate {
  const Stage2Candidate({
    required this.when,
    required this.declaration,
    required this.specified,
    required this.computed,
    required this.bindings,
    required this.rowIds,
  });

  final String when;
  final String declaration;
  final String specified;
  final String computed;
  final List<String> bindings;
  final List<String> rowIds;

  factory Stage2Candidate.fromJson(Map<String, dynamic> j) => Stage2Candidate(
        when: j['when'] as String,
        declaration: j['declaration'] as String,
        specified: j['specified'] as String,
        computed: j['computed'] as String,
        bindings: [for (final b in (j['bindings'] as List)) b as String],
        rowIds: [for (final r in (j['rowIds'] as List)) r as String],
      );
}

class Stage2Style {
  const Stage2Style({required this.origin, required this.inheritFrom, required this.properties});

  final String origin;
  final String? inheritFrom;
  final Map<String, List<Stage2Candidate>> properties;

  factory Stage2Style.fromJson(Map<String, dynamic> j) {
    final props = <String, List<Stage2Candidate>>{};
    for (final p in (j['properties'] as List)) {
      final m = p as Map<String, dynamic>;
      props[m['name'] as String] = [
        for (final c in (m['candidates'] as List)) Stage2Candidate.fromJson(c as Map<String, dynamic>),
      ];
    }
    return Stage2Style(
      origin: j['origin'] as String,
      inheritFrom: j['inheritFrom'] as String?,
      properties: Map.unmodifiable(props),
    );
  }
}

class Stage2BindingUse {
  const Stage2BindingUse({required this.origin, required this.property, required this.span});

  final String origin;
  final String property;
  final SourceSpan span;

  factory Stage2BindingUse.fromJson(Map<String, dynamic> j) => Stage2BindingUse(
        origin: j['origin'] as String,
        property: j['property'] as String,
        span: SourceSpan.fromJson(j['span'] as Map<String, dynamic>),
      );
}

class Stage2Binding {
  const Stage2Binding({
    required this.id,
    required this.scope,
    required this.element,
    required this.name,
    required this.declaration,
    required this.condition,
    required this.registration,
    required this.inheritsFrom,
    required this.computed,
    required this.dependsOn,
    required this.uses,
    required this.failure,
  });

  final String id;
  final String scope;
  final String element;
  final String name;
  final String declaration;
  final String condition;
  final String? registration;
  final String? inheritsFrom;
  final String computed;
  final List<String> dependsOn;
  final List<Stage2BindingUse> uses;
  final String? failure;

  factory Stage2Binding.fromJson(Map<String, dynamic> j) => Stage2Binding(
        id: j['id'] as String,
        scope: j['scope'] as String,
        element: j['element'] as String,
        name: j['name'] as String,
        declaration: j['declaration'] as String,
        condition: j['condition'] as String,
        registration: j['registration'] as String?,
        inheritsFrom: j['inheritsFrom'] as String?,
        computed: j['computed'] as String,
        dependsOn: [for (final d in (j['dependsOn'] as List)) d as String],
        uses: [for (final u in (j['uses'] as List)) Stage2BindingUse.fromJson(u as Map<String, dynamic>)],
        failure: j['failure'] as String?,
      );
}

class Stage2Pseudo {
  const Stage2Pseudo({
    required this.id,
    required this.origin,
    required this.name,
    required this.eligible,
    required this.slot,
    required this.contentValueIds,
  });

  final String id;
  final String origin;
  final String name;
  final String eligible;
  final String slot;
  final List<String> contentValueIds;

  factory Stage2Pseudo.fromJson(Map<String, dynamic> j) => Stage2Pseudo(
        id: j['id'] as String,
        origin: j['origin'] as String,
        name: j['name'] as String,
        eligible: j['eligible'] as String,
        slot: j['slot'] as String,
        contentValueIds: [
          for (final c in (j['content'] as List)) (c as Map<String, dynamic>)['value'] as String,
        ],
      );
}

class Stage2Declaration {
  const Stage2Declaration({
    required this.id,
    required this.sheet,
    required this.rule,
    required this.span,
    required this.property,
    required this.when,
    required this.expandedFrom,
  });

  final String id;
  final String sheet;
  final String rule;
  final SourceSpan span;
  final String property;
  final String when;
  final String? expandedFrom;

  factory Stage2Declaration.fromJson(Map<String, dynamic> j) => Stage2Declaration(
        id: j['id'] as String,
        sheet: j['sheet'] as String,
        rule: j['rule'] as String,
        span: SourceSpan.fromJson(j['span'] as Map<String, dynamic>),
        property: j['property'] as String,
        when: j['when'] as String,
        expandedFrom: j['expandedFrom'] as String?,
      );
}

class Stage2ProvisionalUse {
  const Stage2ProvisionalUse({
    required this.rowId,
    required this.stage,
    required this.origin,
    required this.span,
    required this.field,
    required this.action,
  });

  final String rowId;
  final int stage;
  final String origin;
  final SourceSpan span;
  final String field;
  final String action;

  factory Stage2ProvisionalUse.fromJson(Map<String, dynamic> j) => Stage2ProvisionalUse(
        rowId: j['rowId'] as String,
        stage: (j['stage'] as num).toInt(),
        origin: j['origin'] as String,
        span: SourceSpan.fromJson(j['span'] as Map<String, dynamic>),
        field: j['field'] as String,
        action: j['action'] as String,
      );
}

class CssDefault {
  const CssDefault({required this.initial, required this.inherits});
  final String initial;
  final bool inherits;
}

class Stage2Document {
  Stage2Document({
    required this.format,
    required this.documentId,
    required this.language,
    required this.documentMode,
    required this.resources,
    required this.nodes,
    required this.declarations,
    required this.conditions,
    required this.values,
    required this.styles,
    required this.bindings,
    required this.pseudos,
    required this.provisionalUses,
    required this.defaults,
  })  : nodeById = {for (final n in nodes) n.id: n},
        styleByOrigin = {for (final s in styles) s.origin: s},
        conditionById = {for (final c in conditions) c.id: c},
        valueById = {for (final v in values) v.id: v},
        bindingById = {for (final b in bindings) b.id: b},
        declarationById = {for (final d in declarations) d.id: d},
        pseudoById = {for (final p in pseudos) p.id: p},
        resourceById = {for (final r in resources) r.id: r};

  final String format;
  final String documentId;
  final String language;
  final String documentMode;
  final List<Stage2Resource> resources;
  final List<Stage2Node> nodes;
  final List<Stage2Declaration> declarations;
  final List<Stage2Condition> conditions;
  final List<Stage2Value> values;
  final List<Stage2Style> styles;
  final List<Stage2Binding> bindings;
  final List<Stage2Pseudo> pseudos;
  final List<Stage2ProvisionalUse> provisionalUses;
  final Map<String, CssDefault> defaults;

  final Map<String, Stage2Node> nodeById;
  final Map<String, Stage2Style> styleByOrigin;
  final Map<String, Stage2Condition> conditionById;
  final Map<String, Stage2Value> valueById;
  final Map<String, Stage2Binding> bindingById;
  final Map<String, Stage2Declaration> declarationById;
  final Map<String, Stage2Pseudo> pseudoById;
  final Map<String, Stage2Resource> resourceById;

  static Stage2Document readFiles(String styledSourcePath, String defaultsPath) {
    final docJson = jsonDecode(File(styledSourcePath).readAsStringSync()) as Map<String, dynamic>;
    final defJson = jsonDecode(File(defaultsPath).readAsStringSync()) as Map<String, dynamic>;
    return Stage2Document.fromJson(docJson, defJson);
  }

  factory Stage2Document.fromJson(Map<String, dynamic> j, Map<String, dynamic> defaultsJson) {
    final format = j['format'] as String?;
    if (format != stage2SupportedFormat) {
      throw FormatException('Unsupported Stage 2 format: $format (expected $stage2SupportedFormat)');
    }
    final profile = j['profile'] as Map<String, dynamic>;
    final defaults = <String, CssDefault>{
      for (final e in defaultsJson.entries)
        e.key: CssDefault(
          initial: (e.value as Map<String, dynamic>)['initial'] as String,
          inherits: (e.value as Map<String, dynamic>)['inherits'] as bool,
        ),
    };
    return Stage2Document(
      format: format!,
      documentId: j['document'] as String,
      language: profile['language'] as String,
      documentMode: profile['documentMode'] as String,
      resources: [for (final r in (j['resources'] as List)) Stage2Resource.fromJson(r as Map<String, dynamic>)],
      nodes: [for (final n in (j['nodes'] as List)) Stage2Node.fromJson(n as Map<String, dynamic>)],
      declarations: [
        for (final d in (j['declarations'] as List)) Stage2Declaration.fromJson(d as Map<String, dynamic>),
      ],
      conditions: [for (final c in (j['conditions'] as List)) Stage2Condition.fromJson(c as Map<String, dynamic>)],
      values: [for (final v in (j['values'] as List)) Stage2Value.fromJson(v as Map<String, dynamic>)],
      styles: [for (final s in (j['styles'] as List)) Stage2Style.fromJson(s as Map<String, dynamic>)],
      bindings: [for (final b in (j['bindings'] as List)) Stage2Binding.fromJson(b as Map<String, dynamic>)],
      pseudos: [for (final p in (j['pseudos'] as List)) Stage2Pseudo.fromJson(p as Map<String, dynamic>)],
      provisionalUses: [
        for (final u in (j['provisionalUses'] as List)) Stage2ProvisionalUse.fromJson(u as Map<String, dynamic>),
      ],
      defaults: Map.unmodifiable(defaults),
    );
  }

  /// Return ordered cascade candidates for `(origin, property)`, walking `inheritFrom` when inherited.
  List<Stage2Candidate> candidatesFor(String origin, String property) {
    final st = styleByOrigin[origin];
    if (st == null) return const [];
    final own = st.properties[property];
    if (own != null && own.isNotEmpty) return own;
    final def = defaults[property];
    if ((def?.inherits ?? false) && st.inheritFrom != null) {
      return candidatesFor(st.inheritFrom!, property);
    }
    return const [];
  }

  /// Resolve a value ID to its static CSS literal (following invariant variable bindings),
  /// or null if unresolved/conditional.
  String? staticLiteralOfValue(String valueId, {int depth = 0}) {
    if (depth > 20) return null;
    final v = valueById[valueId];
    if (v == null) return null;
    if (v.kind == 'literal' || v.kind == 'tokens') return v.cssLiteral;
    if (v.kind == 'variable') {
      final b = bindingById[v.variableBindingId];
      if (b != null && b.condition == 'always') {
        final resolved = staticLiteralOfValue(b.computed, depth: depth + 1);
        if (resolved != null) return resolved;
      }
      final fb = v.fallbackValueId;
      if (fb != null) return staticLiteralOfValue(fb, depth: depth + 1);
    }
    if (v.kind == 'initial') {
      final prop = v.rawExpr['property'] as String?;
      return prop == null ? null : defaults[prop]?.initial;
    }
    return null;
  }

  /// Return the unconditional (`when == 'always'`) winning literal value for `(origin, prop)`,
  /// or the default initial value if no candidate is active.
  String staticProperty(String origin, String prop) {
    final cands = candidatesFor(origin, prop);
    for (final c in cands) {
      if (c.when == 'always') {
        return staticLiteralOfValue(c.computed) ?? defaults[prop]?.initial ?? '';
      }
    }
    return defaults[prop]?.initial ?? '';
  }

  /// Whether `(origin, prop)` has any conditional candidate (`when != 'always'`).
  bool hasConditionalCandidates(String origin, String prop) =>
      candidatesFor(origin, prop).any((c) => c.when != 'always');
}
